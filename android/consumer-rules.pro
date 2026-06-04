# 保留 SDK 公开 API,避免宿主开启 R8/混淆后反射/集成调用失效。
-keep class com.foru56.e2e.sdk.** { *; }
