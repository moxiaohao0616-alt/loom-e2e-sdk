/// e2e-test 环境切换 SDK(Flutter / Dart)。
///
/// 语义与 Android/iOS/Harmony 三端一致。红线:只切环境、不做登录;
/// `enabled=false`(正式包)时 install 之外全部空操作。
library e2e_sdk;

export 'src/types.dart';
export 'src/sdk.dart';
