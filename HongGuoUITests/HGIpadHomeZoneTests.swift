import XCTest

/// iPad 首页分区切换：旧内容先保留，新分区加载好后替换
final class HGIpadHomeZoneTests: XCTestCase {
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testComicZoneKeepsContentWhileLoading() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HG_START_TAB"] = "discover"
        app.launchEnvironment["HG_HOME_ZONE_DELAY_MS"] = "2500"
        app.launchArguments += ["-hg.home.style.v1", "netflix"]
        app.launch()

        let hero = app.descendants(matching: .any).matching(identifier: "hg.home.hero").firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 30), "首页没加载出来")
        sleep(2)
        if !app.buttons["hg.home.chip.全部"].isSelected {
            app.buttons["hg.home.chip.全部"].tap()
            sleep(1)
        }

        let slowZone = app.buttons["hg.home.chip.真人剧"]
        XCTAssertTrue(slowZone.waitForExistence(timeout: 5), "没有真人剧分区")
        slowZone.tap()
        sleep(1)
        XCTAssertTrue(slowZone.isSelected, "真人剧没有选中")
        XCTAssertTrue(hero.exists, "点真人剧后旧内容立刻消失")
        XCTAssertTrue(app.descendants(matching: .any)["hg.home.zone.loading"].exists, "没有顶部加载条")
        shot("ipad-zone-human-loading")
        sleep(4)
        XCTAssertTrue(hero.exists, "真人剧分区没有内容")
        shot("ipad-zone-human-loaded")

        let comic = app.buttons["hg.home.chip.漫剧"]
        XCTAssertTrue(comic.waitForExistence(timeout: 5), "没有漫剧分区")
        comic.tap()
        sleep(1)
        XCTAssertTrue(comic.isSelected, "漫剧没有选中")
        XCTAssertTrue(hero.exists, "点漫剧后旧内容立刻消失")
        shot("ipad-zone-comic-tap")

        sleep(3)
        XCTAssertTrue(hero.exists, "漫剧分区没有内容")
        shot("ipad-zone-comic-loaded")

        app.buttons["hg.home.chip.全部"].tap()
        XCTAssertTrue(hero.exists, "切回全部后内容消失")
        sleep(2)
        shot("ipad-zone-all-back")

        // 重启后磁盘缓存应该在，再切漫剧不需要等网络
        app.terminate()
        app.launch()
        let hero2 = app.descendants(matching: .any).matching(identifier: "hg.home.hero").firstMatch
        XCTAssertTrue(hero2.waitForExistence(timeout: 20), "重启后首页没出来")
        let comic2 = app.buttons["hg.home.chip.漫剧"]
        XCTAssertTrue(comic2.waitForExistence(timeout: 5), "重启后没有漫剧分区")
        comic2.tap()
        sleep(1)
        XCTAssertTrue(comic2.isSelected, "重启后漫剧没有选中")
        XCTAssertTrue(hero2.exists, "重启后漫剧没有内容")
        shot("ipad-zone-comic-cached")
    }
}
