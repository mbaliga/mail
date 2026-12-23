# Checks on a phone

What only a phone can show. Use the `app-debug` artifact from the CI run, or the Play internal test. Have a
Gmail or iCloud app password ready, and a second address to write to.

1. **First run.** Open the app fresh. A splash, then "You're not set up yet" with a blue link to add an account.
2. **Add Gmail.** Type your address and tap Continue. It shows the steps for an app password and a button that opens Google's page. Paste the password and sign in: Home shows your mail within a minute.
3. **Wrong password.** Add a second account with a wrong password. It says the server didn't accept it and why, and no account is added.
4. **Outlook.** Type an outlook.com address. It says Microsoft accounts can't be added yet, with no password box.
5. **Home.** The sentence shows a believable count. Change both blue phrases, drag across the tabs, and tap the ear: it reads the list aloud.
6. **Read.** Open a message with pictures. They wait for "Load". Swipe to the next message, then back.
7. **Write.** Send a message with a photo to your second address. "Undo" works for ten seconds; after that the message arrives with the photo, and a copy is in Sent on the web.
8. **Act.** Swipe one message to archive and long-press to select several, then delete. Undo works, and the web shows the same.
9. **Notification.** Close the app and send yourself a message. A notification arrives within about 15 minutes, or within seconds with Settings, Instant mail on. Archive from the notification.
10. **Rule.** In Rules, make "from: (your second address), star it". The count of matching mail looks right, and the next message from there arrives starred.
11. **On-device AI** (a phone with Gemini Nano, or after downloading Gemma in Settings, Intelligence). Open a long message and tap Translate or Dates & tasks: an answer appears with a filled disc beside it.
12. **Restart and offline.** Restart the phone in flight mode and open the app: the mail is there, still signed in. Then remove the account in Settings: it asks first, and Home returns to the first-run screen.
13. **Theme file.** Save one from `asystemofcells.dev/themes/maker` and choose it in Settings, Look. The whole file shows first; after "Use it" the bar and rooms take its dark half and the mail sheet its light half, at once and after a restart. "Use the app's own" undoes it. A photo is refused with a reason.
