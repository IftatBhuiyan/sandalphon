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
