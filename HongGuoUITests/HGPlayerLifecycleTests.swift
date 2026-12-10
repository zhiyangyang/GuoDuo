import XCTest
import UIKit

/// 播放器生命周期回归：更多 → 看全集 → 返回推荐流后，推荐页应继续播放。
/// 这条路径会经过 HGFeedModel/HGPlaybackSession 的 suspend/resume，和标题打开右侧详情不是同一条路径。
final class HGPlayerLifecycleTests: XCTestCase {
    func testFeedMoreDetailReturnResumes() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let more = app.buttons["hg.rail.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 30), "推荐页没有更多按钮")
        more.tap()

        let episodes = app.buttons["hg.more.episodes"].firstMatch
        XCTAssertTrue(episodes.waitForExistence(timeout: 8), "更多面板没有看全集")
        episodes.tap()

        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForExistence(timeout: 12),
                      "看全集没有打开详情")

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "详情没有返回按钮")
        back.tap()

        let surface = app.descendants(matching: .any)["hg.player.surface"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 8), "返回推荐流后没有播放器")
        let playing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH 'playing-'"),
            object: surface
        )
        wait(for: [playing], timeout: 12)
    }

    /// iPhone：详情从底部出现，左滑或顶部叉号可退出；不再用右侧 86% 抽屉遮住视频。
    func testIPhoneDetailBottomSheetSwipeLeft() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "仅验证 iPhone 底部面板")

        let app = XCUIApplication()
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        let title = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(title, "完整播放页没有剧名")
        title?.tap()

        let detail = app.descendants(matching: .any)["hg.detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 12), "没有打开底部详情")
        XCTAssertFalse(app.descendants(matching: .any)["hg.detail.pane"].exists, "iPhone 不应再有右侧详情抽屉")

        detail.swipeLeft()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 6), "详情底部面板左滑没有退出")
        sleep(1)

        // 顶部叉号同样可以退出
        app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 12), "详情没有再次打开")
        app.buttons["hg.detail.close"].firstMatch.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 6), "详情叉号没有退出")

        let comments = app.buttons.matching(identifier: "hg.rail.comments").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(comments, "没有评论按钮")
        comments?.tap()
        let close = app.buttons["hg.comments.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "评论底部面板没有打开")
        let list = app.descendants(matching: .any)["hg.comments.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5), "评论列表没有出现")
        list.swipeLeft()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "评论底部面板左滑没有退出")
    }

    /// iPad：再次点击剧名 / 评论按钮应关闭对应的侧栏。
    func testIPadTriggerTogglesSidePane() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "仅验证 iPad 右侧栏")

        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        let title = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(title, "完整播放页没有剧名")
        title?.tap()
        let detail = app.descendants(matching: .any)["hg.detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 12), "详情没有打开")
        app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 6), "再次点剧名没有关闭详情")

        let comments = app.buttons.matching(identifier: "hg.rail.comments").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(comments, "没有评论按钮")
        comments?.tap()
        let side = app.descendants(matching: .any)["hg.comments.side"].firstMatch
        XCTAssertTrue(side.waitForExistence(timeout: 8), "评论侧栏没有打开")
        app.buttons.matching(identifier: "hg.rail.comments").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(side.waitForNonExistence(timeout: 6), "再次点评论按钮没有关闭评论")
    }
}
