import Foundation

/// HTML as mail uses it: made safe to show, and turned into text.
///
/// The sanitiser reads the markup tag by tag and writes out only what is on its lists, with every attribute
/// re-quoted, so what it does not recognise is dropped rather than let through. The page it ends up in also has
/// scripts off and a content policy (`page`), so a mistake here does not load anything.
public enum Html {

    // MARK: - reading markup

    private enum Token {
        case text(String)
        case open(String, [(String, String)], closed: Bool)
        case close(String)
    }

    private struct Tokens {
        let b: [UInt8]
        var i = 0

        init(_ s: String) { b = Array(s.utf8) }

        private func string(_ from: Int, _ to: Int) -> String { String(decoding: b[from..<to], as: UTF8.self) }
        private func index(of c: UInt8, from: Int) -> Int? { from < b.count ? b[from...].firstIndex(of: c) : nil }
        private func starts(_ s: StaticString, at: Int) -> Bool {
            let n = s.utf8CodeUnitCount
            return at + n <= b.count && s.withUTF8Buffer { p in (0..<n).allSatisfy { b[at + $0] == p[$0] } }
        }
        private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) }
        private static func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }

        /// Skips to just after `</name ...>`, answering what was in between.
        @discardableResult
        mutating func rawUntilClose(_ name: String) -> String {
            let start = i
            let n = Array(name.utf8)
            var from = start
            while let p = index(of: 60, from: from) {
                let at = p + 2
                if p + 1 < b.count, b[p + 1] == 47, at + n.count <= b.count, (0..<n.count).allSatisfy({ b[at + $0] | 0x20 == n[$0] | 0x20 }) {
                    let next = at + n.count < b.count ? b[at + n.count] : 32
                    if !(Self.isLetter(next) || (48...57).contains(next)) {
                        i = index(of: 62, from: p).map { $0 + 1 } ?? b.count
                        return string(start, p)
                    }
                }
                from = p + 1
            }
            i = b.count
            return string(start, b.count)
        }

        mutating func next() -> Token? {
            while i < b.count {
                if b[i] != 60 {
                    let end = index(of: 60, from: i) ?? b.count
                    defer { i = end }
                    return .text(string(i, end))
                }
                if starts("<!--", at: i) {
                    var j = i + 4
                    while j < b.count, !starts("-->", at: j) { j += 1 }
                    i = min(j + 3, b.count)
                    continue
                }
                if starts("<!", at: i) || starts("<?", at: i) {
                    i = index(of: 62, from: i).map { $0 + 1 } ?? b.count
                    continue
                }
                if let t = tag() { return t }
                i += 1 // a lone "<" is text
                return .text("<")
            }
            return nil
        }

        private mutating func tag() -> Token? {
            var j = i + 1
            let closing = j < b.count && b[j] == 47
            if closing { j += 1 }
            guard j < b.count, Self.isLetter(b[j]) else { return nil }
            let start = j
            while j < b.count, !Self.isSpace(b[j]), b[j] != 62, b[j] != 47 { j += 1 }
            let name = string(start, j).lowercased()
            var attributes: [(String, String)] = []
            var closed = false
            while true {
                while j < b.count, Self.isSpace(b[j]) || b[j] == 47 {
                    closed = b[j] == 47
                    j += 1
                }
                if j >= b.count || b[j] == 62 {
                    j = min(j + 1, b.count)
                    break
                }
                let k = j
                j += 1
                while j < b.count, !Self.isSpace(b[j]), b[j] != 61, b[j] != 62, b[j] != 47 { j += 1 }
                let key = string(k, j).lowercased()
                while j < b.count, Self.isSpace(b[j]) { j += 1 }
                var value = ""
                if j < b.count, b[j] == 61 {
                    j += 1
                    while j < b.count, Self.isSpace(b[j]) { j += 1 }
                    if j < b.count, b[j] == 34 || b[j] == 39 {
                        let end = index(of: b[j], from: j + 1) ?? b.count
                        value = string(j + 1, end)
                        j = min(end + 1, b.count)
                    } else {
                        let v = j
                        while j < b.count, !Self.isSpace(b[j]), b[j] != 62 { j += 1 }
                        value = string(v, j)
                    }
                }
                attributes.append((key, decodeEntities(value)))
            }
            i = j
            return closing ? .close(name) : .open(name, attributes, closed: closed)
        }
    }

    // MARK: - safe to show

    private static func isTracker(_ src: String, _ attributes: [(String, String)]) -> Bool {
        let src = src.lowercased()
        func get(_ k: String) -> String { attributes.first { $0.0 == k }?.1.trimmingCharacters(in: .whitespaces).lowercased() ?? "" }
        let rules = Set(get("style").filter { !$0.isWhitespace }.split(separator: ";").map(String.init))
        func one(_ v: String) -> Bool { ["0", "1", "0px", "1px"].contains(v) }
        let tiny = one(get("width")) || one(get("height")) || !rules.isDisjoint(with: ["width:0", "width:1px", "width:0px", "height:0", "height:1px", "height:0px"])
        let hidden = !rules.isDisjoint(with: ["display:none", "visibility:hidden", "opacity:0"])
        let hinted = HtmlLists.trackers.contains { src.contains($0) }
        return (tiny && (hinted || src.contains("?") || src.utf8.count > 60)) || (hidden && hinted)
    }

    /// CSS with everything that could fetch something taken out. Unless pictures are wanted, that includes theirs.
    private static func safeCss(_ css: String, _ remote: Bool) -> String {
        let lower = css.lowercased()
        // An escape can spell any of the words below, and no ordinary mail needs one.
        if css.contains("\\") || ["expression(", "javascript:", "-moz-binding", "behavior:"].contains(where: lower.contains) { return "" }
        let b = Array(css.utf8)
        let l = b.map { (65...90).contains($0) ? $0 + 32 : $0 }
        func starts(_ s: StaticString, _ at: Int) -> Bool {
            let n = s.utf8CodeUnitCount
            return at + n <= l.count && s.withUTF8Buffer { p in (0..<n).allSatisfy { l[at + $0] == p[$0] } }
        }
        func text(_ from: Int, _ to: Int) -> String { String(decoding: b[from..<to], as: UTF8.self) }
        var out: [UInt8] = []
        var i = 0
        while i < b.count {
            if starts("@import", i) {
                i = b[i...].firstIndex(of: UInt8(ascii: ";")).map { $0 + 1 } ?? b.count
            } else if starts("url(", i) {
                let end = b[i...].firstIndex(of: UInt8(ascii: ")")) ?? b.count
                let target = text(i + 4, max(i + 4, end)).trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
                if remote, target.lowercased().hasPrefix("https://"), !target.contains(where: { "\"'()<".contains($0) }) { out += Array("url('\(target)')".utf8) } else { out += Array("none".utf8) }
                i = min(end + 1, b.count)
            } else if starts("image-set(", i) || starts("src(", i) {
                out += Array("none(".utf8)
                i = b[i...].firstIndex(of: UInt8(ascii: "("))! + 1
            } else {
                if b[i] != 60 { out.append(b[i]) }
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    public struct Safe: Equatable, Sendable {
        public let html: String
        /// Pictures that would load from the sender's servers and were not.
        public let blocked: Int
    }

    /// Mail HTML that is safe to show. `remote` is whether the person asked for this message's pictures; tracking
    /// pixels are left out either way. `cid` answers a picture that came inside the message.
    public static func sanitize(_ html: String, remote: Bool, cid: (String) -> String? = { _ in nil }) -> Safe {
        var out = ""
        var blocked = 0
        var open: [String] = []
        var tokens = Tokens(html)
        while let t = tokens.next() {
            switch t {
            case .text(let t): out += t.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            case .close(var name):
                if name == "body" { name = "div" }
                if let at = open.lastIndex(of: name) {
                    open.remove(at: at)
                    out += "</\(name)>"
                }
            case .open(var name, let attributes, let closed):
                if name == "style" {
                    let css = safeCss(tokens.rawUntilClose("style"), remote)
                    if !css.allSatisfy(\.isWhitespace) { out += "<style>\(css)</style>" }
                    continue
                }
                if HtmlLists.drop.contains(name) {
                    if !closed, !HtmlLists.dropVoid.contains(name) { tokens.rawUntilClose(name) }
                    continue
                }
                // The colours a message puts on its body belong on something, since its body is not ours.
                if name == "body" { name = "div" }
                guard HtmlLists.keep.contains(name) else { continue }
                var tag = "<\(name)"
                func put(_ k: String, _ v: String) { tag += " \(k)=\"\(escape(v))\"" }
                if name == "img" {
                    let src = (attributes.first { $0.0 == "src" }?.1 ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let lower = src.lowercased()
                    if isTracker(src, attributes) { continue }
                    var shown: String?
                    if lower.hasPrefix("cid:") {
                        shown = cid(String(src.dropFirst(4)).trimmingCharacters(in: CharacterSet(charactersIn: "<>")))
                    } else if lower.hasPrefix("data:image/"), !lower.hasPrefix("data:image/svg") {
                        shown = src
                    } else if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
                        // Asked for over https or not at all: over http the network would see what is being read.
                        if remote { shown = "https://" + src.dropFirst(lower.hasPrefix("https") ? 8 : 7) } else { blocked += 1 }
                    }
                    guard let shown else {
                        // Its description stands in for a picture that isn't here, rather than a broken one.
                        let alt = (attributes.first { $0.0 == "alt" }?.1 ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !alt.isEmpty { out += "<span>\(escape(alt))</span>" }
                        continue
                    }
                    put("src", shown)
                }
                for (k, v) in attributes {
                    if k == "style" {
                        let css = safeCss(v, remote)
                        if !css.isEmpty { put("style", css) }
                    } else if HtmlLists.attributes.contains(k) {
                        put(k, v)
                    } else if k == "href", name == "a" {
                        let clean = String(String.UnicodeScalarView(v.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.filter { $0.properties.generalCategory != .control }))
                        let l = clean.lowercased()
                        if ["http://", "https://", "mailto:", "tel:"].contains(where: l.hasPrefix) { put("href", clean) }
                    }
                }
                out += tag + ">"
                if !["br", "hr", "img", "col", "wbr"].contains(name) { open.append(name) }
            }
        }
        for name in open.reversed() { out += "</\(name)>" }
        return Safe(html: out, blocked: blocked)
    }

    /// The page a message is shown in. The policy lets nothing load but what is inside the page and, when asked for,
    /// pictures over https; there are no scripts for it to run.
    public static func page(_ safe: String, remote: Bool) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(remote ? "data: https:" : "data:"); style-src 'unsafe-inline'">\
        <meta name="viewport" content="width=device-width, initial-scale=1"><style>\
        html,body{margin:0;padding:0;background:#fff;color:#000;font-family:-apple-system,sans-serif;font-size:16px;line-height:1.45;word-wrap:break-word;overflow-wrap:anywhere;-webkit-text-size-adjust:100%}\
        img{max-width:100%;height:auto}table{max-width:100%!important}pre{white-space:pre-wrap}\
        blockquote{margin:0 0 0 .6em;padding-left:.8em;border-left:2px solid #c1c1c1;color:#555}a{color:#1F3354}</style></head><body>\(safe)</body></html>
        """
    }

    /// A message that has only text, as HTML: links can be tapped and quoted lines are dimmed.
    public static func fromPlain(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let linked = link(line)
            return line.drop { $0 == " " || $0 == "\t" }.hasPrefix(">") ? "<span style=\"color:#8c8c8c\">\(linked)</span>" : linked
        }
        return "<div style=\"white-space:pre-wrap\">" + lines.joined(separator: "\n") + "</div>"
    }

    private static func link(_ line: String) -> String {
        var out = ""
        var rest = Substring(line)
        while let at = [rest.range(of: "https://"), rest.range(of: "http://")].compactMap({ $0?.lowerBound }).min() {
            var url = rest[at...].prefix { !$0.isWhitespace && !"<>\")]".contains($0) }
            while let last = url.last, ".,;:!?'".contains(last) { url = url.dropLast() }
            out += escape(String(rest[..<at])) + "<a href=\"\(escape(String(url)))\">\(escape(String(url)))</a>"
            rest = rest[url.endIndex...]
        }
        return out + escape(String(rest))
    }

    public static func escape(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - as text

    private static let blocks: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "table", "blockquote", "section", "article", "ul", "ol", "pre"]

    /// Readable text from HTML. Paragraphs survive; layout tables become lines.
    public static func toText(_ html: String) -> String {
        var raw = ""
        var tokens = Tokens(html)
        while let t = tokens.next() {
            switch t {
            case .text(let t): raw.unicodeScalars.append(contentsOf: decodeEntities(t).unicodeScalars.map { $0 == "\n" || $0 == "\r" || $0 == "\t" ? " " : $0 })
            case .open(let name, let attributes, let closed):
                if name == "style" || name == "head" { tokens.rawUntilClose(name) } else if HtmlLists.drop.contains(name) {
                    if !closed, !HtmlLists.dropVoid.contains(name) { tokens.rawUntilClose(name) }
                } else if name == "br" || blocks.contains(name) { raw += "\n" } else if name == "hr" { raw += "\n\u{2014}\u{2014}\u{2014}\n" } else if name == "li" { raw += "\n\u{2022} " } else if name == "img" {
                    if let alt = attributes.first(where: { $0.0 == "alt" })?.1, !alt.allSatisfy(\.isWhitespace), alt.utf8.count <= 80 { raw += " \(alt) " }
                }
            case .close(let name):
                if blocks.contains(name) || ["tr", "header", "footer"].contains(name) { raw += "\n" } else if name == "td" || name == "th" { raw += " " }
            }
        }
        let spaces = Set<Unicode.Scalar>([" ", "\u{a0}", "\u{200b}", "\u{200c}", "\u{200d}", "\u{feff}", "\u{34f}"])
        var out = ""
        var blank = false
        for line in raw.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = line.split { spaces.contains($0) }.map { String(String.UnicodeScalarView($0)) }
            if words.isEmpty {
                blank = true
                continue
            }
            if !out.isEmpty { out += blank ? "\n\n" : "\n" }
            blank = false
            out += words.joined(separator: " ")
        }
        return out
    }

    public static func decodeEntities(_ s: String) -> String {
        guard s.utf8.contains(38) else { return s }
        var out = ""
        var rest = Substring(s)
        while let at = rest.firstIndex(of: "&") {
            out += rest[..<at]
            rest = rest[at...]
            let name = rest.dropFirst().prefix { $0 == "#" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
            let terminated = name.endIndex < rest.endIndex && rest[name.endIndex] == ";"
            var value: String?
            if name.hasPrefix("#"), name.count <= 32 {
                let n = name.dropFirst()
                let number = n.lowercased().hasPrefix("x") ? UInt32(n.dropFirst(), radix: 16) : UInt32(n)
                value = number.map { n in n == 0 ? "\u{fffd}" : Unicode.Scalar(n).map { String(Character($0)) } ?? "\u{fffd}" }
            } else if terminated {
                value = HtmlLists.entities[String(name)]
            }
            if let value {
                out += value
                rest = terminated ? rest[rest.index(after: name.endIndex)...] : rest[name.endIndex...]
            } else {
                out += "&"
                rest = rest.dropFirst()
            }
        }
        return out + rest
    }

    /// What the author wrote this time: attribution lines, quoted history and the signature left out. Never empty for
    /// a message that isn't: a pure forward is shown as it is.
    public static func newContent(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        func opensQuote(_ i: Int) -> Bool {
            let l = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            let said: [(String, String)] = [("On ", "wrote:"), ("Le ", "a écrit :"), ("Le ", "a écrit:"), ("Am ", ":"), ("El ", "escribió:"), ("Il ", "ha scritto:"), ("Em ", "escreveu:"), ("Op ", ":")]
            if l.contains(where: { $0.isASCII && $0.isNumber }), said.contains(where: { l.hasPrefix($0.0) && l.hasSuffix($0.1) && ($0.1 != ":" || l.contains("schrieb") || l.contains("schreef")) }) { return true }
            if l.hasPrefix("--"), l.contains("Original Message") || l.contains("Forwarded message") { return true }
            if l.hasPrefix("From: "), i + 1 < lines.count {
                let n = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if n.hasPrefix("Sent:") || n.hasPrefix("Date:") { return true }
            }
            return l.count >= 20 && l.allSatisfy { $0 == "_" }
        }
        var end = lines.indices.first { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "--" || opensQuote($0) } ?? lines.count
        while end > 0 {
            let l = lines[end - 1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard l.isEmpty || l.hasPrefix(">") else { break }
            end -= 1
        }
        let out = lines[..<end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : out
    }

    /// One line for the list: new content, spaces collapsed, cut between words.
    public static func preview(_ text: String) -> String {
        let flat = newContent(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > 200 else { return flat }
        let cut = flat.prefix(200)
        let at = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<(cut.distance(from: cut.startIndex, to: at) > 100 ? at : cut.endIndex)].trimmingCharacters(in: CharacterSet(charactersIn: ",;:-")) + "\u{2026}"
    }

    /// RFC 3676 format=flowed: lines that end in a space are put back together.
    public static func unflow(_ text: String, delSp: Bool) -> String {
        var out: [String] = []
        var open: (depth: Int, text: String)?
        func close() {
            if let o = open { out.append(o.depth > 0 ? String(repeating: ">", count: o.depth) + " " + o.text : o.text) }
            open = nil
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let depth = raw.prefix { $0 == ">" }.count
            var line = String(raw.dropFirst(depth))
            if line.hasPrefix(" ") { line.removeFirst() }
            if let o = open, o.depth != depth { close() }
            let soft = line.hasSuffix(" ") && line != "-- "
            if soft, delSp { line.removeLast() }
            open = (depth, (open?.text ?? "") + line)
            if !soft { close() }
        }
        close()
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// `mailto:` (RFC 6068) as fields, `to` included. Only what a person can see and change before sending.
    public static func mailto(_ url: String) -> [String: String]? {
        guard url.lowercased().hasPrefix("mailto:") else { return nil }
        func dec(_ s: Substring) -> String { String(decoding: Percent.decode(String(s)), as: UTF8.self) }
        let halves = url.dropFirst(7).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var out = ["to": dec(halves[0])]
        for pair in (halves.count > 1 ? halves[1] : "").split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, case let k = kv[0].lowercased(), ["to", "cc", "bcc", "subject", "body"].contains(k) else { continue }
            let v = dec(kv[1])
            out[k] = (out[k].map { $0.isEmpty ? "" : $0 + ", " } ?? "") + v
        }
        return out
    }
}
