# BASIC panel checklist - every version, before done

Run on Mac, iPhone, and Android. A version is NOT done until every row passes on every platform that ships it. Basics only; no new features to pass.

- [ ] Candidate bar/panel shows immediately on focus and on typing (never missing, never blank)
- [ ] Type `You ` -> first candidate is `are`
- [ ] Empty field -> top 5 starter candidates show
- [ ] Typing updates candidates on every keystroke
- [ ] Done button shows and dismisses the panel/keyboard
- [ ] Type `difi` -> sensible completions (difficult/different) in top candidates
- [ ] Type `My what ` -> sensible next word (is) first
- [ ] Type `and all other pla` -> `places`/`platforms` first, not plaza; phrases are not `plaza please`
- [ ] Personal sentence completion: retype a previously typed sentence mid-sentence (e.g. `I keep seeing the same dreaded `) -> personal completion (`dialog ...`) ranks first
- [ ] Permission: exactly one Accessibility toggle; no Full Disk Access / Automation / Choose Apps to Control dialog (run "Fresh-TCC check" below)
- [ ] Installer launches the app, verifies process + log line, TIS parent + .en (count 2 is correct), no duplicate picker entries
- [ ] Zero warnings build (Xcode + CI)

## Height / clipping (iPhone; also check Android)

- [ ] Empty field: phrase bar AND word bar fully visible (no text cut off by the Q row)
- [ ] While typing: both bars stay fully visible
- [ ] Sizes S, L, XL, portrait and landscape; phrase list open and closed: no clipping
- [ ] Switch apps / reopen the keyboard: bars still full height, bottom key row not cut off
- [ ] Xcode console: no "Unable to simultaneously satisfy constraints" from the keyboard
- [ ] CI: `Tests/ios_layout.swift` passes

## Fresh-TCC check (Mac, manual, real device)

1. Run `sw_vers` and note the macOS version.
2. Quit TemkarKeys, then `tccutil reset Accessibility com.local.inputmethod.TemkarKeys`.
3. In System Settings > Privacy & Security, remove TemkarKeys from Accessibility, Automation and Full Disk Access if listed.
4. Run `./install.sh` from a fresh clone. Expect no permission dialog. If one names Terminal, screenshot it.
5. Launch, open the panel and type in Notes. Expect no dialog. Typing and word suggestions work without Accessibility.
6. Click the panel banner or menu "Grant Accessibility Access…". Expect the setup window, no system dialog.
7. Click **Give Permission** once. Expect only System Settings at Privacy & Security > Accessibility and no dialog at all. If any dialog appears, screenshot it and stop.
8. If TemkarKeys is not listed: click **+**, authenticate if macOS asks, press ⇧⌘G, enter `~/Library/Input Methods/`, select `TemkarKeys.app`, click **Open**.
9. Turn TemkarKeys on. The setup window shows Done; reply suggestions use window context.
10. Turn it off again: typing still works, no dialog or crash.

## Phrase list screen (iPhone, manual, real device)

1. Open the TemkarKeys keyboard in Notes; candidate bars are fully visible.
2. Menu (☰) > Phrase list. The whole list sits above the word bar and keys, and scrolls to the last phrase.
3. Close it. Phrase bar, word bar and keys return to their normal size.
4. Repeat for sizes S, L, XL in portrait and landscape.

## v1.79 basics audit (synthetic/code checks, not device-tested)

- [x] Mac: "You ", "My ", "Hi ", "I " predict; empty/whitespace does not.
- [x] Mac: candidate bar stays visible while typing until new results arrive; menu x clamped on-screen; empty phrase list cannot stay expanded.
- [x] Capitalization: Difi->Difficult, pla->plan, Pla->Plan.
- [x] My -> name in top choices (Mac/Android); My what -> is unchanged.
- [x] iPhone: empty-field top five capitalized (I, The, You, It, We).
- [x] Existing basics rechecked in synthetic tests: empty top five, typing updates, pla, personal sentence, Done, difi, greeting, punctuation, menu, smart/specific replies.
- [ ] Device check still needed on Mac/iPhone/Android (not done for v1.79).
