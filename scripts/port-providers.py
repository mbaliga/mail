#!/usr/bin/env python3
"""Write the provider tables of the iOS and Ubuntu Touch ports from the Android one.

mail-core/.../discovery/Providers.kt is the only place a provider is edited: hosts, sign-in methods
and the instructions a person reads. Run this after changing it; CI runs it with --check.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KOTLIN = ROOT / "mail-core/src/main/kotlin/dev/aarso/mail/discovery/Providers.kt"
RUST = ROOT / "ubuntu-touch/core/src/providers_table.rs"
SWIFT = ROOT / "ios/Sources/MailKit/Discovery/ProvidersTable.swift"

src = KOTLIN.read_text(encoding="utf-8")


def call_body(text, start):
    """The text between the parenthesis at [start] and its match, strings respected."""
    depth, i = 0, start
    while True:
        c = text[i]
        if c == '"':
            i += 1
            while text[i] != '"':
                i += 2 if text[i] == "\\" else 1
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return text[start + 1:i]
        i += 1


def split_args(body):
    out, depth, cur, i = [], 0, "", 0
    while i < len(body):
        c = body[i]
        if body.startswith("//", i):
            i = body.index("\n", i)
            continue
        if c == '"':
            j = i + 1
            while body[j] != '"':
                j += 2 if body[j] == "\\" else 1
            cur += body[i:j + 1]
            i = j + 1
            continue
        if c == "(":
            depth += 1
        if c == ")":
            depth -= 1
        if c == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += c
        i += 1
    if cur.strip():
        out.append(cur.strip())
    return out


def strings(s):
    return [json.loads('"' + m + '"') for m in re.findall(r'"((?:[^"\\]|\\.)*)"', s)]


AUTH = {"OAUTH2": "oauth2", "APP_PASSWORD": "appPassword", "PASSWORD": "password", "API_TOKEN": "apiToken"}


def template(v):
    fn, host = re.match(r'(\w+)\("([^"]+)"\)$', v).groups()
    return {"imap": (host, 993, "sslTls"), "smtp": (host, 465, "sslTls"), "smtpStartTls": (host, 587, "startTls")}[fn]


providers = {}
for m in re.finditer(r"val (\w+) = ProviderPreset\(", src):
    p = dict(domains=[], mx=[], imap=None, smtp=None, auth=["password"], oauth=None, url=None, steps=[], local=False, supported=True, reason=None)
    for arg in split_args(call_body(src, m.end() - 1)):
        k, v = (x.strip() for x in arg.split("=", 1))
        if k in ("id", "name"): p[k] = strings(v)[0]
        elif k == "domains": p["domains"] = strings(v)
        elif k == "mxSuffixes": p["mx"] = strings(v)
        elif k in ("imap", "smtp"): p[k] = template(v)
        elif k == "auth": p["auth"] = [AUTH[a] for a in re.findall(r"AuthKind\.(\w+)", v)]
        elif k == "oauthProvider": p["oauth"] = strings(v)[0]
        elif k == "appPasswordUrl": p["url"] = strings(v)[0]
        elif k == "setupSteps": p["steps"] = strings(v)
        elif k == "usernameStyle": p["local"] = v.endswith("LOCAL_PART")
        elif k == "supported": p["supported"] = v == "true"
        elif k == "unsupportedReason": p["reason"] = strings(v)[0]
        elif k in ("protocol", "jmapSessionUrl"): pass  # JMAP is not in the ports; such a provider is reached over IMAP
        else: sys.exit(f"{p.get('id')}: this script does not know the field {k}")
    providers[m.group(1)] = p


def order(name):
    body = call_body(src, src.index("listOf(", src.index(f"val {name}: List<ProviderPreset>")) + 6)
    return [x.strip() for x in body.split(",") if x.strip()]


everything = [providers[n] for n in order("all")]
featured = [providers[n]["id"] for n in order("featured")]
assert len(everything) == len(providers), "a provider is missing from Providers.all"


def q(s):  # a string literal both languages read the same way
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def rust():
    opt = lambda s: f"Some({q(s)})" if s else "None"
    t = lambda e: f'Some(ServerTemplate {{ host: {q(e[0])}, port: {e[1]}, security: Security::{"SslTls" if e[2] == "sslTls" else "StartTls"} }})' if e else "None"
    arr = lambda xs: "&[" + ", ".join(map(q, xs)) + "]"
    out = ["// Written by scripts/port-providers.py from mail-core's Providers.kt. Do not edit.", "",
           "use crate::providers::{ProviderPreset, Security, ServerTemplate};", "",
           f"pub static FEATURED: &[&str] = {arr(featured)};", "", "pub static ALL: &[ProviderPreset] = &["]
    for p in everything:
        out += ["    ProviderPreset {", f"        id: {q(p['id'])},", f"        name: {q(p['name'])},", f"        domains: {arr(p['domains'])},",
                f"        mx_suffixes: {arr(p['mx'])},", f"        imap: {t(p['imap'])},", f"        smtp: {t(p['smtp'])},", f"        auth: {arr(p['auth'])},",
                f"        oauth_provider: {opt(p['oauth'])},", f"        app_password_url: {opt(p['url'])},", "        setup_steps: &["]
        out += [f"            {q(s)}," for s in p["steps"]]
        out += ["        ],", f"        username_is_local_part: {str(p['local']).lower()},", f"        supported: {str(p['supported']).lower()},",
                f"        unsupported_reason: {opt(p['reason'])},", "    },"]
    return "\n".join(out + ["];", ""])


def swift():
    opt = lambda s: q(s) if s else "nil"
    t = lambda e: f"ServerTemplate({q(e[0])}, {e[1]}, .{e[2]})" if e else "nil"
    arr = lambda xs: "[" + ", ".join(map(q, xs)) + "]"
    out = ["// Written by scripts/port-providers.py from mail-core's Providers.kt. Do not edit.", "", "extension Providers {",
           f"    static let featuredIds: [String] = {arr(featured)}", "", "    public static let all: [ProviderPreset] = ["]
    # One constant per provider keeps the Swift type checker quick.
    out += [f"        {re.sub('[^a-z0-9]', '', p['id'])}Preset," for p in everything] + ["    ]", "}", ""]
    for p in everything:
        out += [f"private let {re.sub('[^a-z0-9]', '', p['id'])}Preset = ProviderPreset(", f"    id: {q(p['id'])}, name: {q(p['name'])},", f"    domains: {arr(p['domains'])},",
                f"    mxSuffixes: {arr(p['mx'])},", f"    imap: {t(p['imap'])},", f"    smtp: {t(p['smtp'])},",
                "    auth: [" + ", ".join("." + a for a in p["auth"]) + "],", f"    oauthProvider: {opt(p['oauth'])}, appPasswordUrl: {opt(p['url'])},", "    setupSteps: ["]
        out += [f"        {q(s)}," for s in p["steps"]]
        out += ["    ],", f"    usernameIsLocalPart: {str(p['local']).lower()}, supported: {str(p['supported']).lower()},", f"    unsupportedReason: {opt(p['reason'])}", ")", ""]
    return "\n".join(out)


stale = []
for path, text in ((RUST, rust()), (SWIFT, swift())):
    if "--check" in sys.argv:
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            stale.append(str(path.relative_to(ROOT)))
    else:
        path.write_text(text, encoding="utf-8")
if stale:
    sys.exit("Out of step with Providers.kt, run scripts/port-providers.py: " + ", ".join(stale))
print(f"{len(everything)} providers")
