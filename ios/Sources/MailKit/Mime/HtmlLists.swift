import Foundation

/// The sanitiser's lists, the same as in ubuntu-touch/core/src/html.rs: scripts/html-cases.json holds both to them.
enum HtmlLists {
    /// Dropped with everything inside them.
    static let drop: Set<String> = [
        "script", "iframe", "object", "embed", "applet", "noscript", "template", "frame", "frameset", "svg", "math", "title", "audio", "video", "canvas",
        "select", "textarea", "noembed", "noframes", "xmp", "plaintext",
    ]
    /// Void in that list: there is no closing tag to look for.
    static let dropVoid: Set<String> = ["embed", "frame"]
    static let keep: Set<String> = [
        "a", "abbr", "address", "article", "aside", "b", "big", "blockquote", "br", "caption", "center", "cite", "code", "col", "colgroup", "dd", "del",
        "details", "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "font", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "i", "img",
        "ins", "kbd", "li", "main", "mark", "nav", "ol", "p", "pre", "q", "s", "samp", "section", "small", "span", "strike", "strong", "sub", "summary",
        "sup", "table", "tbody", "td", "tfoot", "th", "thead", "time", "tr", "tt", "u", "ul", "var", "wbr",
    ]
    static let attributes: Set<String> = [
        "align", "alt", "bgcolor", "border", "cellpadding", "cellspacing", "class", "color", "cols", "colspan", "dir", "face", "height", "id", "lang",
        "noshade", "nowrap", "role", "rows", "rowspan", "size", "span", "start", "style", "summary", "title", "type", "valign", "value", "width",
    ]
    /// Host or path fragments that belong to open-tracking services; the Android app's list.
    static let trackers: [String] = [
        "/track/open", "/wf/open", "/open.php", "/o.gif", "/open.gif", "/pixel", "pixel.", "/beacon", "/t.gif", "list-manage.com/track", "mailtrack",
        "t.hubspotemail.net", "hubspotlinks", "track.hubspot", "sendgrid.net/wf", "mandrillapp.com/track", "mailchimp", "mcusercontent", "exacttarget",
        "sfmc-content", "cmail19.com", "cmail20.com", "createsend", "mixmax.com", "yesware", "bananatag", "streak.com", "getnotify", "superhuman.com",
        "mailsuite", "trk.", "email.mg.", "/e/o/", "emltrk", "mailstat", "klclick", "klaviyo", "customeriomail", "intercom-mail", "convertkit", "ck.page",
        "substack.com/o/", "awstrack.me", "sparkpostmail", "mktdns", "mkt.com/trk", "salesloft", "outreach.io", "apollo.io",
    ]
    static let entities: [String: String] = [
        "amp": "&", "AMP": "&", "lt": "<", "LT": "<", "gt": ">", "GT": ">", "quot": "\"", "QUOT": "\"", "apos": "'", "nbsp": "\u{a0}", "ndash": "–",
        "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "sbquo": "‚", "bdquo": "„", "bull": "•", "middot": "·",
        "copy": "©", "reg": "®", "trade": "™", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "times": "×", "divide": "÷", "deg": "°", "plusmn": "±",
        "frac12": "½", "frac14": "¼", "frac34": "¾", "laquo": "«", "raquo": "»", "zwnj": "", "zwj": "", "shy": "", "ensp": " ", "emsp": " ", "thinsp": " ",
        "sect": "§", "para": "¶", "iexcl": "¡", "iquest": "¿", "rarr": "→", "larr": "←", "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë",
        "aacute": "á", "agrave": "à", "acirc": "â", "atilde": "ã", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "Eacute": "É",
        "szlig": "ß", "ccedil": "ç", "ntilde": "ñ", "oacute": "ó", "ograve": "ò", "ocirc": "ô", "otilde": "õ", "uacute": "ú", "ugrave": "ù", "ucirc": "û",
        "iacute": "í", "igrave": "ì", "icirc": "î", "oslash": "ø", "aring": "å", "aelig": "æ", "check": "✓", "hearts": "♥", "star": "☆",
    ]
}
