import SwiftUI

/// The Android app's palette and type (ui/theme/Theme.kt), by the same names.
enum Brand { static let gutter: CGFloat = 24 }

extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
extension ShapeStyle where Self == Color {
    static var field: Color { Color(hex: 0x000000) }
    static var inkDim: Color { Color(hex: 0x8A8A8A) }
    static var sheet: Color { Color(hex: 0xFFFFFF) }
    static var sheetInk: Color { Color(hex: 0x000000) }
    static var sheetInkRead: Color { Color(hex: 0x5C5C5C) }
    static var sheetInkDim: Color { Color(hex: 0x707070) }
    static var hairline: Color { Color(hex: 0xE3E3E3) }
    static var raised: Color { Color(hex: 0xF2F2F2) }
    static var line: Color { Color(hex: 0xC1C1C1) }
    static var count: Color { Color(hex: 0x818AFF) }
    static var accounts: Color { Color(hex: 0x005475) }
    static var tap: Color { Color(hex: 0x1F6FE0) }
    static var navy: Color { Color(hex: 0x1F3354) }
    static var danger: Color { Color(hex: 0xB3261E) }
}

extension Font {
    enum Hyle: String { case regular = "HyleGroteskClassicRegular", medium = "HyleGroteskClassicMedium", bold = "HyleGroteskClassicBold" }
    /// Grows with the text size chosen in Settings.
    static func hyle(_ size: CGFloat, _ weight: Hyle = .regular) -> Font { .custom(weight.rawValue, size: size, relativeTo: size >= 26 ? .largeTitle : size >= 16 ? .body : .footnote) }
}

struct Words: View {
    let text: String
    let size: CGFloat
    let weight: Font.Hyle
    init(_ text: String, _ size: CGFloat, _ weight: Font.Hyle = .regular) {
        self.text = text
        self.size = size
        self.weight = weight
    }
    var body: some View { Text(verbatim: text).font(.hyle(size, weight)) }
}

struct Icon: View {
    let name: String
    var size: CGFloat = 24
    var body: some View { Image(name).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true) }
}

/// An icon to press, 48 points across.
struct IconButton: View {
    let icon: String
    let label: String
    var id: String?
    let action: () -> Void
    init(_ icon: String, _ label: String, id: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.id = id
        self.action = action
    }
    var body: some View {
        Button(action: action) { Icon(name: icon, size: 22).frame(width: 48, height: 48).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id ?? icon)
    }
}

struct TextAction: View {
    let text: String
    var size: CGFloat = 17
    var ink: Color = .tap
    let action: () -> Void
    init(_ text: String, _ size: CGFloat = 17, ink: Color = .tap, action: @escaping () -> Void) {
        self.text = text
        self.size = size
        self.ink = ink
        self.action = action
    }
    var body: some View {
        Button(action: action) { Words(text, size).foregroundStyle(ink).multilineTextAlignment(.leading).padding(.vertical, 11).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// One line to write on, and the line.
struct LineField: View {
    let prompt: String
    @Binding var text: String
    var secret = false
    var keyboard: UIKeyboardType = .default
    var plain = false
    var id: String
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 0) {
            Group {
                if secret { SecureField("", text: $text, prompt: Text(prompt).foregroundStyle(Color.sheetInkDim)) } else { TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Color.sheetInkDim)) }
            }
            .focused($focused)
            .font(.hyle(17)).foregroundStyle(.sheetInk)
            .keyboardType(keyboard)
            .textInputAutocapitalization(plain || secret || keyboard != .default ? .never : nil)
            .autocorrectionDisabled(plain || secret || keyboard != .default)
            .accessibilityLabel(prompt).accessibilityIdentifier(id)
            .padding(.vertical, 14)
            Rectangle().fill(focused ? Color.navy : Color.line).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// A black bar with a centred title over the white sheet, as every page of the Android app has.
struct Screen<Leading: View, Actions: View, Content: View>: View {
    var title = ""
    var subtitle = ""
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            CentredBar {
                HStack(spacing: 0) { leading }
                VStack(spacing: 1) {
                    if !title.isEmpty { Words(title, title.count > 24 ? 17 : 22, .medium).lineLimit(1).accessibilityAddTraits(.isHeader) }
                    if !subtitle.isEmpty { Words(subtitle, 13).foregroundStyle(.inkDim).lineLimit(1) }
                }
                HStack(spacing: 0) { actions }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(minHeight: 60)
            .background(Color.field.ignoresSafeArea(edges: .top))
            content.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.sheet.ignoresSafeArea(edges: .bottom))
        }
        .foregroundStyle(.sheetInk)
        .background(Color.field)
    }
}

/// Something at each end and the title in the middle of the bar, whatever the ends weigh.
private struct CentredBar: Layout {
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: p.width ?? 320, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let left = subviews[0].sizeThatFits(.unspecified).width, right = subviews[2].sizeThatFits(.unspecified).width
        subviews[0].place(at: CGPoint(x: r.minX, y: r.midY), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: r.maxX, y: r.midY), anchor: .trailing, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: r.midX, y: r.midY), anchor: .center, proposal: ProposedViewSize(width: max(0, r.width - 2 * max(left, right) - 16), height: r.height))
    }
}

struct BackButton: View {
    @Environment(\.dismiss) private var dismiss
    var before: (() -> Void)?
    var body: some View {
        IconButton("arrowLeft", "Back", id: "back") {
            before?()
            dismiss()
        }
    }
}

/// The page's one action at the foot: a text link on the left, the square navy button on the right.
struct Foot: View {
    let primary: String
    var secondary = ""
    var ready = true
    let action: () -> Void
    var other: () -> Void = {}
    var body: some View {
        HStack {
            if !secondary.isEmpty { TextAction(secondary, ink: .navy, action: other).accessibilityIdentifier("secondary") }
            Spacer(minLength: 12)
            Button(action: action) { Words(primary, 17).foregroundStyle(.white).padding(.horizontal, 20).frame(minWidth: 148, minHeight: 58).background(Color.navy.opacity(ready ? 1 : 0.3)) }
                .buttonStyle(.plain).disabled(!ready).accessibilityIdentifier("primary")
        }
        .padding(.horizontal, Brand.gutter + 8).padding(.vertical, 20)
        .background(Color.sheet)
    }
}

/// The first letter of who wrote.
struct Monogram: View {
    let who: String
    var body: some View {
        let letter = who.first { !$0.isWhitespace && !"\"'<([".contains($0) }.map { String($0).uppercased() } ?? "?"
        Words(letter, 17, .medium).foregroundStyle(.navy).frame(width: 40, height: 40).background(Circle().fill(Color.raised)).accessibilityHidden(true)
    }
}

enum When {
    private static func text(_ d: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }
    /// The time today, the day this week, the date before that.
    static func short(_ d: Date) -> String {
        if d.timeIntervalSince1970 <= 0 { return "" }
        let c = Calendar.current
        if c.isDateInToday(d) { return text(d, "jmm") }
        if let days = c.dateComponents([.day], from: d, to: Date()).day, (0..<6).contains(days) { return text(d, "EEE") }
        return text(d, c.isDate(d, equalTo: Date(), toGranularity: .year) ? "dMMM" : "dMMMy")
    }
    static func full(_ d: Date) -> String { d.timeIntervalSince1970 <= 0 ? "" : text(d, "EEEdMMMyjmm") }
}
extension Int64 { var asSize: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) } }
