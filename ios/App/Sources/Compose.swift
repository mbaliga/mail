import MailKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ComposePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var letter: Letter
    private let started: Letter
    @State private var files: [AttachedFile] = []
    @State private var more: Bool
    @State private var busy = false
    @State private var finished = false
    @State private var error = ""
    @State private var choosing = false
    @State private var photographing = false
    @State private var photo: PhotosPickerItem?
    @FocusState private var addressing: Bool

    init(letter: Letter) {
        _letter = State(initialValue: letter)
        _more = State(initialValue: !letter.cc.isEmpty || !letter.bcc.isEmpty)
        started = letter
    }

    private var from: String { model.accounts.count > 1 ? model.accounts.first { $0.id == letter.account }?.email ?? "" : "" }
    private var changed: Bool { [letter.to, letter.cc, letter.bcc, letter.subject, letter.text] != [started.to, started.cc, started.bcc, started.subject, started.text] }

    var body: some View {
        Screen(title: letter.kind == .forward ? "Forward" : letter.kind == .new ? "New message" : "Reply", subtitle: from) {
            IconButton("arrowLeft", "Back", id: "back") { dismiss() }
        } actions: {
            Menu {
                Button("Photo") { photographing = true }
                Button("File") { choosing = true }
            } label: { Icon(name: "paperclip", size: 22).frame(width: 48, height: 48) }
                .disabled(busy).accessibilityLabel("Attach").accessibilityIdentifier("attach")
        } content: {
            VStack(spacing: 0) {
                Group {
                    HStack(alignment: .center) {
                        LineField(prompt: "To", text: $letter.to, keyboard: .emailAddress, id: "to").focused($addressing)
                        if !more { TextAction("Cc", ink: .navy) { more = true } }
                    }
                    if more {
                        LineField(prompt: "Cc", text: $letter.cc, keyboard: .emailAddress, id: "cc")
                        LineField(prompt: "Bcc", text: $letter.bcc, keyboard: .emailAddress, id: "bcc")
                    }
                    LineField(prompt: "Subject", text: $letter.subject, id: "subject")
                    ForEach(files) { f in
                        HStack(spacing: 10) {
                            Icon(name: "paperclip", size: 18).foregroundStyle(.navy)
                            Words("\(f.name)  \(f.size.asSize)", 15).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            IconButton("close", "Remove \(f.name)") {
                                try? model.engine.detach(f.id)
                                files.removeAll { $0.id == f.id }
                            }.foregroundStyle(.sheetInkDim)
                        }.frame(height: 44)
                    }
                    if !error.isEmpty { Words(error, 15).foregroundStyle(.danger).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10).accessibilityIdentifier("error") }
                }.padding(.horizontal, Brand.gutter)
                Writing(text: $letter.text, first: !letter.to.isEmpty)
                Foot(primary: busy ? "Fetching files" : "Send", secondary: "Discard", ready: !busy && !(letter.to + letter.cc + letter.bcc).trimmingCharacters(in: .whitespaces).isEmpty, action: send) {
                    finished = true
                    if letter.id != 0 { try? model.engine.discard(letter.id) }
                    model.reload()
                    model.say("Discarded")
                    dismiss()
                }
            }
        }
        .onAppear {
            files = letter.id == 0 ? [] : (try? model.engine.attached(letter.id)) ?? []
            if letter.to.isEmpty { addressing = true }
        }
        .task { await carry() }
        .onDisappear(perform: keep)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u) { attach(u.lastPathComponent, UTType(filenameExtension: u.pathExtension)?.preferredMIMEType, d) } else { error = "\(u.lastPathComponent) could not be read." }
            }
        }
        // The system's own picker: the app sees the photo that was chosen and no other.
        .photosPicker(isPresented: $photographing, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let d = try? await item.loadTransferable(type: Data.self) else {
                    error = "That photo could not be read."
                    return
                }
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
                attach("photo.\(type?.preferredFilenameExtension ?? "jpg")", type?.preferredMIMEType, d)
            }
        }
    }

    private func attach(_ name: String, _ mime: String?, _ bytes: Data) {
        do {
            letter.id = try model.engine.save(letter)
            try model.engine.attach(OutgoingFile(name: name, mime: mime ?? "application/octet-stream", bytes: bytes), to: letter.id)
            files = try model.engine.attached(letter.id)
        } catch { self.error = (error as? MailError)?.description ?? "\(name) could not be attached." }
    }

    /// The files of a forwarded message come down now, so that it can be sent offline later.
    private func carry() async {
        guard letter.kind == .forward, letter.id == 0, let source = letter.source, let m = try? model.engine.message(source), !m.files.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            letter.id = try model.engine.save(letter)
            let missing = try await model.engine.carryAttachments(from: source, to: letter.id)
            files = try model.engine.attached(letter.id)
            if missing > 0 { error = "Couldn\u{2019}t fetch \(missing == 1 ? "1 file. It is" : "\(missing) files. They are") not in this message." }
        } catch { self.error = "Couldn\u{2019}t fetch the attached files. \((error as? MailError)?.description ?? "")" }
    }

    private func send() {
        error = ""
        do {
            let id = try model.engine.send(letter, hold: 10)
            finished = true
            dismiss()
            model.sending(id, hold: 10)
        } catch { self.error = (error as? MailError)?.description ?? error.localizedDescription }
    }

    /// Kept only if something was written, or if it was a draft already.
    private func keep() {
        guard !finished, changed || letter.id != 0 else { return }
        if (try? model.engine.save(letter)) != nil { model.say("Draft saved") }
        model.reload()
    }
}

/// The text of a letter. An answer starts above what it answers, which SwiftUI's own editor cannot be told.
private struct Writing: UIViewRepresentable {
    @Binding var text: String
    let first: Bool

    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(name: Font.Hyle.regular.rawValue, size: 17) ?? .preferredFont(forTextStyle: .body))
        v.adjustsFontForContentSizeCategory = true
        v.textColor = .black
        v.backgroundColor = .white
        v.textContainerInset = UIEdgeInsets(top: 16, left: Brand.gutter - 5, bottom: 16, right: Brand.gutter - 5)
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.text = text
        v.selectedRange = NSRange(location: 0, length: 0)
        v.delegate = context.coordinator
        v.accessibilityLabel = "Message"
        v.accessibilityIdentifier = "text"
        if first { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { v.becomeFirstResponder() } }
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }

    final class Coordinator: NSObject, UITextViewDelegate {
        private let text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textViewDidChange(_ v: UITextView) { text.wrappedValue = v.text }
    }
}
