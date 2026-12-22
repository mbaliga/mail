import MailKit
import SwiftUI

/// The list every page shares: rows of messages with a swipe to put them away.
struct MailList<Head: View, Tail: View>: View {
    @Environment(AppModel.self) private var model
    let filter: Filter
    /// Where these are kept, if they are in one place: archived mail is swiped back to the inbox.
    var role = "inbox"
    let refresh: () async -> Void
    let atEnd: () async -> Void
    @ViewBuilder var head: (_ total: Int, _ unread: Int) -> Head
    @ViewBuilder var tail: (_ total: Int) -> Tail

    @State private var rows: [Message] = []
    @State private var total = 0
    @State private var unread = 0
    @State private var limit = 60

    private var putAway: Bool { ["archive", "all", "trash", "junk"].contains(role) }

    var body: some View {
        List {
            head(total, unread).listRow()
            ForEach(rows) { m in
                Button { model.open(m) } label: { MessageRow(m: m, chosen: model.wide && model.reading == m.id) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("message")
                    .swipeActions(edge: .leading) {
                        Button { model.act([m.id], putAway ? .inbox : .archive) } label: { Label(putAway ? "Inbox" : "Archive", image: putAway ? "inbox" : "archive") }.tint(.navy)
                    }
                    .swipeActions(edge: .trailing) {
                        Button { model.act([m.id], .trash) } label: { Label("Delete", image: "trash") }.tint(.danger)
                        Button { model.act([m.id], m.seen ? .unread : .read) } label: { Label(m.seen ? "Unread" : "Read", image: "mail") }.tint(.accounts)
                    }
                    .listRow()
                    .onAppear { if m.id == rows.last?.id { more() } }
            }
            tail(total).listRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .refreshable { await Task { await refresh() }.value }
        .task(id: Key(filter: filter, revision: model.revision, limit: limit)) { read() }
        .accessibilityIdentifier("list")
    }

    private struct Key: Equatable { let filter: Filter, revision: Int, limit: Int }
    private func read() {
        guard let (t, u) = try? model.engine.count(filter), let list = try? model.engine.list(filter, limit: limit) else { return }
        (total, unread) = (t, u)
        if rows != list { rows = list }
    }
    private func more() { if rows.count < total { limit = rows.count + 60 } else { Task { await atEnd() } } }
}

private extension View {
    func listRow() -> some View { listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.sheet) }
}

struct MessageRow: View {
    let m: Message
    var chosen = false
    private var code: String? { OtpExtractor.find(subject: m.subject, text: m.preview, fromName: m.who)?.code }
    var body: some View {
        HStack(spacing: 14) {
            Monogram(who: m.who)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Words(m.who, 17, m.seen ? .regular : .bold).lineLimit(1)
                    Spacer(minLength: 2)
                    if m.starred { Icon(name: "starFilled", size: 13) }
                    if !m.files.isEmpty { Icon(name: "paperclip", size: 13).foregroundStyle(.sheetInkDim) }
                    Words(When.short(m.date), 13).foregroundStyle(.sheetInkDim)
                }
                Words(m.subject.isEmpty ? "(no subject)" : m.subject, 17).lineLimit(1)
                Words(code.map { "Code \($0)" } ?? (m.preview.isEmpty ? " " : m.preview), 13).foregroundStyle(.sheetInkDim).lineLimit(1)
            }
            .foregroundStyle(m.seen ? .sheetInkRead : .sheetInk)
        }
        .padding(.horizontal, Brand.gutter).padding(.vertical, 12)
        .background(chosen ? Color.raised : Color.sheet)
        .overlay(alignment: .bottom) { Rectangle().fill(.hairline).frame(height: 1).padding(.horizontal, Brand.gutter) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(m.seen ? "" : "Unread. ")\(m.starred ? "Starred. " : "")\(m.who). \(m.subject). \(When.full(m.date))")
    }
}

/// "You've got / 3 new mail / on iCloud", and the inbox under it. The count is always about the list below.
struct HomePage: View {
    @Environment(AppModel.self) private var model
    @State private var account: String?

    var body: some View {
        let one = model.accounts.first { $0.id == account } ?? (model.accounts.count == 1 ? model.accounts[0] : nil)
        Screen {
            IconButton("menu", "Folders", id: "folders") { model.path.append(.folders) }
        } actions: {
            IconButton("search", "Search") { model.path.append(.search) }
            IconButton("settings", "Settings") { model.path.append(.settings) }
        } content: {
            MailList(filter: Filter(account: one?.id, role: "inbox"), refresh: { await model.sync() }, atEnd: { await model.older(model.boxes(role: "inbox", account: one?.id)) }) { _, unread in
                headline(one, unread)
            } tail: { total in
                VStack {
                    if total == 0 { Words(model.syncing ? "Fetching your mail" : "Nothing here.", 26).foregroundStyle(.navy).frame(maxWidth: .infinity, alignment: .leading).padding(Brand.gutter) }
                    Color.clear.frame(height: 100)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button { model.write(.new, account: one?.id) } label: {
                    Icon(name: "pencil").foregroundStyle(.white).frame(width: 60, height: 60)
                        .background(Circle().fill(LinearGradient(colors: [Color(hex: 0x4A5CBA), Color(hex: 0x2C3870)], startPoint: .top, endPoint: .bottom)))
                }
                .buttonStyle(.plain).padding(Brand.gutter).accessibilityLabel("Write").accessibilityIdentifier("write")
            }
        }
        .onChange(of: model.accounts.map(\.id)) { _, ids in if let a = account, !ids.contains(a) { account = nil } }
    }

    private func headline(_ one: Account?, _ unread: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Words("You\u{2019}ve got", 39)
            (Text(verbatim: "\(unread) ").foregroundStyle(.count) + Text(verbatim: "new mail")).font(.hyle(39)).accessibilityIdentifier("count")
            if model.accounts.count > 1 {
                Menu {
                    Button("Every inbox") { account = nil }
                    ForEach(model.accounts) { a in Button(a.email) { account = a.id } }
                } label: {
                    HStack(spacing: 6) {
                        Words(one.map { "on \($0.label)" } ?? "in every inbox", 39).underline().lineLimit(1).minimumScaleFactor(0.6)
                        Icon(name: "chevronDown", size: 18)
                    }.foregroundStyle(.accounts)
                }
            } else {
                Words("on \(one?.label ?? "")", 39).foregroundStyle(.accounts).lineLimit(1).minimumScaleFactor(0.6)
            }
            TimelineView(.periodic(from: .now, by: 20)) { t in
                Button { Task { await model.sync() } } label: { Words(model.status(now: t.date), 13).foregroundStyle(model.problem == nil || model.syncing ? .sheetInkDim : .danger).multilineTextAlignment(.leading) }
                    .buttonStyle(.plain).padding(.top, 14).accessibilityIdentifier("status")
            }
            if model.unsent > 0 {
                // Mail that did not go is said here, where it cannot be missed.
                TextAction(model.unsent == 1 ? "A message wasn\u{2019}t sent. See why" : "\(model.unsent) messages weren\u{2019}t sent. See why", 15, ink: .danger) { model.path.append(.outgoing) }
            }
        }
        .padding(.horizontal, Brand.gutter).padding(.top, 28).padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FolderPage: View {
    @Environment(AppModel.self) private var model
    let folder: Mailbox
    var body: some View {
        Screen(title: folder.name, subtitle: model.accounts.count > 1 ? model.accounts.first { $0.id == folder.account }?.email ?? "" : "") { BackButton() } actions: {} content: {
            MailList(filter: Filter(mailbox: folder.id), role: folder.role, refresh: { await model.sync(only: folder.account, also: folder) }, atEnd: { if let f = try? model.engine.mailbox(folder.id) { await model.older([f]) } }) { _, _ in
                EmptyView()
            } tail: { total in
                if total == 0 { Words(model.syncing ? "Fetching" : "Nothing here.", 26).foregroundStyle(.navy).padding(Brand.gutter).padding(.top, 12) }
            }
        }
        .task { await model.sync(only: folder.account, also: folder) }
    }
}

struct SearchPage: View {
    @Environment(AppModel.self) private var model
    @State private var words = ""
    @State private var asking = false
    @State private var answer = ""
    @FocusState private var focused: Bool

    var body: some View {
        let query = words.trimmingCharacters(in: .whitespaces)
        Screen(title: "Search") { BackButton() } actions: {} content: {
            VStack(spacing: 0) {
                LineField(prompt: "Words, or from:priya is:unread", text: $words, plain: true, id: "words").focused($focused).submitLabel(.search).padding(.horizontal, Brand.gutter)
                if query.isEmpty { Spacer() } else {
                    MailList(filter: Filter(query: query), role: "search", refresh: { await ask(query) }, atEnd: {}) { _, _ in EmptyView() } tail: { total in
                        VStack(alignment: .leading, spacing: 4) {
                            if total == 0 { Words("Nothing on this \(UIDevice.current.model).", 26).foregroundStyle(.navy) }
                            TextAction(asking ? "Asking the server" : "Search the server too") { Task { await ask(query) } }.disabled(asking).accessibilityIdentifier("server")
                            if !answer.isEmpty { Words(answer, 15).foregroundStyle(.sheetInkDim) }
                        }
                        .padding(Brand.gutter).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .onAppear { if words.isEmpty { focused = true } }
        .onChange(of: words) { answer = "" }
    }

    private func ask(_ query: String) async {
        asking = true
        do { answer = try await model.searchServers(query) == 0 ? "The server has nothing more." : "" } catch { answer = (error as? MailError)?.description ?? error.localizedDescription }
        asking = false
        model.reload()
    }
}

struct PlaceRow: View {
    let icon: String
    let name: String
    var detail = ""
    var wrong = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                if !icon.isEmpty { Icon(name: icon, size: 22).foregroundStyle(.navy) }
                VStack(alignment: .leading, spacing: 2) {
                    Words(name, 18).lineLimit(1)
                    if !detail.isEmpty { Words(detail, 13).foregroundStyle(wrong ? .danger : .sheetInkDim).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Brand.gutter).frame(minHeight: detail.isEmpty ? 56 : 68).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier(name)
    }
}

struct FoldersPage: View {
    @Environment(AppModel.self) private var model
    private let icons = ["inbox": "inbox", "sent": "sent", "drafts": "drafts", "archive": "archive", "trash": "trash", "all": "all", "flagged": "star", "junk": "alert"]
    var body: some View {
        Screen(title: "Folders") { BackButton() } actions: {} content: {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !model.letters.isEmpty { PlaceRow(icon: "outbox", name: "Drafts and unsent") { model.path.append(.outgoing) } }
                    ForEach(model.accounts) { a in
                        Words(a.email, 13).foregroundStyle(.sheetInkDim).padding(.horizontal, Brand.gutter).padding(.top, 24).padding(.bottom, 8)
                        ForEach(model.folders[a.id] ?? []) { f in PlaceRow(icon: icons[f.role] ?? "folder", name: f.name) { model.path.append(.folder(f)) } }
                    }
                }.padding(.vertical, 12)
            }
        }
    }
}

struct OutgoingPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Screen(title: "Drafts and unsent") { BackButton() } actions: {} content: {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.letters) { l in
                        PlaceRow(icon: "", name: l.subject.isEmpty ? (l.to.isEmpty ? "(no subject)" : l.to) : l.subject, detail: detail(l), wrong: l.error != nil && l.state != .draft) { open(l) }.disabled(l.state == .sending)
                    }
                    if model.letters.isEmpty { Words("Nothing here.", 26).foregroundStyle(.navy).frame(maxWidth: .infinity, alignment: .leading).padding(Brand.gutter) }
                }.padding(.vertical, 12)
            }
        }
    }
    private func detail(_ l: Letter) -> String {
        switch l.state {
        case .draft: return "Draft" + (l.to.isEmpty ? "" : " to \(l.to)")
        case .queued: return l.error.map { "Waiting to try again. \($0)" } ?? "Waiting to go"
        case .sending: return "Sending"
        case .failed: return "Not sent. \(l.error ?? "")"
        }
    }
    private func open(_ l: Letter) {
        if l.state == .draft { model.composing = l } else if let back = try? model.engine.recall(l.id) {
            model.reload()
            model.composing = back
        }
    }
}
