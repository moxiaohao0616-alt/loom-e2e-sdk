package com.foru56.e2e.sdk

/**
 * 公开类型定义。与 docs/app-sdk-interface-design.md §2.2 的环境描述符 JSON 一一对应,
 * 以及 docs/app-sdk-android-reference.md §2。SDK 只描述环境,不含任何账号/会话。
 */

/** 安装期配置。 */
data class InstallOptions(
    /** 正式包必须为 false:install 之外所有方法变空操作并返回 SdkResult.Disabled。 */
    val enabled: Boolean = false,
    val logLevel: LogLevel = LogLevel.INFO,
    /** 接管点回调:环境应用后由 SDK 通知宿主重建网络客户端(见 NetworkHook)。 */
    val networkHook: NetworkHook? = null,
)

enum class LogLevel { NONE, ERROR, INFO, DEBUG }

/** 激活入参:二选一。 */
sealed interface ActivateInput {
    /** 推荐:只带一次性令牌,SDK 反向拉取描述符。 */
    data class ByToken(val token: String, val endpoint: String, val runId: String) : ActivateInput
    /** 调试/离线:直接给完整描述符。 */
    data class ByDescriptor(val descriptor: EnvironmentDescriptor) : ActivateInput
}

/** 调用结果。 */
sealed interface SdkResult {
    data class Ok(val state: SdkState) : SdkResult
    data class Err(val code: SdkErrorCode, val message: String) : SdkResult
    /** enabled=false 时的统一返回。 */
    data object Disabled : SdkResult
}

enum class SdkErrorCode {
    REJECTED_PROD,          // 描述符 isProd=true,拒绝(安全护栏)
    TOKEN_INVALID,          // 令牌过期/已用/吊销
    DESCRIPTOR_UNAVAILABLE, // 拉取/解析描述符失败
    APP_MISMATCH,           // 描述符发往的 App 与本 App 包名不一致(防串台)
    ENV_APPLY_FAILED,       // 切环境失败
    REPORT_FAILED,          // 就绪回传失败(不影响已切好的环境)
    // 没有 LOGIN_FAILED —— 登录不归 SDK。
}

enum class SdkState { IDLE, INSTALLED, ACTIVATING, READY, FAILED }

/** 环境描述符:只描述环境,不含账号/会话。 */
data class EnvironmentDescriptor(
    val schemaVersion: Int,
    val runId: String,
    val environment: EnvironmentSpec,
    val report: ReportSpec? = null,
    /** 该系统登记的三端包标识(只含已登记的端);SDK 用自身包名比对防串台。 */
    val expectedApp: ExpectedApp? = null,
)

/** 描述符声明的「应发往哪个 App」的三端包标识。各端可空,空则该端不校验。 */
data class ExpectedApp(
    val android: String? = null,
    val ios: String? = null,
    val harmony: String? = null,
)

data class EnvironmentSpec(
    val name: String,
    val isProd: Boolean,
    val baseUrls: Map<String, String>,
    val hostMappings: List<HostMapping> = emptyList(),
    val featureFlags: Map<String, Boolean> = emptyMap(),
    val variables: Map<String, String> = emptyMap(),
    val allowInsecureTLS: Boolean = false,
)

data class HostMapping(val from: String, val to: String)

data class ReportSpec(val callbackUrl: String, val callbackToken: String)

/**
 * 当前已应用环境的只读快照。携带宿主自行拼接/处理请求地址所需的全部原料:
 * 除成品 `baseUrls` 外,还透传 `hostMappings`(Host 重写)、`featureFlags`、
 * `variables`(如 region/租户/网关前缀),供 [NetworkHook] 按各 App 的地址构造逻辑使用。
 */
data class EnvironmentSnapshot(
    val name: String,
    val isProd: Boolean,
    val baseUrls: Map<String, String>,
    val hostMappings: List<HostMapping> = emptyList(),
    val featureFlags: Map<String, Boolean> = emptyMap(),
    val variables: Map<String, String> = emptyMap(),
    val sdkVersion: String,
)

/**
 * 宿主网络栈接管钩子。环境应用后由 SDK 回调,宿主据此重建网络客户端:
 * 既可直接套用 `env.baseUrls`,也可用 `env.variables` / `env.hostMappings` 自行拼接请求地址;
 * allowInsecureTLS=true(仅测试包)时放开/替换证书锁定。
 */
fun interface NetworkHook {
    fun onEnvironmentApplied(env: EnvironmentSnapshot, allowInsecureTLS: Boolean)
}
