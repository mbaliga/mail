import MailKit
import SwiftUI

@main
struct YouveGotMailApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(\.openURL, OpenURLAction { url in
                    model.follow(url)
                    return .handled
                })
                .onChange(of: phase) { _, now in
                    if now == .active { model.cameBack() } else if now == .background { model.leaving() }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        @Bindable var model = model
        Group {
            if let broken = model.broken {
                Words(broken, 17).foregroundStyle(.danger).padding(Brand.gutter).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.sheet)
            } else if width == .regular, !model.accounts.isEmpty {
                // iPad: the list stays while a message is read beside it.
                HStack(spacing: 0) {
                    pages.frame(width: 390)
                    Rectangle().fill(.hairline).frame(width: 1).ignoresSafeArea()
                    if let id = model.reading { ReaderPage(id: id, beside: true).id(id) } else { NothingOpen() }
                }
            } else {
                pages
            }
        }
        .onChange(of: width, initial: true) { _, now in model.wide = now == .regular }
        .overlay(alignment: .bottom) { UndoBar() }
        .sheet(item: $model.composing) { ComposePage(letter: $0) }
        .task { await model.keepLevel() }
        .tint(.navy)
    }

    private var pages: some View {
        @Bindable var model = model
        return NavigationStack(path: $model.path) {
            Group { if model.accounts.isEmpty { FirstRun() } else { HomePage() } }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: AppModel.Page.self) { page in
                    Group {
                        switch page {
                        case .setup(let again): SetupPage(again: again)
                        case .folders: FoldersPage()
                        case .folder(let f): FolderPage(folder: f)
                        case .search: SearchPage()
                        case .settings: SettingsPage()
                        case .outgoing: OutgoingPage()
                        case .privacy: PrivacyPage()
                        case .message(let id): ReaderPage(id: id, beside: false)
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
        }
    }
}

/// What was just done, and the way back.
private struct UndoBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let bar = model.bar {
            HStack(spacing: 12) {
                Words(bar.text, 17).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("barText")
                if bar.undo != nil {
                    Button("Undo") { model.undo() }.font(.hyle(17, .medium)).foregroundStyle(Color(hex: 0xB9C4FF)).accessibilityIdentifier("undo")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 15)
            .background(Color.navy)
            .frame(maxWidth: 480)
            .padding(.horizontal, Brand.gutter).padding(.bottom, 92)
            .transition(.opacity)
        }
    }
}

/// The back swipe works although the bar is the app's own.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}
