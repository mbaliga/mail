# You've got Mail for Ubuntu Touch

A native app: Qt/QML pages over a Rust core, packaged as a confined click. No Waydroid, no JVM.

Add an account with an app password (or a password), an inbox that syncs and is kept, read, compose, reply, forward
(with its files), send, archive, trash, star, mark read, undo, search here and on the server, folders, drafts.

## Not here
- Signing in on Google's or Microsoft's own page, JMAP and POP3. Gmail works with an app password; providers that
  cannot work say so before a password is typed.
- New mail while the app is closed: it checks when it is opened and every three minutes while it is in front. There
  are no notifications.
- Adding files to a message you write. Forwarding keeps the files that came.
- Conversations: messages are listed one by one.
- The Android app's rules, snooze, assistant and server filters.

## The password
Ubuntu Touch has no keychain a confined app can use. The password is in a file of its own, readable by its owner only
(0600), in the app's private folder (0700), which AppArmor keeps other confined apps out of. It is **not encrypted**:
whoever can unlock the phone, or reach it in developer mode, could read it. The sign-in page and the privacy policy
say so.

## Where things are
| | |
|---|---|
| `core/` | the crate `mailcore`: protocols, sanitiser, SQLite store (`db.rs`, the system's library) and `engine.rs`, the app without its screens |
| `core/src/ffi.rs` | the C interface: a method and its arguments as JSON, an answer as JSON |
| `cpp/` | `MailBackend`, which runs slow calls off the screen's thread; icons in any colour; `main.cpp` |
| `qml/` | the pages, `Theme.qml` with the Android app's colours and type |
| `tests/` | `tst_ui.qml` with a stand-in backend; `driver.cpp`, which works the real app on a screen (never in a click) |
| `youvegotmail.apparmor.in` | what the app may do: the network, a web view, and handing a file to another app |

`engine.rs` and `ios/Sources/MailKit/Sync/MailEngine.swift` are the same design in two languages.
`scripts/html-cases.json` holds both sanitisers to the same answers. `providers_table.rs`, the icons and the fonts are
written from the Android app by `scripts/port-providers.py` and `scripts/port-icons.py`; CI fails when they differ.

## Checks and the click
```
ubuntu-touch/scripts/run-tests.sh                                   # packages: see .github/workflows/ubuntu-touch.yml
cd ubuntu-touch && clickable build --arch arm64 && clickable review --arch arm64   # clickable-ut 8.10.0 and Docker
```
`MAIL_DOVECOT=<dir>` after `scripts/dovecot-test-server.sh start <dir>` runs the core against a real server too.
`.github/workflows/ubuntu-touch.yml` does all of it, and works the app on a virtual screen. The 20.04 click for arm64
is the one to publish: 24.04-1.x runs it too.

## To put it in the OpenStore
1. An OpenStore account. The name `youvegotmail.asoc` is permanent once published.
2. The checks in `DEVICE_CHECKS.md`.
3. Upload the click. The OpenStore signs it. The web view and Content Hub are ordinary policy groups and need no
   manual review.
