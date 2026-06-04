import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'descriptor_codec.dart';
import 'types.dart';

/// e2e-test 环境切换 SDK 门面(Flutter / Dart)。静态门面,语义对齐 Android object / iOS enum。
///
/// 红线:只切环境、不做登录。`enabled=false`(正式包)时,install 之外全部空操作并返回
/// [SdkResult.disabledResult]。
class E2ESdk {
  E2ESdk._();

  static const String version = '0.1.0';

  /// 就绪日志标记。环境切好后**无条件**打印一行(不受 logLevel 影响),Loom 设备会话
  /// 通过轮询设备日志匹配该前缀判定 ready_wait。
  static const String readyMarker = 'E2E_SDK_READY';

  static const String _scheme = 'e2e-sdk';
  static const String _hostActivate = 'activate';

  static bool _enabled = false;
  static LogLevel _logLevel = LogLevel.info;
  static NetworkHook? _networkHook;
  static String? _appId;

  static SdkState _state = SdkState.idle;
  static EnvironmentSnapshot? _current;
  static ReportSpec? _report;
  static String? _activeRunId;
  static final StreamController<SdkState> _stateCtrl = StreamController<SdkState>.broadcast();

  // ---- 1) 安装:进程最早期(main() / runApp 之前) ----

  static void install(InstallOptions options) {
    _enabled = options.enabled;
    _logLevel = options.logLevel;
    _networkHook = options.networkHook;
    _appId = options.appId;
    _setState(SdkState.installed);
    _log(LogLevel.info, 'installed (enabled=$_enabled)');
  }

  // ---- 2) 激活:拉取描述符并应用环境(幂等) ----

  static Future<SdkResult> activate(ActivateInput input) async {
    if (!_enabled) return SdkResult.disabledResult;

    final incomingRunId = input is ActivateByToken
        ? input.runId
        : (input as ActivateByDescriptor).descriptor.runId;

    // 幂等:同一 runId 已就绪则直接返回。
    if (_state == SdkState.ready && _activeRunId == incomingRunId && incomingRunId.isNotEmpty) {
      return SdkResult.okState(SdkState.ready);
    }

    _setState(SdkState.activating);
    _activeRunId = incomingRunId;

    final EnvironmentDescriptor descriptor;
    if (input is ActivateByDescriptor) {
      descriptor = input.descriptor;
    } else {
      final fetched = await _fetchDescriptor(input as ActivateByToken);
      if (fetched.descriptor == null) {
        return _fail(fetched.code!, fetched.message!);
      }
      descriptor = fetched.descriptor!;
    }

    // 防串台:描述符声明的包名须与本 App 一致(SDK 侧自检,零信任平台注入)。
    final expected = descriptor.expectedApp;
    final self = _appId;
    if (expected != null &&
        self != null &&
        self.isNotEmpty &&
        expected.registered.isNotEmpty &&
        !expected.registered.contains(self)) {
      return _fail(SdkErrorCode.appMismatch, '描述符未发往本 App(本 App $self)');
    }

    final applied = applyEnvironment(descriptor);
    if (applied.ok && _report != null) {
      // 环境就绪后自动回传一次(失败不影响已切好的环境,仅记日志)。
      try {
        await _postReady('ready', null);
      } catch (_) {}
    }
    return applied;
  }

  // ---- 3) 应用环境(activate 内部步骤,亦可单独调试) ----

  static SdkResult applyEnvironment(EnvironmentDescriptor descriptor) {
    if (!_enabled) return SdkResult.disabledResult;

    final env = descriptor.environment;
    if (env.isProd) {
      return _failSync(SdkErrorCode.rejectedProd, '拒绝切到生产环境(isProd=true)');
    }

    final snapshot = EnvironmentSnapshot(
      name: env.name,
      isProd: env.isProd,
      baseUrls: env.baseUrls,
      hostMappings: env.hostMappings,
      featureFlags: env.featureFlags,
      variables: env.variables,
      sdkVersion: version,
    );
    _report = descriptor.report;
    _current = snapshot;
    // 通知宿主用新 baseUrls 重建网络客户端;allowInsecureTLS 仅测试包放开 pinning。
    _networkHook?.call(snapshot, env.allowInsecureTLS);
    _setState(SdkState.ready);
    // Loom 轮询此行判就绪;无条件打印(不受 logLevel 影响)。
    print('[E2ESdk] $readyMarker runId=${_activeRunId ?? ''} env=${snapshot.name} sdk=$version');
    _log(LogLevel.info, 'environment applied: ${snapshot.name} -> ${snapshot.baseUrls}');
    return SdkResult.okState(SdkState.ready);
  }

  // ---- 4) 状态 ----

  /// 状态流;订阅时先发当前值,后续变化推送。
  static Stream<SdkState> observeState() async* {
    yield _state;
    yield* _stateCtrl.stream;
  }

  static SdkState currentState() => _state;
  static EnvironmentSnapshot? currentEnvironment() => _current;

  // ---- 5) 就绪回传(activate 成功会自动回传一次,此处用于手动重试) ----

  static Future<SdkResult> reportReady() async {
    if (!_enabled) return SdkResult.disabledResult;
    if (_report == null) return SdkResult.okState(_state);
    return _postReady('ready', null);
  }

  // ---- 6) 解析 deep link → ActivateInput(供宿主在收到 link 时调用) ----

  static ActivateInput? parseActivation(Uri uri) {
    if (uri.scheme != _scheme || uri.host != _hostActivate) return null;
    final token = uri.queryParameters['token'];
    final endpoint = uri.queryParameters['endpoint'];
    final runId = uri.queryParameters['runId'];
    if (token == null || endpoint == null || runId == null) return null;
    if (token.isEmpty || endpoint.isEmpty || runId.isEmpty) return null;
    return ActivateByToken(token: token, endpoint: endpoint, runId: runId);
  }

  // ---- 7) 复位 ----

  static Future<SdkResult> reset() async {
    if (!_enabled) return SdkResult.disabledResult;
    _current = null;
    _report = null;
    _activeRunId = null;
    _setState(SdkState.installed);
    return SdkResult.okState(SdkState.installed);
  }

  // ---- 内部 ----

  static Future<_FetchResult> _fetchDescriptor(ActivateByToken input) async {
    final base = input.endpoint.replaceAll(RegExp(r'/+$'), '');
    final url = '$base/app-sessions/${input.runId}/descriptor';
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${input.token}');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      // 带上自身包名,供平台 gate 防串台(不匹配返回 403)。
      final appId = _appId;
      if (appId != null && appId.isNotEmpty) req.headers.set('X-E2E-App-Id', appId);
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      final code = resp.statusCode;
      if (code == 401 || code == 410) {
        return _FetchResult.err(SdkErrorCode.tokenInvalid, '令牌无效/过期/已用 (HTTP $code)');
      }
      if (code == 403) {
        return _FetchResult.err(SdkErrorCode.appMismatch, '描述符不发往本 App(包名不一致,HTTP 403)');
      }
      if (code < 200 || code >= 300) {
        return _FetchResult.err(SdkErrorCode.descriptorUnavailable, '拉取失败 HTTP $code');
      }
      final json = jsonDecode(body) as Map<String, dynamic>;
      return _FetchResult.ok(DescriptorCodec.parse(json));
    } catch (e) {
      return _FetchResult.err(SdkErrorCode.descriptorUnavailable, '拉取描述符异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  static Future<SdkResult> _postReady(String state, Map<String, String>? error) async {
    final r = _report;
    if (r == null) return SdkResult.okState(_state);
    final payload = <String, dynamic>{
      'runId': _activeRunId ?? '',
      'state': state,
      'env': {'name': _current?.name ?? '', 'sdkVersion': version},
    };
    if (error != null) payload['error'] = error;
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(r.callbackUrl));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${r.callbackToken}');
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.add(utf8.encode(jsonEncode(payload)));
      final resp = await req.close();
      await resp.drain<void>();
      final code = resp.statusCode;
      return (code >= 200 && code < 300)
          ? SdkResult.okState(_state)
          : SdkResult.err(SdkErrorCode.reportFailed, '回传失败 HTTP $code');
    } catch (e) {
      return SdkResult.err(SdkErrorCode.reportFailed, '回传异常: $e');
    } finally {
      client.close(force: true);
    }
  }

  static Future<SdkResult> _fail(SdkErrorCode code, String message) async {
    _setState(SdkState.failed);
    _log(LogLevel.error, 'FAILED [$code] $message');
    // 失败也尽力回传(若已拿到 report)。
    if (_report != null) {
      try {
        await _postReady('failed', {'code': code.name, 'message': message});
      } catch (_) {}
    }
    return SdkResult.err(code, message);
  }

  static SdkResult _failSync(SdkErrorCode code, String message) {
    _setState(SdkState.failed);
    _log(LogLevel.error, 'FAILED [$code] $message');
    return SdkResult.err(code, message);
  }

  static void _setState(SdkState s) {
    _state = s;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  static void _log(LogLevel level, String msg) {
    if (_logLevel != LogLevel.none && level.index <= _logLevel.index) {
      print('[E2ESdk] $msg');
    }
  }
}

/// 描述符拉取的内部结果。
class _FetchResult {
  final EnvironmentDescriptor? descriptor;
  final SdkErrorCode? code;
  final String? message;
  _FetchResult.ok(this.descriptor)
      : code = null,
        message = null;
  _FetchResult.err(this.code, this.message) : descriptor = null;
}
