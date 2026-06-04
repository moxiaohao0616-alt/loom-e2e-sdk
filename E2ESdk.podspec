# Loom e2e-test 环境切换 SDK —— CocoaPods 规格。
#
# 放在仓库根:CocoaPods 的 source_files 对 git 源按「克隆仓库根」解析,
# pod lib lint 按「podspec 所在目录」解析 —— 两者基准都指向仓库根才一致,
# 所以 podspec 必须在仓库根,source_files 用仓库根相对路径(ios/...)。
#
# 发布:由 ./publish.sh 驱动(lint + pod trunk push),亦可手动:
#   pod lib lint E2ESdk.podspec --allow-warnings        # 本地校验(dry-run)
#   pod trunk push E2ESdk.podspec --allow-warnings      # 上传到公开 trunk
#
# 前置:`pod trunk register <你的邮箱> "<名字>"`(一次性),token 存于 ~/.netrc
# 或环境变量 COCOAPODS_TRUNK_TOKEN。版本统一取自 VERSION。

version = File.read(File.join(__dir__, "VERSION")).strip

Pod::Spec.new do |s|
  s.name             = "E2ESdk"
  s.version          = version
  s.summary          = "Loom e2e-test 环境切换 SDK(iOS)"
  s.description      = <<-DESC
    被测 App 集成的环境切换 SDK:按平台下发的描述符切 baseUrl/Host、应用变量与开关,回传就绪。
    只切环境、不做登录;正式包默认惰性(enabled=false)。
  DESC

  s.homepage         = "https://github.com/moxiaohao0616-alt/loom-e2e-sdk"
  # TODO(确认许可证;如闭源改为 { :type => "Proprietary", :text => "..." })。
  s.license          = { :type => "MIT", :text => "Copyright loom e2e-test. All rights reserved." }
  s.author           = { "loom e2e-test team" => "noreply@example.com" }

  s.platform         = :ios, "15.0"
  s.swift_version    = "5.7"

  # tag 由 publish.sh 推送为「v<版本>」。
  s.source           = { :git => "https://github.com/moxiaohao0616-alt/loom-e2e-sdk.git", :tag => "v#{s.version}" }

  # source_files 相对仓库根:pod 拉取整仓后按此匹配。
  s.source_files     = "ios/Sources/E2ESdk/**/*.swift"
end
