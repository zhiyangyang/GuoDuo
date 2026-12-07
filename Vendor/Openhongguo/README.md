# Openhongguo 0.4.1

本目录是 [beilunyang/openhongguo](https://github.com/beilunyang/openhongguo) `v0.4.1` 的本地 Swift Package 副本，只用于读取官方 App 的剧集统计（点赞 / 评论 / 收藏）。

- 上游：https://github.com/beilunyang/openhongguo
- 版本：v0.4.1
- 许可证：Apache-2.0，见 `LICENSE`
- `OpenhongguoCore.xcframework` 来自上游 Release 的预编译产物
- Swift 包装层来自 `bindings/mobile/ios/Sources/Openhongguo`
- 本地只改了 `Package.swift`：binaryTarget 从远程 URL 改成目录内的 xcframework，避免 Xcode 解析时再从 GitHub 下载

没有修改 SDK 的请求逻辑。统计结果由 App 内的 `OHGStats` 转成现有的 `HGSeriesStats`，原来的 JS 统计接口继续作为兜底。
