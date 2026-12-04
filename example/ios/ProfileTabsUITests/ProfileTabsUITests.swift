import XCTest

final class ProfileTabsUITests: XCTestCase {
  @MainActor
  func testHeaderCollapseAndTabSwitch() {
    let app = XCUIApplication()
    app.launch()
    let posts = app.staticTexts["Posts"]
    let likes = app.staticTexts["Likes"]
    let profile = app.staticTexts["Maya Shah"]
    XCTAssertTrue(profile.waitForExistence(timeout: 10))
    XCTAssertTrue(posts.exists)
    let expandedY = posts.frame.midY

    app.swipeUp(velocity: .fast)
    let pinnedY = posts.frame.midY
    XCTAssertGreaterThan(expandedY - pinnedY, 130)
    XCTAssertLessThan(pinnedY, 130)
    XCTAssertFalse(profile.isHittable)

    likes.tap()
    XCTAssertTrue(app.staticTexts["Likes 1"].waitForExistence(timeout: 5))
    XCTAssertEqual(likes.frame.midY, pinnedY, accuracy: 2)

    posts.tap()
    XCTAssertEqual(posts.frame.midY, pinnedY, accuracy: 2)
    app.swipeDown(velocity: .fast)
    XCTAssertTrue(profile.isHittable)
    XCTAssertEqual(posts.frame.midY, expandedY, accuracy: 2)
  }

  @MainActor
  func testScrollAndSwitchPerformance() {
    let app = XCUIApplication()
    app.launch()
    let posts = app.staticTexts["Posts"]
    let likes = app.staticTexts["Likes"]
    XCTAssertTrue(posts.waitForExistence(timeout: 10))
    let expandedY = posts.frame.midY
    let options = XCTMeasureOptions()
    options.iterationCount = 3

    measure(metrics: [XCTHitchMetric(application: app), XCTClockMetric()], options: options) {
      for _ in 0..<3 {
        app.swipeUp(velocity: .fast)
        XCTAssertGreaterThan(expandedY - posts.frame.midY, 130)
        likes.tap()
        XCTAssertTrue(app.staticTexts["Likes 1"].exists)
        posts.tap()
        app.swipeDown(velocity: .fast)
        XCTAssertEqual(posts.frame.midY, expandedY, accuracy: 2)
      }
    }
  }
}
