# You've got Mail: Play Console answer sheet

> Only the **deltas** from `Personal-Tracker/store/HOUSE_DEFAULTS.md`, in the shape of
> `csapp/docs/store/play-console.md`.
>
> Written 2026-11-29 from source on branch `claude/default-store-listings-u991hc` (HEAD `8471ec5` at
> the time). Source, manifests, dependency catalogue and the pinned `shared-libraries` submodule
> were read. **Nothing was built, no merged manifest was inspected, nothing was run on a device,
> and Google's help pages were not re-fetched today.** Wherever this sheet repeats a Google rule it
> says where the rule came from.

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
| Privacy policy | `https://asystemofcells.com/youvegotmail/privacy` (working copy: `privacy-policy.md`) |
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

- One commit adds a signed-release workflow (`.github/workflows/release.yml`) and env-driven upload
  signing. It builds `:app:bundleRelease` and `:app:assembleRelease`, never uploads, and fails if
  the bundle is signed with the debug key. Whether the four `YOUVEGOTMAIL_UPLOAD_*` secrets exist
  is not recorded here.
- Without `YOUVEGOTMAIL_KEYSTORE_PATH` the release build silently falls back to the **debug**
  signing config (`app/build.gradle.kts`). The workflow guards against that; a local build does not.
- R8 is on for release. No release build, log or mapping exists in the repo, so the shrunk app is
  unverified. The Anthropic SDK, MediaPipe, AppAuth and kotlinx-serialization all need keep rules
  (`proguard-rules.pro` has them) and nobody has run the result.
- The launcher icon was replaced on this branch. The only artwork is 192x192 (see Images).

## Blockers before the first upload

1. **Upload key and release run.** Confirm the secrets exist, run the workflow, inspect the AAB.
2. **Microsoft sign-in is not wired in the release workflow.** `MICROSOFT_CLIENT_ID` is read from
   `local.properties` or the environment (`app/build.gradle.kts`), and `release.yml` does not pass
   it. A workflow-built release therefore has `microsoftConfigured == false`
   (`AndroidTokenProvider`), and Outlook.com and Microsoft 365 accounts, whose presets allow OAuth
   only (`Providers.kt`), cannot be added. The README sells them. Either add the secret and an Entra
   registration, or keep Outlook and Microsoft 365 out of every public claim (the listing already
   does).
3. **Google sign-in needs a Cloud project registered with the Play app signing certificate.** The
   README says to register an Android OAuth client with the signing key's SHA-1. For a Play build
   the certificate that matters is the **app signing** key Play holds, not the upload key. Without
   it the app falls back to an app-password message. See the Gmail section for the policy side.
4. **16 KB page size.** Play requires 16 KB alignment for apps targeting Android 15 and later; this
   rule was not re-fetched today. The app bundles native libraries from MediaPipe
   (`tasks-genai` 0.10.35) and from bundled SQLite. The README says release is arm64 only and about
   66 MB. Nobody has checked their alignment: run `zipalign -c -P 16` or Play's pre-launch check on
   the AAB.
5. **Merged manifest.** See Permissions: library permissions and components are not known until the
   AAB is built.
6. **Store assets** are missing (Images).
7. **Trademark.** "You've got mail" is the AOL greeting and a 1998 film title. This sheet does not
   judge whether that matters for the Play name, but Play's impersonation and intellectual-property
   policies are the usual cause of a rejected title, so check before you commit to the name.

## Code that makes the paperwork untrue

Each row is something the listing, the policy or in-app text would otherwise claim. Fix the code,
cut the feature from the Play build, or keep the weaker wording already used. All were found by
reading source; none was run.

| # | Finding | Where | What it breaks |
|---|---|---|---|
| 1 | **Cleartext is allowed everywhere.** `base-config cleartextTrafficPermitted="true"`, while the file's own comment says "HTTPS everywhere by default". The comment gives a LAN model server (Ollama) as the reason. The Ollama and LM Studio presets default to `http://192.168.1.10`. | `res/xml/network_security_config.xml`, `CloudEngines.kt` | Data safety "encrypted in transit" |
| 2 | **The manual account form can choose "None" for encryption** (it warns in red). Presets and discovery use TLS or STARTTLS. | `AccountSetup.kt:299`, `Transport.kt` | Same |
| 3 | **Translate and Rewrite ignore the "never send to cloud" lists.** They call `intelligence.run` with `Sensitivity.NONE`, and `TRANSLATE` is cloud-allowed by default. Translate passes the whole open message. So a Finance, Security or OTP message, or one in an excluded account, can go to a cloud model when no on-device model answers. The README says "Finance, security and code mail never leave the device unless you change it". | `MailAi.kt` (`translate`, `rewrite`), `ReaderScreen.kt:302`, `AiSettings` | Any "protected mail never leaves" claim. The listing makes none; the policy states the exception |
| 4 | **Account removal leaves residue.** `deleteAccount` removes messages, bodies, embeddings, outbox, drafts and pending ops. `contact` (correspondent names, addresses, counts) and `reminder` rows stay. The in-app text says "Its mail is deleted from this phone". | `MailStore.kt:82`, `Schema.kt`, `SettingsScreen.kt` | "Users can delete data in the app" |
| 5 | **README says "Nothing is sent anywhere without an account or a key you added".** Adding an account first sends the domain (and, to the domain's own autoconfig host, the full address) to `dns.google`, `autoconfig.thunderbird.net` and the domain, unless the domain is a built-in preset. A model download also sends nothing of yours but contacts Hugging Face. | `AutoDiscovery.kt` | The README sentence. The policy lists both |
| 6 | **Rules can forward and auto-reply** from the account without a per-message tap (`RuleEffects.forward/autoReply`, undo window 0). The auto-reply effect skips bulk, automated and own addresses; the forward effect, as written in `AppGraph.kt`, does not check. | `AppGraph.kt`, `Rules.kt` | Any "nothing is sent unless you confirm" claim. The listing says plainly that such a rule sends without asking |
| 7 | **`RECEIVE_BOOT_COMPLETED` is declared with no app receiver.** WorkManager declares and uses it itself. | `AndroidManifest.xml:11` | Permission justification: say WorkManager, or remove the line |
| 8 | **Notifications show one-time codes in the title** (`"482913  ·  Sender"`) with default visibility. | `Notifications.kt` | The policy says this; a stricter lock-screen setting is an owner choice |
| 9 | **The mail database is not encrypted by the app.** Bundled SQLite with no cipher; protection is the app sandbox and device encryption. Only credentials go through the Keystore. | `AppGraph.kt:66`, `KeystoreSecrets.kt` | Any "your mail is encrypted on the phone" claim. The listing and policy do not make it |
| 10 | **Crash recovery 1.4.0** shows the stack trace and can email or WhatsApp it, only when the user taps. It has a "Reset data" path after repeat crashes. The csapp sheet describes a newer 1.5.0 with a set-aside/restore flow; this repo pins 1.4.0 (`app/build.gradle.kts`, submodule). | `shared-libraries/crash-recovery` | The policy describes only what 1.4.0 shows |

Smaller: the version catalogue lists ML Kit Translate, language id and entity extraction, none of
which `app/build.gradle.kts` depends on (the README says Translate is deliberately not used). The
README says feedback is "opt-in"; it is a share chooser the user launches (verified in
`shared-libraries/feedback`).

## Owner decisions this sheet does not make

1. **Category.** Recommended Communication. Confirm.
2. **What the Play build contains.** Cloud AI providers, Google sign-in, Microsoft sign-in, "Instant
   mail" (foreground service) and rule forwarding each change the declarations. The policy has
   markers to cut Google and Microsoft sections.
3. **Whether to keep cleartext** (findings 1 and 2). Removing it for the Play build is the simplest
   way to answer "encrypted in transit: Yes". It is a code change and this task did not touch code.
4. **Name.** Trademark question above.
5. **Translate and Rewrite exclusions** (finding 3). Fix in code, or keep the policy sentence.
6. **Account type and testing rule.** csapp's sheet (fetched 2026-11-04) records that a personal
   developer account created after 2023-11-13 must run a closed test with at least 12 testers for
   14 days before production. This was not re-read today, and whether A System of Cells is a personal
   or organisation account is not recorded.
7. **Countries.** House default is all countries. Mail and AI features have no obvious reason to
   restrict; the owner has not said.
8. **Public listing or internal track first.**
9. **Tablet, foldable and Chromebook claims.** `Theme.kt` has a `wide` flag at 840 dp; nothing here
   confirmed a two-pane layout, and the release build excludes x86_64, so x86 Chromebooks drop out.
   The listing makes no tablet claim.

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
- **Encrypted in transit:** **do not answer Yes until the owner decides** (findings 1 and 2). TLS is
  the default for presets and discovered servers, with certificate and host name checked
  (`endpointIdentificationAlgorithm = "HTTPS"`, unlike csapp's IMAP). But the app allows plaintext
  by user choice and by global config.
- **Data deletion:** the developer holds no data and there is no account. In the app a user can
  remove an account (deletes its mail from the phone, with the residue in finding 4), delete a
  model, and remove a provider key. Everything else goes with Clear storage or uninstall. Say
  "Users can delete some data in the app" rather than all, until finding 4 is fixed.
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
| `RECEIVE_BOOT_COMPLETED` | Finding 7: no app receiver; WorkManager uses its own |

Not yet known, because no AAB was built: permissions and components added by work-runtime (for
example `WAKE_LOCK`), Play services, ML Kit, MediaPipe and AppAuth (its
`RedirectUriReceiverActivity` takes `${appAuthRedirectScheme}`, which the build sets to
`com.asoc.youvegotmail`). **Inspect the merged manifest of the release AAB** and add anything new
here and to the policy's permission table.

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
- **The simplest safe answer:** leave Google sign-in out of the first public build. The Gmail preset
  also offers an app password (`Providers.kt`), which does not use the restricted scope. The
  listing already does not mention Gmail or Outlook.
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

Nothing is committed (`fastlane/metadata/android/en-US/images/README.md`).

- **512 px store icon:** not created. The supplied artwork exists only at
  `app/src/main/res/mipmap-xxxhdpi/ic_launcher.png`, **192x192 RGBA**, and an upscale would be
  blurry. The owner needs the original at 512x512, no alpha.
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
| Yahoo and iCloud app-password steps | Setup screen shows the steps and the account connects | [ ] |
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
| Keyboard shortcuts | With a hardware keyboard | [ ] |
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
| Not in the listing; do not add without a row | Gmail or Outlook sign-in, tablet two-pane, "12,000 messages in one go" | n/a |

## Pre-submit checklist

- [ ] Create `https://asystemofcells.com/youvegotmail/privacy`; confirm 200 logged out
- [ ] Create `youvegotmail@asystemofcells.com`; confirm it delivers
- [ ] Decide the Play build's scope: cloud AI, Google sign-in, Microsoft sign-in, Instant mail, rules that send
- [ ] Decide on cleartext (findings 1 and 2) and on Translate/Rewrite exclusions (finding 3)
- [ ] Settle the name (trademark check)
- [ ] Upload keystore and `YOUVEGOTMAIL_UPLOAD_*` secrets; run the release workflow
- [ ] Inspect the release AAB: merged manifest, R8 output, 16 KB alignment, no AD_ID
- [ ] If Microsoft ships: Entra registration and `MICROSOFT_CLIENT_ID` in the workflow
- [ ] If Google sign-in ships: Cloud project with the Play signing SHA-1, consent screen, verification
- [ ] Walk the Listing gate on a phone; tick or cut each row
- [ ] Prepare reviewer mailbox and the foreground-service video
- [ ] Render the 512 px icon and the feature graphic; take screenshots with invented mail
- [ ] Re-read the live Data safety, IARC, and target API wording at submit time
