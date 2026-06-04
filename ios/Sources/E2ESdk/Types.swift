import Foundation

/// 公开类型。对应 docs/app-sdk-interface-design.md §2.2 的环境描述符,以及 Android 参考签名。
/// SDK 只描述环境,不含任何账号/会话。

public enum SdkState: String {
    case idle, installed, activating, ready, failed
}

public enum SdkErrorCode: String {
    case rejectedProd          // isProd=true,拒绝
    case tokenInvalid          // 令牌过期/已用/吊销
    case descriptorUnavailable // 拉取/解析描述符失败
    case appMismatch           // 描述符发往的 App 与本 App bundleId 不一致(防串台)
    case envApplyFailed        // 切环境失败
    case reportFailed          // 就绪回传失败
    // 无 loginFailed —— 登录不归 SDK。
}

public enum LogLevel: Int {
    case none, error, info, debug
}

public typealias NetworkHook = (_ env: EnvironmentSnapshot, _ allowInsecureTLS: Bool) -> Void

public struct InstallOptions {
    /// 正式包必须为 false:install 之外全部空操作,返回 .disabled。
    public var enabled: Bool
    public var logLevel: LogLevel
    /// 环境应用后回调,宿主据此重建 URLSession:可直接套用 `env.baseUrls`,
    /// 也可用 `env.variables` / `env.hostMappings` 自行拼接请求地址;allowInsecureTLS 仅测试包放开 ATS/pinning。
    public var networkHook: NetworkHook?

    public init(enabled: Bool = false, logLevel: LogLevel = .info, networkHook: NetworkHook? = nil) {
        self.enabled = enabled
        self.logLevel = logLevel
        self.networkHook = networkHook
    }
}

public enum ActivateInput {
    /// 推荐:只带一次性令牌,SDK 反向拉取描述符。
    case token(token: String, endpoint: String, runId: String)
    /// 调试/离线:直接给完整描述符。
    case descriptor(EnvironmentDescriptor)
}

public enum SdkResult: Equatable {
    case ok(SdkState)
    case err(SdkErrorCode, String)
    case disabled
}

// MARK: - 环境描述符(Decodable,带默认值)

public struct EnvironmentDescriptor: Decodable {
    public let schemaVersion: Int
    public let runId: String
    public let environment: EnvironmentSpec
    public let report: ReportSpec?
    /// 该系统登记的三端包标识(只含已登记的端);SDK 用自身 bundleId 比对防串台。
    public let expectedApp: ExpectedApp?

    enum CodingKeys: String, CodingKey { case schemaVersion, runId, environment, report, expectedApp }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        runId = (try? c.decode(String.self, forKey: .runId)) ?? ""
        environment = try c.decode(EnvironmentSpec.self, forKey: .environment)
        report = try? c.decode(ReportSpec.self, forKey: .report)
        expectedApp = try? c.decode(ExpectedApp.self, forKey: .expectedApp)
    }

    public init(schemaVersion: Int, runId: String, environment: EnvironmentSpec, report: ReportSpec?, expectedApp: ExpectedApp? = nil) {
        self.schemaVersion = schemaVersion
        self.runId = runId
        self.environment = environment
        self.report = report
        self.expectedApp = expectedApp
    }
}

/// 描述符声明的「应发往哪个 App」的三端包标识。各端可空,空则该端不校验。
public struct ExpectedApp: Decodable {
    public let android: String?
    public let ios: String?
    public let harmony: String?
}

public struct EnvironmentSpec: Decodable {
    public let name: String
    public let isProd: Bool
    public let baseUrls: [String: String]
    public let hostMappings: [HostMapping]
    public let featureFlags: [String: Bool]
    public let variables: [String: String]
    public let allowInsecureTLS: Bool

    enum CodingKeys: String, CodingKey {
        case name, isProd, baseUrls, hostMappings, featureFlags, variables, allowInsecureTLS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? "unknown"
        isProd = (try? c.decode(Bool.self, forKey: .isProd)) ?? false
        baseUrls = (try? c.decode([String: String].self, forKey: .baseUrls)) ?? [:]
        hostMappings = (try? c.decode([HostMapping].self, forKey: .hostMappings)) ?? []
        featureFlags = (try? c.decode([String: Bool].self, forKey: .featureFlags)) ?? [:]
        variables = (try? c.decode([String: String].self, forKey: .variables)) ?? [:]
        allowInsecureTLS = (try? c.decode(Bool.self, forKey: .allowInsecureTLS)) ?? false
    }
}

public struct HostMapping: Decodable {
    public let from: String
    public let to: String
}

public struct ReportSpec: Decodable {
    public let callbackUrl: String
    public let callbackToken: String
}

/// 当前已应用环境的只读快照。携带宿主自行拼接/处理请求地址所需的全部原料:
/// 除成品 `baseUrls` 外,还透传 `hostMappings`(Host 重写)、`featureFlags`、
/// `variables`(如 region/租户/网关前缀),供 networkHook 按各 App 的地址构造逻辑使用。
public struct EnvironmentSnapshot {
    public let name: String
    public let isProd: Bool
    public let baseUrls: [String: String]
    public let hostMappings: [HostMapping]
    public let featureFlags: [String: Bool]
    public let variables: [String: String]
    public let sdkVersion: String
}
