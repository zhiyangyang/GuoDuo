import XCTest
import UIKit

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
        XCTAssertTrue(mine.waitForExistence(timeout: 45), "没有我的入口")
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

        // 完整播放页不再有“观看全集”，从右侧栏「更多 → 选集」打开
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "完整播放页不应再有观看全集")
        let more = app.buttons.matching(identifier: "hg.rail.more").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(more, "完整播放页没有更多")
        more?.tap()
        let episodes = app.buttons["hg.more.episodes"]
        XCTAssertTrue(episodes.waitForExistence(timeout: 5), "更多面板没有选集")
        episodes.tap()
        XCTAssertTrue(app.buttons["hg.season.3"].waitForExistence(timeout: 12), "选集面板没有第三季")
        XCTAssertTrue(app.buttons["hg.season.1"].exists || app.buttons["hg.season.2"].exists, "选集面板没有其他季")
        shot("episode-picker-seasons")
    }

    func testWatchAllFromFeedThenPicker() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 30), "推荐页没有剧名")
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "推荐页不应再有观看全集按钮")
        let feedTitle = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(feedTitle, "推荐页剧名不可点")
        feedTitle?.tap()

        // 进入完整播放页：推荐页搜索入口被盖住，完整播放页也不显示观看全集
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "完整播放页不应再有观看全集")
        XCTAssertFalse(app.buttons["hg.player.episodes"].exists, "完整播放页不应再有选集按钮")
        XCTAssertFalse(app.buttons["hg.feed.search"].firstMatch.isHittable, "没有进入连续播放页")

        // 完整播放页通过「更多 → 选集」打开选集面板
        let more = app.buttons.matching(identifier: "hg.rail.more").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(more, "完整播放页没有更多")
        more?.tap()
        let episodes = app.buttons["hg.more.episodes"]
        XCTAssertTrue(episodes.waitForExistence(timeout: 5), "更多面板没有选集")
        episodes.tap()
        XCTAssertTrue(app.buttons["hg.ep.1"].waitForExistence(timeout: 10), "完整播放页没有选集面板")
        shot("watch-all-picker")
    }

    /// 观看全集是无 modal 的直接叠加：关闭后应原样回到推荐流，不闪页面
    func testWatchAllCloseReturnsToFeed() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let feedTitle = app.buttons["hg.player.title"].firstMatch
        XCTAssertTrue(feedTitle.waitForExistence(timeout: 30), "推荐页没有剧名")
        feedTitle.tap()

        let close = app.buttons["hg.player.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "完整播放页没有返回")
        let feedSearch = app.buttons["hg.feed.search"].firstMatch
        XCTAssertFalse(feedSearch.isHittable, "推荐页仍可点，完整播放页没有盖住")

        // 等叠层完全稳定再点返回（刚叠上来时点击可能落在过渡帧上）
        expectation(for: NSPredicate(format: "isHittable == false"), evaluatedWith: feedSearch)
        waitForExpectations(timeout: 8)
        XCTAssertTrue(close.isHittable, "完整播放页返回键不可点")
        shot("watch-all-full")
        close.tap()

        let search = app.buttons["hg.feed.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8), "关闭完整播放页后没回到推荐流")
        XCTAssertTrue(search.isHittable, "回到推荐流后搜索入口不可点")
        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 8), "回到推荐流后剧名不见了")
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "回到推荐流后不应再有观看全集按钮")
        shot("watch-all-close-back")
    }

    /// 观看全集接手推荐页会话后，完整播放器里上滑切集，返回推荐页仍是同一部
    func testWatchAllSwipeEpisodeThenClose() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let feedTitle = app.buttons["hg.player.title"].firstMatch
        XCTAssertTrue(feedTitle.waitForExistence(timeout: 30), "推荐页没有剧名")
        feedTitle.tap()

        let close = app.buttons["hg.player.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), "完整播放页没有返回")
        let episode = app.staticTexts["hg.player.episode"].firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 8), "完整播放页没有集数")
        let before = episode.label
        XCTAssertTrue(before.contains("集"), "完整播放页集数不对")

        app.swipeUp()
        expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: episode)
        waitForExpectations(timeout: 15)
        shot("watch-all-next-episode")

        close.tap()
        XCTAssertTrue(app.buttons["hg.feed.search"].firstMatch.waitForExistence(timeout: 8), "关闭后没回到推荐流")
        XCTAssertTrue(app.staticTexts["hg.player.episode"].firstMatch.waitForExistence(timeout: 8), "推荐页没有集数")
        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 8), "推荐页没有剧名")
    }

    /// 评论侧栏 / 底部面板：打开、关闭都正常
    func testCommentsPaneOpenClose() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        let comments = app.buttons.matching(identifier: "hg.rail.comments").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(comments, "没有评论按钮")
        comments?.tap()

        let side = app.descendants(matching: .any)["hg.comments.side"].firstMatch
        let panel = app.descendants(matching: .any)["hg.comments.panel"].firstMatch
        let close = app.buttons["hg.comments.close"].firstMatch
        let opened = side.waitForExistence(timeout: 5) || panel.waitForExistence(timeout: 1) || close.waitForExistence(timeout: 5)
        XCTAssertTrue(opened, "评论面板没有打开")
        XCTAssertTrue(close.waitForExistence(timeout: 5), "评论没有关闭键")
        shot("comments-open")

        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "评论关闭键没有消失")
        XCTAssertTrue(side.waitForNonExistence(timeout: 5), "评论侧栏没有关闭")
    }

    /// 搜索页推荐行：整行点击直接播放
    func testSearchRecommendationPlays() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        let search = app.buttons["hg.feed.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 30), "没有搜索入口")
        search.tap()

        let rec = app.buttons["hg.search.rec"].firstMatch
        XCTAssertTrue(rec.waitForExistence(timeout: 25), "搜索推荐没出来")
        rec.tap()
        XCTAssertTrue(app.buttons["hg.player.close"].firstMatch.waitForExistence(timeout: 30), "点搜索推荐没有播放")
    }

    func testFeedTitleOpensFullPlayer() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 30), "没有剧名入口")
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "推荐页不应再有观看全集按钮")
        let title = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(title, "推荐页剧名不可点")
        title?.tap()

        XCTAssertTrue(app.buttons["hg.player.close"].firstMatch.waitForExistence(timeout: 12), "点剧名没有进入完整播放器")
        XCTAssertFalse(app.buttons["hg.feed.search"].firstMatch.isHittable, "推荐页没有被完整播放器盖住")
        XCTAssertFalse(app.buttons["hg.player.fullEpisodes"].exists, "完整播放器不应再有观看全集按钮")
        shot("feed-title-full-player")
    }

    func testFullPlayerDetailKeepsPlaying() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "仅验证 iPad 右侧详情面板")
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 30), "完整播放页没有剧名")
        let title = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(title, "剧名不可点")
        title?.tap()

        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForExistence(timeout: 12), "没有打开右侧详情")
        let detailPane = app.descendants(matching: .any)["hg.detail.pane"].firstMatch
        XCTAssertGreaterThan(detailPane.frame.minX, 0, "详情占满了整页")
        XCTAssertFalse(app.staticTexts["剧评"].exists, "详情页还留着剧评")

        // 详情打开后画面缩到左边，但播放器还在播
        let surface = app.descendants(matching: .any)["hg.player.surface"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 5), "详情打开后播放器被销毁")
        XCTAssertLessThanOrEqual(surface.frame.maxX, detailPane.frame.minX + 1, "详情面板遮住了视频")
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH 'playing-'"), object: surface)
        XCTAssertEqual(XCTWaiter().wait(for: [playing], timeout: 10), .completed, "详情打开后视频没有继续播")
        shot("full-player-title-detail")

        let close = app.buttons["hg.detail.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "详情面板没有关闭键")
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForNonExistence(timeout: 5), "详情没有收起")
        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 5), "收起详情后没有回到完整播放页")

        // 横屏同样是右侧面板，画面缩到左边
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 8), "横屏没有剧名")
        let wideTitle = app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(wideTitle, "横屏剧名不可点")
        wideTitle?.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForExistence(timeout: 12), "横屏没有打开右侧详情")
        XCTAssertGreaterThan(app.descendants(matching: .any)["hg.detail.pane"].firstMatch.frame.minX, 0, "横屏详情占满了整页")
        shot("full-player-title-detail-landscape")
    }

    func testDetailPaneSwitchSeason() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "仅验证 iPad 右侧详情面板")
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        app.launchEnvironment["HG_DEMO_SERIES"] = "7714096637693398040"
        app.launchEnvironment["HG_DEMO_EP"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 30), "完整播放页没有剧名")
        app.buttons.matching(identifier: "hg.player.title").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForExistence(timeout: 12), "没有打开右侧详情")

        let season = app.buttons["hg.season.1"].firstMatch
        XCTAssertTrue(season.waitForExistence(timeout: 12), "详情没有第一季")
        XCTAssertTrue(app.staticTexts["hg.seasons.current"].exists, "详情没有当前季信息")
        season.tap()
        let play = app.buttons["hg.detail.play"].firstMatch
        XCTAssertTrue(app.buttons["hg.episode.1"].firstMatch.waitForExistence(timeout: 12), "第一季选集没有加载")
        XCTAssertTrue(play.isEnabled, "第一季播放键不可点")
        play.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.detail"].firstMatch.waitForNonExistence(timeout: 8), "换季后详情没有收起")
        XCTAssertTrue(app.buttons["hg.player.title"].firstMatch.waitForExistence(timeout: 8), "换季后没有回到播放页")
        shot("detail-switch-season")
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
