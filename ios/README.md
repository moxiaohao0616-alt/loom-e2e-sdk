# e2e-test SDK —— iOS

环境切换 SDK(Swift Package)。语义与 Android/Harmony/Flutter 三端一致。

## 工程结构

```
ios/
├── Package.swift                 # SwiftPM,iOS 15+
└── Sources/E2ESdk/
    ├── E2ESdk.swift              # 门面:install/activate/applyEnvironment/observeState/...
    └── Types.swift               # InstallOptions/ActivateInput/SdkResult/EnvironmentDescriptor(Decodable)/...
```

## 构建 / 集成

SwiftPM:
```bash
cd ios && swift build
```
被测 App 通过 SwiftPM 引入,或经 CocoaPods(pod 名 `E2ESdk`,podspec 在**仓库根** [`../E2ESdk.podspec`](../E2ESdk.podspec) —— CocoaPods 要求 source_files 基准与克隆根一致)。

## 发布(CocoaPods trunk)

`E2ESdk.podspec` 版本取自 [`../VERSION`](../VERSION)。一键发布走仓库根的 [`../publish.sh`](../publish.sh):
```bash
../publish.sh --ios --dry-run        # 本地校验(pod lib lint)
../publish.sh --ios --tag            # 打 tag v<版本> 并推到公开 trunk
```
> 交付前须:① 替换 podspec 里 `source`/`homepage`/`license` 占位(`source` 必须是**公开**且打了 `v<版本>` tag 的 git);② `pod trunk register <邮箱> "<名字>"` 完成一次性注册。

```swift
import E2ESdk

// 1) 启动最早期(didFinishLaunching 前的入口)安装
E2ESdk.install(InstallOptions(
    enabled: isE2EBuild,                 // 仅测试构建为 true(用编译条件/配置控制)
    networkHook: { env, allowInsecureTLS in
        AppHTTP.rebuild(baseUrls: env.baseUrls, allowInsecureTLS: allowInsecureTLS)
    }
))

// 2) URL Scheme / Universal Link 回调里激活
func application(_ app: UIApplication, open url: URL, options: ...) -> Bool {
    if let input = E2ESdk.parseActivation(url) {
        Task { await E2ESdk.activate(input) }
        return true
    }
    return false
}
```

需在 Info.plist 注册 URL Scheme `e2e-sdk`。Loom 经 `xcrun simctl openurl` / 真机 deep link 注入 `e2e-sdk://activate?token=..&endpoint=..&runId=..`。

## 红线

- `enabled=false`(正式包默认):install 之外全部空操作。
- `isProd=true` 拒绝;`allowInsecureTLS`(放开 ATS/pinning)只在测试构建生效,由 `networkHook` 落实。
- SDK **不做登录**;`ready` 仅代表环境已切好。
