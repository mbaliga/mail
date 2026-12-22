import MailKit
import QuickLook
import SwiftUI
import WebKit

struct NothingOpen: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.field.frame(height: 60).background(Color.field.ignoresSafeArea(edges: .top))
            Color.sheet.ignoresSafeArea()
        }
    }
}

struct ReaderPage: View {
    @Environment(AppModel.self) private var model
    let id: Int64
    /// Shown next to the list: there is nothing to go back to.
    let beside: Bool

    @State private var shown: Shown?
    @State private var pictures = false
    @State private var details = false
    @State private var fetching = false
    @State private var error = ""
    @State private var file: URL?

    private var role: String { shown.flatMap { try? model.engine.mailbox($0.message.here) }?.role ?? "" }

    var body: some View {
        let m = shown?.message
        let putAway = ["archive", "all", "trash", "junk"].contains(role)
        Screen(title: m.map { $0.subject.isEmpty ? "(no subject)" : $0.subject } ?? "") {
            if !beside { BackButton() }
        } actions: {
            IconButton("mail", "Mark unread", id: "unread") {
                model.act([id], .unread)
                model.left(id)
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if let shown, let m {
                    head(shown, m).padding(.horizontal, Brand.gutter).padding(.top, 16)
                    Rectangle().fill(.hairline).frame(height: 1).padding(.horizontal, Brand.gutter).padding(.top, 10)
                    MailView(page: shown.page) { model.follow($0) }.padding(.horizontal, Brand.gutter).padding(.top, 12).accessibilityIdentifier("body")
                    Rectangle().fill(.hairline).frame(height: 1)
                    HStack {
                        IconButton("reply", "Reply") { model.write(.reply, of: m) }
                        Spacer()
                        IconButton("replyAll", "Reply to all") { model.write(.replyAll, of: m) }
                        Spacer()
                        IconButton("forward", "Forward") { model.write(.forward, of: m) }
                        Spacer()
                        IconButton(m.starred ? "starFilled" : "star", m.starred ? "Unstar" : "Star", id: "star") { model.act([id], m.starred ? .unstar : .star) }
                        Spacer()
                        IconButton(putAway ? "inbox" : "archive", putAway ? "Move to Inbox" : "Archive", id: "archive") { away(putAway ? .inbox : .archive) }
                        Spacer()
                        IconButton("trash", role == "trash" ? "Delete forever" : "Delete") { away(.trash) }
                    }
                    .foregroundStyle(.navy).padding(.horizontal, 12).frame(maxWidth: 480).frame(maxWidth: .infinity).frame(height: 60)
                } else if !error.isEmpty { Words(error, 15).foregroundStyle(.danger).padding(Brand.gutter) }
            }
        }
        .quickLookPreview($file)
        .task(id: "\(model.revision) \(pictures)") { read() }
        .task {
            if let m = try? model.engine.message(id), !m.seen { model.act([id], .read, quietly: true) }
            if (try? model.engine.show(id, pictures: false).incomplete) == true { await complete() }
        }
    }

    private func read() {
        do { shown = try model.engine.show(id, pictures: pictures) } catch {
            // Deleted elsewhere while it was open.
            if shown != nil { model.left(id) }
            self.error = (error as? MailError)?.description ?? ""
        }
    }
    private func complete() async {
        fetching = true
        do { try await model.engine.complete(id) } catch { self.error = (error as? MailError)?.description ?? "" }
        fetching = false
        read()
    }
    private func away(_ a: Act) {
        model.act([id], a)
        model.left(id)
    }

    private func names(_ l: [EmailAddress]) -> String { l.map(\.description).joined(separator: ", ") }

    @ViewBuilder private func head(_ s: Shown, _ m: Message) -> some View {
        Button { details.toggle() } label: {
            HStack(alignment: details ? .top : .center, spacing: 12) {
                Monogram(who: m.who)
                VStack(alignment: .leading, spacing: 2) {
                    Words(m.who, 17, .medium).lineLimit(1)
                    if details {
                        if let a = m.from?.address { Words(a, 13).foregroundStyle(.sheetInkDim) }
                        Words("To \(names(m.people.to))", 13).foregroundStyle(.sheetInkDim)
                        if !m.people.cc.isEmpty { Words("Cc \(names(m.people.cc))", 13).foregroundStyle(.sheetInkDim) }
                    }
                    Words(When.full(m.date), 13).foregroundStyle(.sheetInkDim)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("Shows who it is to")
        if let code = s.otp {
            TextAction("Copy code \(code)") {
                // Gone from the clipboard in two minutes, and never on another device's.
                UIPasteboard.general.setItems([["public.utf8-plain-text": code]], options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
                model.say("Copied")
            }
        }
        if s.blocked > 0 { TextAction("\(s.blocked == 1 ? "1 picture is" : "\(s.blocked) pictures are") waiting. Load", 15) { pictures = true }.accessibilityIdentifier("pictures") }
        if !error.isEmpty { Words(error, 15).foregroundStyle(.danger).padding(.top, 8) }
        if fetching, s.text.isEmpty { Words("Fetching", 15).foregroundStyle(.sheetInkDim).padding(.top, 8) }
        ForEach(m.files) { p in
            Button { Task { file = await model.fetch(p, of: id) } } label: {
                HStack(spacing: 10) {
                    Icon(name: "paperclip", size: 18)
                    Words(p.name, 17).lineLimit(1).truncationMode(.middle)
                    Words(p.size.asSize, 13).foregroundStyle(.sheetInkDim)
                }.foregroundStyle(.navy).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Open \(p.name)").accessibilityIdentifier("file")
        }
    }
}

/// A message's own page. It cannot run scripts, keeps nothing, and goes nowhere: a link is handed to the app. What
/// it may load is in the page's own content policy (`Html.page`).
private struct MailView: UIViewRepresentable {
    let page: String
    let follow: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        c.dataDetectorTypes = []
        let v = WKWebView(frame: .zero, configuration: c)
        v.isOpaque = false
        v.backgroundColor = .white
        v.allowsLinkPreview = false
        v.navigationDelegate = context.coordinator
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {
        context.coordinator.follow = follow
        guard context.coordinator.page != page else { return }
        context.coordinator.page = page
        v.loadHTMLString(page, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var page: String?
        var follow: (URL) -> Void = { _ in }
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if a.navigationType == .other, a.request.url?.absoluteString == "about:blank" { return decisionHandler(.allow) }
            if a.navigationType == .linkActivated, let url = a.request.url { follow(url) }
            decisionHandler(.cancel)
        }
    }
}
