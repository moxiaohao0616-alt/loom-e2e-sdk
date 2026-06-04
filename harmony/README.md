# e2e-test SDK —— HarmonyOS

环境切换 SDK(ohpm 包,ArkTS)。语义与 Android/iOS/Flutter 三端一致。

## 工程结构

```
harmony/
├── oh-package.json5
├── Index.ets                     # 导出入口
└── src/main/ets/
    ├── E2ESdk.ets                # 门面单例:install/activate/applyEnvironment/observeState/...
    └── types.ets                 # InstallOptions/ActivateInput/SdkResult/EnvironmentDescriptor/...
```

> 目标 API 11+。HTTP 用 `@ohos.net.http`。在 DevEco Studio 里以 HAR 模块集成时,ArkTS 严格 lint 可能要求个别处补类型标注;此为可直接打开的工程骨架。

## 集成(被测 App 侧)

```typescript
import { E2ESdk } from '@foru56/e2e-sdk';

// 1) UIAbility onCreate 早期安装
E2ESdk.install({
  enabled: true,                  // 仅测试构建为 true(用编译条件控制)
  networkHook: (env, allowInsecureTLS) => {
    AppHttp.rebuild(env.baseUrls, allowInsecureTLS); // 用新基址重建 http 客户端
  },
});

// 2) 从 Want 拿到 deep link uri → 激活
const input = E2ESdk.parseActivation(want.uri ?? '');
if (input) {
  await E2ESdk.activate(input);
}

E2ESdk.observeState((s) => { /* s === SdkState.READY 后由 Loom 执行登录步骤 */ });
```

Loom 通过 Want 参数注入 `e2e-sdk://activate?token=..&endpoint=..&runId=..`。

## 发布(ohpm)

包名 `@foru56/e2e-sdk`,版本与 [`../VERSION`](../VERSION) 同步(由 `publish.sh` 维护)。发布走仓库根的
[`../publish.sh`](../publish.sh) 的 `--harmony`(不含在 `--all`):

```bash
../publish.sh --harmony --dry-run    # ohpm pack(打包为 .har,不上传)
../publish.sh --harmony              # ohpm publish 到中心仓库
```

> 前置:**ohpm/hvigor 随 DevEco Studio / OpenHarmony 命令行工具分发,brew 装不了**,需在装有该工具链的机器执行;
> 并在 ohpm 账号登记公钥后设 `OHPM_PUBLISH_ID` / `OHPM_KEY_PATH`。交付前替换 `oh-package.json5` 的
> scope/author/license 占位。**此端的发布流程按 ohpm 官方约定编写,未在本仓自举环境实跑验证(另三端已真验证)。**

## 红线

- `enabled=false`(正式包默认):install 之外全部空操作。
- `isProd=true` 拒绝;`allowInsecureTLS`(放开网络校验)只在测试构建生效,由 `networkHook` 落实。
- SDK **不做登录**;`READY` 仅代表环境已切好。
