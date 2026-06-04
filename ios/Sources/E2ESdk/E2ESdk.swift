import Foundation

/// e2e-test 环境切换 SDK(iOS)。语义与 Android 端一致(docs/app-sdk-android-reference.md)。
///
/// 红线:SDK 只切环境、不做登录。`enabled=false`(正式包)时,install 之外全部空操作并返回 .disabled。
public enum E2ESdk {

    public static let version = "0.1.0"

    /// 就绪日志标记。环境切好后无条件打印一行,Loom 设备会话轮询设备日志匹配该前缀判 ready_wait。
    public static let readyMarker = "E2E_SDK_READY"

    private static let scheme = "e2e-sdk"
    private static let hostActivate = "activate"

    // 线程安全的内部状态(用串行队列保护)。
    private static let lock = NSLock()
    private static var enabled = false
    private static var logLevel: LogLevel = .info
    private static var networkHook: NetworkHook?
    private static var state: SdkState = .idle
    private static var current: EnvironmentSnapshot?
    private static var report: ReportSpec?
    private static var activeRunId: String?
    private static var observers: [(SdkState) -> Void] = []

    // MARK: 1) 安装(App 启动最早期,didFinishLaunching 之前的入口)

    public static func install(_ options: InstallOptions = InstallOptions()) {
        lock.lock()
        enabled = options.enabled
        logLevel = options.logLevel
        networkHook = options.networkHook
        lock.unlock()
        setState(.installed)
        log(.info, "installed (enabled=\(options.enabled))")
    }

    // MARK: 2) 激活(幂等)

    @discardableResult
    public static func activate(_ input: ActivateInput) async -> SdkResult {
        guard isEnabled() else { return .disabled }

        let incomingRunId: String
        switch input {
        case let .token(_, _, runId): incomingRunId = runId
        case let .descriptor(d): incomingRunId = d.runId
        }
        if currentState() == .ready, activeRunIdValue() == incomingRunId {
            return .ok(.ready)
        }

        setState(.activating)
        setActiveRunId(incomingRunId)

        let descriptor: EnvironmentDescriptor
        switch input {
        case let .descriptor(d):
            descriptor = d
        case let .token(token, endpoint, runId):
            switch await fetchDescriptor(token: token, endpoint: endpoint, runId: runId) {
            case let .success(d): descriptor = d
            case let .failure(e): return await fail(e.code, e.message)
            }
        }

        // 防串台:描述符声明的 iOS 包名须与本 App 一致(SDK 侧自检,零信任平台注入)。
        if let expected = descriptor.expectedApp?.ios, !expected.isEmpty,
           expected != (Bundle.main.bundleIdentifier ?? "") {
            return await fail(.appMismatch, "描述符发往 \(expected),本 App 为 \(Bundle.main.bundleIdentifier ?? "")")
        }

        let applied = applyEnvironment(descriptor)
        if case .ok = applied, reportValue() != nil {
            _ = await postReady(state: "ready", error: nil)
        }
        return applied
    }

    // MARK: 3) 应用环境

    @discardableResult
    public static func applyEnvironment(_ descriptor: EnvironmentDescriptor) -> SdkResult {
        guard isEnabled() else { return .disabled }
        if descriptor.environment.isProd {
            return failSync(.rejectedProd, "拒绝切到生产环境(isProd=true)")
        }
        let snapshot = EnvironmentSnapshot(
            name: descriptor.environment.name,
            isProd: descriptor.environment.isProd,
            baseUrls: descriptor.environment.baseUrls,
            hostMappings: descriptor.environment.hostMappings,
            featureFlags: descriptor.environment.featureFlags,
            variables: descriptor.environment.variables,
            sdkVersion: version
        )
        lock.lock()
        report = descriptor.report
        current = snapshot
        let hook = networkHook
        lock.unlock()
        // 通知宿主用新 baseUrls 重建 URLSession;allowInsecureTLS 仅测试包放开 ATS/pinning。
        hook?(snapshot, descriptor.environment.allowInsecureTLS)
        setState(.ready)
        // Loom 轮询此行判就绪;无条件打印(不受 logLevel 影响)。
        print("[E2ESdk] \(E2ESdk.readyMarker) runId=\(activeRunIdValue() ?? "") env=\(snapshot.name) sdk=\(version)")
        log(.info, "environment applied: \(snapshot.name) -> \(snapshot.baseUrls)")
        return .ok(.ready)
    }

    // MARK: 4) 状态

    @discardableResult
    public static func observeState(_ handler: @escaping (SdkState) -> Void) -> Cancellable {
        lock.lock()
        observers.append(handler)
        let idx = observers.count - 1
        let s = state
        lock.unlock()
        handler(s)
        return Cancellable {
            lock.lock(); if idx < observers.count { observers[idx] = { _ in } }; lock.unlock()
        }
    }

    public static func currentState() -> SdkState { lock.lock(); defer { lock.unlock() }; return state }
    public static func currentEnvironment() -> EnvironmentSnapshot? { lock.lock(); defer { lock.unlock() }; return current }

    // MARK: 5) 就绪回传(activate 成功会自动回传一次;此处用于重试)

    @discardableResult
    public static func reportReady() async -> SdkResult {
        guard isEnabled() else { return .disabled }
        guard reportValue() != nil else { return .ok(currentState()) }
        return await postReady(state: "ready", error: nil)
    }

    // MARK: 6) 解析 deep link → ActivateInput

    public static func parseActivation(_ url: URL) -> ActivateInput? {
        guard url.scheme == scheme, url.host == hostActivate,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = comps.queryItems ?? []
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard let token = q("token"), let endpoint = q("endpoint"), let runId = q("runId"),
              !token.isEmpty, !endpoint.isEmpty, !runId.isEmpty else { return nil }
        return .token(token: token, endpoint: endpoint, runId: runId)
    }

    // MARK: 7) 复位

    @discardableResult
    public static func reset() async -> SdkResult {
        guard isEnabled() else { return .disabled }
        clearStateLocked()
        setState(.installed)
        return .ok(.installed)
    }

    // MARK: - 内部

    private struct FetchError: Error { let code: SdkErrorCode; let message: String }

    private static func fetchDescriptor(token: String, endpoint: String, runId: String) async -> Result<EnvironmentDescriptor, FetchError> {
        let base = endpoint.hasSuffix("/") ? String(endpoint.dropLast()) : endpoint
        guard let url = URL(string: "\(base)/app-sessions/\(runId)/descriptor") else {
            return .failure(FetchError(code: .descriptorUnavailable, message: "无效的 endpoint"))
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // 带上自身 bundleId,供平台 gate 防串台(不匹配返回 403)。
        req.setValue(Bundle.main.bundleIdentifier ?? "", forHTTPHeaderField: "X-E2E-App-Id")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 || code == 410 {
                return .failure(FetchError(code: .tokenInvalid, message: "令牌无效/过期/已用 (HTTP \(code))"))
            }
            if code == 403 {
                return .failure(FetchError(code: .appMismatch, message: "描述符不发往本 App(包名不一致,HTTP 403)"))
            }
            guard (200..<300).contains(code) else {
                return .failure(FetchError(code: .descriptorUnavailable, message: "拉取失败 HTTP \(code)"))
            }
            let descriptor = try JSONDecoder().decode(EnvironmentDescriptor.self, from: data)
            return .success(descriptor)
        } catch {
            return .failure(FetchError(code: .descriptorUnavailable, message: error.localizedDescription))
        }
    }

    private static func postReady(state: String, error: [String: String]?) async -> SdkResult {
        guard let r = reportValue() else { return .ok(currentState()) }
        guard let url = URL(string: r.callbackUrl) else { return .err(.reportFailed, "无效 callbackUrl") }
        var payload: [String: Any] = [
            "runId": activeRunIdValue() ?? "",
            "state": state,
            "env": ["name": currentEnvironment()?.name ?? "", "sdkVersion": version],
        ]
        if let error { payload["error"] = error }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(r.callbackToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? .ok(currentState()) : .err(.reportFailed, "回传失败 HTTP \(code)")
        } catch {
            return .err(.reportFailed, error.localizedDescription)
        }
    }

    private static func fail(_ code: SdkErrorCode, _ message: String) async -> SdkResult {
        setState(.failed)
        log(.error, "FAILED [\(code.rawValue)] \(message)")
        if reportValue() != nil {
            _ = await postReady(state: "failed", error: ["code": code.rawValue, "message": message])
        }
        return .err(code, message)
    }

    private static func failSync(_ code: SdkErrorCode, _ message: String) -> SdkResult {
        setState(.failed)
        log(.error, "FAILED [\(code.rawValue)] \(message)")
        return .err(code, message)
    }

    private static func isEnabled() -> Bool { lock.lock(); defer { lock.unlock() }; return enabled }
    private static func reportValue() -> ReportSpec? { lock.lock(); defer { lock.unlock() }; return report }
    private static func activeRunIdValue() -> String? { lock.lock(); defer { lock.unlock() }; return activeRunId }
    private static func setActiveRunId(_ v: String) { lock.lock(); activeRunId = v; lock.unlock() }
    // 同步辅助:在锁内清空状态。供 async 的 reset() 调用 —— 避免在 async 上下文直接持锁
    // (NSLock.lock/unlock 在 Swift 6 语言模式下于 async 上下文是错误)。
    private static func clearStateLocked() { lock.lock(); current = nil; report = nil; activeRunId = nil; lock.unlock() }

    private static func setState(_ s: SdkState) {
        lock.lock(); state = s; let obs = observers; lock.unlock()
        obs.forEach { $0(s) }
    }

    private static func log(_ level: LogLevel, _ msg: String) {
        let cfg: LogLevel = { lock.lock(); defer { lock.unlock() }; return logLevel }()
        if cfg != .none, level.rawValue <= cfg.rawValue {
            print("[E2ESdk] \(msg)")
        }
    }
}

/// observeState 的取消句柄。
public final class Cancellable {
    private let onCancel: () -> Void
    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    public func cancel() { onCancel() }
}
