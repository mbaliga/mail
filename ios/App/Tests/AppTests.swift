import MailKit
import UIKit
import XCTest
@testable import YouveGotMail

final class AppTests: XCTestCase {
    func testThePasswordLivesInTheKeychainAndAnOldInstallationsDoesNotStay() throws {
        let keys = Keychain(), id = "test.\(UUID().uuidString)", old = "test.\(UUID().uuidString)"
        XCTAssertNil(try keys.get(id))
        try keys.put(id, "first")
        try keys.put(id, "s3cret")
        try keys.put(old, "left behind")
        XCTAssertEqual(try keys.get(id), "s3cret")
        keys.keepOnly([id])
        XCTAssertNil(try keys.get(old))
        XCTAssertEqual(try keys.get(id), "s3cret")
        try keys.remove(id)
        XCTAssertNil(try keys.get(id))
        try keys.remove(id)
    }

    func testTheAppsOwnFontsIconsAndPolicyAreInIt() throws {
        for f in ["HyleGroteskClassicRegular", "HyleGroteskClassicMedium", "HyleGroteskClassicBold"] { XCTAssertNotNil(UIFont(name: f, size: 17), f) }
        let icons = ["arrowLeft", "menu", "search", "settings", "pencil", "archive", "trash", "inbox", "mail", "star", "starFilled", "reply", "replyAll", "forward", "paperclip", "close", "chevronDown", "outbox", "sent", "drafts", "all", "alert", "folder", "person", "plus", "lock"]
        for i in icons { XCTAssertNotNil(UIImage(named: i), i) }
        let policy = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "privacy-policy", withExtension: "txt")), encoding: .utf8)
        XCTAssertTrue(policy.contains("Keychain") && !policy.contains("Ubuntu"))
        XCTAssertNotNil(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    }
}
