import UIKit
import XCTest

/// The app on a screen, from the first run to a message sent, against the test mail server on the same machine
/// (scripts/dovecot-test-server.sh, seeded by scripts/seed-test-mail.py), over TLS.
@MainActor
final class MailOnScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    /// Pictures go where the workflow asks for them (TEST_RUNNER_SHOTS), to be looked at by a person.
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCUIScreen.main.screenshot()
        let kept = XCTAttachment(screenshot: shot)
        kept.name = name
        kept.lifetime = .keepAlways
        add(kept)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] { try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")-\(name).png")) }
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @discardableResult
    private func wait(_ e: XCUIElement, _ seconds: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(e.waitForExistence(timeout: seconds), "\(e) never came", file: file, line: line)
        return e
    }
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) { wait(element(id), file: file, line: line).tap() }
    private func type(_ id: String, _ text: String, secret: Bool = false) {
        let f = wait(secret ? app.secureTextFields[id].firstMatch : app.textFields[id].firstMatch)
        // A coordinate is pressed wherever it is, so the page has to be brought to it first.
        for i in 0..<8 where !f.isHittable { if i < 3 { app.swipeUp() } else { app.swipeDown() } }
        // At the far end, so that the cursor is after what is there.
        f.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        if !secret, let had = f.value as? String, !had.isEmpty, had != f.placeholderValue { f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: had.count)) }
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
        tap("primary")
        wait(element("unavailable"))
        XCTAssertFalse(app.secureTextFields["password"].exists)
        tap("primary")

        type("email", "ada@example.test")
        type("name", "Ada")
        picture("2-add-account")
        tap("primary")
        wait(says("find mail servers for example.test"))
        type("password", "wrong", secret: true)
        type("imapHost", "localhost")
        type("imapPort", "10993")
        type("smtpHost", "localhost")
        type("smtpPort", "10465")
        tap("primary")
        wait(says("accept that sign-in"))
        XCTAssertFalse(says("wrong").exists)
        picture("3-refused")
        type("password", "correct horse", secret: true)
        tap("primary")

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
        XCTAssertTrue((text.value as? String ?? "").hasPrefix("Thursday it is. "), text.value as? String ?? "")
        picture("6-reply")
        type("to", "ada@example.test")
        tap("primary")
        wait(says("Sending"))
        picture("7-sending")
        if app.buttons["back"].exists { tap("back") }
        // Ten seconds to change one's mind, then it goes; the test server puts it into this same mailbox.
        Thread.sleep(forTimeInterval: 13)
        tap("status")
        wait(row("Ada. Re: Hello from the test server"), 60)

        // Archive, and undo.
        row("Notes from Tuesday").swipeRight()
        if app.buttons["Archive"].firstMatch.waitForExistence(timeout: 2) { app.buttons["Archive"].firstMatch.tap() }
        wait(says("Archived"))
        XCTAssertTrue(row("Notes from Tuesday").waitForNonExistence(timeout: 5))
        picture("8-archived")
        tap("undo")
        wait(row("Notes from Tuesday"))

        // Search.
        tap("search")
        type("words", "from:tomas")
        wait(row("Notes from Tuesday"))
        XCTAssertFalse(row("Hello from the test server").exists && row("Hello from the test server").isHittable && UIDevice.current.userInterfaceIdiom == .phone)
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
