package com.foru56.e2e.sdk

import android.content.Context
import android.net.Uri
import com.foru56.e2e.sdk.internal.HttpClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * e2e-test 环境切换 SDK(Android)。实现 docs/app-sdk-android-reference.md 的定稿签名。
 *
 * 红线:SDK 只切环境、不做登录。`enabled=false`(正式包)时,install 之外的方法全部
 * 空操作并返回 SdkResult.Disabled。
 */
object E2ESdk {

    const val VERSION = "0.1.0"

    /**
     * 就绪日志标记。环境切好后 **无条件** 打印一行(不受 logLevel 影响),Loom 设备会话
     * 通过轮询设备日志匹配该前缀判定 ready_wait —— SDK 对 Loom 零耦合,只打这一行。
     */
    const val READY_MARKER = "E2E_SDK_READY"

    /** deep link:e2e-sdk://activate?token=..&endpoint=..&runId=.. */
    private const val SCHEME = "e2e-sdk"
    private const val HOST_ACTIVATE = "activate"

    private val _state = MutableStateFlow(SdkState.IDLE)

    private var enabled = false
    private var logLevel = LogLevel.INFO
    private var networkHook: NetworkHook? = null
    private var appContext: Context? = null

    @Volatile private var current: EnvironmentSnapshot? = null
    @Volatile private var report: ReportSpec? = null
    @Volatile private var activeRunId: String? = null

    // ---- 1) 安装:进程最早期(Application.onCreate / ContentProvider.onCreate) ----

    fun install(context: Context, options: InstallOptions = InstallOptions()) {
        appContext = context.applicationContext
        enabled = options.enabled
        logLevel = options.logLevel
        networkHook = options.networkHook
        _state.value = SdkState.INSTALLED
        log(LogLevel.INFO, "installed (enabled=$enabled)")
    }

    // ---- 2) 激活:拉取描述符并应用环境(幂等) ----

    suspend fun activate(input: ActivateInput): SdkResult {
        if (!enabled) return SdkResult.Disabled

        // 幂等:同一 runId 已就绪则直接返回。
        val incomingRunId = when (input) {
            is ActivateInput.ByToken -> input.runId
            is ActivateInput.ByDescriptor -> input.descriptor.runId
        }
        if (_state.value == SdkState.READY && activeRunId == incomingRunId) {
            return SdkResult.Ok(SdkState.READY)
        }

        _state.value = SdkState.ACTIVATING
        activeRunId = incomingRunId

        val descriptor: EnvironmentDescriptor = when (input) {
            is ActivateInput.ByDescriptor -> input.descriptor
            is ActivateInput.ByToken -> {
                when (val fetched = fetchDescriptor(input)) {
                    is FetchResult.Ok -> fetched.descriptor
                    is FetchResult.Err -> return fail(fetched.code, fetched.message)
                }
            }
        }

        // 防串台:描述符声明的 Android 包名须与本 App 一致(SDK 侧自检,零信任平台注入)。
        val expectedPkg = descriptor.expectedApp?.android
        val selfPkg = appContext?.packageName
        if (!expectedPkg.isNullOrEmpty() && expectedPkg != selfPkg) {
            return fail(SdkErrorCode.APP_MISMATCH, "描述符发往 $expectedPkg,本 App 为 $selfPkg")
        }

        val applied = applyEnvironment(descriptor)
        if (applied is SdkResult.Ok) {
            // 环境就绪后自动回传一次(失败不影响已切好的环境,仅记日志)。
            report?.let { runCatching { postReady("ready", null) } }
        }
        return applied
    }

    // ---- 3) 应用环境(activate 内部步骤,亦可单独调试) ----

    suspend fun applyEnvironment(descriptor: EnvironmentDescriptor): SdkResult {
        if (!enabled) return SdkResult.Disabled

        if (descriptor.environment.isProd) {
            return fail(SdkErrorCode.REJECTED_PROD, "拒绝切到生产环境(isProd=true)")
        }

        return try {
            report = descriptor.report
            val snapshot = DescriptorCodec.snapshotOf(descriptor, VERSION)
            current = snapshot
            // 通知宿主用新 baseUrls 重建网络客户端;allowInsecureTLS 仅测试包放开 pinning。
            networkHook?.onEnvironmentApplied(snapshot, descriptor.environment.allowInsecureTLS)
            _state.value = SdkState.READY
            // Loom 轮询此行判就绪;无条件打印(不受 logLevel 影响)。
            android.util.Log.i("E2ESdk", "$READY_MARKER runId=${activeRunId ?: ""} env=${snapshot.name} sdk=$VERSION")
            log(LogLevel.INFO, "environment applied: ${snapshot.name} -> ${snapshot.baseUrls}")
            SdkResult.Ok(SdkState.READY)
        } catch (t: Throwable) {
            fail(SdkErrorCode.ENV_APPLY_FAILED, t.message ?: "应用环境失败")
        }
    }

    // ---- 4) 状态 ----

    fun observeState(): StateFlow<SdkState> = _state.asStateFlow()
    fun currentState(): SdkState = _state.value
    fun currentEnvironment(): EnvironmentSnapshot? = current

    // ---- 5) 就绪回传(activate 成功会自动回传一次,此处用于手动重试) ----

    suspend fun reportReady(): SdkResult {
        if (!enabled) return SdkResult.Disabled
        val r = report ?: return SdkResult.Ok(_state.value)
        return when (val res = postReady("ready", null)) {
            is SdkResult.Ok -> res
            else -> res
        }.also { if (it is SdkResult.Err) log(LogLevel.ERROR, "reportReady 失败: ${(it).message}") }
    }

    // ---- 6) 解析 deep link → ActivateInput(供宿主在 onCreate/onNewIntent 调用) ----

    fun parseActivation(uri: Uri): ActivateInput? {
        if (uri.scheme != SCHEME || uri.host != HOST_ACTIVATE) return null
        val token = uri.getQueryParameter("token") ?: return null
        val endpoint = uri.getQueryParameter("endpoint") ?: return null
        val runId = uri.getQueryParameter("runId") ?: return null
        if (token.isEmpty() || endpoint.isEmpty() || runId.isEmpty()) return null
        return ActivateInput.ByToken(token = token, endpoint = endpoint, runId = runId)
    }

    // ---- 7) 复位 ----

    suspend fun reset(): SdkResult {
        if (!enabled) return SdkResult.Disabled
        current = null
        report = null
        activeRunId = null
        _state.value = SdkState.INSTALLED
        return SdkResult.Ok(SdkState.INSTALLED)
    }

    // ---- 内部 ----

    private sealed interface FetchResult {
        data class Ok(val descriptor: EnvironmentDescriptor) : FetchResult
        data class Err(val code: SdkErrorCode, val message: String) : FetchResult
    }

    private suspend fun fetchDescriptor(input: ActivateInput.ByToken): FetchResult =
        withContext(Dispatchers.IO) {
            val url = "${input.endpoint.trimEnd('/')}/app-sessions/${input.runId}/descriptor"
            // 带上自身包名,供平台 gate 防串台(不匹配返回 403)。
            val headers = mapOf("X-E2E-App-Id" to (appContext?.packageName ?: ""))
            try {
                val resp = HttpClient.get(url, input.token, headers)
                when {
                    resp.code == 401 || resp.code == 410 ->
                        FetchResult.Err(SdkErrorCode.TOKEN_INVALID, "令牌无效/过期/已用 (HTTP ${resp.code})")
                    resp.code == 403 ->
                        FetchResult.Err(SdkErrorCode.APP_MISMATCH, "描述符不发往本 App(包名不一致,HTTP 403)")
                    resp.code !in 200..299 ->
                        FetchResult.Err(SdkErrorCode.DESCRIPTOR_UNAVAILABLE, "拉取失败 HTTP ${resp.code}")
                    else -> FetchResult.Ok(DescriptorCodec.parse(resp.body))
                }
            } catch (t: Throwable) {
                FetchResult.Err(SdkErrorCode.DESCRIPTOR_UNAVAILABLE, t.message ?: "拉取描述符异常")
            }
        }

    private suspend fun postReady(state: String, error: JSONObject?): SdkResult =
        withContext(Dispatchers.IO) {
            val r = report ?: return@withContext SdkResult.Ok(_state.value)
            val snap = current
            val payload = JSONObject().apply {
                put("runId", activeRunId ?: "")
                put("state", state)
                put("env", JSONObject().apply {
                    put("name", snap?.name ?: "")
                    put("sdkVersion", VERSION)
                })
                if (error != null) put("error", error)
            }
            try {
                val resp = HttpClient.postJson(r.callbackUrl, r.callbackToken, payload)
                if (resp.code in 200..299) SdkResult.Ok(_state.value)
                else SdkResult.Err(SdkErrorCode.REPORT_FAILED, "回传失败 HTTP ${resp.code}")
            } catch (t: Throwable) {
                SdkResult.Err(SdkErrorCode.REPORT_FAILED, t.message ?: "回传异常")
            }
        }

    private suspend fun fail(code: SdkErrorCode, message: String): SdkResult {
        _state.value = SdkState.FAILED
        log(LogLevel.ERROR, "FAILED [$code] $message")
        // 失败也尽力回传(若已拿到 report)。
        report?.let {
            runCatching {
                postReady("failed", JSONObject().put("code", code.name).put("message", message))
            }
        }
        return SdkResult.Err(code, message)
    }

    private fun log(level: LogLevel, msg: String) {
        if (level.ordinal <= logLevel.ordinal && logLevel != LogLevel.NONE) {
            android.util.Log.println(
                when (level) {
                    LogLevel.ERROR -> android.util.Log.ERROR
                    LogLevel.DEBUG -> android.util.Log.DEBUG
                    else -> android.util.Log.INFO
                },
                "E2ESdk", msg,
            )
        }
    }
}
