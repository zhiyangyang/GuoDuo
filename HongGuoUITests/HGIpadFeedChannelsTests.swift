import XCTest

/// iPad 推荐页顶部频道：每个按钮都要能切，并且切换时不能回到整屏「正在准备推荐…」
final class HGIpadFeedChannelsTests: XCTestCase {
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testSearchAndMineEntries() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let search = app.buttons["hg.feed.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 20), "没有搜索入口")
        XCTAssertTrue(app.buttons["hg.feed.mine"].exists, "没有我的入口")
        shot("ipad-feed-top")
        search.tap()
        XCTAssertTrue(app.textFields["hg.search.field"].waitForExistence(timeout: 8), "搜索页没打开")
        app.buttons["hg.search.close"].tap()
        XCTAssertTrue(app.buttons["hg.feed.mine"].waitForExistence(timeout: 8), "关闭搜索后没回到推荐页")

        app.buttons["hg.feed.mine"].tap()
        XCTAssertTrue(app.buttons["hg.mine.close"].waitForExistence(timeout: 8), "我的页没打开")
        shot("ipad-mine")
        app.buttons["hg.mine.close"].tap()
        XCTAssertTrue(app.buttons["hg.feed.search"].waitForExistence(timeout: 8), "关闭我的后没回到推荐页")
    }

    func testMineSettingsSection() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 20), "没有我的入口")
        mine.tap()
        let settings = app.descendants(matching: .any).matching(identifier: "hg.mine.section.设置").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "侧栏没有设置")
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8), "设置详情没打开")
        shot("ipad-mine-settings")
        app.buttons["hg.mine.close"].tap()
        XCTAssertTrue(app.buttons["hg.feed.search"].waitForExistence(timeout: 8), "关闭我的后没回到推荐页")
    }

    func testAllFeedChannels() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        XCTAssertTrue(app.buttons["hg.feed.channel.推荐"].waitForExistence(timeout: 20), "启动没有直接进入推荐页")
        XCTAssertTrue(app.buttons["hg.feed.search"].exists, "没有搜索入口")
        XCTAssertTrue(app.buttons["hg.feed.mine"].exists, "没有我的入口")
        for name in ["关注", "漫剧", "真人剧", "推荐"] {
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
