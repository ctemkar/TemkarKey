# Basic regression suite

Must pass every version (CI: `Tests/run_ci_macos.sh` runs `Tests/basic_regression.swift`; Android unit tests mirror capitalization). Each item is an exact typed sequence -> expected first-few assertion. Synthetic data only.

## Guided permission setup (manual, synthetic data)

- **macOS:** On a fresh install, confirm ONE setup window with ONE big Give Permission button and no step cards or other buttons. Click it once: only the Accessibility pane opens, with no system dialog. If TemkarKeys is not listed, add it with + (⇧⌘G, `~/Library/Input Methods/`, `TemkarKeys.app`); flip its toggle and confirm the window auto-detects trust, shows Done, and closes. The input-source hint appears only if TemkarKeys is not already enabled. Verify on a real Mac: CI cannot validate TCC prompts. Reinstall and confirm install output shows a stable Apple Development codesign identity (or the documented ad-hoc warning), the installer did not run `tccutil`, and Accessibility contains exactly ONE TemkarKeys entry. Also run the fresh-TCC check in BASIC_PANEL_CHECKLIST.md.
- **iOS:** Launch the containing app and confirm ONE big Give Permission button with no step cards; tap it once to open Settings, add TemkarKeys and enable Full Access, return, and confirm setup has dismissed itself, then type synthetic text.
- **Android:** On first launch use the keyboard enable and selection buttons; return and check the keyboard and Done ticks update. Open the optional Accessibility and Notification access screens, enable and revoke each in turn, and confirm the corresponding status updates on return. Dismiss and reopen setup, and type synthetic text; a returning user with the keyboard selected should not be blocked.

- **Context (v1.74):** Type `My what` — word row offers `WhatsApp` (never `whatever`/`whatso`); phrases never show unrelated `Whatever happens...` / `What is...` (only grammatical continuations such as `My WhatsApp number is`, or none).

| # | Typed sequence / context | Expected |
|---|---|---|
| 1 | Empty field, type `why` / greeting `hello` | `Why` / `Hello` (also after `. ? !` + space and newline; not after `Dr.`/`e.g.`, URLs/emails, secure fields, or explicit lowercase/backspace correction; standalone `i` -> `I`; selected suggestion at start display/insert capitalized) |
| 2 | Context "tell me when it is done", type `D` | `Done` first |
| 3 | `You ` / `You are ` / `You are di` / `dif` / `diff` | `are` first (no `were` first-few); `going`/`welcome` first-few (no `need`/`d`); `difficult` + `different` in first 3 |
| 4 | `I am waiting for people ` | `to` / phrase `to pay me` in first few |
| 5 | `word ?` punctuation gap | no space before `?`; next sentence capitalized |
| 6 | Select word/phrase suggestion | trailing space after selection |
| 7 | `one ___` / `two ___` | singular `person`, plural `people` agreement |
| 8 | Empty field phrase row; then type `Thank`; mid-sentence `I will send it` | Empty = most-used overall top 5 first (clarified 2026-12-27, supersedes v1.65 always-first); typing filters/reorders to matching completions per keystroke (personal frequency first among matches, common fill); mid-sentence continuation updates; all 5 reachable/scrollable, visibly scrollable, smaller text |
| 9 | Reply context "Are you coming tomorrow?" (synthetic) | obvious reply first / non-empty first-few |
| 10 | Secure field | auto-capitalization and personal phrases suppressed |
| 11 | Hold letter/backspace key | no key-repeat runaway; repeat cancelled on release |
| 8a | Mac panel harness: empty -> type `T`/`Th`/`Tha`/`Than`/`Thank`; mid-sentence `Hi Thank`; backspace `Than`; backspace to empty | Rendered CandidatePanel phrase row: empty = top-5 most-used; each keystroke filters to matching phrases and differs from empty; mid-sentence continuation matches; backspace updates; empty restores top-5. Actual CandidatePanel + AIKeyboardController ranked-phrase computation in CI (`Tests/MacPanelHarness.swift`; static entry because IMKInputController init rejects mock clients), not a real IMK client/device |
| 8b | iOS candidate bar: empty -> type `T`/`Th`/`Tha`/`Than`/`Thank`; mid-sentence `Hi Thank`; backspace `Than`; backspace to empty | Same expected row changes. CI substitute only (`Tests/iOSPanelHarness.swift`): shared phrase-row logic + KeyboardViewController source guard; no simulator/device test target in CI, NOT device-tested |
| 8c | Android IME: empty -> type `T`/`Th`/`Tha`/`Than`/`Thank`; mid-sentence `Hi Thank`; backspace `Than`; backspace to empty | Same expected row changes. CI substitute only (JVM `PhraseRowTest.panelHarnessKeystrokeSequencesChangePhraseRow`): exact PhraseRow logic the IME calls; no emulator/device in CI, NOT device-tested |
| 12 | Empty field with junk history (address/Thai/999, `You are diff`, `Good I've`, `This I`) most frequent; then type a long phrase prefix | Empty top-5 = real complete sentences only (2-6 words, mostly letters), common sentences fill if none qualify; junk/long excluded empty, long allowed only matching typed; iOS row compact horizontal scroll like Mac, never vertical stack. Synthetic junk test in `Tests/verb_frames.swift`; hosted iOS CI builds simulator app+extension (missing symbols/target membership fail CI), NOT device-tested |
| 13 | iOS extension build (simulator in CI, device locally) | AIKeyboardExtension links with no undefined `_llama_*` and no `UIUtilities` not found; extension compiles `SentenceCapitalization.swift` only, never `PredictorEngine.swift`/llama — hosted iOS CI builds the simulator extension and app and link-checks the built `.appex` (`nm`/`otool`), NOT device-tested in CI |

## Phrase list (manual, synthetic data)

- **iPhone:** Tap the phrase-list button, scroll past the compact row, and tap a phrase; confirm the exact phrase is inserted. Open the list again and close it; the keyboard and compact row return.
- **macOS:** Open the phrase list from the candidate panel, scroll past the compact row, and select a phrase; confirm insertion. Open and close the list and confirm the candidate panel returns to its compact row.
- **Android:** Open the phrase list from the phrase row, scroll past the compact row, and tap a phrase; confirm insertion. Open and close the list and confirm the keyboard and compact row return.

The compact iOS row in check 12 remains horizontal; its explicitly opened list is vertical.
