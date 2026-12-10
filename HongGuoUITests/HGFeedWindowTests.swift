import XCTest

/// PERF-02：推荐页向前滑出 8 部历史后再滑回来，窗口裁剪不应跳页 / 崩溃。
final class HGFeedWindowTests: XCTestCase {
    func testScrollBackAcrossTrimmedWindow() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hg.immersive.auto.v2", "false"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["hg.rail.likes"].waitForExistence(timeout: 30))
        sleep(2)
        // 向前滑 14 屏：前 8 部历史会被裁掉，当前页重新锚定。
        for _ in 0..<14 {
            app.swipeUp(velocity: .fast)
            sleep(1)
        }
        // 再往回滑 10 屏，跨过被裁掉的窗口边界。
        for _ in 0..<10 {
            app.swipeDown(velocity: .fast)
            sleep(1)
        }
        XCTAssertTrue(app.buttons["hg.rail.likes"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["hg.rail"].exists || app.buttons["hg.rail.likes"].exists)
    }
}
