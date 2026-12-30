# v1.81 iPhone bar checklist (Not device-tested; simulator/CI keyboard screenshot proof and iPhone check pending)

Simulator/CI (`scripts/ios_keyboard_ui_test.sh`, real keyboard extension, standard size):
- [ ] Empty field: candidate and phrase bars fully visible above the Q row; phrase hittable
- [ ] Typing: bars fully visible; no Q row overlap
- [ ] Phrase list open: bars/list fully visible, phrase hittable, keys hidden; closing restores keys
- [ ] Landscape, empty field: bars fully visible

Real iPhone (PENDING, leave unchecked until tried on the phone):
- [ ] Version shows 1.81
- [ ] Empty field: bar fully visible, phrases tappable, Q row not overlapping
- [ ] Typing: bar fully visible, Q row not overlapping
- [ ] Phrase screen: fully visible, phrases tappable

# v1.80 basics checklist (not device-tested; CI/simulator only)
- [ ] iOS candidate bar visible empty/typing word/phrase; phrase list fully visible
- [ ] Mac panel not overlapping caret; "Yes, do it ma" shows nothing wrong
- [ ] No space after ! ? . , ; refresh immediately after selecting
- [ ] ./install_all.sh Mac+iPhone; team survives pull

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

## macOS Override dialog audit (v1.79, code/docs check, not device-tested)

- TemkarKeys is a proper InputMethodKit input method (IMKInputController); typing/prediction do not need Accessibility.
- Accessibility (AX) is optional context only: after trust is granted it reads focused app/window title, secure-field state, and caret bounds for panel placement/reply context. It does not set AX values or post events to control other apps. macOS still classifies the Accessibility grant itself as controlling other apps, so an Override/confirmation step can appear even for read-only use; being an input method does not exempt that grant.
- Safer: choose **Choose Apps** / scoped access if macOS offers it and allow only the apps where window context is wanted. Prediction still works without Accessibility; only caret placement/window context degrade.
- One-time Override (only if you accept full Accessibility): System Settings > Privacy & Security > Accessibility, enable TemkarKeys, confirm Override when prompted, then relaunch/re-select the input source and verify the warning clears. Do not repeat per install if signing is stable.
- Stable signing: build.sh prefers a stable Apple Development identity (TEMKARKEYS_SIGN_IDENTITY) so TCC grants persist across installs; ad-hoc fallback can duplicate/reset grants and re-trigger dialogs. Keep the same identity and bundle ID across installs.
