# Privacy policy: You've got Mail

Last updated: 22 December 2026

You've got Mail is an email app for Android (package com.asoc.youvegotmail), made by **A System of Cells**.

## The short version

A System of Cells receives nothing from the app. There is no server of ours that it talks to, no account with us, no advertising and no analytics.

The app does move data between your phone and services **you** choose: your mail provider and, if you set one up, an AI provider with your own key. If you add a cloud AI key, the text of your mail is sent to that provider for the tasks you allow. The app also contacts a few public services when you add an account or download a model. This page lists each one and what it receives.

## What the app contacts, and what it sends

- **Your mail server** (IMAP, POP3 and SMTP, or JMAP), when mail is checked, when you act on mail and when you send. It receives your username and your password, app password or access token, the commands that read and change your mail, and every message you send with its recipients and attachments. If you make rules that your server can run itself, those rules are stored on the server too, over ManageSieve or JMAP.
- **Address lookup**, only while you add an account the app does not already know: Google's public DNS (dns.google) and Mozilla's Thunderbird database (autoconfig.thunderbird.net) receive the part of your address after the @. The domain's own setup address (autoconfig, or .well-known/autoconfig) receives your full address. If none of them knows the domain, the app also checks whether the usual server names answer, without sending anything.
- **Google**, if you sign in to Gmail with your Google account. Google shows its own consent page for full access to that mailbox. The app receives short-lived access tokens and shows them only to Google's mail servers. Versions without this sign-in use an app password instead.
- **Microsoft**, if you sign in to an Outlook.com or Microsoft 365 account. The sign-in runs in your browser, and the app keeps the resulting tokens encrypted. Versions without this sign-in cannot add these accounts.
- **The AI provider you add**, if you add one. See "Artificial intelligence" below.
- **Hugging Face**, only if you download a model: a request for the file, with your Hugging Face token. Google Play delivers the small add-on that runs it.
- **The senders of your mail**, in two cases. If you tap Load on a message, or turn on "Load remote images", its images are fetched from wherever the sender keeps them, which tells them your network address and that the message was opened. If you tap Unsubscribe, the app tells the mailing list so, by the address the message gives. Images that look like tracking pixels are never fetched.
- **Web pages**, when you tap a link. Your browser opens them; the app never follows a link by itself.

## Encryption on the way

Connections to mail servers, AI providers and everything else above are encrypted with TLS, and the server's certificate and name are checked. The app refuses to send a password or mail over an unencrypted connection to anywhere on the internet. The one exception is a server on your own network that you type in yourself, such as a model running on your computer: that may be unencrypted if you choose so.

## Artificial intelligence

AI is optional. Without a model, summaries are picked from the message itself and sorting uses fixed rules.

**On your phone.** The app can use Gemini Nano through Android's AICore on phones that have it, and a Gemma model that you download. Mail given to these models stays on the phone.

**In the cloud, with your own key.** Nothing goes to a cloud model until you add a provider and its key. From then on, that provider receives text from your mail for the tasks that are switched on in Settings, Intelligence. When you add a key, these are on: writing drafts, rewriting, translation, understanding searches, writing rules from a sentence, and answering questions about your mail. These are off until you turn them on: summaries, conversation summaries, sorting into tabs, dates and tasks, quick replies, the spoken briefing, and the home assistant reading and tidying mail. The model on your phone is tried first unless you change "Prefer this phone's model".

What a task sends:

- Drafts and rewriting: what you typed, the message you are answering, and any messages or copied text you chose as background.
- Translation: the text of the message you are reading.
- Questions about your mail: the question, and excerpts of up to eight matching messages.
- Searches and rules in a sentence: the sentence.
- Summaries, sorting, quick replies, dates and tasks: the sender, some of the recipients, the date, the subject and the text of the message, or of the conversation.
- The spoken briefing: the number of new messages and the names of the tabs they are in.
- The home assistant: your request, and the senders, subjects and text of the messages it looks through.

Before any of this is sent, the app replaces email addresses, phone numbers, card numbers, bank account numbers (IBAN), one-time codes and the tracking part of links with placeholders, and puts them back in the answer. You can turn this off. It does not remove names, amounts or anything else, so personal details in a message can still be sent.

You can name kinds of mail and accounts that are never sent to a cloud model. Finance, security and one-time-code mail are on that list to begin with. The list applies to every task that uses mail. The app sorts mail into these kinds by its own rules, which can be wrong, so do not rely on it for a message that must never leave your phone.

What the provider does with the text is governed by its terms, under your own account with it. We have no agreement with any provider. A daily limit, which you can change, pauses cloud tasks until the next day.

## Your passwords and keys

Mail passwords, app passwords, tokens, AI keys and the Hugging Face token are encrypted with a key held in the Android Keystore. Only the encrypted form is stored. Each one is sent only to the service it belongs to.

## Your mail on this phone

Messages, drafts and attachments you open are kept in the app's private storage, so it can work offline and search. By default it keeps 90 days of mail per account; you can choose more or less. Mail outside that period is removed from the phone at the next sync, not from your mail server. Mail you starred, pinned, snoozed or asked to be reminded about stays. A POP3 account keeps everything its server holds, and your sent mail stays on the phone. This storage is protected by Android's app sandbox and the phone's own encryption. The app does not add a second layer of encryption to it.

The app also keeps on the phone your settings, rules and saved searches, reminders, summaries, and a list of the people in your mail for suggesting addresses. It does not read your phone's contacts.

Android's cloud backup and phone-to-phone transfer are turned off for the app, so none of this is copied elsewhere.

**Notifications** show the sender, the subject or summary, and a preview. For a one-time code they show the code. Your Android settings decide whether that appears on a locked screen.

**The clipboard.** While you write, the app looks at whether something was just copied, and what type it is, to offer to attach it. It reads what was copied only if you accept. You can turn this off.

**Attachments** you open or share are handed to the app you choose. "Save to Downloads" puts a copy in your Downloads folder, where it stays until you delete it.

**Reading aloud** uses the speech engine set on your phone. Some engines use a network service of their own.

## Mail sent without a tap

The app sends mail when you send, schedule or reply, and when you unsubscribe from a list that asks for a message. If you save a rule that forwards or replies, it sends by itself from then on, without asking each time.

## Feedback and crash reports

The app never sends either by itself. Feedback is a message you read in full and send yourself from an app you choose. If the app crashes, it shows the report next time: the error, the app and Android versions, and the phone's model. It leaves the phone only if you share it. The error is also written to Android's system log. An error can contain a fragment of the text the app was handling. Android and Google Play may collect crash information of their own if your phone is set to share it.

## Google's components

The app uses Google Play services, ML Kit and AICore on your phone for Google sign-in, Gemini Nano and delivering the model add-on. They are Google's software under Google's terms.

## Permissions

- **Internet and network state:** to reach the services above, and to check for mail only when the phone is online.
- **Notifications:** new mail, reminders and failed sends. Asked for after you add an account.
- **Foreground service:** only for "Instant mail", which keeps a connection open with a quiet notification. It is off until you turn it on.
- **Run at startup and keep awake:** used by Android's work scheduler to continue scheduled checks after a restart.

The app does not ask for contacts, location, camera, microphone, SMS, calls, photos or storage. You pick files to attach in Android's own file picker.

## Deleting your data

- **Remove an account** in Settings: its mail, drafts, unsent messages and reminders, its saved password, and the people known only from it are deleted from the phone. Nothing is deleted from your mail server.
- **Delete a model** or **remove an AI provider** in Settings, Intelligence: the file, or the key, is deleted.
- **Everything:** clear the app's storage in Android's settings, or uninstall it.

Files you saved to Downloads or shared stay where you put them. To take back access you granted, revoke the app password, token or key at the service that issued it. We hold no data of yours, so there is nothing for us to delete.

## Google user data

The app's use of information received from Google APIs adheres to the Google API Services User Data Policy, including the Limited Use requirements. That information is used only to show, search, organise and send your mail on your phone. It goes to an AI provider only if you add one with your own key and allow a task that needs it.

## Children

You've got Mail is not directed at children, and we collect no personal information from anyone.

## Changes and contact

If this policy changes, the date at the top changes and the new text is published at the same address and in the app.

Questions: youvegotmail@asystemofcells.com
