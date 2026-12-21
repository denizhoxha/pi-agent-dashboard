import XCTest

/// Drives the real app (demo mode, no server) through a streaming reply and checks what a
/// person would see at each moment. Run by `ios/ops/05-release.sh` on iPhone and iPad.
final class StreamingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiOpen", "demo-dark-mode"]
        app.launch()
    }

    private func texts(containing s: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", s))
    }

    private var composer: XCUIElement { app.textViews["composer"] }

    private func send(_ message: String) {
        let field = composer
        XCTAssertTrue(field.waitForExistence(timeout: 10), "composer")
        field.tap()
        field.typeText(message)
        app.buttons["send"].tap()
    }

    /// The reply thinks, reads a file, thinks again and answers. At no moment may a thought be
    /// on screen twice (the bug from 1.0.4/1.0.5), and the finished turn must read: question,
    /// Worked card, answer.
    func testStreamingReplyShowsEachThoughtOnceAndEndsWithTheAnswer() {
        send("Tell me about this project")
        let firstThought = "The user wants"
        let secondThought = "nothing really runs"
        XCTAssertTrue(texts(containing: firstThought).firstMatch.waitForExistence(timeout: 10), "first thought streams")
        XCTAssertEqual(texts(containing: firstThought).count, 1, "thought shown twice while streaming")

        // Sample the screen while it streams.
        let deadline = Date().addingTimeInterval(15)
        var sawWorked = false
        while Date() < deadline {
            XCTAssertLessThanOrEqual(texts(containing: firstThought).count, 1, "first thought duplicated")
            XCTAssertLessThanOrEqual(texts(containing: secondThought).count, 1, "second thought duplicated")
            XCTAssertLessThanOrEqual(app.staticTexts.matching(identifier: "chat-thinking").count, 1,
                                     "'Thinking…' shown twice")
            if app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Worked' OR label BEGINSWITH 'Working'")).count > 0 {
                sawWorked = true
            }
            if texts(containing: "so nothing really ran").count > 0, app.buttons["send"].exists,
               app.staticTexts["Tell me about this project"].exists, !app.buttons["Stop"].exists { break }
            usleep(150_000)
        }
        XCTAssertTrue(sawWorked, "the read step was grouped into a Worked card")
        XCTAssertTrue(texts(containing: "so nothing really ran").firstMatch.waitForExistence(timeout: 10), "answer shown")
        XCTAssertEqual(texts(containing: "so nothing really ran").count, 1, "answer shown once")
        XCTAssertLessThanOrEqual(texts(containing: firstThought).count, 1)
        XCTAssertLessThanOrEqual(texts(containing: secondThought).count, 1)
        XCTAssertTrue(composer.exists, "composer still there")
    }

    /// View options: the preview follows the switches.
    func testViewOptionsPreviewFollowsReasoningSwitch() {
        app.buttons["More"].firstMatch.tap()
        app.buttons["View options…"].tap()
        let preview = app.otherElements["Preview of the chat with these options"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let thought = preview.buttons.matching(identifier: "thought-toggle")
        XCTAssertGreaterThan(thought.count, 0, "demo shows reasoning (folded) in the preview")
        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Reasoning blocks'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(thought.count, 0, "turning reasoning off hides it in the preview")
    }

    /// Send: the WHOLE message goes, the field clears and keeps focus for the next one.
    /// (Hardware Return is covered by ComposerTextViewTests: XCUITest can't send hardware keys.)
    func testSendSendsWholeMessageClearsAndKeepsFocus() {
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        composer.tap()
        composer.typeText("Ship the whole sentence please")
        app.buttons["send"].tap()
        XCTAssertTrue(app.staticTexts["Ship the whole sentence please"].waitForExistence(timeout: 5),
                      "the full message was sent")
        XCTAssertEqual((composer.value as? String) ?? "", "", "field cleared after sending")
        XCTAssertTrue(composer.hasKeyboardFocusValue, "field keeps focus")
        composer.typeText("next")
        XCTAssertEqual(composer.value as? String, "next", "typing continues without tapping the field")
    }

    /// A long thought streams in a box of fixed height (the chat doesn't keep moving), folds by
    /// itself when done, and the finished turn leaves the answer on screen (no blank view).
    func testLiveThoughtIsCappedFoldsWhenDoneAndAnswerStaysOnScreen() {
        send("Tell me about this project")
        let body = app.descendants(matching: .any)["thought-body"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 10), "live thought is shown while it streams")
        var tallest: CGFloat = 0
        let deadline = Date().addingTimeInterval(25)
        let answer = texts(containing: "so nothing really ran").firstMatch
        while Date() < deadline, !(answer.exists && !app.buttons["Stop"].exists) {
            // One atomic read: the thought may fold between "exists" and "frame".
            if let snap = try? body.snapshot() { tallest = max(tallest, snap.frame.height) }
            usleep(120_000)
        }
        XCTAssertGreaterThan(tallest, 40, "the thought was visible")
        XCTAssertLessThanOrEqual(tallest, 140, "the live thought box keeps its height (was \(tallest))")
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["thought-body"].exists, "the thought folded when it was complete")
        XCTAssertTrue(answer.exists, "answer shown")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.intersects(answer.frame) && answer.isHittable, "the answer is on screen, not scrolled away")

        // Opening a finished thought by hand shows it, and it stays open.
        let toggles = app.buttons.matching(identifier: "thought-toggle")
        toggles.element(boundBy: toggles.count - 1).tap()
        XCTAssertTrue(app.descendants(matching: .any)["thought-body"].waitForExistence(timeout: 2))
    }

    /// Thoughts of finished turns start folded.
    func testFinishedThoughtsStartFolded() {
        XCTAssertTrue(app.buttons["thought-toggle"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["thought-body"].exists)
    }


    /// The token pill under the title sits on a solid band: chat text scrolled beneath it is
    /// covered, never drawn through it (seen in the 1.0.6 store screenshots).
    func testTokenStripCoversTextScrolledUnderIt() {
        let strip = app.descendants(matching: .any)["token-stats"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        sleep(1)
        let band = strip.frame
        let underneath = app.staticTexts.allElementsBoundByIndex.filter { el in
            guard let snap = try? el.snapshot(), snap.identifier != "token-stats" else { return false }
            // Text centred under the band (half-hidden rows at its edge are normal scrolling).
            return band.contains(CGPoint(x: snap.frame.midX, y: snap.frame.midY))
        }
        for el in underneath {
            XCTAssertFalse(el.isHittable, "'\(el.label)' shows through the token strip")
        }
    }


    /// "Remove from sidebar" really removes a folder that still has live sessions, and
    /// Filter ▸ Hidden folders brings it back.
    func testRemoveFolderFromSidebarAndShowItAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiResetHidden"]
        app.launch()
        let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'api-server'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        let actions = app.buttons.matching(identifier: "Folder actions")
        actions.element(boundBy: actions.count - 1).tap()   // api-server is the last folder
        app.buttons["Remove from sidebar"].tap()
        XCTAssertTrue(header.waitForNonExistence(timeout: 3), "folder removed although it has a live session")

        app.buttons["Filter"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hidden folders'")).firstMatch.tap()
        app.buttons["api-server"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 3), "folder shown again")
    }


    /// "New session here" goes straight to the session page, which shows the start-up and then
    /// becomes the session — no second tap.
    func testNewSessionHereOpensTheSessionPageAtOnce() {
        let app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiResetHidden", "-PiDemoSpawnDelay", "9000"]
        app.launch()
        let actions = app.buttons.matching(identifier: "Folder actions")
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 10))
        actions.element(boundBy: actions.count - 1).tap()
        app.buttons["New session here"].tap()
        let starting = app.descendants(matching: .any)["starting-page"].firstMatch
        XCTAssertTrue(starting.waitForExistence(timeout: 4), "the session page opens right away, showing start-up")
        XCTAssertFalse(app.buttons["Folder actions"].isHittable, "we left the list")
        XCTAssertTrue(app.staticTexts["Ready for your first task"].waitForExistence(timeout: 15),
                      "it becomes the session by itself")
        XCTAssertTrue(app.textViews["composer"].exists)
        app.buttons["Explain what this project does"].tap()
        XCTAssertEqual(app.textViews["composer"].value as? String, "Explain what this project does")
    }


    /// A start the dashboard gave up on: the page says why and offers recovery.
    func testFailedStartShowsWhyAndOffersMoreTime() {
        let app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiResetHidden", "-PiDemoSpawnDelay", "1500", "-PiDemoSpawnFail"]
        app.launch()
        let actions = app.buttons.matching(identifier: "Folder actions")
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 10))
        actions.element(boundBy: actions.count - 1).tap()
        app.buttons["New session here"].tap()
        XCTAssertTrue(app.staticTexts["Couldn't start the session"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["retry-more-time"].exists, "offers more time when the dashboard waited 30 s")
        XCTAssertTrue(app.buttons["Try again"].exists)
        XCTAssertTrue(app.buttons["Back"].isHittable, "no toast covering the page")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'pi started in'")).count, 1,
                       "the reason is shown once")
    }

    private func newSessionInLastFolder(_ app: XCUIApplication) {
        let actions = app.buttons.matching(identifier: "Folder actions")
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 10))
        actions.element(boundBy: actions.count - 1).tap()
        app.buttons["New session here"].tap()
    }

    /// A project with a setup script you haven't allowed: the app shows the script, runs it
    /// once allowed (with its output live), then starts the session by itself.
    func testNewSessionAsksToRunTheProjectSetupThenStarts() {
        let app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiResetHidden", "-PiDemoSetup", "approve"]
        app.launch()
        newSessionInLastFolder(app)
        XCTAssertTrue(app.buttons["setup-allow"].waitForExistence(timeout: 6), "asks before running the script")
        XCTAssertTrue(app.staticTexts["setup-command"].label.contains("pnpm install"), "shows what it will run")
        XCTAssertTrue(app.buttons["setup-skip"].exists)
        app.buttons["setup-allow"].tap()
        let output = app.staticTexts["setup-output"]
        XCTAssertTrue(output.waitForExistence(timeout: 6), "shows the setup's output while it runs")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Setting up'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Ready for your first task"].waitForExistence(timeout: 20),
                      "the session starts by itself after the setup")
    }

    /// A setup that fails says why and still lets you start the session.
    func testFailedProjectSetupShowsWhyAndCanStartAnyway() {
        let app = XCUIApplication()
        app.launchArguments = ["-PiDemo", "-PiResetHidden", "-PiDemoSetup", "fail"]
        app.launch()
        newSessionInLastFolder(app)
        XCTAssertTrue(app.staticTexts["Project setup failed"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["setup-output"].label.contains("commander.version"), "shows the error output")
        XCTAssertTrue(app.buttons["Try setup again"].exists)
        app.buttons["setup-start-anyway"].tap()
        XCTAssertTrue(app.staticTexts["Ready for your first task"].waitForExistence(timeout: 15))
    }

}

private extension XCUIElement {
    var hasKeyboardFocusValue: Bool { (value(forKey: "hasKeyboardFocus") as? Bool) ?? false }
}
