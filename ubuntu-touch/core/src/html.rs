//! HTML as mail uses it: made safe to show, and turned into text.
//!
//! The sanitiser reads the markup tag by tag and writes out only what is on its lists, with every
//! attribute re-quoted, so what it does not recognise is dropped rather than let through. The page it
//! ends up in also has scripts off and a content policy (`page`), so a mistake here does not load anything.

use std::collections::BTreeMap;

#[derive(Debug, PartialEq)]
enum Token<'a> {
    Text(&'a str),
    Open { name: String, attrs: Vec<(String, String)>, closed: bool },
    Close(String),
}

struct Tokens<'a> {
    s: &'a str,
    i: usize,
}

impl<'a> Tokens<'a> {
    /// Skips to just after `</name ...>`, answering what was in between.
    fn raw_until_close(&mut self, name: &str) -> &'a str {
        let start = self.i;
        let mut from = start;
        while let Some(p) = self.s[from..].find("</").map(|p| p + from) {
            let after = &self.s.as_bytes()[p + 2..];
            if after.len() >= name.len() && after[..name.len()].eq_ignore_ascii_case(name.as_bytes()) && !after.get(name.len()).map(|c| c.is_ascii_alphanumeric()).unwrap_or(false) {
                self.i = self.s[p..].find('>').map(|e| p + e + 1).unwrap_or(self.s.len());
                return &self.s[start..p];
            }
            from = p + 2;
        }
        self.i = self.s.len();
        &self.s[start..]
    }

    fn tag(&mut self) -> Option<Token<'a>> {
        // self.i is at '<'
        let b = self.s.as_bytes();
        let mut i = self.i + 1;
        let closing = b.get(i) == Some(&b'/');
        if closing {
            i += 1;
        }
        if !b.get(i).map(|c| c.is_ascii_alphabetic()).unwrap_or(false) {
            return None;
        }
        let start = i;
        while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'>' && b[i] != b'/' {
            i += 1;
        }
        let name = self.s[start..i].to_ascii_lowercase();
        let (mut attrs, mut closed) = (Vec::new(), false);
        loop {
            while i < b.len() && (b[i].is_ascii_whitespace() || b[i] == b'/') {
                closed = b[i] == b'/';
                i += 1;
            }
            if i >= b.len() || b[i] == b'>' {
                i = (i + 1).min(b.len());
                break;
            }
            let k = i;
            i += 1;
            while i < b.len() && !b[i].is_ascii_whitespace() && !matches!(b[i], b'=' | b'>' | b'/') {
                i += 1;
            }
            let key = self.s[k..i].to_ascii_lowercase();
            while i < b.len() && b[i].is_ascii_whitespace() {
                i += 1;
            }
            let mut value = "";
            if i < b.len() && b[i] == b'=' {
                i += 1;
                while i < b.len() && b[i].is_ascii_whitespace() {
                    i += 1;
                }
                if i < b.len() && (b[i] == b'"' || b[i] == b'\'') {
                    let quote = b[i];
                    let v = i + 1;
                    i = v;
                    while i < b.len() && b[i] != quote {
                        i += 1;
                    }
                    value = &self.s[v..i];
                    i = (i + 1).min(b.len());
                } else {
                    let v = i;
                    while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'>' {
                        i += 1;
                    }
                    value = &self.s[v..i];
                }
            }
            attrs.push((key, decode_entities(value)));
        }
        self.i = i;
        Some(if closing { Token::Close(name) } else { Token::Open { name, attrs, closed } })
    }
}

impl<'a> Iterator for Tokens<'a> {
    type Item = Token<'a>;
    fn next(&mut self) -> Option<Token<'a>> {
        loop {
            let rest = &self.s[self.i..];
            if rest.is_empty() {
                return None;
            }
            if !rest.starts_with('<') {
                let end = rest.find('<').unwrap_or(rest.len());
                self.i += end;
                return Some(Token::Text(&rest[..end]));
            }
            if rest.starts_with("<!--") {
                self.i = rest.find("-->").map(|e| self.i + e + 3).unwrap_or(self.s.len());
                continue;
            }
            if rest.starts_with("<!") || rest.starts_with("<?") {
                self.i = rest.find('>').map(|e| self.i + e + 1).unwrap_or(self.s.len());
                continue;
            }
            match self.tag() {
                Some(t) => return Some(t),
                None => {
                    self.i += 1; // a lone "<" is text
                    return Some(Token::Text("<"));
                }
            }
        }
    }
}

fn tokens(s: &str) -> Tokens<'_> {
    Tokens { s, i: 0 }
}

/// Dropped with everything inside them.
const DROP: &[&str] = &["script", "iframe", "object", "embed", "applet", "noscript", "template", "frame", "frameset", "svg", "math", "title", "audio", "video", "canvas", "select", "textarea", "noembed", "noframes", "xmp", "plaintext"];
/// Void in that list: there is no closing tag to look for.
const DROP_VOID: &[&str] = &["embed", "frame"];

const KEEP: &[&str] = &[
    "a", "abbr", "address", "article", "aside", "b", "big", "blockquote", "br", "caption", "center", "cite", "code", "col", "colgroup", "dd", "del", "details", "dfn", "div",
    "dl", "dt", "em", "figcaption", "figure", "font", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "i", "img", "ins", "kbd", "li", "main", "mark", "nav", "ol",
    "p", "pre", "q", "s", "samp", "section", "small", "span", "strike", "strong", "sub", "summary", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "time", "tr", "tt", "u",
    "ul", "var", "wbr",
];

const ATTRS: &[&str] = &[
    "align", "alt", "bgcolor", "border", "cellpadding", "cellspacing", "class", "color", "cols", "colspan", "dir", "face", "height", "id", "lang", "noshade", "nowrap", "role", "rows",
    "rowspan", "size", "span", "start", "style", "summary", "title", "type", "valign", "value", "width",
];

/// Host or path fragments that belong to open-tracking services; the Android app's list.
const TRACKER_HINTS: &[&str] = &[
    "/track/open", "/wf/open", "/open.php", "/o.gif", "/open.gif", "/pixel", "pixel.", "/beacon", "/t.gif", "list-manage.com/track", "mailtrack", "t.hubspotemail.net", "hubspotlinks",
    "track.hubspot", "sendgrid.net/wf", "mandrillapp.com/track", "mailchimp", "mcusercontent", "exacttarget", "sfmc-content", "cmail19.com", "cmail20.com", "createsend", "mixmax.com",
    "yesware", "bananatag", "streak.com", "getnotify", "superhuman.com", "mailsuite", "trk.", "email.mg.", "/e/o/", "emltrk", "mailstat", "klclick", "klaviyo", "customeriomail",
    "intercom-mail", "convertkit", "ck.page", "substack.com/o/", "awstrack.me", "sparkpostmail", "mktdns", "mkt.com/trk", "salesloft", "outreach.io", "apollo.io",
];

fn is_tracker(src: &str, attrs: &[(String, String)]) -> bool {
    let src = src.to_ascii_lowercase();
    let get = |k: &str| attrs.iter().find(|(n, _)| n == k).map(|(_, v)| v.trim().to_ascii_lowercase()).unwrap_or_default();
    let style: String = get("style").chars().filter(|c| !c.is_whitespace()).collect();
    let one = |v: String| matches!(v.trim_end_matches("px"), "0" | "1");
    let has = |p: &str| style.split(';').any(|d| d == p);
    let tiny = one(get("width")) || one(get("height")) || ["width:0", "width:1px", "width:0px", "height:0", "height:1px", "height:0px"].iter().any(|p| has(p));
    let hidden = ["display:none", "visibility:hidden", "opacity:0"].iter().any(|p| has(p));
    let hinted = TRACKER_HINTS.iter().any(|h| src.contains(h));
    tiny && (hinted || src.contains('?') || src.len() > 60) || hidden && hinted
}

/// CSS with everything that could fetch something taken out. Unless pictures are wanted, that includes theirs.
fn safe_css(css: &str, remote: bool) -> String {
    let lower = css.to_ascii_lowercase();
    // An escape can spell any of the words below, and no ordinary mail needs one.
    if css.contains('\\') || lower.contains("expression(") || lower.contains("javascript:") || lower.contains("-moz-binding") || lower.contains("behavior:") {
        return String::new();
    }
    let mut out = String::with_capacity(css.len());
    let mut i = 0;
    while i < css.len() {
        if lower[i..].starts_with("@import") {
            i += css[i..].find(';').map(|e| e + 1).unwrap_or(css.len() - i);
        } else if lower[i..].starts_with("url(") {
            let end = css[i..].find(')').map(|e| e + 1).unwrap_or(css.len() - i);
            let target = css[i + 4..i + end].trim_end_matches(')').trim().trim_matches(|c| c == '"' || c == '\'').to_string();
            if remote && target.to_ascii_lowercase().starts_with("https://") && !target.contains(['"', '\'', '(', ')', '<']) {
                out.push_str(&format!("url('{target}')"));
            } else {
                out.push_str("none");
            }
            i += end;
        } else if lower[i..].starts_with("image-set(") || lower[i..].starts_with("src(") {
            out.push_str("none(");
            i += css[i..].find('(').unwrap() + 1;
        } else {
            let c = css[i..].chars().next().unwrap();
            if c != '<' {
                out.push(c);
            }
            i += c.len_utf8();
        }
    }
    out
}

pub struct Safe {
    pub html: String,
    /// Pictures that would load from the sender's servers and were not.
    pub blocked: usize,
}

/// Mail HTML that is safe to show. `remote` is whether the person asked for this message's pictures;
/// tracking pixels are left out either way. `cid` answers a picture that came inside the message.
pub fn sanitize(html: &str, remote: bool, cid: &dyn Fn(&str) -> Option<String>) -> Safe {
    let mut out = String::with_capacity(html.len());
    let mut blocked = 0;
    let mut open: Vec<String> = Vec::new();
    let mut it = tokens(html);
    while let Some(t) = it.next() {
        match t {
            Token::Text(t) => out.push_str(&t.replace('<', "&lt;").replace('>', "&gt;")),
            Token::Open { name, attrs, closed } => {
                if name == "style" {
                    let css = safe_css(it.raw_until_close("style"), remote);
                    if !css.trim().is_empty() {
                        out.push_str(&format!("<style>{css}</style>"));
                    }
                    continue;
                }
                if DROP.contains(&name.as_str()) {
                    if !closed && !DROP_VOID.contains(&name.as_str()) {
                        it.raw_until_close(&name);
                    }
                    continue;
                }
                // The colours a message puts on its body belong on something, since its body is not ours.
                let name = if name == "body" { "div".to_string() } else { name };
                if !KEEP.contains(&name.as_str()) {
                    continue;
                }
                let mut tag = format!("<{name}");
                let mut put = |k: &str, v: &str| tag.push_str(&format!(" {k}=\"{}\"", escape(v)));
                if name == "img" {
                    let src = attrs.iter().find(|(k, _)| k == "src").map(|(_, v)| v.trim().to_string()).unwrap_or_default();
                    let lower = src.to_ascii_lowercase();
                    if is_tracker(&src, &attrs) {
                        continue;
                    }
                    let mut shown = None;
                    if let Some(id) = lower.strip_prefix("cid:").map(|_| src[4..].trim_matches(|c| c == '<' || c == '>').to_string()) {
                        shown = cid(&id);
                    } else if lower.starts_with("data:image/") && !lower.starts_with("data:image/svg") {
                        shown = Some(src.clone());
                    } else if lower.starts_with("https://") || lower.starts_with("http://") {
                        if remote {
                            // Asked for over https or not at all: over http the network would see what is being read.
                            shown = Some(format!("https://{}", src.split_once("://").unwrap().1));
                        } else {
                            blocked += 1;
                        }
                    }
                    let Some(shown) = shown else {
                        // Its description stands in for a picture that isn't here, rather than a broken one.
                        let alt = attrs.iter().find(|(k, _)| k == "alt").map(|(_, v)| v.trim()).unwrap_or_default();
                        if !alt.is_empty() {
                            out += &format!("<span>{}</span>", escape(alt));
                        }
                        continue;
                    };
                    put("src", &shown);
                }
                for (k, v) in &attrs {
                    if k == "style" {
                        let css = safe_css(v, remote);
                        if !css.is_empty() {
                            put("style", &css);
                        }
                    } else if ATTRS.contains(&k.as_str()) {
                        put(k, v);
                    } else if k == "href" && name == "a" {
                        let clean: String = v.trim().chars().filter(|c| !c.is_control()).collect();
                        let l = clean.to_ascii_lowercase();
                        if ["http://", "https://", "mailto:", "tel:"].iter().any(|p| l.starts_with(p)) {
                            put("href", &clean);
                        }
                    }
                }
                tag.push('>');
                out.push_str(&tag);
                if !matches!(name.as_str(), "br" | "hr" | "img" | "col" | "wbr") {
                    open.push(name);
                }
            }
            Token::Close(name) => {
                let name = if name == "body" { "div".to_string() } else { name };
                if let Some(at) = open.iter().rposition(|n| *n == name) {
                    open.remove(at);
                    out.push_str(&format!("</{name}>"));
                }
            }
        }
    }
    for name in open.iter().rev() {
        out.push_str(&format!("</{name}>"));
    }
    Safe { html: out, blocked }
}

/// The page a message is shown in. The policy lets nothing load but what is inside the page and, when
/// asked for, pictures over https; there are no scripts for it to run.
pub fn page(safe_html: &str, remote: bool) -> String {
    let images = if remote { "data: https:" } else { "data:" };
    format!(
        "<!doctype html><html><head><meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src {images}; style-src 'unsafe-inline'\">\
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>\
html,body{{margin:0;padding:0;background:#fff;color:#000;font-family:sans-serif;font-size:16px;line-height:1.45;word-wrap:break-word;overflow-wrap:anywhere}}\
img{{max-width:100%;height:auto}}table{{max-width:100%!important}}pre{{white-space:pre-wrap}}\
blockquote{{margin:0 0 0 .6em;padding-left:.8em;border-left:2px solid #c1c1c1;color:#555}}a{{color:#1F3354}}</style></head><body>{safe_html}</body></html>"
    )
}

/// A message that has only text, as HTML: links can be tapped and quoted lines are dimmed.
pub fn from_plain(text: &str) -> String {
    let mut out = String::from("<div style=\"white-space:pre-wrap\">");
    for (i, line) in text.lines().enumerate() {
        if i > 0 {
            out.push('\n');
        }
        let linked = link(line);
        if line.trim_start().starts_with('>') {
            out.push_str(&format!("<span style=\"color:#8c8c8c\">{linked}</span>"));
        } else {
            out.push_str(&linked);
        }
    }
    out.push_str("</div>");
    out
}

fn link(line: &str) -> String {
    let mut out = String::new();
    let mut rest = line;
    loop {
        let Some(at) = [rest.find("https://"), rest.find("http://")].into_iter().flatten().min() else {
            out.push_str(&escape(rest));
            return out;
        };
        let tail = &rest[at..];
        let end = tail.find(|c: char| c.is_whitespace() || matches!(c, '<' | '>' | '"' | ')' | ']')).unwrap_or(tail.len());
        let url = tail[..end].trim_end_matches(['.', ',', ';', ':', '!', '?', '\'']);
        out.push_str(&escape(&rest[..at]));
        out.push_str(&format!("<a href=\"{0}\">{0}</a>", escape(url)));
        rest = &tail[url.len()..];
    }
}

pub fn escape(t: &str) -> String {
    t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Readable text from HTML. Paragraphs survive; layout tables become lines.
pub fn to_text(html: &str) -> String {
    let mut raw = String::with_capacity(html.len() / 2);
    let mut it = tokens(html);
    while let Some(t) = it.next() {
        match t {
            Token::Text(t) => {
                let t = decode_entities(t);
                raw.extend(t.chars().map(|c| if c == '\n' || c == '\r' || c == '\t' { ' ' } else { c }));
            }
            Token::Open { name, attrs, closed } => match name.as_str() {
                "style" | "head" => {
                    it.raw_until_close(&name);
                }
                n if DROP.contains(&n) => {
                    if !closed && !DROP_VOID.contains(&n) {
                        it.raw_until_close(&name);
                    }
                }
                "br" => raw.push('\n'),
                "hr" => raw.push_str("\n\u{2014}\u{2014}\u{2014}\n"),
                "li" => raw.push_str("\n\u{2022} "),
                "p" | "div" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "table" | "blockquote" | "section" | "article" | "ul" | "ol" | "pre" => raw.push('\n'),
                "img" => {
                    if let Some((_, alt)) = attrs.iter().find(|(k, v)| k == "alt" && !v.trim().is_empty() && v.len() <= 80) {
                        raw.push_str(&format!(" {alt} "));
                    }
                }
                _ => {}
            },
            Token::Close(name) => match name.as_str() {
                "p" | "div" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "tr" | "table" | "blockquote" | "section" | "article" | "header" | "footer" | "ul" | "ol" | "pre" => raw.push('\n'),
                "td" | "th" => raw.push(' '),
                _ => {}
            },
        }
    }
    let mut out = String::with_capacity(raw.len());
    let mut blank = 0;
    for line in raw.split('\n') {
        let line = line.split(|c: char| matches!(c, ' ' | '\u{a0}' | '\u{200b}' | '\u{200c}' | '\u{200d}' | '\u{feff}' | '\u{34f}')).filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" ");
        if line.is_empty() {
            blank += 1;
            continue;
        }
        if !out.is_empty() {
            out.push_str(if blank > 0 { "\n\n" } else { "\n" });
        }
        blank = 0;
        out.push_str(&line);
    }
    out
}

pub fn decode_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        rest = &rest[at..];
        let name_len = rest[1..].find(|c: char| !(c.is_ascii_alphanumeric() || c == '#')).unwrap_or(rest.len() - 1);
        let name = &rest[1..1 + name_len];
        let terminated = rest.as_bytes().get(1 + name_len) == Some(&b';');
        let value = if name.is_empty() || name_len > 32 {
            None
        } else if let Some(n) = name.strip_prefix('#') {
            let cp = match n.strip_prefix(['x', 'X']) {
                Some(h) => u32::from_str_radix(h, 16).ok(),
                None => n.parse().ok(),
            };
            cp.map(|c| char::from_u32(c).filter(|c| *c != '\0').unwrap_or('\u{fffd}').to_string())
        } else {
            named(name).map(str::to_string).filter(|_| terminated)
        };
        match value {
            Some(v) => {
                out.push_str(&v);
                rest = &rest[1 + name_len + usize::from(terminated)..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn named(n: &str) -> Option<&'static str> {
    Some(match n {
        "amp" | "AMP" => "&", "lt" | "LT" => "<", "gt" | "GT" => ">", "quot" | "QUOT" => "\"", "apos" => "'", "nbsp" => "\u{a0}",
        "ndash" => "–", "mdash" => "—", "hellip" => "…", "rsquo" => "’", "lsquo" => "‘", "rdquo" => "”", "ldquo" => "“", "sbquo" => "‚", "bdquo" => "„", "bull" => "•", "middot" => "·",
        "copy" => "©", "reg" => "®", "trade" => "™", "euro" => "€", "pound" => "£", "yen" => "¥", "cent" => "¢", "times" => "×", "divide" => "÷", "deg" => "°", "plusmn" => "±",
        "frac12" => "½", "frac14" => "¼", "frac34" => "¾", "laquo" => "«", "raquo" => "»", "zwnj" | "zwj" | "shy" => "", "ensp" | "emsp" | "thinsp" => " ", "sect" => "§", "para" => "¶",
        "iexcl" => "¡", "iquest" => "¿", "rarr" => "→", "larr" => "←", "eacute" => "é", "egrave" => "è", "ecirc" => "ê", "euml" => "ë", "aacute" => "á", "agrave" => "à", "acirc" => "â",
        "atilde" => "ã", "auml" => "ä", "ouml" => "ö", "uuml" => "ü", "Auml" => "Ä", "Ouml" => "Ö", "Uuml" => "Ü", "Eacute" => "É", "szlig" => "ß", "ccedil" => "ç", "ntilde" => "ñ",
        "oacute" => "ó", "ograve" => "ò", "ocirc" => "ô", "otilde" => "õ", "uacute" => "ú", "ugrave" => "ù", "ucirc" => "û", "iacute" => "í", "igrave" => "ì", "icirc" => "î", "oslash" => "ø",
        "aring" => "å", "aelig" => "æ", "check" => "✓", "hearts" => "♥", "star" => "☆",
        _ => return None,
    })
}

/// What the author wrote this time: attribution lines, quoted history and the signature left out.
/// Never empty for a message that isn't: a pure forward is shown as it is.
pub fn new_content(text: &str) -> String {
    let lines: Vec<&str> = text.lines().collect();
    let opens_quote = |i: usize| {
        let l = lines[i].trim();
        let said = [("On ", "wrote:"), ("Le ", "a écrit :"), ("Le ", "a écrit:"), ("Am ", ":"), ("El ", "escribió:"), ("Il ", "ha scritto:"), ("Em ", "escreveu:"), ("Op ", ":")];
        let attribution = l.contains(|c: char| c.is_ascii_digit()) && said.iter().any(|(a, b)| l.starts_with(a) && l.ends_with(b) && (*b != ":" || l.contains("schrieb") || l.contains("schreef")));
        let marker = l.starts_with("--") && (l.contains("Original Message") || l.contains("Forwarded message"));
        let outlook = l.starts_with("From: ") && lines.get(i + 1).map(|n| n.trim_start().starts_with("Sent:") || n.trim_start().starts_with("Date:")).unwrap_or(false);
        attribution || marker || outlook || (l.len() >= 20 && l.chars().all(|c| c == '_'))
    };
    let mut end = lines.len();
    for i in 0..lines.len() {
        if lines[i].trim_end() == "--" || opens_quote(i) {
            end = i;
            break;
        }
    }
    while end > 0 && (lines[end - 1].trim().is_empty() || lines[end - 1].trim_start().starts_with('>')) {
        end -= 1;
    }
    let out = lines[..end].join("\n").trim().to_string();
    if out.is_empty() { text.trim().to_string() } else { out }
}

/// One line for the list: new content, spaces collapsed, cut between words.
pub fn preview(text: &str) -> String {
    let flat = new_content(text).split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= 200 {
        return flat;
    }
    let cut: String = flat.chars().take(200).collect();
    let at = cut.rfind(' ').filter(|p| *p > 100).unwrap_or(cut.len());
    format!("{}…", cut[..at].trim_end_matches([',', ';', ':', '-']))
}

/// RFC 3676 format=flowed: lines that end in a space are put back together.
pub fn unflow(text: &str, del_sp: bool) -> String {
    let mut out: Vec<String> = Vec::new();
    let mut open: Option<(usize, String)> = None;
    let close = |open: &mut Option<(usize, String)>, out: &mut Vec<String>| {
        if let Some((depth, p)) = open.take() {
            out.push(if depth > 0 { format!("{} {p}", ">".repeat(depth)) } else { p });
        }
    };
    for raw in text.replace("\r\n", "\n").split('\n') {
        let unquoted = raw.trim_start_matches('>');
        let depth = raw.len() - unquoted.len();
        let mut line = unquoted.strip_prefix(' ').unwrap_or(unquoted);
        if open.as_ref().map(|(d, _)| *d != depth).unwrap_or(false) {
            close(&mut open, &mut out);
        }
        let soft = line.ends_with(' ') && line != "-- ";
        if soft && del_sp {
            line = &line[..line.len() - 1];
        }
        open.get_or_insert((depth, String::new())).1.push_str(line);
        if !soft {
            close(&mut open, &mut out);
        }
    }
    close(&mut open, &mut out);
    out.join("\n").trim_end_matches('\n').to_string()
}

/// `mailto:` (RFC 6068) as header names and values, `to` included.
pub fn mailto(url: &str) -> Option<BTreeMap<String, String>> {
    let rest = url.get(..7).filter(|p| p.eq_ignore_ascii_case("mailto:")).map(|_| &url[7..])?;
    let dec = |s: &str| String::from_utf8_lossy(&crate::structure::percent_decode(s)).into_owned();
    let (to, query) = rest.split_once('?').unwrap_or((rest, ""));
    let mut out = BTreeMap::from([("to".to_string(), dec(to))]);
    for (k, v) in query.split('&').filter_map(|kv| kv.split_once('=')) {
        let k = k.to_lowercase();
        // Only what a person can see and change before sending.
        if ["to", "cc", "bcc", "subject", "body"].contains(&k.as_str()) {
            let v = dec(v);
            out.entry(k).and_modify(|e| *e = if e.is_empty() { v.clone() } else { format!("{e}, {v}") }).or_insert(v);
        }
    }
    Some(out)
}
