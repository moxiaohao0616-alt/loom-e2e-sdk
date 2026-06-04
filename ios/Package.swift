// swift-tools-version:5.7
// e2e-test 环境切换 SDK —— iOS Swift Package。
// 占位坐标,交付前替换 package/产品名并同步到平台 API/文档 栏目。
import PackageDescription

let package = Package(
    name: "E2ESdk",
    platforms: [
        .iOS(.v15),  // async URLSession 需要 iOS 15+
        .macOS(.v12) // 仅为让宿主 `swift build` 可编译验证(data(for:) 需 macOS 12+);SDK 仍以 iOS 为主
    ],
    products: [
        .library(name: "E2ESdk", targets: ["E2ESdk"])
    ],
    targets: [
        .target(name: "E2ESdk", path: "Sources/E2ESdk")
    ]
)
