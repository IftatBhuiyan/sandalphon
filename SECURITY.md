# Security

Sandalphon reads every key you type in order to correct it. That makes its security and privacy properties
the most important thing about it.

## What it does and does not do

- All processing happens on your Mac. What you type is never sent anywhere, and no record of your typing is
  kept: no transcript and no keystroke log.
- It only goes online to check for, and download, updates from this repository's GitHub releases. Automatic
  checks can be turned off in Settings, and updates are verified with an EdDSA signature before they are
  installed.
- To fit corrections to how you write, it keeps one file,
  `~/Library/Application Support/Sandalphon/user.json`, with: words and short phrases (up to three words) you
  have typed more than once, with their counts; words or phrases whose correction you undid, with how often (undone
  once, a word is left alone for a few minutes; undone on two occasions, it is left alone for good); repairs you made by hand twice the same way, each saved as the mistyped word, what you changed it to
  and the word you typed just before it (only if that is a dictionary word you have typed more than once;
  otherwise nothing is saved), with a count, and a count of other repairs of the same word made only once; and
  the names from your Mac account, so they are never "corrected". Apart from a word whose correction you
  undid, something typed only once is not saved. The file is readable only by your account, excluded from Time Machine, and can be inspected or
  erased from Settings › Privacy.
- Text shortcuts you create in Settings › Shortcuts are stored in
  `~/Library/Application Support/Sandalphon/shortcuts.json`, readable only by your account. They are only what
  you entered there, never anything typed elsewhere, and can be deleted from Settings › Privacy.
- Password fields are invisible to it: macOS withholds their keystrokes from every app. A field that shows
  a password as you type (a "show password" toggle) is an ordinary text field to macOS, so Sandalphon treats
  it like any other; turn Sandalphon off in apps where you type secrets in the open. In an app you turn it off
  in, it makes no corrections and learns nothing, including in that app's pop-up panels once it has identified
  them.
- It contains no analytics, telemetry or crash reporting.
- The skill map (Settings › Style) is drawn from figures measured on public typing research and shipped with
  the app; nothing you type is read to draw it. To lean towards the shape you pulled it to as you use it, the
  app keeps a few numbers in its settings: the shape asked for and the shape reached (two numbers from -3 to
  3 each), the pace, and a count of fixes made and undone since the last step. They say roughly how much has
  been corrected lately and nothing about what was typed, when or where. Forget Everything sets the shape
  reached and the count back to nothing.

## How it is protected

- **Other programs cannot get inside it.** Release builds are signed with a Developer ID, notarized, and use the
  hardened runtime with no exceptions: macOS refuses to load code into it that Apple or the developer did not
  sign, and ignores injection through the environment. The app also ignores its own environment and launch
  arguments.
- **It never types one field's text into another.** A change to an earlier word is made only after the field
  has been read and found to hold what was typed, and only while focus is still in that same field. Text that
  was already in a field (a web page can put it there) never sets off a text shortcut.
- **Nothing else can ask it for what you typed.** It has no network listener and no scripting interface. The
  `sandalphon://` link only opens a page of its settings; the right-click service only returns the corrected
  form of the text it was handed.
- **No logs.** There is no debug log in the app people install. (Builds made from source with
  `scripts/build-app.sh --diagnostics` have one for development; it records positions and states, never text.)
- **Its files** are created readable only by your account, in a folder readable only by your account, and only
  hold words made of letters and apostrophes: something with a digit or a symbol in it is never saved.
- **Updates** come only from the address built into the app, and are checked against a signature (EdDSA)
  before they are unpacked, on top of Apple's notarization.
- **Leaning cannot push it past what was tested.** The engine only ever runs on one of 49 fixed sets of
  thresholds, each measured before the release. Whatever is stored for the lean, by you or by another
  program, is brought back into range when it is read, so it never runs with numbers nobody measured.

What it cannot protect against: a program already running as you with Accessibility or Input Monitoring
permission can watch the keyboard itself, with or without Sandalphon, and any program running as you can read
or change files in your account, including Sandalphon's two. That is why those files hold so little. They are
not encrypted: encryption with a key kept in the Keychain would keep the learned words from a program that can
only read files, and is being considered; it would not protect what you type as you type it, which no file is
involved in.

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository. You should get a reply
within a week. Reports about anything that could expose what a person types are treated as critical.

## Verifying a download

Release builds are signed with a Developer ID certificate and notarized by Apple. You can check a copy with:

```sh
codesign --verify --deep --strict /Applications/Sandalphon.app
spctl --assess --type execute -vv /Applications/Sandalphon.app
```

The app can also be built from source; see the README.
