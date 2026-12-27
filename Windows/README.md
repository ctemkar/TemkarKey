# TemkarKeys for Windows

Commercial-grade, privacy-first local AI typing assistant for Windows 10 and Windows 11.

## Architecture

- **`AIKeyboard.Core`** (`.NET 8` class library)
  - `PersonalHistoryStore.cs`: Local SQLite (`%LocalAppData%\TemkarKeys\history.db`, WAL mode) with word frequency, bigram transitions, user sentence memory, conversation-context word/phrase matching, fuzzy matching, and embedded `uncensored_words.zlib` dictionary fallback.
  - `PredictorEngine.cs`: Debounced async ranking pipeline combining context words, SQLite + common English words, uncensored prefix matches, fuzzy fallbacks, and sentence completions.
- **`AIKeyboard.App`** (`.NET 8` WPF + Tray background app) — planned shell, **not in this repo yet**:
  - `KeyboardHook.cs`: Global `WH_KEYBOARD_LL` keyboard hook + `ToUnicodeEx` + `SendInput` Unicode injection (works across Win32, WPF, UWP, browsers, Electron, and terminal apps without TSF COM DLL registration).
  - `WindowContextReader.cs`: Windows UI Automation (`AutomationElement`) visible text reader + `GetGUIThreadInfo` caret/focus screen coordinates.
  - `CandidatePopup.xaml(.cs)`: Borderless, `WS_EX_NOACTIVATE`, Per-Monitor V2 DPI-aware floating candidate popup (`1..6`, click or `Up`/`Down` + `Tab`/`Enter` or `Alt+1..6`).
  - `App.xaml(.cs)`: Single-instance mutex, system-tray menu (`Enabled`, `Start with Windows`, `Exit`), and rolling sentence/word buffer.

## Building on Windows

Prerequisites:
- Windows 10/11
- [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0)

What builds today is the core library and its test harness:

```powershell
dotnet build Windows/AIKeyboard.Core/AIKeyboard.Core.csproj
dotnet run --project Tests/WindowsHarness
```

Planned, once `AIKeyboard.App` lands in this repo — build & publish a self-contained executable:

```powershell
cd Windows
.\build.ps1 -Runtime win-x64
# Or for Windows on ARM64:
.\build.ps1 -Runtime win-arm64
```

Output will be in `Windows\dist\win-x64\TemkarKeys.exe`.

## Status

The core engine and `Tests/WindowsHarness` are the deliverable in this repo today. The WPF app shell described above is planned and not yet in the repo, so the publish flow does not run yet.
The eventual input host must detect secure/password fields and pass `secure: true` to the prediction API; the core cannot identify the focused field by itself.

The separate `PredictPhraseRow(sentence, secure)` API returns up to five personal sentences ranked by count then recency, with common sentences filling remaining slots. Display uses the remaining completion for a matching case-insensitive typed sentence prefix, or the full sentence otherwise. `InsertText` always contains the full sentence; the host must replace the matching typed prefix rather than append the full sentence to it. Secure fields return no phrase items. This API does not change the existing word/reply prediction pipeline.

Sentence history predates this row and may contain previously recorded chunks of long sentences. New recordings retain the full sentence without creating chunks. The row discounts one seeded occurrence; existing history does not identify old chunks or distinguish a removed and re-seeded default from an original seed.

## Commercial Packaging & Signing Notes

1. **Code Signing**: Sign `TemkarKeys.exe` and the installer with an EV/OV Authenticode certificate (`signtool.exe sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 ...`) to avoid SmartScreen warnings and ensure smooth `WH_KEYBOARD_LL` + UI Automation operation.
2. **Installer**: Package `Windows\dist\win-x64\` with Inno Setup (per-user `%LocalAppData%\Programs\TemkarKeys` or machine-wide) or wrap in an MSIX package if distributing via Microsoft Store / enterprise MDM.
3. **Privacy**: All keystroke history and learned sentences stay strictly local in `%LocalAppData%\TemkarKeys\history.db`.
