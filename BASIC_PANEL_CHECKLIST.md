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
- [ ] Permission: exactly one Accessibility toggle; no Full Disk Access / Automation / Choose Apps to Control dialog (fresh TCC: tccutil reset Accessibility com.local.inputmethod.TemkarKeys, relaunch, Give Permission)
- [ ] Installer launches the app, verifies process + log line, TIS parent + .en (count 2 is correct), no duplicate picker entries
- [ ] Zero warnings build (Xcode + CI)

## Height / clipping (iPhone; also check Android)

- [ ] Empty field: phrase bar AND word bar fully visible (no text cut off by the Q row)
- [ ] While typing: both bars stay fully visible
- [ ] Sizes S, L, XL, portrait and landscape; phrase list open and closed: no clipping
- [ ] Switch apps / reopen the keyboard: bars still full height, bottom key row not cut off
- [ ] Xcode console: no "Unable to simultaneously satisfy constraints" from the keyboard
- [ ] CI: `Tests/ios_layout.swift` passes
