# TemkarKeys

A cross-platform predictive keyboard: next-word and phrase prediction from
your own typing history, typo correction, grammar guards, and reply suggestions
from context. Personal sentences are shown in full, even beyond six words.
Learning happens on-device in a personal history
store. Typed text and single-word completions you tap teach personal history;
accepted multi-word generated phrases are never learned as if you typed them —
they only record a separate, capped acceptance signal.

Current version is in [`VERSION`](VERSION); history is in
[`CHANGELOG.md`](CHANGELOG.md).

## Platforms

| Platform | Location | Status |
| --- | --- | --- |
| macOS input method (Swift / InputMethodKit) | `Sources/` | Working; `./build.sh` then `./install.sh` |
| iOS keyboard + share extension (Swift) | `iOS/` | Working on device; see the Deps note below |
| Android IME (Kotlin) | `Android/` | Working; Gradle wrapper build |
| Windows core library (C# / .NET 8) | `Windows/` | Core engine only — no app shell in this repo yet |

The predictor, typo corrector, and personal-history rules are implemented
per platform (Swift, Kotlin, C#) and kept in parity by shared test
expectations. When you change a rule on one platform, check the others.

## Install v1.81 (Mac FIRST, then iPhone)

**Not device-tested.** Simulator/CI keyboard screenshot proof is pending, as is the iPhone check below. See `BASIC_FUNCTIONALITY_CHECKLIST.md`; unchecked boxes are not yet proven.

1. Get the v1.81 tag (available once it has been tagged):
   ```sh
   git clone https://github.com/ctemkar/TemkarKeys.git   # first time only
   cd TemkarKeys
   git fetch --tags && git checkout v1.81
   ```
2. **Build and install the Mac app first:**
   ```sh
   ./build.sh && ./install.sh
   ```
   Then enable TemkarKeys in System Settings > Keyboard > Input Sources.
3. **Then the iPhone app and keyboard:**
   ```sh
   bash iOS/fetch_deps.sh
   open iOS/AIKeyboardiOS.xcodeproj
   ```
   In Xcode: for targets `AIKeyboardiOS`, `AIKeyboardExtension` and `AIKeyboardShareExtension`, pick your Team under Signing & Capabilities. Connect, unlock and trust the iPhone. Select the `AIKeyboardiOS` scheme (if it is not listed: Product > Scheme > Manage Schemes > Autocreate Schemes Now), select your iPhone as the destination, and press Run.
4. On the iPhone: Settings > General > Keyboard > Keyboards > Add New Keyboard… > **TemkarKeys**. Then tap TemkarKeys in that list and turn on **Allow Full Access** (needed for copied context, shared settings and cloud replies).
5. Open Notes, tap an empty note, and hold the globe key to choose TemkarKeys.
6. Check:
   - The TemkarKeys app title reads **TemkarKeys 1.81**, and the empty-field phrase bar includes `ⓘ TemkarKeys v1.81` (scroll it sideways).
   - In the empty field, both bars are **fully visible** above the Q row, and a phrase can be tapped.
   - Still fully visible while typing. ☰ > Phrase list shows the list in place of the keys; ☰ > Phrase list again brings the keys back.

`./install_all.sh` does the same Mac-then-iPhone order in one command.

## Install (Mac + iPhone, one line)
```sh
git pull && ./install_all.sh
```
First run only: it creates gitignored `iOS/Config/Local.xcconfig` with your Apple team (prompted/recovered once; survives every pull and XcodeGen regeneration; never commit it) and sets repo-local git author if Xcode would block pull with its author alert. Connect/unlock/trust the iPhone first. Then iPhone: Settings > General > Keyboard > Keyboards > Add TemkarKeys > Allow Full Access. Mac: enable TemkarKeys in System Settings > Keyboard > Input Sources; for Accessibility, use the TemkarKeys menu (it never raises a prompt itself), and in the macOS Override dialog choose **Choose Apps** and pick only your chat apps - context is read only from the frontmost app when you invoke it.

## Build and run

### macOS

```sh
./build.sh     # compiles Sources/*.swift into TemkarKeys.app (stable Apple Development identity when available; ad-hoc fallback only)
./install.sh   # installs into ~/Library/Input Methods and registers it
```

The installer copies the previous local history and preferences when the new
locations do not exist and replaces the old input-method bundle. The renamed app is a new input source:
select it again and grant Accessibility access again.

Then enable TemkarKeys in System Settings -> Keyboard -> Input Sources and
grant Accessibility permission when asked. If the menu bar shows **TemkarKeys ⚠**,
open its menu and select **Grant Accessibility Access…** to open the setup window, then click
**Give Permission**, which only opens the pane (TemkarKeys raises no permission dialog).
Enable TemkarKeys under **Privacy & Security > Accessibility**. If it is not listed,
click **+**, press ⇧⌘G, enter `~/Library/Input Methods/` and open `TemkarKeys.app`;
check the permission again after reinstalling. The warning clears when access
is granted. Typing remains available without it, but window context for replies
is unavailable. Restart or re-select the input method if needed. Note: `install.sh` force-kills
the running keyboard, strips quarantine, and edits the HIToolbox
preferences directly — re-check it after macOS updates.

### Android

```sh
cd Android
./gradlew :app:assembleDebug :app:testDebugUnitTest
```

`compileSdk`/`targetSdk` 37, `minSdk` 26, JDK 17. Android permissions: exactly one uses-permission, INTERNET, for optional Cloud AI replies (keyboard works offline; no runtime permission is requested); accessibility/notification-listener are user-enabled bound services, not uses-permissions. No RECORD_AUDIO, READ_CONTACTS, POST_NOTIFICATIONS, or VIBRATE. The visible version is
read from `../VERSION`.
The renamed Android and iOS apps install under new identities; their previous
private history, settings, and cloud keys are not automatically transferred.

### iOS

The Xcode project is generated with XcodeGen (`iOS/project.yml`,
deployment target 17.0, Swift 6). A fresh clone does **not** build iOS
as-is: `Deps/` at the repo root (llama.xcframework and the SmolLM2 GGUF model for the
optional on-device LLM) is gitignored and must be supplied locally first.
Run `bash iOS/fetch_deps.sh` to fetch and verify them at pinned revisions with SHA-256 checks (sources, expected layout, and overrides are documented in the script header; `--check` verifies only).

#### iOS signing (local)

This public repo intentionally contains no Apple team: `DEVELOPMENT_TEAM` is
blank in `iOS/project.yml` (and therefore in the generated
`AIKeyboardiOS.xcodeproj`), and signing style is Automatic. The shared
entitlements file (`iOS/AIKeyboard.entitlements`, used by the app, keyboard
and share extension) declares its keychain access group as
`$(AppIdentifierPrefix)com.local.inputmethod.TemkarKeysiOS`.
`$(AppIdentifierPrefix)` expands at signing time to the signing team's
prefix (including the trailing dot), so the entitlement always matches the
provisioning profile Xcode creates. Never hardcode a team ID — or a
placeholder such as `YOURTEAMID` — in the entitlements: that is what causes
"provisioning profile doesn't match the entitlements file's
keychain-access-groups value".

To build for a device:

1. Fetch the deps (above) and open `iOS/AIKeyboardiOS.xcodeproj`.
2. For each target — `AIKeyboardiOS`, `AIKeyboardExtension` and
   `AIKeyboardShareExtension` (plus `AIKeyboardUITests` if you run it) —
   open Signing & Capabilities, keep "Automatically manage signing" on and
   select your own team. Xcode then registers the App IDs, App Group and
   Keychain Sharing capability and generates matching profiles.
3. If Xcode reports that a bundle ID or the App Group
   (`group.com.local.inputmethod.TemkarKeysiOS`) is unavailable because it is
   registered to another team, switch to your own reverse-DNS prefix:
   change the explicit `PRODUCT_BUNDLE_IDENTIFIER` values in `iOS/project.yml`,
   the App Group and keychain group in `iOS/AIKeyboard.entitlements`, the
   keychain group in the host and keyboard Info settings, and every App Group
   reference in Swift consistently, then regenerate the project.
4. Regenerating with XcodeGen (`xcodegen generate` in `iOS/`) resets
   `DEVELOPMENT_TEAM` to blank from `project.yml`, so re-select your team
   afterwards (or set it locally in `project.yml`). Either way, do not
   commit a personal team ID or provisioning profile: check `git diff`
   before committing and revert any team-ID hunks Xcode wrote into
   `project.pbxproj`.

If signing still fails with a keychain-access-groups mismatch, confirm the
same team is selected on all three targets above, that no `YOURTEAMID`
placeholder remains in the entitlements, then clean the build folder
(Product -> Clean Build Folder) and rebuild so Xcode re-creates the profile.

### Windows

```sh
dotnet build Windows/AIKeyboard.Core/AIKeyboard.Core.csproj
dotnet run --project Tests/WindowsHarness
```

Core library and test harness only; see `Windows/README.md`.

## Reply context

Reply suggestions label voices as `Them:`, `Translator:`, and `Me:`. Translator-bot lines (for example `EN:` or `Translation:`) are used only to understand the other person; they never become your style or personal history. Replies follow the language and terse style of your `Me:` lines, may be short acknowledgements like "Ok", and must not invent commitments, prices, or amounts.

- **Mac:** the window-context reader reads visible chat text (both sides) plus your own recent typed/sent messages. The menu bar shows `TemkarKeys` and adds a check mark when window context is captured.
- **Android:** incoming notifications and accessibility screen text are `Them:`; messages you type and send with TemkarKeys are remembered per app in memory and included as `Me:` lines. The clipboard button captures copied context. The camera button (accessibility service enabled, Android 11+) saves a screenshot on-device only; Android OCR is not in the codebase yet, so screen-text context remains the usable source until OCR is added. Re-enable the accessibility service after updating so the screenshot capability takes effect.
- **iPhone:** an iOS keyboard cannot screenshot the host app. Screenshot the chat, tap Share, choose TemkarKeys, then return to the chat; the share extension reads the screenshot on-device and keeps context for 5 minutes. Or copy chat text and tap **Use copied context** in the keyboard; dismissing does nothing and copied text is never auto-learned. Your typed draft and history are the `Me:` source.

## Tests

```sh
./Tests/run_tests.sh   # full local suite; run after every change
```

Sections: core logic, installed-bundle integrity, iOS build, Android
build+unit tests, Android e2e (device only), Mac autocorrect mock, Windows
core harness. Section 2 requires the keyboard to be installed locally with
a version matching `VERSION`, so the full script is a local-machine suite,
not a CI suite. CI (`.github/workflows/ci.yml`) runs the parts that work on
clean runners: macOS core logic + autocorrect mock
(`Tests/run_ci_macos.sh`), the Windows core harness, and Android unit
tests + debug build.

## Cloud AI replies (free, optional, bring your own key)

On-device prediction is the default on every platform; nothing leaves the device unless you explicitly turn cloud replies on. There is no embedded API key and no paid default: cloud is bring-your-own-key (BYOK) with free-tier presets, which keeps the app store-safe. When enabled, your recent conversation context and draft are sent to the provider you choose to generate reply suggestions; free tiers may use submitted content to improve their products. Cloud replies are never used in password fields. A preset endpoint alone never enables sending: you must enable the toggle, paste your own free key, and save.

| Provider | Endpoint | Model | Approx. free limit |
| --- | --- | --- | --- |
| Google Gemini (AI Studio) | https://generativelanguage.googleapis.com/v1beta/openai/chat/completions | gemini-3.5-flash-lite | ~500 requests/day |
| Groq | https://api.groq.com/openai/v1/chat/completions | openai/gpt-oss-120b | ~100 requests/day |
| OpenRouter | https://openrouter.ai/api/v1/chat/completions | pick a :free model | ~50 requests/day |

On macOS, open the TemkarKeys menu-bar menu and choose **Settings**. On iPhone or Android, open the TemkarKeys app and use **Cloud AI setup**. Each flow provides the Gemini endpoint/model, a link to Google AI Studio for a free key, explicit consent, and a connection test. iOS reads the clipboard only after you tap **Paste key**. Cloud sending stays off unless both the enable toggle and consent are saved. The optional onboarding card can be skipped and is not shown again after dismissal.

API keys are stored in macOS/iOS Keychain (shared with the iOS keyboard through its Keychain access group) and encrypted with Android Keystore-backed AES-GCM. If secure storage is unavailable, the key is not saved and cloud AI stays off. When upgrading from an earlier version that stored a key in ordinary preferences, re-enter the key in the setup screen and save it again; old preference keys are not automatically imported.

## Privacy

A keyboard sees everything typed, so the defaults matter:

- Personal history is stored on-device and is what powers prediction.
  Never commit a history database or export to this repo.
- Android backup is disabled (`android:allowBackup="false"`) so the
  learned-history database is not copied into cloud/device backups.
- Cloud reply suggestions are opt-in and off by default on every platform. A saved enable toggle and explicit consent are both required before a cloud request; secure/password fields are always excluded. Recent conversation context and your draft go only to the configured HTTPS OpenAI-compatible endpoint after opt-in. Templates/history remain the offline fallback. Never hardcode or log an API key.
- iOS requests open access and can read the clipboard for reply phrases;
  clipboard content must never be persisted into personal history.
- Android declares exactly one uses-permission: INTERNET, for the optional Cloud AI replies (off unless you configure a provider/key; the keyboard works fully offline). It also declares bound services (accessibility and
  notification-listener services, enabled only by you in system settings; these are not uses-permissions). It does NOT declare RECORD_AUDIO, READ_CONTACTS, POST_NOTIFICATIONS, or VIBRATE: no dictation, contacts, notification-posting, or vibration code exists yet (add the permission only with that feature). No runtime permission is requested, on first launch or later.
  Each permission should stay justified by a feature the user enabled.

## Repo notes

- No license file yet — add one before sharing or open-sourcing, and scrub
  personal identifiers (device IDs, team ID, test-result details) first.
- Test-result documents (`TEMKARKEY_TEST_RESULTS_R*.md`) are snapshots and
  go stale quickly; the changelog is the living record.
