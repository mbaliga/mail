import UIKit
import XCTest

/// The app on a screen, from the first run to a message sent, against the test mail server on the same machine
/// (scripts/dovecot-test-server.sh, seeded by scripts/seed-test-mail.py), over TLS.
@MainActor
final class MailOnScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    /// Kept with the test's results, to be looked at by a person.
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let kept = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        kept.name = name
        kept.lifetime = .keepAlways
        add(kept)
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @discardableResult
    private func wait(_ e: XCUIElement, _ seconds: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !e.waitForExistence(timeout: seconds) {
            let words = app.staticTexts.allElementsBoundByIndex.prefix(40).map { $0.label }
            let buttons = app.buttons.allElementsBoundByIndex.prefix(40).map { "\($0.identifier) '\($0.label.prefix(40))'\($0.isEnabled ? "" : " (off)")" }
            XCTFail("\(e) never came. On the page: \(words); to press: \(buttons)".replacingOccurrences(of: "\n", with: " "), file: file, line: line)
        }
        return e
    }
    /// What was typed reaches the page a moment after the typing is done.
    private func soon(_ so: () -> Bool) -> Bool {
        for _ in 0..<20 {
            if so() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return so()
    }
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) { wait(element(id), file: file, line: line).tap() }
    /// The page's one action. It moves with the keyboard and waits for what was typed: pressed once it is still and on.
    private func press(file: StaticString = #filePath, line: UInt = #line) {
        let b = wait(element("primary"), file: file, line: line)
        XCTAssertTrue(soon { b.isEnabled }, "the action stayed off", file: file, line: line)
        var last = CGRect.null
        XCTAssertTrue(soon {
            let now = b.frame
            defer { last = now }
            return now == last
        }, "the action kept moving", file: file, line: line)
        b.tap()
    }
    private func type(_ id: String, _ text: String, secret: Bool = false) {
        let f = wait(secret ? app.secureTextFields[id].firstMatch : app.textFields[id].firstMatch)
        // What is under the bar, the foot or the keyboard cannot be pressed: a person would move the page first.
        for _ in 0..<8 {
            let below = [element("primary"), app.keyboards.firstMatch].filter { $0.exists }.map { $0.frame.minY - 20 }.min() ?? app.frame.maxY
            let above = element("back").exists ? element("back").frame.maxY : 0
            let up = f.frame.maxY > below
            if !up, f.frame.minY >= above { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.42 : 0.24))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.24 : 0.42)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        // At the far end, so that the cursor is after what is there. A long line starts out showing its beginning, so
        // what is left of it is gone after once more.
        let end = f.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
        end.tap()
        for _ in 0..<4 {
            guard !secret, let had = f.value as? String, !had.isEmpty, had != f.placeholderValue else { break }
            f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: had.count))
            end.tap()
        }
        f.typeText(text)
    }
    private func row(_ words: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'message' AND label CONTAINS %@", words)).firstMatch }
    private func says(_ words: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }

    func testFromTheFirstRunToAMessageSent() throws {
        app = XCUIApplication()
        app.launch()
        wait(element("addAccount"))
        picture("1-first-run")
        tap("addAccount")

        // A provider that cannot work says so before a password is asked for.
        type("email", "someone@outlook.com")
        press()
        wait(element("unavailable"))
        XCTAssertFalse(app.secureTextFields["password"].exists)
        press()

        type("email", "ada@example.test")
        type("name", "Ada")
        picture("2-add-account")
        press()
        wait(says("find mail servers for example.test"))
        type("password", "wrong", secret: true)
        type("imapHost", "localhost")
        type("imapPort", "10993")
        type("smtpHost", "localhost")
        type("smtpPort", "10465")
        press()
        wait(says("accept that sign-in"))
        XCTAssertFalse(says("wrong").exists)
        picture("3-refused")
        type("password", "correct horse", secret: true)
        press()

        // The system may offer to save what was typed; that is between it and the person.
        for home in [app!, XCUIApplication(bundleIdentifier: "com.apple.springboard")] where home.buttons["Not Now"].waitForExistence(timeout: 3) { home.buttons["Not Now"].tap() }

        // The inbox.
        wait(row("Priya Raman. Hello from the test server"), 40)
        wait(says("new mail"))
        picture("4-inbox")

        // A message: its text, its pictures held back, its links and scripts harmless.
        row("Priya Raman. Hello from the test server").tap()
        wait(app.webViews.staticTexts["Thursday"])
        XCTAssertFalse(app.webViews.staticTexts["scripts ran"].exists)
        wait(element("pictures"))
        picture("5-message")

        // An answer, held back for the time it can be undone, then sent.
        tap("reply")
        let text = wait(app.textViews["text"])
        XCTAssertTrue((text.value as? String ?? "").contains("Priya Raman wrote:"))
        // The cursor waits above what is being answered.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { text.tap() }
        text.typeText("Thursday it is. ")
        XCTAssertTrue(soon { (text.value as? String ?? "").hasPrefix("Thursday it is. ") }, text.value as? String ?? "")
        picture("6-reply")
        type("to", "ada@example.test")
        press()
        wait(says("Sending"))
        picture("7-sending")
        if app.buttons["back"].exists { tap("back") }
        // Ten seconds to change one's mind, then it goes; the test server puts it into this same mailbox.
        Thread.sleep(forTimeInterval: 13)
        tap("status")
        wait(row("Ada. Re: Hello from the test server"), 60)

        // Archive, and undo.
        row("Notes from Tuesday").swipeRight()
        // The one the swipe shows, not the open message's own on an iPad.
        let swiped = app.collectionViews.buttons["Archive"].firstMatch
        if swiped.waitForExistence(timeout: 2) { swiped.tap() }
        wait(says("Archived"))
        XCTAssertTrue(row("Notes from Tuesday").waitForNonExistence(timeout: 5))
        picture("8-archived")
        tap("undo")
        wait(row("Notes from Tuesday"))

        // Search.
        tap("search")
        type("words", "from:tomas")
        wait(row("Notes from Tuesday"))
        // The list follows each letter, so what "f" alone found takes a moment to go.
        XCTAssertTrue(soon { !(self.row("Hello from the test server").exists && self.row("Hello from the test server").isHittable && UIDevice.current.userInterfaceIdiom == .phone) })
        picture("9-search")
        tap("back")
        tap("settings")
        wait(element("Add an account"))
        picture("10-settings")

        // Closed and opened again, it still has everything.
        app.terminate()
        app.launch()
        wait(row("Hello from the test server"))
    }
}
