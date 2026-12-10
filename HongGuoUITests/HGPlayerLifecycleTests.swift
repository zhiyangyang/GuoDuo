import XCTest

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
}
