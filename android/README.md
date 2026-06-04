# e2e-test SDK —— Android

环境切换 SDK(Android library)。语义与 iOS/Harmony/Flutter 三端一致。

## 工程结构

```
android/
├── build.gradle.kts          # library 模块;e2e buildType 打开 E2E_SDK_ENABLED
├── settings.gradle.kts
├── consumer-rules.pro        # 保留公开 API
└── src/main/
    ├── AndroidManifest.xml    # INTERNET 权限 + deep link 注册说明
    └── kotlin/com/foru56/e2e/sdk/
        ├── E2ESdk.kt          # 公开门面:install/activate/applyEnvironment/observeState/...
        ├── Types.kt           # InstallOptions/ActivateInput/SdkResult/EnvironmentDescriptor/...
        ├── Descriptor.kt      # 描述符 JSON ↔ 数据类
        └── internal/HttpClient.kt  # 描述符拉取 + 就绪回传(HttpURLConnection)
```

## 构建

本目录是独立 Gradle 工程,已带 wrapper(`gradle-wrapper.jar` 缺失时由 `../publish.sh` 自举下载):
```bash
cd android && ./gradlew assembleE2e   # 测试构建(E2E_SDK_ENABLED=true)
./gradlew assembleRelease                 # 正式构建(默认 false)
```
产物 aar 供被测 App 以 Maven 坐标 / 模块依赖引入。坐标 `io.github.moxiaohao0616-alt:sdk-android`,版本取自 [`../VERSION`](../VERSION)。

## 发布(Maven Central)

`build.gradle.kts` 已配 `com.vanniktech.maven.publish`(Central Portal + GPG 签名 + sources/javadoc)。一键发布走仓库根的 [`../publish.sh`](../publish.sh):
```bash
../publish.sh --android --dry-run   # 本地校验(publishToMavenLocal)
../publish.sh --android             # 上传到 Maven Central(需凭证,见 ../README.md「发布」)
```
> 交付前须:① 在 Central Portal 验证 namespace `com.foru56`;② 替换 `build.gradle.kts` 里 POM 的 url/license/scm 占位;③ 准备 GPG 私钥与 Central Portal user token。

## 集成(被测 App 侧)

```kotlin
// 1) Application 最早期安装(网络客户端初始化之前)
class MyApp : Application() {
    override fun onCreate() {
        super.onCreate()
        E2ESdk.install(this, InstallOptions(
            enabled = BuildConfig.E2E_SDK_ENABLED,   // 仅测试构建为 true
            networkHook = { env, allowInsecureTLS ->
                AppHttp.rebuild(env.baseUrls, allowInsecureTLS) // 用新基址重建 OkHttp/Retrofit
            },
        ))
    }
}

// 2) 接收 deep link(Loom 经 adb am start 注入)→ 激活
class LauncherActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent?.data?.let { uri ->
            E2ESdk.parseActivation(uri)?.let { input ->
                lifecycleScope.launch { E2ESdk.activate(input) }
            }
        }
    }
}
```

并在该 Activity 注册 deep link intent-filter(scheme `e2e-sdk`,host `activate`,见 AndroidManifest.xml 注释)。

## 红线

- `enabled=false`(正式包默认):install 之外全部空操作。
- `isProd=true` 的描述符一律拒绝。
- `allowInsecureTLS`(放开证书锁定)只在测试构建生效;由 `networkHook` 落实。
- SDK **不做登录**;`READY` 仅代表环境已切好。
