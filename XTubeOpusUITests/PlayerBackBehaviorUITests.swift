import XCTest

@MainActor
final class PlayerBackBehaviorUITests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    // MARK: - Helpers

    private func launchPlayback() {
        app.launchArguments = ["-uiTestMode", "playback"]
        app.launch()
        let refresh = app.buttons["home.refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 10), "Home refresh button should appear")
        let pred = NSPredicate(format: "value == %@", "idle")
        let exp = XCTNSPredicateExpectation(predicate: pred, object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [exp], timeout: 10), .completed, "Initial load should finish")
    }

    private func moveFocus(direction: XCUIRemote.Button, untilFocused element: XCUIElement, maxSteps: Int = 10) -> Bool {
        for _ in 0..<maxSteps {
            if element.hasFocus { return true }
            remote.press(direction)
            usleep(220_000)
        }
        return element.hasFocus
    }

    private func focusHomeRefresh() {
        let refresh = app.buttons["home.refresh"]
        if !refresh.hasFocus { _ = moveFocus(direction: .up, untilFocused: refresh, maxSteps: 6) }
        if !refresh.hasFocus { _ = moveFocus(direction: .down, untilFocused: refresh, maxSteps: 4) }
        XCTAssertTrue(refresh.hasFocus, "Expected home.refresh focused")
    }

    private func focusHeroWatch() -> XCUIElement {
        let watch = app.buttons["home.hero.watch"]
        XCTAssertTrue(watch.waitForExistence(timeout: 8))
        focusHomeRefresh()
        remote.press(.down)
        usleep(250_000)
        _ = moveFocus(direction: .left, untilFocused: watch, maxSteps: 4)
        XCTAssertTrue(watch.hasFocus, "Expected home.hero.watch focused")
        return watch
    }

    private var playerContainer: XCUIElement { app.otherElements["player.container"] }
    private var mediaControls: XCUIElement { app.otherElements["Media Controls"] }
    private var audioSettingsCell: XCUIElement { app.cells["AVAudibleSettings"] }
    private var elapsedTimeLabel: XCUIElement { app.otherElements["AXElapsedTime"] }

    private func waitForOverlayVisible(timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let shown = mediaControls.waitForExistence(timeout: timeout) || audioSettingsCell.exists
        XCTAssertTrue(shown, "Expected AVPlayerViewController transport/info overlay to be visible", file: file, line: line)
    }

    private func waitForOverlayHidden(timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let hiddenPred = NSPredicate(format: "exists == false")
        let exp1 = XCTNSPredicateExpectation(predicate: hiddenPred, object: mediaControls)
        let exp2 = XCTNSPredicateExpectation(predicate: hiddenPred, object: audioSettingsCell)
        let result = XCTWaiter.wait(for: [exp1, exp2], timeout: timeout)
        XCTAssertEqual(result, .completed, "Expected transport/info overlay to be hidden", file: file, line: line)
    }

    private func waitForPlayerExited(timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let exited = NSPredicate(format: "exists == false")
        let exp = XCTNSPredicateExpectation(predicate: exited, object: playerContainer)
        XCTAssertEqual(XCTWaiter.wait(for: [exp], timeout: timeout), .completed, "Expected player to dismiss", file: file, line: line)
    }

    private func parseSeconds(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    private func saveScreenshot(named fileName: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = fileName
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Tests

    /// 1. Regular video launched from a grid tile:
    ///    - Directional Right opens the transport overlay without pausing
    ///    - First Back hides the overlay while playback continues full screen (verified via elapsed time advancing)
    ///    - Back when overlay is hidden exits the player and restores focus to the exact launching tile.
    func testRegularVideoOverlayBackHidesContinuesPlayingThenExitsToLaunchingTile() {
        launchPlayback()
        _ = focusHeroWatch()

        // Navigate down past the channel filter row to the first video card tile in the grid
        let firstCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video.card.post:")).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 8), "Expected a video card tile on Home")
        let cardID = firstCard.identifier
        let launchingTile = app.buttons[cardID]
        XCTAssertTrue(moveFocus(direction: .down, untilFocused: launchingTile, maxSteps: 6), "Should focus launching video tile \(cardID)")

        // Launch playback from the tile
        remote.press(.select)
        XCTAssertTrue(playerContainer.waitForExistence(timeout: 8), "Player should open")
        sleep(2)

        // Reveal transport overlay without pausing via Right
        remote.press(.right)
        waitForOverlayVisible()
        let beforeText = elapsedTimeLabel.exists ? elapsedTimeLabel.label : "00:00"
        let beforeSec = parseSeconds(beforeText) ?? 0
        saveScreenshot(named: "overlay-shown.png")

        // First Back (Menu) press: hides overlay and keeps player open
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Player must remain open after first Back press")
        saveScreenshot(named: "overlay-hidden.png")

        // Let video continue playing full screen, then verify elapsed time advanced
        sleep(3)
        remote.press(.right)
        waitForOverlayVisible()
        let afterText = elapsedTimeLabel.exists ? elapsedTimeLabel.label : "00:00"
        let afterSec = parseSeconds(afterText) ?? 0
        XCTAssertGreaterThan(afterSec, beforeSec, "Playback must continue while overlay is hidden (before: \(beforeText), after: \(afterText))")

        // Hide overlay again, then Back once more to exit
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Player must remain open after hiding overlay again")

        remote.press(.menu)
        waitForPlayerExited()
        usleep(350_000)
        let matchingTiles = app.buttons.matching(identifier: cardID).allElementsBoundByIndex
        XCTAssertTrue(matchingTiles.contains(where: \.hasFocus), "Focus must return to the launching tile \(cardID) after exiting player")
    }

    /// 2. Live stream from the Live tab:
    ///    - First Back hides the transport/info overlay without leaving the stream
    ///    - Second Back exits and returns focus to the Live tile.
    func testLiveStreamOverlayAndBackBehavior() {
        launchPlayback()
        focusHomeRefresh()

        // Up to Tab Bar (Home), Right to Live tab
        remote.press(.up)
        usleep(250_000)
        remote.press(.right)
        usleep(350_000)

        let liveCard = app.buttons["video.card.broadcast:1liveuitest"]
        XCTAssertTrue(liveCard.waitForExistence(timeout: 8), "Expected Live Now broadcast tile on Live tab")
        XCTAssertTrue(moveFocus(direction: .down, untilFocused: liveCard, maxSteps: 6), "Should focus Live Now tile")

        // Launch live broadcast
        remote.press(.select)
        XCTAssertTrue(playerContainer.waitForExistence(timeout: 8), "Live player should open")
        sleep(2)

        // Show overlay via Select
        remote.press(.select)
        waitForOverlayVisible()

        // First Back hides overlay; stream stays open
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Live stream must remain open after first Back press")

        // Second Back exits live stream and restores focus to liveCard
        remote.press(.menu)
        waitForPlayerExited()
        usleep(350_000)
        XCTAssertTrue(liveCard.hasFocus, "Focus must return to the Live Now tile after exiting")
    }

    /// 3. Paused video & Play/Pause overlay trigger:
    ///    - Play/Pause pauses video and opens overlay
    ///    - First Back hides overlay without exiting (video remains paused in player)
    ///    - Second Back exits cleanly while paused and restores focus.
    func testPausedVideoAndPlayPauseOverlay() {
        launchPlayback()
        let watch = focusHeroWatch()

        remote.press(.select)
        XCTAssertTrue(playerContainer.waitForExistence(timeout: 8))
        sleep(2)

        // Pause with Play/Pause -> overlay appears
        remote.press(.playPause)
        waitForOverlayVisible()

        // First Back hides overlay while paused; player stays open
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Paused player must stay open after first Back press")

        // Second Back while paused & overlay hidden exits player cleanly
        remote.press(.menu)
        waitForPlayerExited()
        usleep(350_000)
        XCTAssertTrue(watch.hasFocus, "Focus must return to home.hero.watch after exiting paused playback")
    }

    /// 4. Overlay opened by Select, Up (action bar), Right (directional scrub), and Play/Pause with repeated toggling:
    ///    - Nothing stays stuck on screen, and Back only exits when overlay is already hidden.
    func testSelectUpRightPlayPauseAndRepeatedOverlayToggling() {
        launchPlayback()
        let watch = focusHeroWatch()

        remote.press(.select)
        XCTAssertTrue(playerContainer.waitForExistence(timeout: 8))
        sleep(2)

        // Trigger 1: Select (tap/click) -> Back hides overlay
        remote.press(.select)
        waitForOverlayVisible()
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Player must stay open after Select -> Back")

        // Resume playback with Play/Pause
        remote.press(.playPause)
        sleep(1)
        if mediaControls.exists || audioSettingsCell.exists {
            remote.press(.menu)
            waitForOverlayHidden()
        }
        XCTAssertTrue(playerContainer.exists, "Player must stay open after resuming")

        // Trigger 2: Up (opens transport + focuses action buttons) -> native Back dismisses focus then overlay without exiting
        remote.press(.up)
        waitForOverlayVisible()
        remote.press(.menu)
        usleep(400_000)
        XCTAssertTrue(playerContainer.exists, "Player must stay open after Up -> Back #1")
        if mediaControls.exists || audioSettingsCell.exists {
            remote.press(.menu)
            waitForOverlayHidden()
        }
        XCTAssertTrue(playerContainer.exists, "Player must stay open after hiding Up overlay")

        // Trigger 3: Repeated toggling via Right -> Back (3 rounds)
        for round in 1...3 {
            remote.press(.right)
            waitForOverlayVisible()
            remote.press(.menu)
            waitForOverlayHidden()
            XCTAssertTrue(playerContainer.exists, "Player must stay open on Right -> Back round \(round)")
        }

        // Trigger 4: Play/Pause -> Back hides overlay
        remote.press(.playPause)
        waitForOverlayVisible()
        remote.press(.menu)
        waitForOverlayHidden()
        XCTAssertTrue(playerContainer.exists, "Player must stay open after Play/Pause -> Back")

        // Overlay is now hidden -> Back exits cleanly
        remote.press(.menu)
        waitForPlayerExited()
        usleep(350_000)
        XCTAssertTrue(watch.hasFocus, "Focus must return to home.hero.watch after exiting")
    }
}
