// Written by scripts/port-providers.py from mail-core's Providers.kt. Do not edit.

extension Providers {
    static let featuredIds: [String] = ["gmail", "icloud", "outlook", "m365", "yahoo", "fastmail", "aol"]

    public static let all: [ProviderPreset] = [
        gmailPreset,
        icloudPreset,
        outlookPreset,
        m365Preset,
        yahooPreset,
        aolPreset,
        fastmailPreset,
        protonPreset,
        zohoPreset,
        gmxPreset,
        webdePreset,
        mailcomPreset,
        yandexPreset,
        mailruPreset,
        qqPreset,
        neteasePreset,
        posteoPreset,
        mailboxorgPreset,
        comcastPreset,
        attPreset,
        tonlinePreset,
        orangePreset,
        freePreset,
        liberoPreset,
        seznamPreset,
        naverPreset,
        tutaPreset,
        heyPreset,
    ]
}

private let gmailPreset = ProviderPreset(
    id: "gmail", name: "Gmail",
    domains: ["gmail.com", "googlemail.com"],
    mxSuffixes: ["google.com", "googlemail.com", "smtp.goog"],
    imap: ServerTemplate("imap.gmail.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.gmail.com", 465, .sslTls),
    auth: [.oauth2, .appPassword],
    oauthProvider: "google", appPasswordUrl: "https://myaccount.google.com/apppasswords",
    setupSteps: [
        "Gmail needs an app password for this. Turn on 2-Step Verification in your Google Account first.",
        "Then create one at myaccount.google.com/apppasswords and paste it here. It is 16 letters, and it is not your Google password.",
        "Google Workspace admins may need to allow IMAP for your organisation.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let icloudPreset = ProviderPreset(
    id: "icloud", name: "iCloud",
    domains: ["icloud.com", "me.com", "mac.com"],
    mxSuffixes: ["mail.icloud.com", "icloud.com"],
    imap: ServerTemplate("imap.mail.me.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.mail.me.com", 587, .startTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: "https://account.apple.com/account/manage",
    setupSteps: [
        "iCloud needs an app-specific password. Two-factor authentication must be on for your Apple Account.",
        "Go to account.apple.com → Sign-In and Security → App-Specific Passwords, create one named \"You've got Mail\", and paste it here.",
        "Use your full iCloud address as the username. Resetting your Apple Account password revokes app-specific passwords.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let outlookPreset = ProviderPreset(
    id: "outlook", name: "Outlook.com",
    domains: ["outlook.com", "hotmail.com", "live.com", "msn.com", "passport.com", "hotmail.co.uk", "hotmail.fr", "hotmail.de", "hotmail.it", "hotmail.es", "live.co.uk", "live.fr", "live.de", "live.nl", "outlook.fr", "outlook.de", "outlook.es", "outlook.it", "outlook.co.uk", "outlook.jp", "outlook.in", "windowslive.com"],
    mxSuffixes: [],
    imap: ServerTemplate("outlook.office365.com", 993, .sslTls),
    smtp: ServerTemplate("smtp-mail.outlook.com", 587, .startTls),
    auth: [.oauth2],
    oauthProvider: "microsoft", appPasswordUrl: nil,
    setupSteps: [
        "Microsoft requires signing in with your Microsoft account; passwords are no longer accepted for mail apps.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let m365Preset = ProviderPreset(
    id: "m365", name: "Microsoft 365",
    domains: [],
    mxSuffixes: ["mail.protection.outlook.com", "outlook.com"],
    imap: ServerTemplate("outlook.office365.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.office365.com", 587, .startTls),
    auth: [.oauth2],
    oauthProvider: "microsoft", appPasswordUrl: nil,
    setupSteps: [
        "Sign in with your work or school account.",
        "Your administrator must allow IMAP and SMTP AUTH for your mailbox; some organisations disable them.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let yahooPreset = ProviderPreset(
    id: "yahoo", name: "Yahoo Mail",
    domains: ["yahoo.com", "ymail.com", "rocketmail.com", "yahoo.co.uk", "yahoo.fr", "yahoo.de", "yahoo.it", "yahoo.es", "yahoo.ca", "yahoo.com.au", "yahoo.co.in", "yahoo.com.br", "yahoo.com.mx", "yahoo.co.nz", "yahoo.com.sg"],
    mxSuffixes: ["yahoodns.net"],
    imap: ServerTemplate("imap.mail.yahoo.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.mail.yahoo.com", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: "https://login.yahoo.com/account/security",
    setupSteps: [
        "Create an app password at login.yahoo.com → Account Security → Generate app password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let aolPreset = ProviderPreset(
    id: "aol", name: "AOL Mail",
    domains: ["aol.com", "aim.com", "aol.co.uk", "aol.de", "aol.fr", "verizon.net"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.aol.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.aol.com", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: "https://login.aol.com/account/security",
    setupSteps: [
        "Create an app password at login.aol.com → Account Security → Generate app password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let fastmailPreset = ProviderPreset(
    id: "fastmail", name: "Fastmail",
    domains: ["fastmail.com", "fastmail.fm", "fastmail.cn", "fastmail.de", "fastmail.es", "fastmail.in", "fastmail.jp", "fastmail.net", "fastmail.org", "fastmail.to", "fastmail.uk", "messagingengine.com", "sent.com"],
    mxSuffixes: ["messagingengine.com"],
    imap: ServerTemplate("imap.fastmail.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.fastmail.com", 465, .sslTls),
    auth: [.apiToken, .appPassword],
    oauthProvider: nil, appPasswordUrl: "https://app.fastmail.com/settings/security/integrations",
    setupSteps: [
        "Fastmail speaks JMAP, the modern mail protocol: create an API token with Mail and Submission access in Settings → Privacy & Security → Integrations.",
        "Or use an app password for IMAP and SMTP.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let protonPreset = ProviderPreset(
    id: "proton", name: "Proton Mail",
    domains: ["proton.me", "protonmail.com", "protonmail.ch", "pm.me"],
    mxSuffixes: ["protonmail.ch"],
    imap: nil,
    smtp: nil,
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: false,
    unsupportedReason: "Proton Mail has no IMAP or JMAP of its own. It opens to other mail apps only through Proton Mail Bridge, which runs on a computer, so it can't be added on a phone."
)

private let zohoPreset = ProviderPreset(
    id: "zoho", name: "Zoho Mail",
    domains: ["zoho.com", "zohomail.com", "zoho.eu", "zohomail.eu", "zoho.in", "zohomail.in"],
    mxSuffixes: ["zoho.com", "zoho.eu", "zoho.in"],
    imap: ServerTemplate("imap.zoho.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.zoho.com", 465, .sslTls),
    auth: [.appPassword, .password],
    oauthProvider: nil, appPasswordUrl: "https://accounts.zoho.com/home#security/app_password",
    setupSteps: [
        "Enable IMAP access in Zoho Mail settings. With two-factor sign-in, create an application-specific password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let gmxPreset = ProviderPreset(
    id: "gmx", name: "GMX",
    domains: ["gmx.com", "gmx.net", "gmx.de", "gmx.at", "gmx.ch", "gmx.co.uk", "gmx.fr", "gmx.es"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.gmx.net", 993, .sslTls),
    smtp: ServerTemplate("mail.gmx.net", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Turn on \"POP3/IMAP access\" in GMX settings → POP3 & IMAP before signing in.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let webdePreset = ProviderPreset(
    id: "webde", name: "WEB.DE",
    domains: ["web.de"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.web.de", 993, .sslTls),
    smtp: ServerTemplate("smtp.web.de", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Turn on \"POP3/IMAP Abruf\" in WEB.DE settings before signing in.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let mailcomPreset = ProviderPreset(
    id: "mailcom", name: "mail.com",
    domains: ["mail.com", "email.com", "usa.com", "post.com", "consultant.com", "myself.com", "europe.com"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.mail.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.mail.com", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let yandexPreset = ProviderPreset(
    id: "yandex", name: "Yandex Mail",
    domains: ["yandex.com", "yandex.ru", "ya.ru", "yandex.ua", "yandex.by", "yandex.kz"],
    mxSuffixes: ["yandex.net", "yandex.ru"],
    imap: ServerTemplate("imap.yandex.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.yandex.com", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: "https://id.yandex.com/security/app-passwords",
    setupSteps: [
        "Allow IMAP in Yandex Mail settings → Email clients, then create an app password for Mail.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let mailruPreset = ProviderPreset(
    id: "mailru", name: "Mail.ru",
    domains: ["mail.ru", "inbox.ru", "list.ru", "bk.ru"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.mail.ru", 993, .sslTls),
    smtp: ServerTemplate("smtp.mail.ru", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Create a password for external apps in your Mail.ru account's security settings and paste it here.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let qqPreset = ProviderPreset(
    id: "qq", name: "QQ Mail",
    domains: ["qq.com", "foxmail.com"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.qq.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.qq.com", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Enable IMAP/SMTP in QQ Mail settings and use the authorization code it gives you as the password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let neteasePreset = ProviderPreset(
    id: "netease", name: "NetEase Mail",
    domains: ["163.com", "126.com", "yeah.net"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.163.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.163.com", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Enable IMAP/SMTP in NetEase settings and use the client authorization code as the password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let posteoPreset = ProviderPreset(
    id: "posteo", name: "Posteo",
    domains: ["posteo.de", "posteo.net", "posteo.at", "posteo.ch", "posteo.eu", "posteo.org", "posteo.uk", "posteo.us"],
    mxSuffixes: [],
    imap: ServerTemplate("posteo.de", 993, .sslTls),
    smtp: ServerTemplate("posteo.de", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let mailboxorgPreset = ProviderPreset(
    id: "mailboxorg", name: "mailbox.org",
    domains: ["mailbox.org"],
    mxSuffixes: ["mailbox.org"],
    imap: ServerTemplate("imap.mailbox.org", 993, .sslTls),
    smtp: ServerTemplate("smtp.mailbox.org", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let comcastPreset = ProviderPreset(
    id: "comcast", name: "Xfinity Connect",
    domains: ["comcast.net"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.comcast.net", 993, .sslTls),
    smtp: ServerTemplate("smtp.comcast.net", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Turn on \"Third Party Access Security\" in Xfinity Connect settings.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let attPreset = ProviderPreset(
    id: "att", name: "AT&T Mail",
    domains: ["att.net", "sbcglobal.net", "bellsouth.net", "pacbell.net", "flash.net", "swbell.net", "ameritech.net"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.mail.att.net", 993, .sslTls),
    smtp: ServerTemplate("smtp.mail.att.net", 465, .sslTls),
    auth: [.appPassword],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Create a secure mail key in your AT&T profile and use it as the password.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let tonlinePreset = ProviderPreset(
    id: "tonline", name: "T-Online",
    domains: ["t-online.de", "magenta.de"],
    mxSuffixes: [],
    imap: ServerTemplate("secureimap.t-online.de", 993, .sslTls),
    smtp: ServerTemplate("securesmtp.t-online.de", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Set an email password (\"E-Mail-Passwort\") in the T-Online customer centre first.",
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let orangePreset = ProviderPreset(
    id: "orange", name: "Orange",
    domains: ["orange.fr", "wanadoo.fr"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.orange.fr", 993, .sslTls),
    smtp: ServerTemplate("smtp.orange.fr", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let freePreset = ProviderPreset(
    id: "free", name: "Free",
    domains: ["free.fr"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.free.fr", 993, .sslTls),
    smtp: ServerTemplate("smtp.free.fr", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let liberoPreset = ProviderPreset(
    id: "libero", name: "Libero",
    domains: ["libero.it", "inwind.it", "blu.it", "iol.it"],
    mxSuffixes: [],
    imap: ServerTemplate("imapmail.libero.it", 993, .sslTls),
    smtp: ServerTemplate("smtp.libero.it", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let seznamPreset = ProviderPreset(
    id: "seznam", name: "Seznam",
    domains: ["seznam.cz", "email.cz", "post.cz"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.seznam.cz", 993, .sslTls),
    smtp: ServerTemplate("smtp.seznam.cz", 465, .sslTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: true,
    unsupportedReason: nil
)

private let naverPreset = ProviderPreset(
    id: "naver", name: "Naver",
    domains: ["naver.com"],
    mxSuffixes: [],
    imap: ServerTemplate("imap.naver.com", 993, .sslTls),
    smtp: ServerTemplate("smtp.naver.com", 587, .startTls),
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
        "Enable IMAP/SMTP in Naver Mail settings.",
    ],
    usernameIsLocalPart: true, supported: true,
    unsupportedReason: nil
)

private let tutaPreset = ProviderPreset(
    id: "tuta", name: "Tuta",
    domains: ["tuta.com", "tutanota.com", "tutanota.de", "tutamail.com", "tuta.io", "keemail.me"],
    mxSuffixes: [],
    imap: nil,
    smtp: nil,
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: false,
    unsupportedReason: "Tuta offers no IMAP or JMAP access, so no other mail app can read it."
)

private let heyPreset = ProviderPreset(
    id: "hey", name: "HEY",
    domains: ["hey.com"],
    mxSuffixes: [],
    imap: nil,
    smtp: nil,
    auth: [.password],
    oauthProvider: nil, appPasswordUrl: nil,
    setupSteps: [
    ],
    usernameIsLocalPart: false, supported: false,
    unsupportedReason: "HEY offers no IMAP or JMAP access, so no other mail app can read it."
)
