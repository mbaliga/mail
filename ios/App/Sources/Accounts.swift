import MailKit
import SwiftUI

struct FirstRun: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            // The black behind the clock, from edge to edge.
            Color.field.frame(height: 0).background(Color.field.ignoresSafeArea(edges: .top))
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Words("You\u{2019}re not\nset up yet.\n\nGet\nstarted by", 46).foregroundStyle(.navy).lineSpacing(3)
                Button { model.path.append(.setup(again: nil)) } label: { Words("adding an\naccount.", 46).underline().foregroundStyle(.tap).multilineTextAlignment(.leading).lineSpacing(3) }
                    .buttonStyle(.plain).accessibilityIdentifier("addAccount")
                Color.clear.frame(height: 48)
            }
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 44)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .background(Color.sheet.ignoresSafeArea())
    }
}

/// Adding an account: the address first, then what that provider needs. A provider that cannot work says so before
/// a password is typed. Servers are encrypted (TLS) or not offered.
struct SetupPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let again: String?

    @State private var email = ""
    @State private var name = ""
    @State private var signingIn = false
    @State private var provider: ProviderPreset?
    @State private var secret = ""
    @State private var manual = false
    @State private var user = ""
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var imapTls = true
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var smtpTls = true
    @State private var error = ""
    @State private var busy = false

    private var domain: String { email.split(separator: "@").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "" }
    private var blocked: Bool { signingIn && provider?.unavailable != nil }
    private var auth: AuthKind { provider?.signInWith ?? .password }
    private var ready: Bool {
        if busy { return false }
        if !signingIn { return email.trimmingCharacters(in: .whitespaces).range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil }
        return blocked || (!secret.isEmpty && (!manual || !imapHost.trimmingCharacters(in: .whitespaces).isEmpty))
    }

    var body: some View {
        Screen(title: signingIn ? provider?.name ?? "Server settings" : "Add an account", subtitle: signingIn ? email.trimmingCharacters(in: .whitespaces) : "") {
            if signingIn { IconButton("arrowLeft", "Back", id: "back") { signingIn = false } } else { BackButton() }
        } actions: {} content: {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if signingIn { second } else { first }
                        if !error.isEmpty { Words(error, 15).foregroundStyle(.danger).padding(.top, 14).id("error").accessibilityIdentifier("error") }
                    }
                    .padding(.horizontal, Brand.gutter + 8).padding(.vertical, 24)
                    .frame(maxWidth: 584).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: error) { _, e in if !e.isEmpty { withAnimation { scroll.scrollTo("error", anchor: .bottom) } } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Foot(primary: busy ? "Checking" : !signingIn ? "Continue" : blocked ? "Go back" : "Sign in",
                     secondary: busy ? "" : !signingIn ? "Privacy policy" : blocked || manual ? "" : "Server settings", ready: ready, action: go) {
                    if signingIn { servers("") } else { model.path.append(.privacy) }
                }
            }
        }
        .onAppear(perform: begin)
    }

    @ViewBuilder private var first: some View {
        LineField(prompt: "you@example.com", text: $email, keyboard: .emailAddress, id: "email").textContentType(.emailAddress).onSubmit { if ready { next() } }
        LineField(prompt: "Your name, as people see it", text: $name, id: "name").textContentType(.name)
        Words("WORKS WITH", 14).kerning(0.5).foregroundStyle(.navy).frame(maxWidth: .infinity).padding(.top, 28).padding(.bottom, 14)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(Providers.inOrder.filter { $0.unavailable == nil }) { p in
                    Button { email = (email.split(separator: "@", omittingEmptySubsequences: false).first.map(String.init) ?? "") + "@" + (p.domains.first ?? "") } label: { ProviderMark(p: p) }
                        .buttonStyle(.plain).accessibilityLabel(p.name)
                }
            }
        }
        .contentMargins(.horizontal, Brand.gutter + 8, for: .scrollContent).padding(.horizontal, -Brand.gutter - 8)
        Words("\u{2026}and any provider with IMAP, such as your company\u{2019}s server.", 13).foregroundStyle(.sheetInkDim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 22)
    }

    @ViewBuilder private var second: some View {
        if let why = provider?.unavailable {
            Words(why, 17).foregroundStyle(.danger).accessibilityIdentifier("unavailable")
        } else {
            ForEach(Array((provider?.steps ?? []).enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 0) {
                    Words("\(i + 1)", 15, .bold).foregroundStyle(.navy).frame(width: 24, alignment: .leading)
                    Words(step, 15).lineSpacing(2)
                }.padding(.top, 8)
            }
            if let s = provider?.appPasswordUrl, let url = URL(string: s) { TextAction("Create an app password") { openURL(url) } }
            LineField(prompt: auth == .appPassword ? "App password" : "Password", text: $secret, secret: true, id: "password").onSubmit { if ready { Task { await signIn() } } }
            Words("Kept in the Keychain, on this \(UIDevice.current.model) only.", 13).foregroundStyle(.sheetInkDim).padding(.top, 8)
            if manual {
                heading("INCOMING (IMAP)")
                LineField(prompt: "imap.example.com", text: $imapHost, keyboard: .URL, id: "imapHost")
                port($imapPort, $imapTls, tls: "993", start: "143", id: "imapPort")
                LineField(prompt: "Username (usually your address)", text: $user, plain: true, id: "username")
                heading("SENDING (SMTP)")
                LineField(prompt: "smtp.example.com", text: $smtpHost, keyboard: .URL, id: "smtpHost")
                if smtpHost.trimmingCharacters(in: .whitespaces).isEmpty { Words("Without a sending server this account can only read mail.", 13).foregroundStyle(.sheetInkDim).padding(.top, 6) }
                port($smtpPort, $smtpTls, tls: "465", start: "587", id: "smtpPort")
            }
        }
    }
    private func heading(_ t: String) -> some View { Words(t, 14).kerning(0.5).foregroundStyle(.navy).padding(.top, 22) }
    private func port(_ port: Binding<String>, _ on: Binding<Bool>, tls: String, start: String, id: String) -> some View {
        HStack(spacing: 20) {
            LineField(prompt: "Port", text: port, keyboard: .numberPad, id: id).frame(width: 80)
            ForEach([true, false], id: \.self) { v in
                Button {
                    on.wrappedValue = v
                    port.wrappedValue = v ? tls : start
                } label: { Words(v ? "TLS" : "STARTTLS", 15, on.wrappedValue == v ? .bold : .regular).foregroundStyle(on.wrappedValue == v ? .navy : .sheetInkDim).underline(on.wrappedValue == v).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityAddTraits(on.wrappedValue == v ? .isSelected : [])
            }
        }
    }

    private func go() {
        if !signingIn { next() } else if blocked { signingIn = false } else { Task { await signIn() } }
    }
    /// Signing in again to an account that is here: the same servers, a new password.
    private func begin() {
        guard email.isEmpty, let a = model.accounts.first(where: { $0.id == again }) else { return }
        email = a.email
        name = a.name
        next()
        if provider?.imap?.host != a.imap.host {
            servers("")
            (imapHost, imapPort, imapTls, user) = (a.imap.host, String(a.imap.port), a.imap.security == .sslTls, a.username)
            (smtpHost, smtpPort, smtpTls) = (a.smtp?.host ?? "", String(a.smtp?.port ?? 465), a.smtp?.security != .startTls)
        }
    }
    private func next() {
        error = ""
        secret = ""
        manual = false
        provider = Providers.forEmail(email.trimmingCharacters(in: .whitespaces))
        signingIn = true
        if provider == nil { servers("Couldn\u{2019}t find mail servers for \(domain). Check the address, or enter the servers below.") }
    }
    private func servers(_ why: String) {
        manual = true
        error = why
        imapHost = provider?.imap?.host ?? "imap.\(domain)"
        imapPort = String(provider?.imap?.port ?? 993)
        imapTls = provider?.imap?.security != .startTls
        smtpHost = provider?.smtp?.host ?? "smtp.\(domain)"
        smtpPort = String(provider?.smtp?.port ?? 465)
        smtpTls = provider?.smtp?.security != .startTls
        user = provider?.username(for: email) ?? email.trimmingCharacters(in: .whitespaces)
    }
    private func signIn() async {
        busy = true
        error = ""
        defer { busy = false }
        func at(_ host: String, _ port: String, _ tls: Bool) -> Endpoint { Endpoint(host: host.trimmingCharacters(in: .whitespaces), port: Int(port) ?? 0, security: tls ? .sslTls : .startTls) }
        let imap = manual ? at(imapHost, imapPort, imapTls) : Endpoint(provider!.imap!)
        let smtp: Endpoint? = manual ? (smtpHost.trimmingCharacters(in: .whitespaces).isEmpty ? nil : at(smtpHost, smtpPort, smtpTls)) : provider?.smtp.map(Endpoint.init)
        do {
            try await model.signIn(NewAccount(email: email, name: name, provider: provider?.id ?? "custom", username: manual ? user : provider!.username(for: email), password: Providers.cleanSecret(secret, auth), imap: imap, smtp: smtp))
            secret = ""
        } catch { self.error = Providers.explain(error, provider, auth) }
    }
}

private struct ProviderMark: View {
    let p: ProviderPreset
    var body: some View {
        ZStack {
            Circle().fill(.white).overlay(Circle().stroke(Color(hex: 0xD9D9D9)))
            if UIImage(named: "provider_\(p.id)") != nil { Image("provider_\(p.id)").renderingMode(.original).resizable().scaledToFit().frame(width: 26, height: 26) } else {
                Words(String(p.name.prefix(1)), 20, .bold).foregroundStyle(["yahoo": Color(hex: 0x6001D2), "fastmail": Color(hex: 0x0067B9), "yandex": Color(hex: 0xFC3F1D)][p.id] ?? .navy)
            }
        }.frame(width: 56, height: 56)
    }
}

struct SettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: String?
    var body: some View {
        Screen(title: "Settings") { BackButton() } actions: {} content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.accounts) { a in
                        PlaceRow(icon: "person", name: a.email, detail: a.error ?? a.label + (a.smtp == nil ? ", reading only" : ""), wrong: a.error != nil) { chosen = chosen == a.id ? nil : a.id }
                        if chosen == a.id {
                            VStack(alignment: .leading, spacing: 0) {
                                TextAction("Sign in again") { model.path.append(.setup(again: a.id)) }
                                TextAction("Remove this account and its mail from this \(UIDevice.current.model)", ink: .danger) { Task { await model.remove(a.id) } }.accessibilityIdentifier("remove")
                            }.padding(.leading, Brand.gutter + 38).padding(.trailing, Brand.gutter)
                        }
                    }
                    PlaceRow(icon: "plus", name: "Add an account") { model.path.append(.setup(again: nil)) }
                    PlaceRow(icon: "lock", name: "Privacy policy") { model.path.append(.privacy) }
                    Words("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")", 13).foregroundStyle(.sheetInkDim).padding(Brand.gutter)
                }.padding(.vertical, 12)
            }
        }
    }
}

struct PrivacyPage: View {
    private let policy = Bundle.main.url(forResource: "privacy-policy", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    var body: some View {
        Screen(title: "Privacy policy") { BackButton() } actions: {} content: {
            ScrollView { Words(policy, 15).lineSpacing(5).frame(maxWidth: 640, alignment: .leading).padding(Brand.gutter) }
        }
    }
}
