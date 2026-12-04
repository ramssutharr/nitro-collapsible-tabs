import XCTest

/// Drives the example through every behaviour the shell promises. Run from
/// example/ after `bun run ios --release` has built the app:
///
///   xcodebuild -project ios/NitroUI.xcodeproj -scheme NitroUI -configuration Release \
///     -destination 'platform=iOS Simulator,id=<simulator-id>' \
///     -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
///
/// Prefix the command with TEST_RUNNER_SCREENSHOT_DIR=<dir> to also write a PNG per step.
final class ProfileTabsUITests: XCTestCase {
  private var app: XCUIApplication!
  private var tab: XCUIElement { app.staticTexts["Posts"] }

  override func setUp() {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launch()
    XCTAssertTrue(tab.waitForExistence(timeout: 10))
  }

  private func snap(_ name: String) {
    let shot = app.screenshot()
    let attachment = XCTAttachment(screenshot: shot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
      try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
  }

  private func settle() {
    // Let momentum and the header reconcile finish.
    Thread.sleep(forTimeInterval: 1.2)
  }

  /// The list area, well below the header.
  private var listPoint: XCUICoordinate {
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
  }

  private func dragUp(from start: XCUICoordinate, by points: CGFloat) {
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -points)))
  }

  @MainActor
  func testCollapsePinAndSwitch() {
    let expandedY = tab.frame.midY
    XCTAssertFalse(app.staticTexts["Reel 1"].exists, "Reels must mount lazily")

    app.swipeUp(velocity: .fast)
    settle()
    let pinnedY = tab.frame.midY
    snap("01-collapsed")
    XCTAssertGreaterThan(expandedY - pinnedY, 300, "the header collapses")
    XCTAssertEqual(app.staticTexts.matching(identifier: "Maya Shah").count, 2, "onCollapsedChange swapped the title")

    // A short tab keeps the header collapsed (allowFullCollapse).
    app.staticTexts["Likes"].tap()
    settle()
    snap("02-short-tab-collapsed")
    XCTAssertEqual(tab.frame.midY, pinnedY, accuracy: 2)

    // Swipe the pager: the neighbour is already in sync with the header.
    app.swipeRight()
    settle()
    snap("03-swiped-to-photos")
    XCTAssertEqual(tab.frame.midY, pinnedY, accuracy: 2)

    // Tapping the active tab scrolls back to the top and reopens the header.
    app.staticTexts["Photos"].tap()
    settle()
    snap("04-tapped-active-tab")
    XCTAssertEqual(tab.frame.midY, expandedY, accuracy: 2)
  }

  @MainActor
  func testHeaderDragScrollsThePage() {
    let expandedY = tab.frame.midY
    let header = app.staticTexts["Photographer and trail guide. Pull down to refresh."]
    dragUp(from: header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), by: 200)
    settle()
    snap("05-header-drag")
    XCTAssertGreaterThan(expandedY - tab.frame.midY, 150, "dragging the header scrolls the page")
  }

  @MainActor
  func testImperativeApi() {
    let expandedY = tab.frame.midY
    app.staticTexts["Collapse"].tap()
    settle()
    XCTAssertLessThan(tab.frame.midY, expandedY - 300, "collapse()")
    app.staticTexts["Posts"].tap() // active tab: scroll to top
    settle()
    XCTAssertEqual(tab.frame.midY, expandedY, accuracy: 2)

    app.staticTexts["Jump to About"].tap()
    settle()
    snap("06-jump-to-about")
    XCTAssertTrue(app.staticTexts["• Tap the active tab to scroll back to the top."].exists, "setIndex()")
  }

  @MainActor
  func testDirectionModeAndScrollingTabBar() {
    app.staticTexts["Mode: classic"].tap()
    XCTAssertTrue(app.staticTexts["Mode: direction"].waitForExistence(timeout: 2))
    app.staticTexts["Tab bar: pinned"].tap()
    XCTAssertTrue(app.staticTexts["Tab bar: scrolls"].waitForExistence(timeout: 2))
    let expandedY = tab.frame.midY

    dragUp(from: listPoint, by: 700)
    settle()
    snap("07-direction-unpinned-collapsed")
    XCTAssertFalse(tab.isHittable, "an unpinned tab bar scrolls away")

    // Any upward scroll brings the bands back in direction mode.
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 250)))
    settle()
    snap("08-direction-revealed")
    XCTAssertTrue(tab.isHittable)
    XCTAssertLessThan(tab.frame.midY, expandedY)
  }

  @MainActor
  func testPullToRefresh() {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 300)), withVelocity: .slow, thenHoldForDuration: 0.3)
    snap("09-refreshing")
    Thread.sleep(forTimeInterval: 2.5)
    snap("10-refreshed")
  }
}
