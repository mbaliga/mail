# You've got Mail for iPhone and iPad

A SwiftUI app over **MailKit**, a Swift port of the portable parts of `:mail-core`. Foundation, Network.framework and
the system's SQLite; no third-party packages. iOS 17 and later.

Add an account with an app password (or a password), an inbox that syncs and is kept, read, compose with files,
reply, forward, send, archive, trash, star, mark read, undo, search here and on the server, folders, drafts.

## Not here
- Signing in on Google's or Microsoft's own page, JMAP and POP3. Gmail works with an app password; providers that
  cannot work say so before a password is typed.
- New mail while the app is closed: it checks when it is opened and every three minutes while it is on screen. There
  are no notifications.
- Conversations: messages are listed one by one.
- The Android app's rules, snooze, assistant and server filters.
- Being the default mail app: Apple grants that entitlement on request.

## Where things are
| | |
|---|---|
| `Sources/MailKit/Net` | `Connector`: hands back an encrypted stream or an error. `AppleConnector` is the only one in the app: TLS from the first byte, or STARTTLS done underneath everything else |
| `Sources/MailKit/{Imap,Smtp,Mime,Intel,Discovery}` | the protocols, reading and writing messages, the HTML sanitiser, one-time codes, the provider table |
| `Sources/MailKit/{Store,Sync}` | the SQLite store and `MailEngine`, the app without its screens |
| `App/Sources` | the pages, the Keychain |
| `Config/Base.xcconfig` | bundle id and versions, the one place for them |
| `project.yml` | XcodeGen's input; the `.xcodeproj` is generated and not kept |

`MailEngine` and `ubuntu-touch/core/src/engine.rs` are the same design in two languages. `scripts/html-cases.json`
holds both sanitisers to the same answers. `ProvidersTable.swift` and the icons are written from the Android app by
`scripts/port-providers.py` and `scripts/port-icons.py`; CI fails when they differ. The fonts are Android's own files.

## What guards what
- The password is in the Keychain, on this device only (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- Mail is in the app's container, encrypted by iOS while the device is locked, and left out of backups.
- A message is shown in a web view that runs no scripts, keeps nothing, and is told by a content policy to load
  nothing. "Load" allows that message's pictures, over https; tracking pixels stay out.
- The app writes no log.

## Build
```
cd ios
swift test                 # MailKit; Linux needs libsqlite3-dev
xcodegen generate          # macOS
xcodebuild test -project YouveGotMail.xcodeproj -scheme YouveGotMail -destination 'platform=iOS Simulator,name=iPhone 17'
```
`MAIL_DOVECOT=<dir>` after `scripts/dovecot-test-server.sh start <dir>` runs MailKit against a real server.
`.github/workflows/ios.yml` does all of it: MailKit on Linux, then again on a simulated iPhone over TLS with the app's own
connector, then the app itself driven on a simulated iPhone and iPad.

## To put it on the App Store
1. An Apple Developer Program membership.
2. App ID `com.asoc.youvegotmail` (permanent once an app is made with it), a distribution certificate, an App Store
   profile, and the app's record in App Store Connect.
3. The GitHub environment `ios-release` with the secrets named in `.github/workflows/ios.yml`.
4. A tag `ios-v1.0.0` makes the signed `.ipa`; uploading it is by hand.
