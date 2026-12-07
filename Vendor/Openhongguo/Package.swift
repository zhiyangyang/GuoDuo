// swift-tools-version:5.9
// openhongguo 0.4.1 的本地 Swift Package 副本（Apache-2.0）。
// 只保留 iOS 需要的 Swift 包装层和预编译的 OpenhongguoCore.xcframework，
// 避免 Xcode 解析时再从 GitHub 下载 release 资产。
import PackageDescription

let package = Package(
    name: "Openhongguo",
    platforms: [.iOS(.v13)],
    products: [
        .library(name: "Openhongguo", targets: ["Openhongguo"]),
    ],
    targets: [
        .binaryTarget(
            name: "OpenhongguoCore",
            path: "OpenhongguoCore.xcframework"
        ),
        .target(
            name: "Openhongguo",
            dependencies: ["OpenhongguoCore"],
            path: "Sources/Openhongguo"
        ),
    ]
)
