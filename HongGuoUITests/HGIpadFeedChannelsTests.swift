import XCTest

/// iPad 推荐页顶部频道：每个按钮都要能切，并且切换时不能回到整屏「正在准备推荐…」
final class HGIpadFeedChannelsTests: XCTestCase {
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testAllFeedChannels() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HG_START_TAB"] = "discover"
        app.launchArguments += ["-hg.home.style.v1", "netflix", "-hg.immersive.auto.v2", "false"]
        app.launch()

        let feedTab = app.tabBars.buttons["推荐"].firstMatch
        if feedTab.waitForExistence(timeout: 20) {
            feedTab.tap()
        } else {
            app.buttons["推荐"].firstMatch.tap()
        }

        XCTAssertTrue(app.buttons["hg.feed.channel.推荐"].waitForExistence(timeout: 10), "推荐页频道没出来")
        for name in ["关注", "合集", "漫剧", "真人剧", "推荐"] {
            let button = app.buttons["hg.feed.channel.\(name)"]
            XCTAssertTrue(button.waitForExistence(timeout: 8), "没有频道 \(name)")
            button.tap()
            sleep(2)
            XCTAssertTrue(button.isSelected, "\(name) 没有选中")
            XCTAssertFalse(app.staticTexts["正在准备推荐…"].exists, "\(name) 切换后回到整屏转圈")
            shot("feed-channel-\(name)-loading")
            sleep(8)
            shot("feed-channel-\(name)-loaded")
        }
    }
}
