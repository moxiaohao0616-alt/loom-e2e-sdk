import http from '@ohos.net.http';
import bundleManager from '@ohos.bundle.bundleManager';
import {
  InstallOptions, LogLevel, ActivateInput, SdkResult, SdkState, SdkErrorCode,
  EnvironmentDescriptor, EnvironmentSpec, ReportSpec, EnvironmentSnapshot, NetworkHook,
} from './types';

/**
 * e2e-test 环境切换 SDK(HarmonyOS)。语义与 Android 端一致(docs/app-sdk-android-reference.md)。
 *
 * 红线:SDK 只切环境、不做登录。enabled=false(正式包)时,install 之外全部空操作并返回 { disabled:true }。
 */
class E2ESdkImpl {
  static readonly VERSION: string = '0.1.0';
  /** 就绪日志标记。环境切好后无条件打印一行,Loom 设备会话轮询设备日志匹配该前缀判 ready_wait。 */
  static readonly READY_MARKER: string = 'E2E_SDK_READY';
  private static readonly SCHEME: string = 'e2e-sdk';
  private static readonly HOST_ACTIVATE: string = 'activate';

  private enabled: boolean = false;
  private logLevel: LogLevel = LogLevel.INFO;
  private networkHook: NetworkHook | null = null;
  private state: SdkState = SdkState.IDLE;
  private current: EnvironmentSnapshot | null = null;
  private report: ReportSpec | null = null;
  private activeRunId: string | null = null;
  private observers: Array<(s: SdkState) => void> = [];

  // 1) 安装(UIAbility onCreate 早期)
  install(options: InstallOptions): void {
    this.enabled = options.enabled === true;
    this.logLevel = options.logLevel ?? LogLevel.INFO;
    this.networkHook = options.networkHook ?? null;
    this.setState(SdkState.INSTALLED);
    this.log(LogLevel.INFO, `installed (enabled=${this.enabled})`);
  }

  // 2) 激活(幂等)
  async activate(input: ActivateInput): Promise<SdkResult> {
    if (!this.enabled) return { ok: false, disabled: true };

    const incomingRunId: string = input.descriptor ? input.descriptor.runId : (input.runId ?? '');
    if (this.state === SdkState.READY && this.activeRunId === incomingRunId && incomingRunId !== '') {
      return { ok: true, state: SdkState.READY };
    }

    this.setState(SdkState.ACTIVATING);
    this.activeRunId = incomingRunId;

    let descriptor: EnvironmentDescriptor;
    if (input.descriptor) {
      descriptor = input.descriptor;
    } else {
      if (!input.token || !input.endpoint || !input.runId) {
        return this.fail(SdkErrorCode.DESCRIPTOR_UNAVAILABLE, 'activate 缺少 token/endpoint/runId');
      }
      const fetched: SdkResult | EnvironmentDescriptor =
        await this.fetchDescriptor(input.token, input.endpoint, input.runId);
      if ((fetched as SdkResult).ok === false) {
        const e = fetched as SdkResult;
        return this.fail(e.code ?? SdkErrorCode.DESCRIPTOR_UNAVAILABLE, e.message ?? '拉取描述符失败');
      }
      descriptor = fetched as EnvironmentDescriptor;
    }

    // 防串台:描述符声明的 Harmony 包名须与本 App 一致(SDK 侧自检,零信任平台注入)。
    const expectedPkg: string | undefined = descriptor.expectedApp ? descriptor.expectedApp.harmony : undefined;
    const selfPkg: string = this.selfBundleName();
    if (expectedPkg && expectedPkg.length > 0 && expectedPkg !== selfPkg) {
      return this.fail(SdkErrorCode.APP_MISMATCH, `描述符发往 ${expectedPkg},本 App 为 ${selfPkg}`);
    }

    const applied: SdkResult = this.applyEnvironment(descriptor);
    if (applied.ok && this.report) {
      await this.postReady('ready', null);
    }
    return applied;
  }

  /** 读取自身 bundleName(防串台校验用)。失败返回空串(=不校验)。 */
  private selfBundleName(): string {
    try {
      return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
    } catch (e) {
      return '';
    }
  }

  // 3) 应用环境
  applyEnvironment(descriptor: EnvironmentDescriptor): SdkResult {
    if (!this.enabled) return { ok: false, disabled: true };
    const env: EnvironmentSpec = descriptor.environment;
    if (env.isProd) {
      return this.fail(SdkErrorCode.REJECTED_PROD, '拒绝切到生产环境(isProd=true)');
    }
    const snapshot: EnvironmentSnapshot = {
      name: env.name,
      isProd: env.isProd,
      baseUrls: env.baseUrls,
      hostMappings: env.hostMappings,
      featureFlags: env.featureFlags,
      variables: env.variables,
      sdkVersion: E2ESdkImpl.VERSION,
    };
    this.report = descriptor.report ?? null;
    this.current = snapshot;
    if (this.networkHook) this.networkHook(snapshot, env.allowInsecureTLS);
    this.setState(SdkState.READY);
    // Loom 轮询此行判就绪;无条件打印(不受 logLevel 影响)。
    console.info(`[E2ESdk] ${E2ESdkImpl.READY_MARKER} runId=${this.activeRunId ?? ''} env=${snapshot.name} sdk=${E2ESdkImpl.VERSION}`);
    this.log(LogLevel.INFO, `environment applied: ${snapshot.name}`);
    return { ok: true, state: SdkState.READY };
  }

  // 4) 状态
  observeState(listener: (s: SdkState) => void): () => void {
    this.observers.push(listener);
    listener(this.state);
    return (): void => {
      const idx = this.observers.indexOf(listener);
      if (idx >= 0) this.observers.splice(idx, 1);
    };
  }

  currentState(): SdkState { return this.state; }
  currentEnvironment(): EnvironmentSnapshot | null { return this.current; }

  // 5) 就绪回传(activate 成功会自动回传一次,此处用于重试)
  async reportReady(): Promise<SdkResult> {
    if (!this.enabled) return { ok: false, disabled: true };
    if (!this.report) return { ok: true, state: this.state };
    return await this.postReady('ready', null);
  }

  // 6) 解析 deep link(Want 的 uri)→ ActivateInput
  parseActivation(uri: string): ActivateInput | null {
    // e2e-sdk://activate?token=..&endpoint=..&runId=..
    const prefix = `${E2ESdkImpl.SCHEME}://${E2ESdkImpl.HOST_ACTIVATE}?`;
    if (!uri.startsWith(prefix)) return null;
    const query = uri.substring(prefix.length);
    const params = new Map<string, string>();
    for (const pair of query.split('&')) {
      const eq = pair.indexOf('=');
      if (eq > 0) params.set(pair.substring(0, eq), decodeURIComponent(pair.substring(eq + 1)));
    }
    const token = params.get('token');
    const endpoint = params.get('endpoint');
    const runId = params.get('runId');
    if (!token || !endpoint || !runId) return null;
    return { token, endpoint, runId };
  }

  // 7) 复位
  async reset(): Promise<SdkResult> {
    if (!this.enabled) return { ok: false, disabled: true };
    this.current = null;
    this.report = null;
    this.activeRunId = null;
    this.setState(SdkState.INSTALLED);
    return { ok: true, state: SdkState.INSTALLED };
  }

  // ---- 内部 ----

  private async fetchDescriptor(token: string, endpoint: string, runId: string): Promise<SdkResult | EnvironmentDescriptor> {
    const base: string = endpoint.endsWith('/') ? endpoint.substring(0, endpoint.length - 1) : endpoint;
    const url: string = `${base}/app-sessions/${runId}/descriptor`;
    const request = http.createHttp();
    try {
      const resp: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        // 带上自身 bundleName,供平台 gate 防串台(不匹配返回 403)。
        header: { 'Authorization': `Bearer ${token}`, 'Accept': 'application/json', 'X-E2E-App-Id': this.selfBundleName() },
        connectTimeout: 15000,
        readTimeout: 15000,
      });
      const code: number = resp.responseCode;
      if (code === 401 || code === 410) {
        return { ok: false, code: SdkErrorCode.TOKEN_INVALID, message: `令牌无效/过期/已用 (HTTP ${code})` };
      }
      if (code === 403) {
        return { ok: false, code: SdkErrorCode.APP_MISMATCH, message: `描述符不发往本 App(包名不一致,HTTP 403)` };
      }
      if (code < 200 || code >= 300) {
        return { ok: false, code: SdkErrorCode.DESCRIPTOR_UNAVAILABLE, message: `拉取失败 HTTP ${code}` };
      }
      const body: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      return JSON.parse(body) as EnvironmentDescriptor;
    } catch (err) {
      return { ok: false, code: SdkErrorCode.DESCRIPTOR_UNAVAILABLE, message: `拉取描述符异常: ${err}` };
    } finally {
      request.destroy();
    }
  }

  private async postReady(state: string, error: Record<string, string> | null): Promise<SdkResult> {
    const r = this.report;
    if (!r) return { ok: true, state: this.state };
    const payload: Record<string, Object> = {
      'runId': this.activeRunId ?? '',
      'state': state,
      'env': { 'name': this.current ? this.current.name : '', 'sdkVersion': E2ESdkImpl.VERSION },
    };
    if (error) payload['error'] = error;
    const request = http.createHttp();
    try {
      const resp: http.HttpResponse = await request.request(r.callbackUrl, {
        method: http.RequestMethod.POST,
        header: { 'Authorization': `Bearer ${r.callbackToken}`, 'Content-Type': 'application/json' },
        extraData: JSON.stringify(payload),
        connectTimeout: 15000,
        readTimeout: 15000,
      });
      const code: number = resp.responseCode;
      return (code >= 200 && code < 300)
        ? { ok: true, state: this.state }
        : { ok: false, code: SdkErrorCode.REPORT_FAILED, message: `回传失败 HTTP ${code}` };
    } catch (err) {
      return { ok: false, code: SdkErrorCode.REPORT_FAILED, message: `回传异常: ${err}` };
    } finally {
      request.destroy();
    }
  }

  private fail(code: SdkErrorCode, message: string): SdkResult {
    this.setState(SdkState.FAILED);
    this.log(LogLevel.ERROR, `FAILED [${code}] ${message}`);
    if (this.report) {
      // 失败也尽力回传(不阻塞返回)。
      this.postReady('failed', { 'code': code, 'message': message });
    }
    return { ok: false, code, message };
  }

  private setState(s: SdkState): void {
    this.state = s;
    for (const obs of this.observers) obs(s);
  }

  private log(level: LogLevel, msg: string): void {
    if (this.logLevel !== LogLevel.NONE && level <= this.logLevel) {
      console.info(`[E2ESdk] ${msg}`);
    }
  }
}

/** 单例(与 Android object / iOS enum 的「静态门面」对齐)。 */
export const E2ESdk: E2ESdkImpl = new E2ESdkImpl();
