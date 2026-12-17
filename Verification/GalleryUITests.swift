import XCTest

final class GalleryUITests: XCTestCase {
    @MainActor private func capture(_ name: String) {
        let file = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); file.name = name
        file.lifetime = .keepAlways; add(file)
    }
    @MainActor func testDashboardAndOutputs() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Agents"].exists)
        XCTAssertTrue(app.staticTexts["CONTROL ROOM"].exists)
        XCTAssertTrue(app.tabBars.buttons["Outputs"].exists)
        capture("Control Room - synthetic sample")
        app.tabBars.buttons["Outputs"].tap()
        let image = app.descendants(matching: .any)["output-demo-image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        capture("Outputs - synthetic sample")
        image.tap()
        XCTAssertTrue(app.images["Demo layout image"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        app.descendants(matching: .any)["output-demo-video"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Demo milestone animation"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Preview unavailable"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.descendants(matching: .any)["output-demo-pdf"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Demo report PDF"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Preview unavailable"].exists)
        app.tabBars.buttons["Agents"].tap()
        app.buttons["Completed"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Schedule review"].exists || app.buttons.containing(.staticText, identifier: "Schedule review").firstMatch.exists || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Schedule review")).firstMatch.exists)
    }
    @MainActor func testAccessibleDarkGallery() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleInterfaceStyle", "Dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Outputs"].exists)
        app.tabBars.buttons["Outputs"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["output-demo-image"].firstMatch.waitForExistence(timeout: 10))
    }
}
