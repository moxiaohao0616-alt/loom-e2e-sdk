/**
 * 公开类型(HarmonyOS / ArkTS)。对应 docs/app-sdk-interface-design.md §2.2 与 Android 参考签名。
 * SDK 只描述环境,不含任何账号/会话。
 */

export enum SdkState {
  IDLE = 'idle',
  INSTALLED = 'installed',
  ACTIVATING = 'activating',
  READY = 'ready',
  FAILED = 'failed',
}

export enum SdkErrorCode {
  REJECTED_PROD = 'rejectedProd',           // isProd=true,拒绝
  TOKEN_INVALID = 'tokenInvalid',           // 令牌过期/已用/吊销
  DESCRIPTOR_UNAVAILABLE = 'descriptorUnavailable', // 拉取/解析描述符失败
  APP_MISMATCH = 'appMismatch',             // 描述符发往的 App 与本 App bundleName 不一致(防串台)
  ENV_APPLY_FAILED = 'envApplyFailed',      // 切环境失败
  REPORT_FAILED = 'reportFailed',           // 就绪回传失败
  // 无 loginFailed —— 登录不归 SDK。
}

export enum LogLevel { NONE = 0, ERROR = 1, INFO = 2, DEBUG = 3 }

export type NetworkHook = (env: EnvironmentSnapshot, allowInsecureTLS: boolean) => void;

export interface InstallOptions {
  /** 正式包必须为 false:install 之外全部空操作,返回 { disabled: true }。 */
  enabled?: boolean;
  logLevel?: LogLevel;
  /**
   * 环境应用后回调,宿主据此重建 http 客户端:可直接套用 env.baseUrls,
   * 也可用 env.variables / env.hostMappings 自行拼接请求地址。
   */
  networkHook?: NetworkHook;
}

/** 激活入参:token 形态(推荐,反向拉取) 或 直接给 descriptor(调试)。 */
export interface ActivateInput {
  token?: string;
  endpoint?: string;
  runId?: string;
  descriptor?: EnvironmentDescriptor;
}

export interface SdkResult {
  ok: boolean;
  state?: SdkState;
  code?: SdkErrorCode;
  message?: string;
  disabled?: boolean;
}

export interface HostMapping {
  from: string;
  to: string;
}

export interface ReportSpec {
  callbackUrl: string;
  callbackToken: string;
}

export interface EnvironmentSpec {
  name: string;
  isProd: boolean;
  baseUrls: Record<string, string>;
  hostMappings: HostMapping[];
  featureFlags: Record<string, boolean>;
  variables: Record<string, string>;
  allowInsecureTLS: boolean;
}

/** 描述符声明的「应发往哪个 App」的三端包标识。各端可空,空则该端不校验。 */
export interface ExpectedApp {
  android?: string;
  ios?: string;
  harmony?: string;
}

export interface EnvironmentDescriptor {
  schemaVersion: number;
  runId: string;
  environment: EnvironmentSpec;
  report?: ReportSpec;
  /** 该系统登记的三端包标识(只含已登记的端);SDK 用自身 bundleName 比对防串台。 */
  expectedApp?: ExpectedApp;
}

/**
 * 当前已应用环境的只读快照。携带宿主自行拼接/处理请求地址所需的全部原料:
 * 除成品 baseUrls 外,还透传 hostMappings(Host 重写)、featureFlags、
 * variables(如 region/租户/网关前缀),供 networkHook 按各 App 的地址构造逻辑使用。
 */
export interface EnvironmentSnapshot {
  name: string;
  isProd: boolean;
  baseUrls: Record<string, string>;
  hostMappings: HostMapping[];
  featureFlags: Record<string, boolean>;
  variables: Record<string, string>;
  sdkVersion: string;
}
