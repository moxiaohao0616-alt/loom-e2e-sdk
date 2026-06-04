# Loom e2e-test App 端 SDK

被测 App 集成的**环境切换 SDK**。本仓库含四端的独立 SDK 工程:

| 目录 | 平台 | 形态 | 集成方 |
|------|------|------|--------|
| [`android/`](./android) | Android | Gradle library(aar) | Android App |
| [`ios/`](./ios) | iOS | Swift Package | iOS App |
| [`harmony/`](./harmony) | HarmonyOS | ohpm 包 | Harmony App |
| [`flutter/`](./flutter) | Flutter(跨端) | 纯 Dart 包(pub) | Flutter App |

> 微信小程序端形态差异大(npm 包、切的是 extConfig 而非 Host),不在本目录,后续单列。

## SDK 只做一件事:切环境

**SDK 只负责把被测 App 切到指定测试环境(改 baseUrl/Host、应用变量与开关、放开测试包证书锁定),然后回传「环境已就绪」。登录不归 SDK** —— 登录由 Loom 走正常 UI 流程,验证码由造数工具经 `preCall` 取得。三端语义完全一致,仅 API 命名按各端惯例。

> 设计与契约文档(执行链路、跨端接口、Android 参考签名、激活契约)维护在内部 e2e-test 平台仓库,
> 不随本公开 SDK 仓库分发。各端 `README` 含集成所需的全部信息。

## 统一生命周期

```
IDLE ─install()→ INSTALLED ─activate(token|descriptor)→ ACTIVATING ─→ READY | FAILED
                                  拉取描述符 → 应用环境(切 Host/开关)
```

`READY` = 环境已切好(**不含登录**)。Loom 收到 ready 后才开始 UI 执行,首步通常是登录。

## 统一激活方式

Loom 启动 App 时注入 deep link:

```
e2e-sdk://activate?token=<一次性令牌>&endpoint=<拉取基址>&runId=<tr_xxx>
```

SDK 解析后凭 `token` 向 `endpoint` 拉取「环境描述符」(只含环境、无账号),应用后回传就绪。

## 安全红线

- 切环境 / 放开证书锁定的能力**只能在测试构建启用**;正式包默认关闭(`enabled=false`)、理想情况下不编入。
- `isProd=true` 的描述符一律拒绝。
- 描述符不含账号密码;令牌一次性、短期、可吊销。

## 打包与发布

一键脚本 [`publish.sh`](./publish.sh):编译并把 SDK 上传到公开仓库。版本单一来源 [`VERSION`](./VERSION)。

```bash
./publish.sh --dry-run               # 全端本地校验(不上传):Android publishToMavenLocal + pod lib lint
./publish.sh --version 0.2.0 --tag   # 升版本 → 编译 → 上传 Maven Central + CocoaPods trunk → 打 tag
./publish.sh --android               # 只发 Android
./publish.sh --ios                   # 只发 iOS
```

| 端 | 目标(公开) | 形态 | 坐标 / 名称 |
|----|------------|------|------------|
| Android | Maven Central(Sonatype Central Portal) | aar + sources + javadoc,GPG 签名 | `io.github.moxiaohao0616-alt:sdk-android` |
| iOS | CocoaPods 公开 trunk | podspec(源码) | `E2ESdk` |
| Flutter | pub.dev | 纯 Dart 包 | `e2e_sdk` |
| Harmony | ohpm | 纯 ets 源码包 | `@foru56/e2e-sdk` |

> Harmony 用 `--harmony` 单独发布(不含在 `--all`):ohpm/hvigor 随 DevEco Studio / OpenHarmony
> 命令行工具分发,**brew 装不了**,需在装有该工具链的机器上执行;故未与另三端一同自举验证。

### 一次性准备(凭证未就绪前脚本以占位运行,填好即可一键跑)

凭证经环境变量注入,**不入库**:

```bash
# Android / Maven Central(Central Portal)
export MAVEN_CENTRAL_USERNAME=...     # Central Portal「Generate User Token」的用户名
export MAVEN_CENTRAL_PASSWORD=...     # 同上的密码
export SIGNING_KEY="$(gpg --armor --export-secret-keys <KEYID>)"  # armored 私钥全文
export SIGNING_KEY_PASSWORD=...       # 私钥口令(无则设空字符串)
# iOS / CocoaPods trunk
pod trunk register you@foru56.com "Your Name"   # 一次性,token 写入 ~/.netrc
# 或:export COCOAPODS_TRUNK_TOKEN=...
# Flutter / pub.dev
dart pub login                                  # 一次性 OAuth,凭证存于 ~/.config/dart/
# Harmony / ohpm(需 DevEco Studio / OpenHarmony 命令行工具,brew 装不了)
#   在 ohpm 账号登记公钥,拿到发布 id,然后:
export OHPM_PUBLISH_ID=...                       # ohpm 账号发布 id
export OHPM_KEY_PATH=/path/to/ohpm_private.pem   # 发布私钥
```

发布前还需替换这些**占位**(脚本会编译通过但上传会因占位被拒):

- **Maven 命名空间**:在 Central Portal 验证 `io.github.moxiaohao0616-alt`(用 GitHub 账号验证,无需域名)。
- **POM 元数据**:`android/build.gradle.kts` 里 `url` / `license` / `scm` / `developers`(标了 `TODO`)。
- **podspec 元数据**:`ios/E2ESdk.podspec` 的 `source`(必须公开 git + `v<版本>` tag)/ `homepage` / `license`。
- 工具链:Android 需 JDK 17+(Gradle wrapper 自举);iOS 需 CocoaPods(`gem install cocoapods`)。

## 占位项(发布前确认)

- 许可证(根 `LICENSE` 当前为占位)、各端坐标 / 包名、对外联系邮箱。
- deep link scheme `e2e-sdk`(占位,各 App 在 manifest/Info.plist 注册)。
