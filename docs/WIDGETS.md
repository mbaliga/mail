# Home screen widgets

Seven widgets, drawn by Android with the app closed. All resize both ways, from one row (110 x 40 dp) up. They follow light and dark, large text and a screen reader. They ask for no permission.

| Widget | Shows | Press |
|---|---|---|
| Unread | "You've got 12 unread", then each inbox with its count | The unread list. An inbox opens that inbox |
| People | How much unread mail is from people, and how much answers you. After Show: who and what | The same list. A message opens that message |
| Today | How much arrived on the date it names, next to the six days before | That day's mail |
| To send | Not sent, may have gone, waiting, drafts. The most pressing first | The outbox, or the drafts |
| Starred | How many. After Show: who and what | The starred list. A message opens that message |
| Later | How many are snoozed, when the next comes back, reply reminders | The snoozed list |
| Quick start | Write, Find, Inbox, Drafts | Opens there |

No press sends, deletes, archives or marks anything.

## Where it comes from

- `widget/MailFacts.kt` reads the mail store with the app's own queries (`WidgetQueries`). A press opens the same query, so the number and the list agree.
- `widget/Faces.kt` turns facts into words. All words are in `res/values/widgets.xml`.
- `MailWidgets.follow` redraws when the store or an account's check changes: at once, then at most every three seconds during a sync. No timer, no alarm, no network. The app's own sync interval is unchanged.
- The time in the corner is the oldest last check among the accounts, always with its day. The check times are kept in a small private file, because only the process that checked knew them.
- `widget/WidgetOpen.kt` is the fixed list of places a press can lead to. Anything else is ignored.
- Drawing, sizes and the Show choice come from `widget-kit` in the `shared-libraries` submodule.

## Honest states

No account, never checked, nothing there, not checked today, sign in again, and "can't read the mail" each have their own words. "Today" carries its date, so it stays true if it is read tomorrow.

## Private

- Senders and subjects stay hidden until Show is pressed on that widget. Hide is in the same place.
- A code is never shown, even after Show. The message is named "A code to sign in".
- An inbox is named by its provider, or by the part of its address after the @. Never by the whole address.
- The home screen only: the widgets ask not to be offered for the lock screen (Android 16).

## Checked, and not

Pictures at every size, in light, dark and 150% text, come from Shared-Libraries-asoc's `widget-bench`, on an emulator with made-up mail. `MailFactsTest` and `FacesTest` cover what each widget reads and says.

Still to see on a real phone: a redraw after a real sync, a press from a cold start, and other makers' launchers.
