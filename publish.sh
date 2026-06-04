#!/usr/bin/env bash
#
# e2e-test SDK 一键打包发布脚本。
#
#   ./publish.sh [--all|--android|--ios|--flutter|--harmony] [--version X.Y.Z] [--dry-run] [--tag] [-h]
#
# 默认 --all(= android + ios + flutter,这三端工具链可在 macOS 自举/装齐)。
# Harmony 需 DevEco/ohpm 工具链(brew 装不了),故独立用 --harmony,不含在 --all 内。
# 编译并把 SDK 上传到公开仓库:
#   Android → Maven Central(Sonatype Central Portal),坐标 io.github.moxiaohao0616-alt:sdk-android
#   iOS     → CocoaPods 公开 trunk,pod 名 E2ESdk
#   Flutter → pub.dev,包名 e2e_sdk
#   Harmony → ohpm,包名 @foru56/e2e-sdk(需 --harmony)
#
# 版本单一来源:sdk/VERSION。--version 会改写它(并同步各端代码里的 VERSION 常量与 pubspec)。
# --dry-run 只做本地校验(publishToMavenLocal / pod lib lint / dart pub publish --dry-run),不上传、不打 tag。
# --tag 在发布成功后打 git tag「v<版本>」并推送(CocoaPods trunk 必须有对应 tag 才装得上)。
#
# ── 所需凭证(经环境变量注入;缺失时对应目标会被跳过并提示)──────────────
#   Android(Maven Central):
#     MAVEN_CENTRAL_USERNAME      Central Portal 生成的 user token —— 用户名
#     MAVEN_CENTRAL_PASSWORD      Central Portal 生成的 user token —— 密码
#     SIGNING_KEY                 GPG armored 私钥全文(-----BEGIN PGP PRIVATE KEY BLOCK----- …)
#     SIGNING_KEY_PASSWORD        该 GPG 私钥的口令(无口令则留空字符串)
#   iOS(CocoaPods trunk):
#     COCOAPODS_TRUNK_TOKEN       `pod trunk register` 后邮箱里拿到的 token
#                                 (或已写入 ~/.netrc 亦可,届时无需此变量)
#   Flutter(pub.dev):
#     需先 `dart pub login` 完成一次性 OAuth 授权(凭证存于 ~/.config/dart/);无专用环境变量。
#   Harmony(ohpm):
#     OHPM_PUBLISH_ID             ohpm 账号的发布 id
#     OHPM_KEY_PATH               发布私钥文件路径(公钥需先在 ohpm 账号登记)
#     需 DevEco Studio / OpenHarmony 命令行工具提供的 ohpm(及构建 .har 的 hvigor)。
#
# 一次性准备见 README.md「发布」一节。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_DIR="$SCRIPT_DIR/android"
IOS_DIR="$SCRIPT_DIR/ios"
FLUTTER_DIR="$SCRIPT_DIR/flutter"
HARMONY_DIR="$SCRIPT_DIR/harmony"
VERSION_FILE="$SCRIPT_DIR/VERSION"
GRADLE_VERSION="8.10.2"   # 须与 android/gradle/wrapper/gradle-wrapper.properties 一致

TARGET="all"
DRY_RUN=false
DO_TAG=false
NEW_VERSION=""

c_red()  { printf '\033[31m%s\033[0m\n' "$*"; }
c_grn()  { printf '\033[32m%s\033[0m\n' "$*"; }
c_ylw()  { printf '\033[33m%s\033[0m\n' "$*"; }
c_bold() { printf '\033[1m%s\033[0m\n' "$*"; }
die()    { c_red "✗ $*"; exit 1; }

# 打印脚本头部注释块(到首个非注释行为止)作为用法说明。
usage() { sed -n '/^# e2e-test SDK/,/^[^#]/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --all)     TARGET="all" ;;
    --android) TARGET="android" ;;
    --ios)     TARGET="ios" ;;
    --flutter) TARGET="flutter" ;;
    --harmony) TARGET="harmony" ;;
    --version) NEW_VERSION="${2:-}"; shift ;;
    --dry-run) DRY_RUN=true ;;
    --tag)     DO_TAG=true ;;
    -h|--help) usage 0 ;;
    *) die "未知参数: ${1}（--help 查看用法）" ;;
  esac
  shift
done

# ── 版本解析 ────────────────────────────────────────────────────────────
[ -f "$VERSION_FILE" ] || die "缺少 $VERSION_FILE"
if [ -n "$NEW_VERSION" ]; then
  echo "$NEW_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$' \
    || die "版本号格式不合法: ${NEW_VERSION}（期望如 1.2.3 / 1.2.3-beta1）"
  printf '%s\n' "$NEW_VERSION" > "$VERSION_FILE"
  # 同步三端代码里的自报版本常量(尽力而为,匹配失败不致命)。
  sed_i() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }
  sed_i -E "s/(VERSION[[:space:]]*[:=][[:space:]]*\")[0-9][^\"]*(\")/\1$NEW_VERSION\2/" \
    "$ANDROID_DIR/src/main/kotlin/com/foru56/e2e/sdk/E2ESdk.kt" 2>/dev/null || true
  sed_i -E "s/(version[[:space:]]*=[[:space:]]*\")[0-9][^\"]*(\")/\1$NEW_VERSION\2/" \
    "$IOS_DIR/Sources/E2ESdk/E2ESdk.swift" 2>/dev/null || true
  sed_i -E "s/(VERSION:[[:space:]]*string[[:space:]]*=[[:space:]]*')[0-9][^']*(')/\1$NEW_VERSION\2/" \
    "$HARMONY_DIR/src/main/ets/E2ESdk.ets" 2>/dev/null || true
  sed_i -E "s/(\"version\":[[:space:]]*\")[0-9][^\"]*(\")/\1$NEW_VERSION\2/" \
    "$HARMONY_DIR/oh-package.json5" 2>/dev/null || true
  # Flutter:pubspec 顶层 version 与 Dart 常量。
  sed_i -E "s/^(version:[[:space:]]*)[0-9].*/\1$NEW_VERSION/" \
    "$FLUTTER_DIR/pubspec.yaml" 2>/dev/null || true
  sed_i -E "s/(version[[:space:]]*=[[:space:]]*')[0-9][^']*(')/\1$NEW_VERSION\2/" \
    "$FLUTTER_DIR/lib/src/sdk.dart" 2>/dev/null || true
  c_grn "✓ 版本置为 ${NEW_VERSION}（已写 VERSION 并尽力同步四端常量/pubspec）"
fi
VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
[ -n "$VERSION" ] || die "VERSION 为空"

c_bold "e2e-test SDK 发布  |  版本 $VERSION  |  目标 $TARGET  |  dry-run=$DRY_RUN"

# ── Android ─────────────────────────────────────────────────────────────
ensure_gradle_wrapper() {
  local jar="$ANDROID_DIR/gradle/wrapper/gradle-wrapper.jar"
  [ -f "$jar" ] && return 0
  c_ylw "· 缺少 gradle-wrapper.jar,自举下载(Gradle $GRADLE_VERSION)…"
  command -v curl >/dev/null 2>&1 || die "需要 curl 下载 wrapper(或手动放置 $jar)"
  curl -fsSL -o "$jar" \
    "https://raw.githubusercontent.com/gradle/gradle/v${GRADLE_VERSION}/gradle/wrapper/gradle-wrapper.jar" \
    || die "下载 gradle-wrapper.jar 失败"
  chmod +x "$ANDROID_DIR/gradlew" 2>/dev/null || true
  c_grn "✓ wrapper 就绪"
}

publish_android() {
  c_bold "── Android → Maven Central ──"
  command -v java >/dev/null 2>&1 || die "Android 发布需要 JDK 17+(未找到 java)"

  # 先校验凭证(失败快,免得没凭证还白下 wrapper)。
  local gradle_args
  if $DRY_RUN; then
    c_ylw "· dry-run:仅本地校验(publishToMavenLocal,不签名上传)"
    gradle_args="publishToMavenLocal"
  else
    : "${MAVEN_CENTRAL_USERNAME:?缺少 MAVEN_CENTRAL_USERNAME(见脚本头部凭证说明)}"
    : "${MAVEN_CENTRAL_PASSWORD:?缺少 MAVEN_CENTRAL_PASSWORD}"
    : "${SIGNING_KEY:?缺少 SIGNING_KEY(GPG armored 私钥)}"
    : "${SIGNING_KEY_PASSWORD?缺少 SIGNING_KEY_PASSWORD(无口令请设为空字符串 export SIGNING_KEY_PASSWORD=)}"
    # 友好变量 → vanniktech / gradle 约定的 ORG_GRADLE_PROJECT_*。
    export ORG_GRADLE_PROJECT_mavenCentralUsername="$MAVEN_CENTRAL_USERNAME"
    export ORG_GRADLE_PROJECT_mavenCentralPassword="$MAVEN_CENTRAL_PASSWORD"
    export ORG_GRADLE_PROJECT_signingInMemoryKey="$SIGNING_KEY"
    export ORG_GRADLE_PROJECT_signingInMemoryKeyPassword="$SIGNING_KEY_PASSWORD"
    gradle_args="publishToMavenCentral"
  fi

  ensure_gradle_wrapper
  ( cd "$ANDROID_DIR" && ./gradlew --no-daemon clean "${gradle_args}" ) \
    || die "Android 构建/发布失败"
  c_grn "✓ Android 完成（${gradle_args}）"
}

# ── iOS ─────────────────────────────────────────────────────────────────
publish_ios() {
  c_bold "── iOS → CocoaPods trunk ──"
  command -v pod >/dev/null 2>&1 || die "iOS 发布需要 CocoaPods(gem install cocoapods)"

  if $DRY_RUN; then
    c_ylw "· dry-run:仅 pod lib lint(本地校验,不上传)"
    ( cd "$SCRIPT_DIR" && pod lib lint "E2ESdk.podspec" --allow-warnings ) \
      || die "podspec 校验失败"
    c_grn "✓ iOS podspec 校验通过"
    return 0
  fi

  if [ -z "${COCOAPODS_TRUNK_TOKEN:-}" ] && ! grep -q "trunk.cocoapods.org" "$HOME/.netrc" 2>/dev/null; then
    die "未检测到 trunk 凭证:设 COCOAPODS_TRUNK_TOKEN,或先 pod trunk register <邮箱> \"<名字>\""
  fi
  # trunk push 前 git 上必须已有 tag「v$VERSION」(podspec.source 指向它)。
  if ! git -C "$SCRIPT_DIR" rev-parse "v$VERSION" >/dev/null 2>&1; then
    c_ylw "· 警告:git 上未找到 tag v$VERSION;trunk 安装时会拉不到源码(用 --tag 让脚本自动打 tag)。"
  fi
  ( cd "$SCRIPT_DIR" && pod trunk push "E2ESdk.podspec" --allow-warnings ) \
    || die "pod trunk push 失败"
  c_grn "✓ iOS 完成（已推送到 trunk）"
}

# ── Flutter ─────────────────────────────────────────────────────────────
publish_flutter() {
  c_bold "── Flutter → pub.dev ──"
  command -v dart >/dev/null 2>&1 || die "Flutter 发布需要 Dart SDK(brew install dart,或安装 Flutter)"
  ( cd "$FLUTTER_DIR" && dart pub get >/dev/null ) || die "dart pub get 失败"

  if $DRY_RUN; then
    c_ylw "· dry-run:dart analyze + dart pub publish --dry-run(不上传)"
    ( cd "$FLUTTER_DIR" && dart analyze ) || die "dart analyze 失败"
    ( cd "$FLUTTER_DIR" && dart pub publish --dry-run ) || die "pub 打包校验失败"
    c_grn "✓ Flutter 校验通过"
    return 0
  fi

  # pub.dev 需 OAuth:先 `dart pub login`(凭证存于 ~/.config/dart/)。
  ( cd "$FLUTTER_DIR" && dart pub publish --force ) || die "dart pub publish 失败"
  c_grn "✓ Flutter 完成（已发布到 pub.dev）"
}

# ── Harmony ─────────────────────────────────────────────────────────────
# 说明:ohpm/hvigor 随 DevEco Studio / OpenHarmony 命令行工具分发,无法用 brew 自举,
# 故本端的发布流程按 ohpm 官方约定编写,需在装有该工具链的机器上执行。
publish_harmony() {
  c_bold "── Harmony → ohpm ──"
  command -v ohpm >/dev/null 2>&1 \
    || die "Harmony 发布需要 ohpm(随 DevEco Studio / OpenHarmony 命令行工具提供,brew 装不了)"

  if $DRY_RUN; then
    c_ylw "· dry-run:ohpm pack(打包为 .har,不上传)"
    ( cd "$HARMONY_DIR" && ohpm pack ) || die "ohpm pack 失败"
    c_grn "✓ Harmony 打包校验通过"
    return 0
  fi

  # 凭证:公钥需先在 ohpm 账号登记,私钥本地持有。
  : "${OHPM_PUBLISH_ID:?缺少 OHPM_PUBLISH_ID(ohpm 账号发布 id)}"
  : "${OHPM_KEY_PATH:?缺少 OHPM_KEY_PATH(发布私钥路径)}"
  ohpm config set publish_id "$OHPM_PUBLISH_ID"
  ohpm config set key_path "$OHPM_KEY_PATH"

  # 纯 ets 源码包:ohpm pack 产出 .har,再 publish。
  ( cd "$HARMONY_DIR" && ohpm pack ) || die "ohpm pack 失败"
  local har
  har="$(cd "$HARMONY_DIR" && ls -t ./*.har 2>/dev/null | head -1)"
  [ -n "$har" ] || die "未找到打包产出的 .har"
  ( cd "$HARMONY_DIR" && ohpm publish "$har" ) || die "ohpm publish 失败"
  c_grn "✓ Harmony 完成（已发布到 ohpm）"
}

# ── git tag ─────────────────────────────────────────────────────────────
tag_release() {
  $DO_TAG || return 0
  $DRY_RUN && { c_ylw "· dry-run:跳过打 tag"; return 0; }
  local tag="v$VERSION"
  if git -C "$SCRIPT_DIR" rev-parse "$tag" >/dev/null 2>&1; then
    c_ylw "· tag $tag 已存在,跳过"
  else
    git -C "$SCRIPT_DIR" tag -a "$tag" -m "SDK $VERSION"
    git -C "$SCRIPT_DIR" push origin "$tag" || die "推送 tag 失败"
    c_grn "✓ 已打并推送 tag $tag"
  fi
}

# ── 执行 ────────────────────────────────────────────────────────────────
# tag 先于 ios:trunk push 依赖 tag 已在远端。
case "$TARGET" in
  android) publish_android ;;
  ios)     tag_release; publish_ios ;;
  flutter) publish_flutter ;;
  harmony) publish_harmony ;;
  all)     publish_android; tag_release; publish_ios; publish_flutter ;;
esac

c_grn "全部完成 ✓  版本 $VERSION"
