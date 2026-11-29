# Privacy Policy: You've got Mail

> **Draft for owner review.** Working copy of the hosted page. It describes what the source in
> this repository does, read on 2026-11-29 on branch `claude/default-store-listings-u991hc`. Nothing
> was built in release form or run on a device. Re-check it against the release you publish, and
> against `play-console.md` (the Data safety answers must agree with this page).
>
> Intended hosted URL: **https://asystemofcells.com/youvegotmail/privacy**. Neither the page nor the
> mailbox `youvegotmail@asystemofcells.com` exists yet: the owner must create both and confirm the
> page returns 200 to a logged-out reader before submission.
>
> Items marked `<!-- google-signin -->` and `<!-- microsoft-signin -->` apply only if that sign-in
> ships in the Play build. If one is cut, delete every item carrying its marker and every other
> mention of it. Items marked `<!-- cleartext -->` are to be deleted if the app stops allowing
> unencrypted connections.

**Last updated: 29 November 2026**

You've got Mail is an email app for Android (package `com.asoc.youvegotmail`), made by
**A System of Cells**.

## The short version

A System of Cells receives nothing from the app. We run no server that the app talks to. The app
has no account of ours, no advertising and no analytics code of ours.

The app does move data between your phone and services **you** choose: your mail provider, and
optionally an AI provider with your own key. It also contacts a few public services when you add an
account or download a model. This page lists each one and what it receives.

## What we collect

**Nothing.** We operate no servers that receive data from the app, and the app sends us no crash
reports, usage data, device identifiers or mail. What the app sends to other parties is listed
below, and none of it is sent to us.

## The only services the app contacts

| Service | When | What is sent |
|---|---|---|
| **Your mail server** (IMAP, POP3 or SMTP at the host and port the app found or you typed; or a JMAP server over HTTPS) | When mail is checked, when you act on mail (archive, move, star, delete), and when you send | Your username and password, app password or access token; the commands that read your mail; and every message you send, with its recipients and attachments. The connection is encrypted with TLS by default and the app checks the server's certificate and host name <!-- cleartext -->(if you choose "None" for encryption in the manual account setup, the connection is not encrypted and the app warns you) |
| **Address lookup** (only when you add an account whose domain the app does not already know): Google public DNS over HTTPS (`dns.google`), Mozilla's Thunderbird database (`autoconfig.thunderbird.net`), and the domain's own `autoconfig` and `.well-known/autoconfig` addresses | While you set up an account, before it is saved | The domain of your address to Google DNS and to Thunderbird's database. The **full address** is in the request to the domain's own autoconfig address. Nothing is sent for addresses on the app's built-in provider list |
| <!-- google-signin -->**Google** (Google Play services' Authorization API, then `imap.gmail.com` and `smtp.gmail.com`) | When you add or refresh a Gmail account that uses Google sign-in | Google shows its own consent screen for the scope `https://mail.google.com/`, which gives the app full access to that mailbox over IMAP and SMTP. Google Play services keeps the sign-in; the app receives short-lived access tokens and presents them to Google's mail servers |
| <!-- microsoft-signin -->**Microsoft** (`login.microsoftonline.com`, then `outlook.office365.com` and the Microsoft SMTP server) | When you add or refresh an Outlook.com or Microsoft 365 account | The sign-in runs in your browser. The app asks for the scopes `IMAP.AccessAsUser.All`, `SMTP.Send`, `offline_access`, `openid`, `email` and `profile`, and keeps the refresh state, encrypted. Access tokens go to Microsoft's mail servers |
| **An AI provider you choose** (optional): Anthropic, OpenAI, Google Gemini, Mistral, Groq, OpenRouter, DeepSeek, xAI, Together, or any server address you type, such as Ollama or LM Studio on your own network | Only after you add a provider and key, and only for tasks you allow (see "AI" below) | The text of the task, the app's own fixed instructions, the model name, and your API key. The address is editable in Settings; the text and your key go to whatever address you save there |
| **Hugging Face** (`huggingface.co` and the servers it redirects to) | When you tap Download on a model in Settings | The request for the model file, and the Hugging Face token you typed, if any. No mail is sent |
| **The sender of a message** | When you tap Unsubscribe, or load remote images | Unsubscribe: an HTTPS "one-click" request to the address in the message's `List-Unsubscribe` header, or a mail from your account to the list's `mailto:` address. If the list offers only a web page, the app opens it in your browser instead. Remote images: your phone fetches them from the sender's server, which can see your IP address and that you opened the message. Images are off until you allow them or tap, and images that look like tracking pixels are removed |
| **Web pages you open** | When you tap a link | Your browser handles it. The app does not visit links on its own |

The app contains no advertising or analytics service of its own. It uses Google Play services and
Google's ML Kit and AICore components on your phone for sign-in and for Gemini Nano. Those are
Google's software and have their own privacy terms; see "Components that are not ours" below.

## AI

AI is optional. The app works without any model: summaries are then picked from the message itself
and sorting uses fixed rules.

**On your phone.** The app can use Gemini Nano through Google's AICore, on phones that have it, and
a Gemma model that you download. Mail given to these models stays on the phone. Gemini Nano is
managed by Android: the app does not control how the system downloads or updates it. The Gemma file
is kept in the app's private storage and you can delete it in Settings.

**In the cloud, with your own key.** You choose a provider, paste your key and pick which tasks it
may do. The defaults are:

- Allowed: drafting, rewriting, translation, understanding a typed search, writing a rule from a
  sentence, and answering a question about your mail.
- Not allowed: summaries, conversation summaries, sorting into tabs, extracting dates and tasks,
  quick replies and the spoken briefing.

By default the app tries the models on your phone first and uses the cloud model only when none of
them can do the task. The setting "Prefer this phone's model" turns that off.

What a task sends:

- **Drafting and rewriting:** what you typed, and for a reply the message you are replying to.
- **Translate:** the text of the message you are reading.
- **Ask a question about your mail:** the question, and excerpts of up to eight matching messages.
- **Summaries, sorting, quick replies, dates and tasks** (if you allow them): the sender, some of the
  recipients, the date, the subject and the text of the message, cut to fit the model's limit.
- **Searches and rules in a sentence:** the sentence you typed.
- **The briefing** (if you allow it): a short text with the count of new mail and the tab counts
  shown on Home.

Before text goes to a cloud model, the app replaces email addresses, phone numbers, card numbers
(checked with the Luhn test), IBANs, one-time codes and everything in links after a `?` or `#` with placeholders,
and puts the originals back in the answer. This is on by default and you can turn it off. It does
not remove names, amounts or anything else, so names and other personal details in a message can
still be sent.

Categories and accounts can be marked "never sent to the cloud" (Finance, Security and OTP are
marked by default). **That list is applied to summaries, sorting, quick replies, dates and tasks,
questions about your mail, and drafts that reply to a message. It is not applied to Translate or
Rewrite,** which send the text you point them at. Check this against the build you publish; it
describes version 1.0.0.

A daily token limit (300,000 by default) pauses cloud tasks until the next day. Every line a model
writes is marked as written on the phone or by a cloud model.

The app does not choose or recommend a provider and has no agreement with any of them. What a
provider does with the text is governed by that provider's terms, under your own account with it.

## Your credentials

Mail passwords, app passwords, API tokens, OAuth refresh state, AI keys and the Hugging Face token
are encrypted with AES-256-GCM using a key held in the Android Keystore (hardware-backed where your
phone has it). Only the encrypted form is written to storage, and the key does not leave the
Keystore. While the app runs, your AI keys are also held in memory.

- **Mail password or app password:** sent to the mail server you configured, and nowhere else.
- <!-- google-signin -->**Google:** the app does not hold your Google password. Google Play services
  manages the sign-in.
- <!-- microsoft-signin -->**Microsoft:** the app keeps the refresh state encrypted.
- **AI key:** sent to the address saved for that provider. Each provider has its own key.

None of these is sent to us.

## Your mail on the phone

The app downloads your messages, headers, bodies and attachments you open, and keeps them in a
database in the app's private storage so it can work offline, search and summarise. By default it
keeps 90 days per account (you can choose 30 days, 1 year or everything) and downloads message
bodies for offline use. The database is protected by Android's app sandbox and the phone's storage
encryption; the app does not add a second layer of encryption to it. Credentials are the exception:
they are encrypted as described above.

The app also keeps, on the phone:

- Drafts, the outbox (including scheduled sends), snoozes and follow-up reminders
- Your settings, rules and saved searches
- A list of the addresses you have written to and received from, with counts (used for suggestions)
- Summaries and categories written by a model, stored with each message

Android cloud backup and phone-to-phone transfer are turned off for the app, so none of this is
copied to your Google account or to a new phone. Mail is downloaded again from your server on the
new phone.

**Notifications.** A new-mail notification shows the sender, the subject or summary, and a preview.
For one-time-code mail it shows the code in the title. Whether this appears on a locked screen is
decided by your Android notification settings. You can set each tab to urgent, normal, silent or
never, and use quiet hours.

**Attachments.** Opening, sharing or forwarding an attachment writes a copy to the app's private
cache and hands it to the app you choose. "Save to Downloads" writes a copy to a folder called
You've got Mail in Downloads. Android may clear the cache; files in Downloads stay until you delete
them.

## Mail the app sends for you

The app sends mail from your account only when you send a message, schedule one, reply from a
notification, tap Unsubscribe on a list that uses a `mailto:` address, or save a rule that forwards
or replies automatically. Once such a rule exists it sends without asking each time. It does not
answer mailing lists, automated mail or your own addresses.

## Sync in the background

The app checks for mail about every 15 minutes by default (you can choose 15, 30, 60 or 180
minutes) while the phone is online, as Android allows, and when you open it. "Instant mail" is off
by default. When you turn it on, the app keeps a connection open to your server in a foreground
service with a quiet notification, so new mail arrives within seconds.

## Feedback and crash reports

Feedback is off until you turn it on. It only builds a message that you read in full and then send
yourself from another app. The app has no way to send it.

If the app crashes, the next launch shows a recovery screen. The report holds the time, the error,
a stack trace, the app version, the Android version, the device maker and model, and memory
figures, and is written to the app's private storage. The error text and stack trace are also
written to the system log. The app sends nothing. The report leaves your phone only if you tap Copy,
Save, Email or WhatsApp on that screen. Separately, if your phone is set to share usage and
diagnostics, Android and Google Play may collect crash data about apps. The app does not control
that. A crash report can contain fragments of text the app was handling when it failed.

## Components that are not ours

- **Google Play services, ML Kit and AICore** provide <!-- google-signin -->Google sign-in and
  Gemini Nano. They run on your phone under Google's terms.
- **Android's text to speech engine** reads Home aloud when you tap the speaker button. The text
  goes to the engine you have set as the phone's default. Some engines can use a network service;
  that is the engine's behaviour and not controlled by the app.
- **Android System WebView** draws HTML mail, with JavaScript, file access and storage turned off.
- **Your browser** opens links and web pages.

## Permissions, and why each exists

| Permission | Why |
|---|---|
| `INTERNET` | To reach your mail servers, the lookup services, a model download, <!-- google-signin -->Google and <!-- microsoft-signin -->Microsoft sign-in, and an AI provider you choose |
| `ACCESS_NETWORK_STATE` | So background checks run only when the phone is online |
| `POST_NOTIFICATIONS` | New-mail, reminder and send-failure notifications. Asked after you add your first account |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC` | The optional "Instant mail" connection, shown with a quiet notification. Off by default |
| `RECEIVE_BOOT_COMPLETED` | Declared by the app. Android's work scheduler also uses it to resume scheduled checks after a restart |

Libraries also add normal permissions such as `WAKE_LOCK`. The app does not ask for contacts,
location, camera, microphone, SMS, call log or storage permissions. Files you attach are chosen with
Android's file picker.

## Keeping and deleting data

The app does not delete your mail on its own, and removes nothing from your mail server unless you
delete or archive it. Mail you delete or archive in the app is changed on the server too, as any
mail client does.

- **Remove an account** (Settings, open the account, Remove): deletes that account's messages,
  bodies, drafts, outbox and pending actions from the phone, and forgets its saved password. It does
  not delete the server copy. It does not remove the list of correspondents described above, or
  reminders.
- **Delete a model** (Settings, Intelligence): removes the downloaded file.
- **Remove an AI provider:** forgets its key.
- **Everything:** Android's Clear storage for the app, or uninstalling, removes all of it from the
  phone. Neither removes files you saved to Downloads or shared out, nor access you granted at the
  provider. To revoke that, revoke the app password or token, or the app's access, at the service
  that issued it.

A System of Cells holds none of your data, so there is nothing for us to delete. <!-- google-signin -->
If you used Google sign-in, you can also revoke the app's access in your Google Account.

## Children

You've got Mail is not directed at children. A System of Cells collects no personal information from
anyone, including children.

## Changes

If this policy changes, the "Last updated" date above changes with it, and the revised policy is
published at this same URL.

## Contact

You've got Mail is made by **A System of Cells**. Questions about this policy or the app:
youvegotmail@asystemofcells.com

<!-- google-signin --><!-- Required if Gmail sign-in ships: -->
You've got Mail's use and transfer to any other app of information received from Google APIs will
adhere to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy),
including the Limited Use requirements. See `play-console.md`, section "Gmail and Google
restricted scopes", for the open question about sending Gmail data to a cloud AI provider.
