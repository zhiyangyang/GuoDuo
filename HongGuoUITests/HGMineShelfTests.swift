import XCTest

/// 「我的」：从推荐页右侧入口进入，历史 / 收藏 / 点赞 / 预约 + 底部品牌页脚。
final class HGMineShelfTests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ n: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a)
    }

    /// 收藏卡片：点击直接播放，关闭后回到我的
    func testTapFavoritePlays() throws {
        let app = XCUIApplication()
        app.launchEnvironment["HG_DEMO_LIBRARY"] = "6"
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 30), "没有我的入口")
        mine.tap()

        if app.buttons["hg.mine.section.收藏"].waitForExistence(timeout: 3) {
            app.buttons["hg.mine.section.收藏"].tap()
        } else if app.buttons["hg.mine.tab.收藏"].exists {
            app.buttons["hg.mine.tab.收藏"].tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["hg.shelf.favorites"].firstMatch.waitForExistence(timeout: 15), "收藏网格没出来")

        let cell = app.buttons["hg.mine.cell"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "没有收藏卡片")
        cell.tap()
        XCTAssertTrue(app.buttons["hg.player.close"].firstMatch.waitForExistence(timeout: 30), "点收藏没有打开播放器")
        app.buttons["hg.player.close"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hg.shelf.favorites"].firstMatch.waitForExistence(timeout: 8), "关闭播放器后没回到我的")
    }

    /// 历史记录：点击直接播放
    func testTapHistoryPlays() throws {
        let app = XCUIApplication()
        app.launchEnvironment["HG_DEMO_LIBRARY"] = "6"
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 30), "没有我的入口")
        mine.tap()

        if app.buttons["hg.mine.section.历史"].waitForExistence(timeout: 3) {
            app.buttons["hg.mine.section.历史"].tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["hg.shelf.history"].firstMatch.waitForExistence(timeout: 15), "历史网格没出来")

        let cell = app.buttons["hg.mine.cell"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "没有历史卡片")
        cell.tap()
        XCTAssertTrue(app.buttons["hg.player.close"].firstMatch.waitForExistence(timeout: 30), "点历史没有打开播放器")
    }

    func testShelvesAndFooter() throws {
        let app = XCUIApplication()
        app.launchEnvironment["HG_DEMO_LIBRARY"] = "12"
        app.launchEnvironment["HG_DEMO_CLOUD"] = "15"
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 45), "没有我的入口")
        mine.tap()

        // iPad 分栏：先点侧栏的「历史」；iPhone 直接显示网格
        if app.buttons["hg.mine.section.历史"].waitForExistence(timeout: 3) {
            app.buttons["hg.mine.section.历史"].tap()
        }
        let shelf = app.descendants(matching: .any)["hg.shelf.history"].firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 15), "历史网格没出来")

        if app.buttons["hg.mine.tab.收藏"].exists {
            app.buttons["hg.mine.tab.收藏"].tap()
        } else {
            app.buttons["hg.mine.section.收藏"].tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["hg.shelf.favorites"].firstMatch.waitForExistence(timeout: 5), "收藏网格没出来")

        if app.buttons["hg.mine.tab.历史"].exists { app.buttons["hg.mine.tab.历史"].tap() }
        else { app.buttons["hg.mine.section.历史"].tap() }
        XCTAssertFalse(app.buttons["hg.mine.downloads"].exists, "「我的」里不应再有离线下载")
        shot(app, "mine-top")

        // iPhone 有品牌页脚；iPad 侧栏没有，跳过
        if app.buttons["hg.footer.repo"].exists || app.staticTexts["果多"].exists {
            for _ in 0..<6 { app.swipeUp() }
            sleep(1)
            XCTAssertTrue(app.buttons["hg.footer.repo"].exists, "底部没有仓库链接")
            XCTAssertTrue(app.staticTexts["果多"].exists)
            shot(app, "mine-footer")
        }
    }
}
