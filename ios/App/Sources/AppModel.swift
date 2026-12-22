import Foundation
import MailKit
import Observation
import UIKit

/// What the pages share: the accounts, going from page to page, acting with undo, and talking to the servers.
@MainActor @Observable
final class AppModel {
    enum Page: Hashable { case setup(again: String?), folders, folder(Mailbox), search, settings, outgoing, privacy, message(Int64) }
    struct Bar: Equatable {
        enum Undo: Equatable { case action(Int64), sending(Int64) }
        let text: String
        var undo: Undo?
    }

    var path: [Page] = []
    /// The message beside the list, where there is room for one.
    var reading: Int64?
    var wide = false
    var composing: Letter?
    private(set) var accounts: [Account] = []
    private(set) var folders: [String: [Mailbox]] = [:]
    private(set) var letters: [Letter] = []
    /// Goes up when anything kept here may have changed: the lists read themselves again.
    private(set) var revision = 0
    private(set) var talking = 0
    private(set) var bar: Bar?
    /// Set when the mail kept here cannot be opened at all.
    private(set) var broken: String?

    let engine: MailEngine!
    @ObservationIgnored private var barTimer: Task<Void, Never>?
    @ObservationIgnored private var flushTimer: Task<Void, Never>?
    @ObservationIgnored private var flushAt = Date.distantFuture

    /// Application Support/Mail: out of iCloud backups, and encrypted by the system while the device is locked.
    private static func home() throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Mail", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var keep = URLResourceValues()
        keep.isExcludedFromBackup = true
        try dir.setResourceValues(keep)
        return dir
    }
    private static var opened: URL { FileManager.default.temporaryDirectory.appendingPathComponent("opened", isDirectory: true) }

    init() {
        let keys = Keychain()
        let made = Result { try MailEngine(path: Self.home().appendingPathComponent("mail.db").path, secrets: keys, connector: AppleConnector()) }
        engine = try? made.get()
        if case .failure(let e) = made {
            broken = (e as? MailError)?.description ?? e.localizedDescription
            return
        }
        // Files that were opened from messages last time.
        try? FileManager.default.removeItem(at: Self.opened)
        reload()
        if broken == nil, let kept = try? engine.accounts() { keys.keepOnly(kept.map(\.id)) }
    }

    func reload() {
        guard engine != nil else { return }
        do {
            accounts = try engine.accounts()
            folders = try Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, try engine.mailboxes($0.id)) })
            letters = try engine.letters()
        } catch { say(error) }
        revision += 1
    }

    // MARK: what the first lines say

    var syncing: Bool { talking > 0 }
    var problem: String? { accounts.first { $0.error != nil }.map { accounts.count > 1 ? "\($0.email): \($0.error!)" : $0.error! } }
    func status(now: Date) -> String {
        if syncing { return "Checking for mail" }
        if let problem { return problem }
        guard let last = accounts.compactMap(\.lastSync).min() else { return "Check for mail" }
        let s = now.timeIntervalSince(last)
        return "Checked " + (s < 60 ? "just now" : s < 3600 ? "\(Int(s / 60)) min ago" : "on \(When.short(last))")
    }
    var unsent: Int { letters.filter { $0.state == .failed }.count }

    // MARK: pages

    func open(_ m: Message) {
        if wide { reading = m.id } else { path.append(.message(m.id)) }
    }
    /// After a message has been put away.
    func left(_ id: Int64) {
        if wide { reading = nil } else if path.last == .message(id) { path.removeLast() }
    }

    /// Links in messages open where the person's other links do. Nothing else a message asks for is opened.
    func follow(_ url: URL) {
        switch url.scheme?.lowercased() {
        case "mailto":
            guard let f = Html.mailto(url.absoluteString), var l = attempt({ try engine.draft(.new) }) else { return }
            l.to = f["to"] ?? ""
            l.cc = f["cc"] ?? ""
            l.bcc = f["bcc"] ?? ""
            l.subject = f["subject"] ?? ""
            l.text = f["body"] ?? ""
            composing = l
        case "https", "http", "tel": UIApplication.shared.open(url)
        default: break
        }
    }

    // MARK: accounts

    func signIn(_ n: NewAccount) async throws {
        let a = try await engine.signIn(n)
        reload()
        path = []
        Task { await sync(only: a.id) }
    }
    func remove(_ account: String) async {
        do {
            try await engine.removeAccount(account)
            path = []
            reading = nil
            say("Account removed")
        } catch { say(error) }
        reload()
    }

    // MARK: acting

    func act(_ ids: [Int64], _ action: Act, quietly: Bool = false) {
        guard let done = attempt({ try engine.act(ids, action) }), done.count > 0 else { return }
        if !quietly { show(Bar(text: done.label, undo: .action(done.token)), MailEngine.undoSeconds) }
        wake(Date(timeIntervalSinceNow: MailEngine.undoSeconds))
        reload()
    }
    func undo() {
        guard let undo = bar?.undo else { return }
        bar = nil
        switch undo {
        case .action(let token):
            _ = attempt { try engine.undo(token) }
            wake(Date())
        case .sending(let id):
            if let l = attempt({ try engine.recall(id) }) ?? nil { composing = l } else { say("It has already gone") }
        }
        reload()
    }
    func say(_ text: String) { show(Bar(text: text), 3.5) }
    func say(_ error: Error) { say((error as? MailError)?.description ?? error.localizedDescription) }
    private func show(_ b: Bar, _ seconds: TimeInterval) {
        bar = b
        UIAccessibility.post(notification: .announcement, argument: b.text)
        barTimer?.cancel()
        barTimer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { bar = nil }
        }
    }
    private func attempt<T>(_ f: () throws -> T) -> T? {
        do { return try f() } catch {
            say(error)
            return nil
        }
    }

    // MARK: writing

    func write(_ kind: Letter.Kind, of m: Message? = nil, account: String? = nil) {
        if let l = attempt({ try engine.draft(kind, of: m?.id, account: account) }) { composing = l }
    }
    func sending(_ id: Int64, hold: TimeInterval) {
        show(Bar(text: "Sending", undo: .sending(id)), hold)
        wake(Date(timeIntervalSinceNow: hold))
        reload()
    }

    // MARK: servers

    /// What was done is told to the server once undo has passed. One timer, always set for the next thing due.
    private func wake(_ when: Date) {
        guard when < flushAt else { return }
        flushAt = when
        flushTimer?.cancel()
        flushTimer = Task {
            try? await Task.sleep(for: .seconds(max(0, when.timeIntervalSinceNow) + 0.4))
            guard !Task.isCancelled else { return }
            // From here on it is on its way and must not be cancelled by the next thing that is due.
            flushTimer = nil
            flushAt = .distantFuture
            await flush()
        }
    }
    @discardableResult
    private func flush() async -> Date? {
        guard engine != nil, let r = try? await engine.flush() else { return nil }
        if let e = r.wrong as? MailError, e.isAboutSending { say(e) }
        if let next = r.next { wake(next) }
        reload()
        return r.next
    }

    private func talk(_ f: () async throws -> Void) async {
        talking += 1
        // What went wrong is kept with the account and said on the first page.
        try? await f()
        talking -= 1
        reload()
    }
    func sync(only: String? = nil, also: Mailbox? = nil) async {
        let engine = engine!
        await talk {
            await withTaskGroup(of: Void.self) { g in
                for a in accounts where only == nil || a.id == only { g.addTask { _ = try? await engine.sync(a.id, also: also?.account == a.id ? also?.id : nil) } }
            }
        }
    }
    func older(_ boxes: [Mailbox]) async {
        guard !syncing else { return }
        for b in boxes where !b.complete { await talk { try await engine.older(b.id) } }
    }
    func boxes(role: String, account: String?) -> [Mailbox] { accounts.filter { account == nil || $0.id == account }.flatMap { folders[$0.id] ?? [] }.filter { $0.role == role } }
    /// Answers how many more there are, or why it is not known.
    func searchServers(_ words: String) async throws -> Int {
        var n = 0
        var wrong: Error?
        for a in accounts { do { n += try await engine.searchServer(a.id, words) } catch { wrong = error } }
        if n == 0, let wrong { throw wrong }
        return n
    }

    /// Every three minutes while someone is looking.
    func keepLevel() async {
        while !Task.isCancelled {
            if UIApplication.shared.applicationState == .active, !accounts.isEmpty { await sync() }
            try? await Task.sleep(for: .seconds(180))
        }
    }
    func cameBack() {
        guard !accounts.isEmpty, !syncing, Date().timeIntervalSince(accounts.compactMap(\.lastSync).min() ?? .distantPast) > 60 else { return }
        Task { await sync() }
    }
    /// The app is put away: a message still inside its undo time, or something just archived, goes now rather than
    /// the next time the app is opened. iOS gives about half a minute for this.
    func leaving() {
        guard !accounts.isEmpty else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        let end = { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
        id = UIApplication.shared.beginBackgroundTask(withName: "mail") { end() }
        Task {
            for _ in 0..<3 {
                guard let next = await flush(), next.timeIntervalSinceNow < 15, UIApplication.shared.applicationState == .background else { break }
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.3))
            }
            end()
        }
    }

    /// Fetches an attached file and puts it where the system's own viewer can show and share it.
    func fetch(_ p: Part, of message: Int64) async -> URL? {
        talking += 1
        defer { talking -= 1 }
        do {
            let f = try await engine.attachment(message, p.id)
            let dir = Self.opened.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // The name is the sender's: it may not leave the folder or hide what it is.
            let name = f.name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "_").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            let url = dir.appendingPathComponent(name.isEmpty ? "file" : String(name.suffix(120)))
            try f.bytes.write(to: url, options: .completeFileProtection)
            return url
        } catch {
            say(error)
            return nil
        }
    }
}
