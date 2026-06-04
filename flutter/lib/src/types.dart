/// 公开类型(Flutter / Dart)。对应 docs/app-sdk-interface-design.md §2.2 与 Android 参考签名。
/// SDK 只描述环境,不含任何账号/会话。

enum SdkState { idle, installed, activating, ready, failed }

enum SdkErrorCode {
  rejectedProd, // isProd=true,拒绝
  tokenInvalid, // 令牌过期/已用/吊销
  descriptorUnavailable, // 拉取/解析描述符失败
  appMismatch, // 描述符发往的 App 与本 App 包名不一致(防串台)
  envApplyFailed, // 切环境失败
  reportFailed, // 就绪回传失败
  // 无 loginFailed —— 登录不归 SDK。
}

enum LogLevel { none, error, info, debug }

/// 宿主网络栈接管钩子。环境应用后由 SDK 回调,宿主据此重建网络客户端:
/// 可直接套用 [EnvironmentSnapshot.baseUrls],也可用 variables / hostMappings 自行拼接请求地址;
/// allowInsecureTLS=true(仅测试包)时放开/替换证书锁定。
typedef NetworkHook = void Function(EnvironmentSnapshot env, bool allowInsecureTLS);

/// 安装期配置。
class InstallOptions {
  /// 正式包必须为 false:install 之外所有方法变空操作并返回 [SdkResult.disabledResult]。
  final bool enabled;
  final LogLevel logLevel;
  final NetworkHook? networkHook;

  /// 本 App 的包标识(Android applicationId / iOS bundleId / Harmony bundleName)。
  /// 用于防串台:作为 `X-E2E-App-Id` 上报,并与描述符 [EnvironmentDescriptor.expectedApp] 比对。
  /// Flutter 无法零依赖读取原生包名,故由宿主传入(常用 package_info_plus 的 packageName)。
  /// 为空则跳过校验。
  final String? appId;

  const InstallOptions({
    this.enabled = false,
    this.logLevel = LogLevel.info,
    this.networkHook,
    this.appId,
  });
}

/// 激活入参:二选一。
sealed class ActivateInput {
  const ActivateInput();
}

/// 推荐:只带一次性令牌,SDK 反向拉取描述符。
class ActivateByToken extends ActivateInput {
  final String token;
  final String endpoint;
  final String runId;
  const ActivateByToken({required this.token, required this.endpoint, required this.runId});
}

/// 调试/离线:直接给完整描述符。
class ActivateByDescriptor extends ActivateInput {
  final EnvironmentDescriptor descriptor;
  const ActivateByDescriptor(this.descriptor);
}

/// 调用结果。
class SdkResult {
  final bool ok;
  final SdkState? state;
  final SdkErrorCode? code;
  final String? message;

  /// enabled=false 时的统一返回。
  final bool disabled;

  const SdkResult._({required this.ok, this.state, this.code, this.message, this.disabled = false});

  factory SdkResult.okState(SdkState state) => SdkResult._(ok: true, state: state);
  factory SdkResult.err(SdkErrorCode code, String message) =>
      SdkResult._(ok: false, code: code, message: message);

  /// enabled=false 的统一返回。
  static const SdkResult disabledResult = SdkResult._(ok: false, disabled: true);
}

class HostMapping {
  final String from;
  final String to;
  const HostMapping(this.from, this.to);
}

class ReportSpec {
  final String callbackUrl;
  final String callbackToken;
  const ReportSpec(this.callbackUrl, this.callbackToken);
}

/// 描述符声明的「应发往哪个 App」的三端包标识。各端可空,空则该端不校验。
class ExpectedApp {
  final String? android;
  final String? ios;
  final String? harmony;
  const ExpectedApp({this.android, this.ios, this.harmony});

  /// 已登记(非空)的全部包标识。
  List<String> get registered =>
      [android, ios, harmony].whereType<String>().where((s) => s.isNotEmpty).toList();
}

class EnvironmentSpec {
  final String name;
  final bool isProd;
  final Map<String, String> baseUrls;
  final List<HostMapping> hostMappings;
  final Map<String, bool> featureFlags;
  final Map<String, String> variables;
  final bool allowInsecureTLS;

  const EnvironmentSpec({
    required this.name,
    required this.isProd,
    this.baseUrls = const {},
    this.hostMappings = const [],
    this.featureFlags = const {},
    this.variables = const {},
    this.allowInsecureTLS = false,
  });
}

/// 环境描述符:只描述环境,不含账号/会话。
class EnvironmentDescriptor {
  final int schemaVersion;
  final String runId;
  final EnvironmentSpec environment;
  final ReportSpec? report;

  /// 该系统登记的三端包标识(只含已登记的端);SDK 用自身 appId 比对防串台。
  final ExpectedApp? expectedApp;

  const EnvironmentDescriptor({
    required this.schemaVersion,
    required this.runId,
    required this.environment,
    this.report,
    this.expectedApp,
  });
}

/// 当前已应用环境的只读快照。携带宿主自行拼接/处理请求地址所需的全部原料:
/// 除成品 baseUrls 外,还透传 hostMappings / featureFlags / variables。
class EnvironmentSnapshot {
  final String name;
  final bool isProd;
  final Map<String, String> baseUrls;
  final List<HostMapping> hostMappings;
  final Map<String, bool> featureFlags;
  final Map<String, String> variables;
  final String sdkVersion;

  const EnvironmentSnapshot({
    required this.name,
    required this.isProd,
    required this.baseUrls,
    this.hostMappings = const [],
    this.featureFlags = const {},
    this.variables = const {},
    required this.sdkVersion,
  });
}
