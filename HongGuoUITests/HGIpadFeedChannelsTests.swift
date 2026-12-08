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

    func testEpisodePickerSeasons() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.fullEpisodes"].firstMatch.waitForExistence(timeout: 30), "完整播放页没有看全集按钮")
        let button = app.buttons.matching(identifier: "hg.player.fullEpisodes").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(button, "看全集按钮不可点")
        button?.tap()
        XCTAssertTrue(app.buttons["hg.season.3"].waitForExistence(timeout: 12), "选集面板没有第三季")
        XCTAssertTrue(app.buttons["hg.season.1"].exists || app.buttons["hg.season.2"].exists, "选集面板没有其他季")
        shot("episode-picker-seasons")
    }

    func testWatchAllFromFeedThenPicker() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.fullEpisodes"].firstMatch.waitForExistence(timeout: 30), "推荐页没有观看全集")
        let feedButton = app.buttons.matching(identifier: "hg.player.fullEpisodes").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(feedButton, "推荐页观看全集不可点")
        feedButton?.tap()

        // 进入完整播放页：推荐页搜索入口被盖住
        XCTAssertTrue(app.buttons["hg.player.fullEpisodes"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["hg.feed.search"].firstMatch.isHittable, "没有进入连续播放页")

        // 完整播放页再点一次，才弹选集
        let fullButton = app.buttons.matching(identifier: "hg.player.fullEpisodes").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(fullButton, "完整播放页观看全集不可点")
        fullButton?.tap()
        XCTAssertTrue(app.buttons["hg.ep.1"].waitForExistence(timeout: 10), "完整播放页点击后没有选集面板")
        shot("watch-all-picker")
    }

    func testTitleOpensDetail() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 30), "没有剧名入口")
        let title = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(title, "剧名不可点")
        title?.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForExistence(timeout: 12), "没有打开剧集详情")
        shot("player-title-detail")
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
        XCTAssertTrue(app.descendants(matching: .any)["hg.player.info"].firstMatch.waitForExistence(timeout: 10), "左下没有剧集信息")
        shot("ipad-comic-only")
    }
}
