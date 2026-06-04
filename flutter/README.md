# e2e-test SDK —— Flutter / Dart

环境切换 SDK(纯 Dart 包,Flutter App 直接依赖)。语义与 Android/iOS/Harmony 三端一致。

## 工程结构

```
flutter/
├── pubspec.yaml                  # pub 包(零外部依赖,只用 dart:io/convert/async)
└── lib/
    ├── e2e_sdk.dart              # barrel 导出
    └── src/
        ├── types.dart            # InstallOptions/ActivateInput/SdkResult/EnvironmentDescriptor/...
        ├── descriptor_codec.dart # 描述符 JSON → 数据类
        └── sdk.dart              # 门面:install/activate/applyEnvironment/observeState/...
```

> 纯 Dart 实现:Flutter App 的网络栈在 Dart 层,环境切换也在 Dart 层完成(宿主在 `networkHook`
> 里用新 `baseUrls` 重建 Dio/http 客户端)。不桥接原生 SDK。

## 集成(被测 App 侧)

```dart
import 'package:e2e_sdk/e2e_sdk.dart';
import 'package:package_info_plus/package_info_plus.dart'; // 读包名(可选,用于防串台)

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1) 最早期安装(网络客户端初始化之前)
  final info = await PackageInfo.fromPlatform();
  E2ESdk.install(InstallOptions(
    enabled: const bool.fromEnvironment('E2E_SDK_ENABLED'), // 仅测试构建为 true
    appId: info.packageName,                                // 防串台标识(Android/iOS 包名)
    networkHook: (env, allowInsecureTLS) {
      AppHttp.rebuild(env.baseUrls, allowInsecureTLS);      // 用新基址重建 Dio/http
      // 也可用 env.variables / env.hostMappings 自行拼接请求地址
    },
  ));

  runApp(const MyApp());
}

// 2) 收到 deep link(用 app_links / uni_links 等接收)→ 激活
void onDeepLink(Uri uri) {
  final input = E2ESdk.parseActivation(uri);
  if (input != null) E2ESdk.activate(input);
}
```

被测 App 需注册 deep link scheme `e2e-sdk`;Loom 注入 `e2e-sdk://activate?token=..&endpoint=..&runId=..`。

## 发布(pub.dev)

`pubspec.yaml` 版本与 [`../VERSION`](../VERSION) 同步(由 `publish.sh` 维护)。一键发布走仓库根的
[`../publish.sh`](../publish.sh):

```bash
../publish.sh --flutter --dry-run    # 本地校验(dart pub publish --dry-run)
../publish.sh --flutter              # 发布到 pub.dev(需 dart pub login)
```

> 交付前须:① 替换 `pubspec.yaml`/`LICENSE` 的 homepage/repository/license 占位;
> ② `dart pub login` 完成一次性授权。

## 红线

- `enabled=false`(正式包默认):install 之外全部空操作。
- `isProd=true` 拒绝;`allowInsecureTLS`(放开证书锁定)只在测试构建生效,由 `networkHook` 落实。
- SDK **不做登录**;`ready` 仅代表环境已切好。
- 防串台:`appId` 经 `X-E2E-App-Id` 上报供平台 gate,并与描述符 `expectedApp` 比对,不符 `APP_MISMATCH`。
