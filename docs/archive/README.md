# Archive

Historical snapshots, kept for reference. They describe the state of the
project at the time and go stale quickly; `CHANGELOG.md` at the repo root is
the living record.

- `TEMKARKEY_TEST_RESULTS_R6.md` — Round 6 test results (moved here from the
  repo root on 2026-12-21; content unchanged).
- `TEMKARKEY_TEST_RESULTS_R7.md` — Round 7/8 test results (moved here from
  the repo root on 2026-12-21; content unchanged).

## Duplicated files that are intentionally kept

`en_words_freq.txt` (frequency-ranked dictionary) exists once per platform
because each build system bundles resources differently. All four copies are
load-bearing — do not delete any of them (verified 2026-12-21):

| Copy | Used by |
| --- | --- |
| `Sources/Resources/en_words_freq.txt` | macOS app bundle; copied by `Tests/run_ci_macos.sh` for the Swift harnesses |
| `iOS/AIKeyboardExtension/en_words_freq.txt` | iOS keyboard extension resources (`iOS/project.yml` + `project.pbxproj`) |
| `Android/app/src/main/assets/en_words_freq.txt` | Android `TypoCorrector.load` via assets; read directly by `TypoCorrectorTest` |
| `Windows/AIKeyboard.Core/Resources/en_words_freq.txt` | Embedded resource in `AIKeyboard.Core.csproj`, loaded by `TypoCorrector.cs` |

When the dictionary changes, update all four copies in the same commit.
