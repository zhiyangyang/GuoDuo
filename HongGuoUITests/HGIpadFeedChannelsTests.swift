import XCTest

/// iPad 漫剧流：只保留漫剧内容，搜索 / 我的在右侧点赞上方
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
        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.exists, "没有我的入口")
        let likes = app.buttons["hg.rail.likes"]
        XCTAssertTrue(likes.waitForExistence(timeout: 10), "没有点赞按钮")
        XCTAssertLessThan(search.frame.maxY, likes.frame.minY, "搜索不在点赞上方")
        XCTAssertLessThan(mine.frame.maxY, likes.frame.minY, "我的不在点赞上方")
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

    func testComicOnlyFeed() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let search = app.buttons["hg.feed.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 20), "没有搜索入口")
        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.exists, "没有我的入口")
        let likes = app.buttons["hg.rail.likes"]
        XCTAssertTrue(likes.waitForExistence(timeout: 10), "没有点赞按钮")
        XCTAssertLessThan(search.frame.maxY, likes.frame.minY, "搜索不在点赞上方")
        XCTAssertLessThan(mine.frame.maxY, likes.frame.minY, "我的不在点赞上方")
        for name in ["关注", "漫剧", "真人剧", "推荐"] {
            XCTAssertFalse(app.buttons["hg.feed.channel.\(name)"].exists, "不该再有频道 \(name)")
        }
        XCTAssertFalse(app.staticTexts["正在准备推荐…"].exists, "还在用旧推荐文案")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '漫剧 · 第 1 集'")).firstMatch.waitForExistence(timeout: 10), "左下不是漫剧信息")
        shot("ipad-comic-only")
    }
}
