import XCTest

/// Drives the REAL keyboard extension in the simulator (not a host-app copy) and proves
/// the candidate + phrase bars are fully visible above the Q row. CI enables the keyboard
/// through Settings first. Simulator only: this is not a device test.
@MainActor final class KeyboardBarTests: XCTestCase {
    // Standard size, the default on a fresh install.
    private let candidateHeight: CGFloat = 42
    private let phraseHeight: CGFloat = 40
    private let epsilon: CGFloat = 0.5

    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-hierarchy"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func enableKeyboard() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()

        func tapSetting(_ label: String) throws {
            // Tap the row (cell), not the page title: on General > Keyboard the
            // title is also "Keyboards", and tapping it goes nowhere, so
            // "Add New Keyboard" never appears.
            let cell = settings.cells.containing(.staticText, identifier: label).firstMatch
            let item = settings.staticTexts[label].firstMatch
            for _ in 0..<5 {
                if cell.exists || item.waitForExistence(timeout: 3) { break }
                settings.swipeUp()
            }
            if cell.exists { cell.tap(); return }
            try XCTUnwrap(item.exists ? item : nil, "Settings item missing: \(label)").tap()
        }

        try tapSetting("General")
        try tapSetting("Keyboard")
        try tapSetting("Keyboards")
        let keyboard = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'TemkarKeys'")).firstMatch
        if !keyboard.waitForExistence(timeout: 3) {
            let add = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Add New Keyboard'")).firstMatch
            try XCTUnwrap(add.waitForExistence(timeout: 10) ? add : nil, "Add New Keyboard missing").tap()
            try XCTUnwrap(keyboard.waitForExistence(timeout: 10) ? keyboard : nil, "TemkarKeys not available in Settings").tap()
            try XCTUnwrap(add.waitForExistence(timeout: 10) ? add : nil, "Keyboard list did not return")
        }
        settings.terminate()
    }

    private func openKeyboard() throws {
        try enableKeyboard()
        app = XCUIApplication()
        app.launchArguments = ["-kbTest"]
        app.launch()
        let field = app.textFields["kbTestField"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "test field missing")
        field.tap()
        for _ in 0..<6 {
            if element("candidate-bar").waitForExistence(timeout: 5) { return }
            let next = app.buttons["Next keyboard"].firstMatch
            if next.exists { next.tap() } else { field.tap() }
        }
        attach("keyboard-not-shown")
        XCTFail("TemkarKeys keyboard did not appear")
        throw XCTSkip("no keyboard")
    }

    private func firstPhrase() -> XCUIElement {
        element("phrase-bar").buttons.firstMatch
    }

    private func assertBars(_ state: String, keysShown: Bool = true) {
        let root = element("temkar-keyboard")
        let words = element("candidate-bar")
        let phrases = element("phrase-bar")
        let q = app.buttons.matching(identifier: "q").firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 10), "\(state): candidate bar missing")
        XCTAssertTrue(phrases.waitForExistence(timeout: 10), "\(state): phrase bar missing")
        XCTAssertTrue(firstPhrase().waitForExistence(timeout: 10), "\(state): no phrase shown")
        attach(state)
        let frames = "\(state): keyboard=\(root.frame) words=\(words.frame) phrases=\(phrases.frame) "
            + "firstPhrase=\(firstPhrase().frame) q=\(q.exists ? "\(q.frame)" : "hidden")"
        print("KBFRAMES " + frames)

        XCTAssertGreaterThanOrEqual(words.frame.height, candidateHeight - epsilon, "candidate bar squeezed. \(frames)")
        XCTAssertGreaterThanOrEqual(phrases.frame.height, phraseHeight - epsilon, "phrase bar squeezed. \(frames)")
        for (name, bar) in [("candidate", words), ("phrase", phrases)] {
            XCTAssertGreaterThanOrEqual(bar.frame.minY, root.frame.minY - epsilon, "\(name) above keyboard. \(frames)")
            XCTAssertLessThanOrEqual(bar.frame.maxY, root.frame.maxY + epsilon, "\(name) below keyboard. \(frames)")
        }
        XCTAssertLessThanOrEqual(words.frame.maxY, phrases.frame.minY + epsilon, "bars overlap. \(frames)")
        XCTAssertTrue(words.buttons.firstMatch.isHittable, "candidate not hittable. \(frames)")
        XCTAssertTrue(firstPhrase().isHittable, "phrase not hittable. \(frames)")
        XCTAssertLessThanOrEqual(firstPhrase().frame.maxY, phrases.frame.maxY + epsilon, "phrase clipped. \(frames)")
        if keysShown {
            XCTAssertTrue(q.isHittable, "Q not hittable. \(frames)")
            XCTAssertLessThanOrEqual(phrases.frame.maxY, q.frame.minY + epsilon, "bar overlaps Q row. \(frames)")
            XCTAssertLessThanOrEqual(q.frame.maxY, root.frame.maxY + epsilon, "Q outside keyboard. \(frames)")
            let space = app.buttons.matching(identifier: "space").firstMatch
            XCTAssertLessThanOrEqual(space.frame.maxY, root.frame.maxY + epsilon, "bottom row cut off. \(frames)")
        } else {
            XCTAssertTrue(q.exists && q.isHittable, "keys hidden in phrase list. \(frames)")
        }
    }

    private func setPhraseList() {
        element("candidate-menu").tap()
        let item = app.buttons["Phrase list"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Phrase list menu item missing")
        item.tap()
        sleep(1)
    }

    func testBarsInEmptyTypingAndPhraseListStates() throws {
        XCUIDevice.shared.orientation = .portrait
        try openKeyboard()
        sleep(2)
        assertBars("a-empty-field")

        for key in ["h", "e"] { app.buttons.matching(identifier: key).allElementsBoundByIndex.last?.tap() }
        sleep(2)
        assertBars("b-typing")

        setPhraseList()
        assertBars("c-phrase-list", keysShown: true) // keys must stay visible below the list
        setPhraseList()
        assertBars("d-phrase-list-closed")
    }

    func testBarsInLandscape() throws {
        try openKeyboard()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        sleep(3)
        assertBars("e-landscape-empty-field")
    }
}
