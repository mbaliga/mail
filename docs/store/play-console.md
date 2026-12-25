# You've got Mail: Play Console answer sheet

> Only the **deltas** from `Personal-Tracker/store/HOUSE_DEFAULTS.md`, in the shape of
> `csapp/docs/store/play-console.md`.
>
> Revised 2026-12-22 for the release candidate. The answers follow the source; what CI proves is said
> where it applies. Nothing here was seen on a phone.

| | |
|---|---|
| App name (title) | `You've got Mail` (15 of 30 characters; the apostrophe is in `app_name` too) |
| applicationId | `com.asoc.youvegotmail` (permanent once published) |
| Version | `1.0.0`, versionCode `1` (so the changelog is `changelogs/1.txt`) |
| minSdk / targetSdk / compileSdk | `31` / `36` / `36` |
| Category | **Communication** (owner decision, see open questions; the house table has no mail row) |
| Price | Free. No billing library is in the dependencies, so no in-app purchases |
| Contact email | `youvegotmail@asystemofcells.com` |
| Website | `https://asystemofcells.com/youvegotmail` |
| Privacy policy | `https://asystemofcells.com/youvegotmail/privacy` (the text: `in-app/privacy-policy.md`, which also ships in the app under Settings, About) |
| Developer | A System of Cells, `hello@asystemofcells.com` |

**The privacy URL, the website page and the mailbox `youvegotmail@asystemofcells.com` do not exist
yet. The owner must create them, and confirm the page returns 200 to a logged-out reader and that
the alias delivers, before submission.** Play rejects a policy URL that 404s or sits behind a login.

## Store listing files

| File | Limit | Actual |
|---|---|---|
| `title.txt` | 30 | 15 |
| `short_description.txt` | 80 | 79 |
| `full_description.txt` | 4000 | 3986 |
| `changelogs/1.txt` | 500 | about 270 |

Short description: *Email for IMAP, POP3 and JMAP. AI on your phone first, cloud only if you allow.*

The copy follows the house rules (no em dashes, leads with what it refuses, no superlatives). Every
sentence was checked against source; the ones that still need a phone are in the Listing gate below.

## Where this stands

- **Signing.** `.github/workflows/signed-release.yml` builds the Play bundle (MediaPipe split into an
  on-demand module), signs it with the upload key and refuses a debug-signed file. Its secrets are
  `YOUVEGOTMAIL_UPLOAD_KEYSTORE_B64`, `YOUVEGOTMAIL_UPLOAD_KEYSTORE_PASSWORD`,
  `YOUVEGOTMAIL_UPLOAD_KEY_ALIAS`, `YOUVEGOTMAIL_UPLOAD_KEY_PASSWORD` (or the older `ANDROID_` names).
  Without them it still builds and labels the output UNSIGNED.
- **The shrunk build runs.** CI installs the R8 release APK on an Android 16 emulator and goes from first
  run to a refused password, a working sign-in, reading, sending, a restart, Settings and the policy.
- **16 KB pages** and the **merged permissions** are checked in CI on every build.
- **Sign-in.** Google and Microsoft sign-in are off unless the repository variables
  `GOOGLE_SIGN_IN_ENABLED=true` and `MICROSOFT_CLIENT_ID` are set. Off, Gmail uses an app password and
  Outlook.com and Microsoft 365 are shown as unavailable. The listing says exactly that, so edit
  `full_description.txt` when either is turned on.

## Behaviour the answers below rest on

| Fact | Where |
|---|---|
| Unencrypted connections are refused outside the person's own network: mail sockets, HTTP, images in mail. "None" in the manual form works only for a private address | `LocalNetwork.kt`, `Transport.kt`, `Body.kt` |
| The never-to-the-cloud list (finance, security, codes, chosen accounts) applies to every AI task that uses mail | `MailAi.kt`, `PrivacyTest.kt` |
| Removing an account deletes its mail, drafts, outbox, reminders, password and the people known only from it | `MailStore.deleteAccount`, `AccountLifecycleTest.kt` |
| A rule that forwards or auto-replies sends without a tap once it is saved. Forwarding also asks for one confirmation of the address first | `RuleEngine.kt`, `AppGraph.kt` |
| Notifications show one-time codes in the title; the phone's lock-screen setting decides whether they are visible there | `Notifications.kt` |
| The mail database has no encryption of its own beyond Android's; only passwords, tokens and keys go through the Keystore | `KeystoreSecrets.kt` |
| Crash reports stay on the phone unless shared. The stack trace also goes to the system log | `shared-libraries/crash-recovery` |

## Owner decisions this sheet does not make

1. **Category.** Recommended: Communication.
2. **Name.** "You've got mail" is the AOL greeting and a 1998 film title. Play's impersonation and
   intellectual-property policies are the usual cause of a rejected title. Check before committing to it.
3. **Google sign-in in public.** It uses a restricted scope, so it needs Google's verification first.
   Recommended: ship without it.
4. **Account type.** A personal developer account needs a closed test with 12 testers for 14 days
   before production.
5. **Countries.** House default is all.

## App access

You've got Mail cannot answer "all functionality is available without special access". Choose **All
or some functionality is restricted** and give Play a reusable login. Google's rule (as csapp's
sheet records it, help answer 15748846, not re-fetched) is that credentials are valid regardless of
location, bypass 2FA, and unlock all functionality.

What would be needed:

| To see | Needs |
|---|---|
| Add an account, read, send, rules, selection, search | A **throwaway mailbox** at a provider that offers IMAP and SMTP with an app password (a Fastmail test account, or a mailbox on a domain the owner controls). IMAP host, SMTP host, username, app password, 2FA off or bypassed. Fill it with invented mail: a one-time code, a newsletter with `List-Unsubscribe`, a message with an attachment, a conversation of three or more messages, and mail older than 90 days. Give the reviewer the address to send a test message to |
| Instant mail (foreground service) | The same mailbox; steps: Settings, Instant mail on |
| On-device AI | Reviewers' phones may not have Gemini Nano. The app works without any model, with heuristic summaries. The Gemma download needs a Hugging Face token whose account accepted Gemma's licence, which is the owner's account; do not give that out. Offer a screen recording instead |
| Cloud AI | Optional. If you want reviewers to see it, a throwaway key with a small spend limit at one provider, never the owner's main key |
| Google or Microsoft sign-in | Do not rely on these. They depend on the owner's own OAuth registrations (blockers 2 and 3). If they ship, say what test account unlocks them |

## Data safety

Reading: Google defines collection as transmission of data off the device, to anyone, including a
third party's server (help answer 10787469, as csapp's sheet cites it; not re-fetched). On that
reading a mail client that sends and receives mail, and a feature that sends text to a provider
the user chose, both count. The house default "No data collected" is **not** true here.

Nothing goes to A System of Cells. Everything below goes to a party the user configured.

| Data type (Play's list) | What and to whom | Collected | Shared | Purpose |
|---|---|---|---|---|
| **Emails** (Messages) | Mail read from, and every message sent to, the user's mail server. If the user adds a cloud AI provider: message text for the allowed tasks | **Yes** | **Yes, optional** (the AI provider the user chose). The mail provider legs are the user's own service; whether Play counts them as "sharing" is an open question, see below | App functionality |
| **Email address** (Personal info) | The user's address to their mail server, and to the lookup services while setting up an account (domain to `dns.google` and Thunderbird's database; full address to the domain's autoconfig host) | **Yes** | No | App functionality, account management |
| **Name** (Personal info) | The display name the user types, sent in the From header of outgoing mail | **Yes** | No | App functionality |
| **Files and docs** | Attachments the user adds, sent as part of outgoing mail | **Yes** | No | App functionality |
| Contacts | **Not collected.** The app never reads the Contacts provider (no `READ_CONTACTS`). It keeps its own list of correspondents derived from mail, on the phone only | No | No | n/a |
| Location, photos, audio, health, financial info, device IDs, app activity, diagnostics | Not transmitted by the app. (Mail the user receives can contain financial or health text; that is "Emails".) Crash reports stay on the phone unless the user taps share on the recovery screen | No | No | n/a |

Settings for the form:

- **Optional?** Yes for AI and for name; no for mail itself (it is the app's function).
- **Processed ephemerally:** do not claim it for AI text; what a provider keeps is theirs.
- **Encrypted in transit: Yes.** Every connection to the internet uses TLS with the certificate and host
  name checked, and anything else is refused. The exception is a server on the user's own network that
  they type in themselves, which the policy states.
- **Data deletion:** the developer holds no data and there is no account with us. In the app a user can
  remove an account with everything kept because of it, a model, and an AI provider's key.
- **Security practices to tick:** credentials encrypted with a Keystore key; cloud backup and device
  transfer excluded.

Open questions for the form:

- Whether the user's own mail provider counts as "sharing" or "collection" at all. Google's FAQ has
  a user-initiated-transfer exemption for sharing; it does not obviously fit a background sync. Read
  the live wording and decide conservatively, as csapp's sheet did.
- Components that are not ours. **Google ML Kit GenAI, Play services Authorization and MediaPipe**
  are in the build. This sheet cannot see whether any of them transmit usage or diagnostics from
  the app's process; Google's SDK documentation is where that is stated. Read it for the exact
  versions before answering "No diagnostics". The `shared-libraries` modules (feedback, crash
  recovery) contain no network classes and no `INTERNET` permission in the pinned commit (grepped).
- Text to speech: the text goes to whichever engine the user set as the phone default, which the
  app does not control.

Other App content answers are the house defaults: **ads No**, **Advertising ID No**, news No,
COVID No, government No, financial features No, health No. Confirm the Advertising ID answer on the
release AAB with the house grep:
`./gradlew :app:dependencies | grep -i "play-services-ads\|AD_ID"`. Nothing in the catalogue pulls
it in, but transitive dependencies were not resolved here.

## Permissions

Declared in `app/src/main/AndroidManifest.xml`:

| Permission | Why |
|---|---|
| `INTERNET` | Mail servers, lookups, sign-in, model download, AI providers |
| `ACCESS_NETWORK_STATE` | WorkManager's connected-network constraint |
| `POST_NOTIFICATIONS` | New mail, reminders, send failures. The request is made after the first account exists (`MainActivity`) |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC` | The optional "Instant mail" `PushService` (IMAP IDLE or JMAP EventSource). Off by default. Handles Android 15's six-hour cap in `onTimeout` |
| `RECEIVE_BOOT_COMPLETED`, `WAKE_LOCK` | Added by WorkManager, to resume scheduled checks |

CI prints the merged release permissions on every build and fails if one that needs a declaration form
(photos, contacts, location, SMS, exact alarms, advertising ID...) arrives from a library.
`READ_MEDIA_IMAGES` is deliberately not declared: Play reserves it for apps whose main purpose needs all
photos, and the screenshot offer hides itself without it.

There is no SMS, call log, contacts, location, camera, microphone, storage,
`QUERY_ALL_PACKAGES`, `MANAGE_EXTERNAL_STORAGE`, notification-listener or accessibility use in the
source (grepped). The `<queries>` block lists an https `VIEW`, Custom Tabs and a `*/*` `VIEW`
intent, which is package visibility and needs no declaration.

Exported components the app declares: `MainActivity` (launcher; `mailto:` send/view; `SEND` and
`SEND_MULTIPLE` for any type; `message/rfc822` view). `PushService`, `NotificationActionReceiver`
and the `FileProvider` are not exported. The FileProvider serves only the cache directory.

**Forms Play will ask for.**

- **Foreground service declaration (`dataSync`).** Required for apps targeting Android 14 and later.
  Prepare the justification (a persistent connection that delivers new mail within seconds, started
  only when the user turns on Instant mail) and a short video that shows the toggle, the quiet
  notification, and a message arriving.
- **Sensitive and restricted permissions:** none in the manifest need a declaration form.

## Gmail and Google restricted scopes

- The code requests the scope `https://mail.google.com/` (`AndroidTokenProvider.GMAIL_SCOPE`)
  through Google Play services' Authorization API, for IMAP and SMTP over XOAUTH2. That is Google's
  **restricted** Gmail scope (full mailbox access).
- Using a restricted scope in a public app requires Google's OAuth app verification and may need an
  independent security assessment. Whether the assessment applies to an app that keeps all data on the
  device and has no server was **not determined here**. Read Google's current "restricted scope
  verification" page before choosing to ship it.
- The **Limited Use** terms apply to data from Google APIs. This app can send message text to a
  third-party AI provider chosen by the user. Whether that is allowed under Limited Use when it is
  an explicit user setting is an **open question**; the policy carries the required Google
  statement under a marker, and the owner must decide before shipping Google sign-in publicly.
- **What the release candidate does:** Google sign-in is off. Gmail uses an app password, which does not
  use the restricted scope.
- Microsoft's scopes (`IMAP.AccessAsUser.All`, `SMTP.Send`, `offline_access`) are delegated mail
  permissions; Microsoft's own publisher-verification rules were not checked.

## Target API and platform behaviour

- `targetSdk 36` meets the rule as csapp's sheet records it (new apps and updates must target API
  36 from 2026-08-31; help answer 11926878). Not re-fetched. Re-check at submit time.
- minSdk 31. Release is arm64 only.
- The activity calls `enableEdgeToEdge`; `enableOnBackInvokedCallback="true"` is set. Neither was
  seen on a device.

## Content rating, UGC and AI content

- **Questionnaire.** Category `Utility, Productivity, Communication, or Other`. Exchanging messages
  with other people is the whole point here: unlike the house apps, the user sends messages to arbitrary people.
  **Do not paste the house "No" to the interaction question.** The IARC wording is visible only in
  the Console; read it, answer what the app does, and accept the rating it gives (it may carry a
  "users interact" notice). Expect a low rating, do not promise it.
- **Ads: No.** There is no ad code in the source (grepped for ad and analytics SDK names).
- **Target audience: 18 and over**, not designed for children.
- **AI-generated content policy.** Google asks apps that generate content with AI for in-app
  reporting. csapp's sheet records that productivity uses such as AI-suggested email drafts are
  scoped out; that was not re-read. The app labels every model-written line with a provenance mark
  (on this phone or a cloud model) but has no report or flag control. Unresolved: check what Console
  asks.
- Rules that forward or auto-reply send mail without a confirmation. Play's spam and messaging
  policies were not re-read; the reply path skips lists and automated mail.

## Images

The icon is committed; the rest is not (`fastlane/metadata/android/en-US/images/README.md`).

- **512 px store icon:** `images/icon.png`, 512x512.
- **Feature graphic 1024x500:** not created.
- **Screenshots:** device only, with fabricated mail (see the README there). No screenshot may show
  a real mailbox or a key.

## Listing gate

`HOUSE_DEFAULTS.md` 4.3 rule 4: never claim behaviour that is not device-verified. There is no
`VERIFICATION.md` in this repo, so **every row below is unticked**. The copy in `fastlane/` is
drafted and consistent with source, not cleared. Do not upload until each row is ticked on a phone,
or cut the sentence.

| Listing claim | Check on a phone | Ticked |
|---|---|---|
| "Looks up the servers" from an address | Add a custom-domain mailbox; discovery finds IMAP and SMTP | [ ] |
| Mail over IMAP | Add the test mailbox; sync; read; send; archive and see it on the server | [ ] |
| POP3 | Add a POP3 mailbox and fetch | [ ] |
| JMAP | Add a Fastmail account with an API token | [ ] |
| Gmail, Yahoo and iCloud app-password steps | Setup screen shows the steps and the account connects | [ ] |
| Home sentence, tabs and one-line summaries | Home shows count, the two controls, tabs and summaries | [ ] |
| Read aloud | Tap the ear button; speech plays | [ ] |
| Long-press, drag range, select all matching, selection rules, invert | Each on a large mailbox | [ ] |
| Query language, saved views, home tabs from views | Type queries; save one; show it as a tab | [ ] |
| Search the server for older mail | "Search servers too" returns more | [ ] |
| Rules on new mail, schedule, demand; Sieve export | Create, run, export | [ ] |
| Rule forward and auto-reply | Create each; confirm the sent mail and the lists/own-address skip | [ ] |
| Rule written from a sentence | Needs a model; check the rule is shown for review | [ ] |
| Undo, undo send, send later | Each | [ ] |
| Nudge if nobody replies | Send with a nudge; confirm the notification | [ ] |
| Aliases and signature | Add each and send | [ ] |
| Attachments in and out, open, share, Downloads | Each | [ ] |
| Open and save .eml; show original | Each | [ ] |
| Unsubscribe | One-click and mailto and web-page paths | [ ] |
| `mailto:` and share sheet open the composer | Each | [ ] |
| Notifications: per-tab levels, quiet hours, copy code, archive, mark read, inline reply | Each | [ ] |
| JavaScript off; tracker images removed; remote images wait | Open a test mail with a pixel and an image | [ ] |
| Verification-failure warning | A message with failing SPF/DKIM/DMARC | [ ] |
| Gemini Nano | A phone with AICore; a summary is produced | [ ] |
| Gemma download (~555 MB) and use | Download with a Hugging Face token; delete it | [ ] |
| Each named cloud provider | Anthropic, OpenAI, Gemini, Mistral, Groq, OpenRouter, DeepSeek, xAI, Together, Ollama, LM Studio: model list and one task. The description names them all, so each must work or be cut | [ ] |
| Cloud defaults (which tasks are on) | Fresh install, add a key, read the chips | [ ] |
| Redaction before cloud | Inspect a request with a proxy you control | [ ] |
| Cloud used only when no on-device model can do it | Nano present: confirm no cloud call | [ ] |
| Keystore: secrets survive a restart, never plaintext | Reboot, sync; inspect `shared_prefs/sealed.xml` on a debuggable build | [ ] |
| Backup and device transfer exclusion | `adb shell bmgr`, or a device transfer | [ ] |
| Instant mail | Foreground service holds a connection; mail arrives within seconds; Android 15 cap | [ ] |
| Not in the listing; do not add without a row | Google or Microsoft sign-in, tablet two-pane, "12,000 messages in one go" | n/a |

## Pre-submit checklist

- [ ] Publish `in-app/privacy-policy.md` at `https://asystemofcells.com/youvegotmail/privacy`; confirm 200 logged out
- [ ] Create `youvegotmail@asystemofcells.com`; confirm it delivers
- [ ] Settle the name (trademark check)
- [ ] Save the four `ANDROID_*` secrets; run "Signed release (Play upload)"
- [ ] Go through `DEVICE_CHECKS.md` on a phone, then the Listing gate; tick or cut each row
- [ ] Prepare a reviewer mailbox, and the foreground-service video for "Instant mail"
- [ ] Feature graphic, and screenshots with invented mail
- [ ] Re-read the live Data safety and IARC wording at submit time
