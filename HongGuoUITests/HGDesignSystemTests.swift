import XCTest

/// 浅色 / 深色 + Dynamic Type 的页面冒烟。外观通过 UserDefaults 启动参数注入。
final class HGDesignSystemTests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLightAccessibilityMineAndSettings() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-hg.appearance.v1", "light",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 20), "没有我的入口")
        shot(app, "light-feed-ax")
        mine.tap()

        let settings = app.buttons["hg.mine.settings"]
        let sidebarSettings = app.buttons["hg.mine.section.设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10) || sidebarSettings.waitForExistence(timeout: 5), "没有设置入口")
        shot(app, "light-mine-ax")
        if settings.exists { settings.tap() } else { sidebarSettings.tap() }
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8), "设置页没打开")
        shot(app, "light-settings-ax")
    }

    func testDarkFeed() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hg.appearance.v1", "dark"]
        app.launch()
        XCTAssertTrue(app.buttons["hg.feed.mine"].waitForExistence(timeout: 20), "没有我的入口")
        shot(app, "dark-feed")
    }

    func testLandscapeFeed() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["hg.feed.mine"].waitForExistence(timeout: 20), "横屏没有我的入口")
        XCTAssertTrue(app.buttons["hg.feed.search"].isHittable, "横屏搜索入口不可点")
        XCTAssertTrue(app.buttons["hg.rail.likes"].isHittable, "横屏点赞栏不可点")
        shot(app, "landscape-feed")
        XCUIDevice.shared.orientation = .portrait
    }
}
