import XCTest

/// 「我的」：设置入口能打开设置页。
final class HGMineSettingsTests: XCTestCase {
    func testSettingsEntry() throws {
        let app = XCUIApplication()
        app.launch()

        let mine = app.buttons["hg.feed.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 20), "没有我的入口")
        mine.tap()

        let s = app.buttons["hg.mine.settings"]
        let sidebar = app.buttons["hg.mine.section.设置"]
        XCTAssertTrue(s.waitForExistence(timeout: 20) || sidebar.waitForExistence(timeout: 5), "没有设置入口")
        if s.exists { s.tap() } else { sidebar.tap() }
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5), "设置页没打开")
    }
}
