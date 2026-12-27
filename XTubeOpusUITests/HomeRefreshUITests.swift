import XCTest

@MainActor
final class HomeRefreshUITests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(mode: String) {
        app.launchArguments = ["-uiTestMode", mode]
        app.launch()
    }

    private func waitForElement(_ element: XCUIElement, timeout: TimeInterval = 8) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected \(element) to exist")
    }

    private func focusedIdentifier() -> String? {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard focused.exists else { return nil }
        return focused.identifier.isEmpty ? focused.label : focused.identifier
    }

    private func requestCount() -> Int {
        let el = app.staticTexts["uiTest.requestCount"]
        guard el.exists else { return -1 }
        return Int(el.label) ?? -1
    }

    private func waitForIdleRefresh(timeout: TimeInterval = 8) {
        let refresh = app.buttons["home.refresh"]
        waitForElement(refresh, timeout: timeout)
        let pred = NSPredicate(format: "value == %@", "idle")
        let exp = XCTNSPredicateExpectation(predicate: pred, object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [exp], timeout: timeout), .completed, "Refresh should settle to idle")
    }

    private func moveFocus(direction: XCUIRemote.Button, untilFocused identifier: String, maxSteps: Int = 8) -> Bool {
        for _ in 0..<maxSteps {
            if app.buttons[identifier].hasFocus { return true }
            remote.press(direction)
            usleep(220_000)
        }
        return app.buttons[identifier].hasFocus
    }

    private func isAnyFocused(_ elements: [XCUIElement]) -> Bool {
        elements.contains(where: \.hasFocus)
    }

    /// 1. Populated Home: every focus path around the standalone top-right Refresh button,
    ///    plus verifying moving Right along the channel filter pills NEVER lands on Refresh.
    func testPopulatedHomeFocusPathsAndFilterRowIsolation() {
        launch(mode: "populated")
        waitForIdleRefresh()

        let refresh = app.buttons["home.refresh"]
        let watch = app.buttons["home.hero.watch"]
        let save = app.buttons["home.hero.save"]
        let channelBtn = app.buttons["home.hero.channel"]
        let heroButtons = [watch, save, channelBtn]

        let allPill = app.buttons["home.filter.all"]
        let spaceXPill = app.buttons["home.filter.channel.spacex"]
        let nasaPill = app.buttons["home.filter.channel.nasa"]
        let filterPills = [allPill, spaceXPill, nasaPill]

        waitForElement(watch)
        waitForElement(allPill)

        if !refresh.hasFocus {
            _ = moveFocus(direction: .up, untilFocused: "home.refresh", maxSteps: 6)
        }
        if !refresh.hasFocus {
            _ = moveFocus(direction: .down, untilFocused: "home.refresh", maxSteps: 4)
        }
        XCTAssertTrue(refresh.hasFocus, "Should be able to focus home.refresh; currently focused: \(focusedIdentifier() ?? "nil")")

        // Left / Right from Refresh should not trap or break navigation
        remote.press(.left)
        usleep(200_000)
        remote.press(.right)
        usleep(200_000)
        XCTAssertTrue(refresh.hasFocus, "Left/Right on standalone Refresh header should keep focus cleanly on Refresh")

        // Up from Refresh -> Tab Bar (Home tab)
        remote.press(.up)
        usleep(250_000)
        XCTAssertFalse(refresh.hasFocus, "Up from Refresh should move to the top Tab Bar")

        // Down from Tab Bar -> back to Refresh
        remote.press(.down)
        usleep(250_000)
        XCTAssertTrue(refresh.hasFocus, "Down from Tab Bar should land on Refresh; focused: \(focusedIdentifier() ?? "nil")")

        // Capture a screenshot with Refresh focused for visual audit
        let focusedShot = XCUIScreen.main.screenshot()
        let focusedAttachment = XCTAttachment(screenshot: focusedShot)
        focusedAttachment.name = "home-refresh-focused"
        focusedAttachment.lifetime = .keepAlways
        add(focusedAttachment)

        // Down from Refresh -> HeroBanner action row
        remote.press(.down)
        usleep(250_000)
        XCTAssertTrue(isAnyFocused(heroButtons), "Down from Refresh should move to HeroBanner buttons; focused: \(focusedIdentifier() ?? "nil")")

        // Down from HeroBanner -> Filter pills row
        remote.press(.down)
        usleep(250_000)
        XCTAssertTrue(isAnyFocused(filterPills), "Down from HeroBanner should land on filter pills; focused: \(focusedIdentifier() ?? "nil")")

        // Move Left to All Channels pill
        for _ in 0..<4 {
            if allPill.hasFocus { break }
            remote.press(.left)
            usleep(200_000)
        }
        XCTAssertTrue(allPill.hasFocus, "Left along filter pills should reach All Channels")

        // Moving Right along filter pills must NEVER land on Refresh
        for step in 0..<6 {
            remote.press(.right)
            usleep(200_000)
            XCTAssertFalse(refresh.hasFocus, "Pressing Right along filter pills (step \(step)) must never land on home.refresh")
        }
        XCTAssertTrue(isAnyFocused(filterPills), "Right along filter pills should stay in the channel pill row")

        // Move back Left to All Channels pill
        for _ in 0..<4 {
            if allPill.hasFocus { break }
            remote.press(.left)
            usleep(200_000)
        }
        XCTAssertTrue(allPill.hasFocus, "Left along filter pills should return to All Channels")

        // Down from All Channels pill -> first video card in grid
        remote.press(.down)
        usleep(300_000)
        let focusedAfterGridDown = focusedIdentifier() ?? ""
        XCTAssertTrue(focusedAfterGridDown.hasPrefix("video.card."), "Down from filter pills should land on a video card; got \(focusedAfterGridDown)")

        // Up from video card -> filter pills -> Up -> HeroBanner -> Up -> Refresh
        remote.press(.up)
        usleep(250_000)
        XCTAssertTrue(isAnyFocused(filterPills), "Up from video card should return to filter pills")

        remote.press(.up)
        usleep(250_000)
        XCTAssertTrue(isAnyFocused(heroButtons), "Up from filter pills should return to HeroBanner")

        remote.press(.up)
        usleep(250_000)
        XCTAssertTrue(refresh.hasFocus, "Up from HeroBanner should return to home.refresh")
    }

    /// 2. Refreshing state, no duplicate fetch on repeated Select while refreshing, and repeated refreshes.
    func testRefreshProgressNoDuplicateFetchAndRepeatedRefreshes() {
        launch(mode: "slowRefresh")
        waitForIdleRefresh()

        let refresh = app.buttons["home.refresh"]
        if !refresh.hasFocus {
            _ = moveFocus(direction: .up, untilFocused: "home.refresh", maxSteps: 6)
        }
        if !refresh.hasFocus {
            _ = moveFocus(direction: .down, untilFocused: "home.refresh", maxSteps: 4)
        }
        XCTAssertTrue(refresh.hasFocus, "Refresh button must be focused")

        let countBefore = requestCount()
        XCTAssertGreaterThan(countBefore, 0, "Initial load should have fetched the subscribed channels")
        let perRound = countBefore

        // Trigger manual refresh
        remote.press(.select)
        let refreshingPred = NSPredicate(format: "value == %@", "refreshing")
        let expRefreshing = XCTNSPredicateExpectation(predicate: refreshingPred, object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [expRefreshing], timeout: 3), .completed, "Refresh should show refreshing state")
        XCTAssertTrue(refresh.hasFocus, "Focus must stay on Refresh while refreshing")

        // Press Select twice immediately while still refreshing -> must NOT start a duplicate fetch
        XCTAssertEqual(refresh.value as? String, "refreshing")
        remote.press(.select)
        usleep(120_000)
        XCTAssertEqual(refresh.value as? String, "refreshing")
        remote.press(.select)

        // Capture screenshot of refreshing state
        let refreshingShot = XCUIScreen.main.screenshot()
        let refreshingAttachment = XCTAttachment(screenshot: refreshingShot)
        refreshingAttachment.name = "home-refresh-refreshing"
        refreshingAttachment.lifetime = .keepAlways
        add(refreshingAttachment)

        // Wait for refresh to finish
        waitForIdleRefresh(timeout: 12)
        let countAfterFirst = requestCount()
        XCTAssertEqual(countAfterFirst, countBefore + perRound, "Exactly one refresh round should run despite extra Select presses")

        // Trigger a second refresh after completion -> repeated refresh must work
        remote.press(.select)
        let expSecond = XCTNSPredicateExpectation(predicate: refreshingPred, object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [expSecond], timeout: 3), .completed, "Second refresh should enter refreshing state")
        waitForIdleRefresh(timeout: 12)
        let countAfterSecond = requestCount()
        XCTAssertEqual(countAfterSecond, countAfterFirst + perRound, "Repeated refresh should fetch again")
    }

    /// 3. Empty feed state: no HeroBanner, Refresh is 1 Up from the filter pill row and works cleanly.
    func testEmptyFeedRefreshReachableAndWorks() {
        launch(mode: "empty")
        waitForIdleRefresh()

        let refresh = app.buttons["home.refresh"]
        let allPill = app.buttons["home.filter.all"]
        let spaceXPill = app.buttons["home.filter.channel.spacex"]
        let nasaPill = app.buttons["home.filter.channel.nasa"]
        let filterPills = [allPill, spaceXPill, nasaPill]
        waitForElement(allPill)

        if !refresh.hasFocus {
            _ = moveFocus(direction: .up, untilFocused: "home.refresh", maxSteps: 6)
        }
        if !refresh.hasFocus {
            _ = moveFocus(direction: .down, untilFocused: "home.refresh", maxSteps: 4)
        }
        XCTAssertTrue(refresh.hasFocus, "Refresh must be reachable on empty feed")

        // Down from Refresh -> directly to filter pill row (no HeroBanner)
        remote.press(.down)
        usleep(250_000)
        XCTAssertTrue(isAnyFocused(filterPills), "On empty feed, Down from Refresh should land directly on filter pills; focused: \(focusedIdentifier() ?? "nil")")

        // Move Left to All Channels pill, then Up -> directly back to Refresh
        for _ in 0..<4 {
            if allPill.hasFocus { break }
            remote.press(.left)
            usleep(200_000)
        }
        XCTAssertTrue(allPill.hasFocus, "Should reach All Channels pill on empty feed")

        remote.press(.up)
        usleep(250_000)
        XCTAssertTrue(refresh.hasFocus, "On empty feed, Up from All Channels pill should land directly on Refresh")

        // Select on Refresh in empty state triggers refresh cleanly
        let before = requestCount()
        remote.press(.select)
        usleep(400_000)
        waitForIdleRefresh(timeout: 8)
        XCTAssertGreaterThan(requestCount(), before, "Refresh on empty feed should fetch channels again")
        XCTAssertTrue(refresh.hasFocus, "Focus should remain on Refresh after empty-feed refresh")
    }

    /// 4. Refresh while initial load is already in progress: pressing Select does not duplicate fetch.
    func testRefreshDuringInitialLoadDoesNotDuplicateFetch() {
        launch(mode: "slowInitialLoad")

        let refresh = app.buttons["home.refresh"]
        waitForElement(refresh, timeout: 6)

        // Focus Refresh while initial load is still running
        if !refresh.hasFocus {
            _ = moveFocus(direction: .down, untilFocused: "home.refresh", maxSteps: 4)
        }
        if !refresh.hasFocus {
            _ = moveFocus(direction: .up, untilFocused: "home.refresh", maxSteps: 4)
        }
        XCTAssertTrue(refresh.hasFocus, "Refresh should be focusable during initial load")
        XCTAssertEqual(refresh.value as? String, "refreshing", "Refresh should show refreshing during initial load")

        // Pressing Select while initial load is in flight must not start a second round
        remote.press(.select)
        usleep(200_000)
        remote.press(.select)

        waitForIdleRefresh(timeout: 20)
        let afterInitial = requestCount()
        XCTAssertGreaterThan(afterInitial, 0)

        // Now run one clean manual refresh to verify one round equals afterInitial (proving initial had no duplicate)
        remote.press(.select)
        let refreshingPred = NSPredicate(format: "value == %@", "refreshing")
        let expRefreshing = XCTNSPredicateExpectation(predicate: refreshingPred, object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [expRefreshing], timeout: 3), .completed)
        waitForIdleRefresh(timeout: 20)
        XCTAssertEqual(requestCount(), afterInitial * 2, "Initial load with extra Select presses must have run exactly 1 round (no duplicate)")
    }

    /// 5. Live and Channels tabs also have working standalone Refresh buttons.
    func testLiveAndChannelsRefreshButtonsWork() {
        launch(mode: "populated")
        waitForIdleRefresh()

        let refresh = app.buttons["home.refresh"]
        if !refresh.hasFocus {
            _ = moveFocus(direction: .up, untilFocused: "home.refresh", maxSteps: 6)
        }
        // Up to Tab Bar (Home)
        remote.press(.up)
        usleep(250_000)

        // Right to Live tab
        remote.press(.right)
        usleep(350_000)
        let liveRefresh = app.buttons["live.refresh"]
        waitForElement(liveRefresh, timeout: 6)
        remote.press(.down)
        usleep(250_000)
        XCTAssertTrue(liveRefresh.hasFocus, "Down from Live tab should land on live.refresh")
        remote.press(.select)
        usleep(400_000)
        XCTAssertTrue(liveRefresh.hasFocus, "live.refresh should remain focused after pressing Select")

        // Back up to Tab Bar -> Right to Channels tab
        remote.press(.up)
        usleep(250_000)
        remote.press(.right)
        usleep(350_000)
        let channelsRefresh = app.buttons["channels.refresh"]
        waitForElement(channelsRefresh, timeout: 6)
        remote.press(.down)
        usleep(250_000)
        _ = moveFocus(direction: .right, untilFocused: "channels.refresh", maxSteps: 5)
        XCTAssertTrue(channelsRefresh.hasFocus, "Should be able to reach channels.refresh in Channels top row")
        remote.press(.select)
        usleep(400_000)
        XCTAssertTrue(channelsRefresh.hasFocus, "channels.refresh should remain focused after pressing Select")
    }
}
