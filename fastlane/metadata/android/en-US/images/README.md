# images/

Nothing is committed here yet. Play needs these before the first upload
(`Personal-Tracker/store/ASSET_SPECS.md` section 1):

- `icon.png` 512x512, 32-bit PNG, no alpha. **Not created.** The only artwork in the repo is the
  launcher icon at `app/src/main/res/mipmap-xxxhdpi/ic_launcher.png`, which is 192x192 RGBA.
  Scaling that up 2.7 times would give a blurry store icon, so it was left alone. Export the
  original artwork at 512x512 without transparency.
- `featureGraphic.png` 1024x500, no alpha
- `phoneScreenshots/` 2 to 8 frames, 1080x1920 is the safe size. **Device only**: take them on a
  phone. Suggested frames: Home (the sentence, the tabs, the one-line list), a selection with the
  "All matching" sheet, the search room with a query, a rule being written, the Intelligence
  settings with the on-phone and cloud marks.

**Fabricate every piece of mail text, every sender name and every address.** Use a throwaway
mailbox filled with invented messages. Never screenshot a real mailbox, and do not show an API key
or an app password.

Tablet screenshots are only needed if the listing claims a tablet layout. It does not (see the
Listing gate in `docs/store/play-console.md`).
