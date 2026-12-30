## 1.81 - 2026-12-30
- iPhone: fix the candidate/phrase bar being clipped or covered by the key rows. Keys are now below the bars in z-order, and phrase-list mode really hides the keys (they were squeezed under the list before) and ends the list at the keyboard bottom, even if iOS grants less height than requested.
- New simulator UI test of the real keyboard extension with screenshots for empty field, typing, phrase list and landscape (CI artifact `ios-keyboard-bar-proof`).
- Docs: install the Mac app first, then the iPhone app/keyboard.
- Not device-tested: simulator + CI only, awaiting iPhone check.

## 1.80 - 2026-12-30
- iOS: candidate bar is now first/always visible (empty, typing a word or phrase); phrase list below it takes the keys area at the same total height, so it is fully visible and never pushed below the fold.
- Mac: candidate panel never overlaps the caret/typing line (placed wholly below or above, clamping cannot pull it back over).
- Whole-sentence grammar gate for words and phrases: show nothing rather than wrong suggestions (e.g. "Yes, do it ma" no longer offers prices/problem/I will send it tomorrow).
- No auto trailing space after . ! ? , ; : ; selecting a suggestion refreshes suggestions immediately.
- Team is local-only: iOS/Config/Local.xcconfig (gitignored, one-time scripts/setup_team.sh) via committed Shared.xcconfig; survives pull/XcodeGen; no team ID committed. Xcode author identity set repo-locally by install_all.sh if missing.
- One line Mac+iPhone: ./install_all.sh. Mac Accessibility: prompt-free, scoped to the frontmost app only when you invoke it; in the macOS Override dialog choose Choose Apps and pick only your chat apps.
- Duplicates cleanup unchanged and safe (allowlisted paths, dry-run tested in CI).
- CI: layout, sentence-gate/punctuation synthetic, TCC guard and team-local-only tests.
- Not device-tested in this release process; simulator/CI only.

# TemkarKeys changelog

## v1.79 - 2026-12-29

- Basics audit (Mac/iPhone/Android): short starters predict on Mac, candidate bar no longer flickers while typing, menu stays on-screen, empty phrase list cannot stay expanded, capitalization follows typed prefix, My suggests name, iPhone empty starters capitalized. Synthetic tests and checklist updated. Not device-tested.

## v1.78 - 2026-12-29

- Mac smart replies: specific, witty, emoji-matched replies to the last Them: message (rickshaw-fare, money-short, thank-you, where-are-you, greeting), 3 distinct, at most 10 words, obvious first, even without a cloud key. Model replies are ranked by specificity so generic lines no longer lead; a single good cloud/Foundation reply is no longer discarded for not arriving as three. FoundationModels and cloud now receive the full labeled conversation, not only the last line, and short Accessibility lines like "Hi" are kept. Without Accessibility trust there is still no window context to answer; without a cloud key (or macOS 26 FoundationModels) replies are the on-device specific rules above, not a general LLM.

## v1.77 - 2026-12-29

Not yet verified on a device.

- Mac: the app no longer requests any permission dialog. "Give Permission" only opens Privacy & Security > Accessibility; if TemkarKeys is not listed, add it once with "+". The panel banner and menu open the setup window. Return no longer triggers the button.
- Mac: no Accessibility calls to other apps until TemkarKeys is trusted.
- Installer: duplicate cleanup searches only the install locations (no home-folder or Spotlight search, no LaunchServices database reset).
- CI: guard against permission-prompt triggers (`scripts/check_no_tcc_triggers.sh`).
- iPhone: the open phrase list now shrinks (and scrolls) with the keys when iOS grants less height than requested, keeping both usable.

## v1.76 - 2026-12-29

- iPhone: fix the clipped candidate bar (only the tops of the phrase pills showed above the Q row). Likely root cause: the whole vertical chain (bars, key rows, keyboard bottom) was required, so a shorter-than-requested or zero-height layout pass made it unsatisfiable and UIKit dropped a bar constraint. Now only the key rows' bottom pin can give way. Not yet verified on a device.
- iPhone: the menu's "Phrase list" checkmark now follows the toggle.
- Add a keyboard height/clipping layout test (macOS CI) and checklist rows.
- iOS MARKETING_VERSION synced with VERSION (was 1.71, also shown in the version pill).

## v1.74 - 2026-12-28

- Context-aware suggestions: typed "My what" no longer offers "whatever/whatso" words or unrelated "Whatever happens..." / "What is..." phrases. Phrase ranking now matches the full typed sentence (word-only matches only at sentence start; mid-sentence phrases must agree with context-aware word suggestions), and after a possessive (my/your/his/her/our/their) the word row offers nouns such as WhatsApp/name/number. Synthetic "My what" regression test added.

## v1.73 - 2026-12-28
- Real-Mac fix: v1.72 cleanup did not remove 7+ greyed duplicates (registration was skipped when already enabled, verify only warned). Installer now finds/removes stale TemkarKeys.app/AIKeyboard.app in Downloads/Desktop/~/Applications/Input Methods, lsregister -u each stale path, rebuilds LaunchServices (user+local), dedupes enabled input sources, ALWAYS registers exactly one, runs tccutil reset Accessibility, verifies TIS count in output and FAILS install if not exactly 1. Never Full Disk Access: a stale copy in protected /Applications fails with manual Trash instructions instead of a scary dialog. Accessibility must be re-granted once (one click).

## v1.72 - 2026-12-28
- Permission setup is now ONE click: a single setup window with one big Give Permission button. On Mac it triggers the Accessibility prompt and opens the Accessibility pane directly; flip the TemkarKeys toggle and the window auto-detects trust, shows Done, and closes. No step cards or extra buttons; the input-source hint only appears when TemkarKeys is not already enabled. iOS likewise has one big Give Permission button.
- Fix 15 duplicate TemkarKeys entries in macOS Accessibility, honestly: previous builds were ad-hoc signed, so each install had a new code identity and macOS/TCC treated it as a different app despite the same bundle ID. v1.72 signs with a stable Apple Development identity when available (documented ad-hoc fallback with a loud warning), keeps bundle ID com.local.inputmethod.TemkarKeys, install output prints/verifies the codesign identity. The installer never requests Full Disk Access and never runs tccutil: only the Accessibility prompt, one click. Old duplicate Accessibility rows can be removed with the minus button in System Settings; stable signing stops new ones.
- Add docs/STORE_READINESS.md: Play Store + App Store checklist (stable signing keys, one permission entry, privacy policy, data safety/privacy labels, accessibility/notification declarations, target API). No store submission yet.
- Installer also cleans duplicate/greyed TemkarKeys rows in the Input Sources picker (7+ seen; greyed = already added or broken/stale copies): removes old TemkarKeys/AIKeyboard copies in Downloads and ~/Applications (never protected /Applications, no Full Disk Access), lsregister-unregisters stale paths, restarts cfprefsd, registers exactly one input source, and prints/verifies the TIS registered count (expected 1) in install output.
- Candidate bars (Mac, iOS, Android): all action icons consolidated into ONE menu button at the end of the candidate line, so words get full width. Menu items keep existing actions: phrase list, copied context, screenshot/cloud context, persona, keyboard size, more words, accessibility permission (as available per platform).

## v1.71 - 2026-12-27
- Restore the iPhone phrase-list toggle with a 44-point target and a scrollable expanded list; selecting a phrase uses the existing insertion path. Add equivalent phrase-list controls on macOS and Android without changing the compact rows.
- Add synthetic phrase-list regression checks. Device interactions remain subject to manual verification.

## v1.70 - 2026-12-28
- Add dismissible guided keyboard and permission setup on macOS, iOS and Android. A separate foreground macOS setup instance of the same executable requests Accessibility access once and offers a retry; input-source and trust status refresh while the window is open.
- iOS opens the supported app Settings page and explains the keyboard path without claiming that current keyboard or Full Access status can be detected. Android shows live keyboard selection and optional accessibility and notification-listener access on resume.
- The macOS setup prompt and device Settings flows require manual verification on their respective platforms; CI does not exercise system permission dialogs.

## v1.69 - 2026-12-28
- Urgent iOS device-build fix: v1.68 added `PredictorEngine.swift` to AIKeyboardExtension for `SentenceCapitalization`, which pulled llama into the extension (undefined `_llama_*` symbols, `UIUtilities` framework not found). Extracted `SentenceCapitalization` into standalone `Sources/SentenceCapitalization.swift` (pure, no llama/FoundationModels deps); extension now compiles that file only, `PredictorEngine.swift` removed from extension target in both `iOS/project.yml` and checked-in `project.pbxproj` (app/macOS compile lists updated). CI macOS xcodebuilds the iOS simulator extension unconditionally (incl. app-without-Deps path) and link-checks the built `.appex` (`nm`/`otool`: no llama/UIUtilities) plus target-membership guards. Not device-tested.

## v1.68 - 2026-12-27
- Fix empty-field phrase quality (Chetan iPhone screenshot): personal top-5 now requires complete sentence-like phrases (2-6 words, mostly ASCII letters); fragments ending in incomplete words (e.g. `diff`, `I've`, `I`), addresses/numbers and Thai-mixed long strings are excluded. Long phrases appear only when matching typed text. If no personal phrase qualifies, common sentences (<=6 words) fill the row.
- iOS phrase row is compact horizontal scroll like Mac; persisted vertical phrase-list mode is ignored and its toggle no longer enables it.
- Fix iOS Xcode build errors: declare `handledCurrentKeyTouch`; add `PredictorEngine.swift` (SentenceCapitalization) to the AIKeyboardExtension target in both `iOS/project.yml` and the checked-in Xcode project. CI macOS job now runs a full iOS simulator xcodebuild for the keyboard extension and app so missing-symbol/target-membership errors fail CI.
- Synthetic junk-history tests added (address/Thai, `You are diff`, `Good I've`, `This I` excluded from top-5).

## v1.67 - 2026-12-27
- Fix Mac phrase prompts not changing while typing (Chetan, v1.66): the Mac IMK ranked row used the static top-5 (`topPhraseSentences`) and stripped the current prefix, so typing `Thank` left the prompts unchanged. Phrase prompts now recompute from current typed text on every keystroke on Mac, iOS and Android: empty field = top-5 most-used overall; then phrases filter/update per keystroke matching typed text, including mid-sentence continuation and backspace.
- Panel-level harness in CI: Mac drives actual AIKeyboardController + CandidatePanel rendered row through empty -> `Thank` -> mid-sentence -> backspace sequences. iOS/Android cannot run KeyboardViewController/InputMethodService in CI (no simulator/emulator/device test target), so substitutes drive the exact shared phrase-row logic plus source guards and are labelled as such; not device-tested. BASIC_TESTS 8a/8b/8c per platform.

## v1.66 - 2026-12-27
- Fix sentence-start auto-capitalization (first letter lowercase bug): empty field, after `. ? !` + space, and after newline on macOS IMK, iOS and Android, including unreadable/Electron contexts via rolling fallback. Respect abbreviations (`Dr.`, `e.g.`), URLs/emails, secure fields, and explicit lowercase/backspace correction; standalone `i` -> `I`; selected suggestions at sentence start display/insert capitalized.
- iPhone phrase row: all 5 phrases reachable/scrollable with visible scroll indicator, smaller text, next phrase peeking. Phrase rule clarified (supersedes v1.65 always-first): top 5 most-used overall first on empty field, then phrases update per keystroke to completions/continuations matching typed text.
- Word row: `You` -> `are` first; `You are` -> `going`/`welcome` first-few; `You are di/dif/diff` -> `difficult` + `different` in first few.
- Key repeat: cancel backspace repeat and duplicate key handling on release so holding a key does not run away.
- Add BASIC REGRESSION SUITE (`docs/BASIC_TESTS.md` + `Tests/basic_regression.swift`) to CI; must pass every version.
- Fix leftover R8 fixture identity in `Tests/r8/r8_android.sh` and `Tests/r8/android_check.py` (TemkarKey -> TemkarKeys).

## v1.65 (202612271129) - 2026-12-27
- Fix punctuation after an accepted suggestion on macOS, iOS and Android: remove the suggestion's automatic space before `?.,!;:%)]` and add a sentence-ending space after `?`, `.` or `!` when needed. Deliberately typed spaces are left alone.
- Correct phrase ranking per Chetan: the top five are his most-used sentences overall, always first, ordered by on-device frequency with recency only breaking ties; common English sentences fill unused slots. Personal phrases are suppressed in secure fields, and long sentences remain intact.
- Rename the app to TemkarKeys with new platform identifiers. On macOS, the installer migrates the old local history and preferences and installs `TemkarKeys.app`; keyboard and Accessibility setup must be repeated. The new iOS and Android identities cannot directly read the old apps' private data.

## v1.64 (202612262000) - 2026-12-26
- Fix Accessibility grant on macOS (v1.63 device failure: no prompt, no menu, app absent from the Accessibility list). Root cause: the trust prompt and status item were created in main() before NSApplication.run() in the LSBackgroundOnly input-method process with no user gesture, so macOS suppressed both.
- Trust is now re-requested from activateServer/first keystroke, throttled to once per launch and once per day, with attempt/result logged to panel-diagnostic.log (no typed text).
- If untrusted, the candidate panel shows a dismissible-per-session "Enable Accessibility for replies" banner button; clicking it prompts from the user gesture and opens Privacy & Security > Accessibility. Typing is never blocked; replies stay blind-safe until trusted.
- iOS: snapshot incoming as immutable Sendable incomingSnapshot before RemoteLLM async boundary, fixing Swift 6 data-race warning at KeyboardViewController.swift:1563; no behavior change. CI does not full-Xcode-build iOS.
- install.sh now opens the Accessibility pane at the end and prints exact grant steps.

## v1.63 (202612261100) - 2026-12-26

- Prompt for macOS Accessibility access from the input-method process on launch and from the menu, with a persistent non-blocking warning and grant instructions.
- Improve context-aware reply selection, bilingual translator handling, concise fallback replies, cloud prompts and stale-result guards. Preserve Vietnamese characters in cloud reply cleanup.
- Keep accepted Mac candidates separated from following words without inserting a space before punctuation.
- Report screenshot-context storage failures instead of claiming capture succeeded.

## v1.62 (202612261000) - 2026-12-26
- macOS: report the actual accessibility capture status and reason in the panel diagnostic; retry Electron accessibility tree construction, use a main or unambiguous single window when focus is unavailable, and traverse a wider bounded tree. Unlabelled text snippets can be interpreted as incoming context without treating app/window metadata as a message. Secure fields are excluded.
- Swift, Kotlin and C#: repeatedly typed exact words remain personal candidates rather than being displaced by dictionary extensions; synthetic tests cover "done" for "d" and "done", and context-pinned "Done".
- Empty fields without conversation context offer local-time Good morning (before 12), Good afternoon (12-17), or Good evening (17 onward), followed by Hello, Hi, How are you?, and Hey. Existing contextual replies remain in their normal path; secure fields suppress these starters. Windows currently has only the core library, so a future input host must supply secure-field status.
- Real Electron capture, keyboard insertion, and Android instrumentation tests remain device-unverified.

## v1.61 (202612260900) - 2026-12-26
- Fix single-word sentence completion dropped unless it ended in punctuation: I will send it + space now offers tomorrow from personal history or the common fallback (Swift + Kotlin). This was the macOS CI failure on merged main after v1.60 (verb_frames common-or-personal-tomorrow / common-fallback returned empty); the PR-head macOS job had been cancelled, so it never ran there.

## v1.60 (202612260800) - 2026-12-26
- Grammar-aware verb frames outrank history recall (Swift Mac+iOS, Kotlin, C#): "I am waiting for people " and "...people t" now put "to" first; repair frame "...people the pay " puts "me" first and phrase "to pay me" (iOS/Mac replace the wrong "the"; Android/Windows have no phrase-replacement insertion, so their phrase row steers with "me some money" and word row still puts "me" first); "to pay me s" puts "some" / "some money" first; "I am " offers waiting/working-type continuations, not "in the morning" as top phrase.
- Conditional frequency-first top 5: personal sentences counted on-device from typed history (recordSentence) plus acceptance signal, ranked conditional on current context/prefix with existing recency decay, then a built-in common-English-sentences table (most frequent first, offline fallback). Globally frequent personal phrases with no overlap with the current tail are filtered when a grammar continuation exists, so they cannot beat a valid continuation. LLM reranking, where already configured/consented, remains asynchronous and never receives full history; instant suggestions use the local tables.
- Empty field with captured context: personal matching replies first, then common replies; synthetic hardship context offers "I understand" / "I will see what I can do" / "Please wait a little" with no invented amounts or commitments. Without captured context no reply is faked.
- Synthetic regression tests: Tests/verb_frames.swift (macOS CI), shared prefix vectors (Swift/Kotlin/C#) teaching "good morning sweetheart" x50, "I will send it tomorrow" x20, "I am waiting for people to pay me" x10.

## v1.59 (202612240200) - 2026-12-24
- Fix Mac panel diagnostic log: records real final-row topCandidate/pinned/contextScore (most call sites previously omitted them, logging topCandidate=- pinned=N contextScore=0.00). pinContextPick is re-applied last on final immediate and LLM rows.
- Synthetic: context "install it, type D, tell me done" + prefix D yields Done first, topCandidate=Done pinned=Y contextScore>0; no-context logs pinned=N.
- Reply intent (Swift/Kotlin/C#): synthetic comparison message suggests "I understand. What do you want like them?" / "Don't compare yourself to them"; no money/commitments invented. Tests added on all three paths.

## v1.58 (202612240100) - 2026-12-24
- iOS signing: replace the scrubbed `YOURTEAMID.` placeholder in `AIKeyboard.entitlements` keychain-access-groups with `$(AppIdentifierPrefix)`, so the entitlement matches whichever team signs the build instead of failing provisioning-profile validation. `DEVELOPMENT_TEAM` stays intentionally blank in `project.yml`/the generated project (documented in README "iOS signing (local)"); select your own team in Xcode and do not commit it. Sync `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in `project.yml` and `project.pbxproj` with `VERSION` (they lagged at 1.56).

## v1.57 - 2026-12-24
- Fix reply intent misfires (#26): `reply`/`respond`/`answer` now require a response verb (tell/say/ask/write/type/send) within 4 words, not just any later word; new `replyIntent` regression test. Note: `contextText`/`atStart` compile errors seen in a stale local clone were from v1.54, before the v1.55 fix was pulled; main already contains the fix.

## v1.56 - 2026-12-23
- Improve number agreement in word and phrase candidates and guard autocorrections against agreement conflicts.
- Improve typo-aware completion of unfinished words without unrelated short suggestions.

## v1.55 (202612231719) - 2026-12-23
- iOS compile fix: restore conversation-context and sentence-start values used when pinning salient context words.
- Repair XcodeGen source/resource indentation and compile-gate iOS 26 scroll-edge APIs for older SDKs.
- Genericize personal identifiers and remove the embedded Apple development team ID.

## v1.54 (202612231604) - 2026-12-23
- Mac compile fix: split `guard let self, self.isServerActive, ...` into two guards (lines 197/254/339); diagnostic topCandidate/pinned/contextScore now passed to panelDiagnosticLog (not testKeyLog) and salientContextScores tuple array is read via first(where:) instead of a String subscript. Audited other v1.52/v1.53 Swift changes - no other compile risks found. macOS CI still manual-only (billing blocked), Swift tests not executed.

## v1.53 (202612231530) - 2026-12-23
- Forecasting: added common two-word continuations going to -> the/to/bed/home/be, thank you for -> your/the/all, what time -> is/does/do; see you now tomorrow/later first (was soon/later/there/tomorrow). Phrase filler no longer appends of/to/for/the/a/it (grammar-unsafe after slept-type verbs); safe now/again/please only. Added common typos wiht/taht/jsut/becuase/freind/calender/enviroment. Swift/Kotlin/C# table parity.
- Replies: terse intent templates for how are you, happy birthday, congratulations, good morning/night, see you tomorrow/later, sorry, and what time, before generic fallbacks. Synthetic tests for the six forecast cases and reply intents. CI billing blocked; macOS manual-only.

## v1.52 (202612231500) - 2026-12-23
- Real-window context pin: visible lines joined with " | " are now segment boundaries, directive phrases (tell/say/reply/respond/answer/send/type/write + target within 4 words) pin the matching prefix word anywhere in recent context, and the last five visible segments get decaying recency weight. Root cause: "tell me done" buried in a whole Muse window was not sentence-initial, the last-sentence bonus went to footer/UI text, and suffix-only truncation could drop recent-at-start order.
- Window reader keeps head+tail visible text, collects up to 180 snippets / 40 children per level. Diagnostic log now includes topCandidate, pinned Y/N, and contextScore (candidate name only; typed text still only prefixCount). Synthetic long-window tests: tell-me-done at end and reversed at start, D -> Done first. Swift/Kotlin/C# parity.

## v1.51 (202612230947)

- Context pick pinned to slot 1: a salient imperative/recent window-context word matching the typed prefix (e.g. Kai's "tell me done" + typed `D`) now beats dictionary `Do`, personal-frequency slots, and later rerankers (`preferCommonPrefixOrder`/`refineWordRow`/literal) on macOS, iOS, Android, and Windows. Sentence-start/typed-capital casing gives `Done`; mid-sentence gives `done`. Root cause: context words were only merged into the candidate pool, then guessWords personal slots and common-prefix reranking demoted them.


## v1.48 (202612230100) - 2026-12-23
- Context-aware completion: captured window/conversation words now boost prefix and next-word candidates by salience (recent, imperative, question, quoted/copy lines, names) on Mac, iOS, Android, and Windows, instead of dictionary frequency alone. Common context words such as "done" are no longer filtered out, and a single typed letter (for example "D" after "Tell me done") shows the candidate panel with "done" first.

## v1.47 (202612222300) — 2026-12-22
- Cloud AI setup: Mac menu-bar Settings window and guided iOS/Android setup with Gemini defaults, masked key entry, explicit consent, free-key links, connection tests, persistent onboarding, and status. API keys use macOS/iOS Keychain and Android Keystore-backed AES-GCM; legacy preference keys must be re-entered, and cloud requests remain blocked until both enabled and consented.
- Phrase completions: remove already-typed leading words and dedupe contained/equivalent completions across Apple and Android; "Oh\nYou s" keeps "slept a lot" (not "You slept a lot") while preserving distinct continuations. Added shared-logic and Android unit coverage.
- Mac candidate panel: removed the unused `hasLiteral` value.

## v1.46 (202612222200) — 2026-12-22
- Collocation ranking: slept/woke/thank-you/see-you etc. multiword pills rank top-3 (You slept -> a lot), newline context preserved, function-word phrases gated, 5 scrollable/wrappable options on iOS/Mac, Android/Windows collocation mirror.
- Mac window reading: AXWebArea/group/heading/link/cell/row text, chrome/chat-list filtering, translator labeling, capture diagnostic; context feeds phrase forecasting.
- Cloud AI automated setup deferred to v1.47 with design in docs/CLOUD_AI_SETUP.md (no Terminal defaults).

## v1.45 (202612221900) — 2026-12-22
- Android acceptance-learning mirror of Swift: accepted_phrases table (same schema), capped log-scaled boost, three-way rule (typed + word completions authored; multi-word generated = acceptance signal only, never authored history), stable phrase re-ranking. JVM tests mirror the Swift cases; SQLite store parts are not JVM-testable without a device/Robolectric. C# mirror not done: Windows core has no personal-history store yet, so there is nothing clean to mirror into. Screenshot OCR (PR A) deferred: ML Kit bundled text recognition has no Thai script support, and Tesseract would need bundled eng+tha traineddata/native binaries, which conflicts with the no-binaries rule and size budget — options to be decided separately.

## v1.44 (202612221240) — 2026-12-22
- Reply context: translator-aware prompts and Them:/Translator:/Me: labeling; replies follow your language and terse style, short acknowledgements allowed, no invented commitments or amounts. iOS one-tap copied context and screenshot share flow; Android own typed/sent messages included as Me: lines plus accessibility screenshot capture stored on-device (OCR TODO); Mac menu-bar context-captured indicator.

## v1.43 (202612221210) — 2026-12-22
- Shorter suggestions: phrase suggestions capped at 6 words and generated replies at 10 words; candidate text about 25% smaller on iOS, Mac, and Android.

## v1.42 (202612221156) — 2026-12-22
- Acceptance learning (Swift Mac + iOS): typed text and single-word completions teach personal history; accepted multi-word generated phrases record a separate capped acceptance signal that only boosts ranking in similar context.
## v1.41 (202612221142) — 2026-12-22
- iOS: pin llama.cpp and model dependencies to exact revisions with SHA-256 verification in fetch_deps.sh.

## v1.40 (202612221008) — 2026-12-22
- Android: declare INTERNET permission (only) so cloud replies can reach the provider; previously cloud requests failed without it.
- Permission audit: AndroidManifest, iOS entitlements/Info.plist, and Windows capabilities reviewed and documented; allowlist test asserts the Android manifest declares INTERNET and no other permissions.

## v1.39 (202612212250) — 2026-12-21
- Shared cross-platform test vectors (Tests/shared_vectors.json) asserted by the Swift, Windows, and Android harnesses: personal-history leak gate, five-vs-fine, mid-word phrase filter, reply-length gate, and sentence finishing; Swift harness failures now exit nonzero. Known Swift/C# drift documented in the vectors file.
- Store docs: docs/PRIVACY.md draft (needs public URL + contact email) and docs/STORE_CHECKLIST.md (App Store + Play). Cleanup: duplicate Tests/r8/KBTests.swift and stale r8_android.sh.v15 removed; R6/R7 test results moved to docs/archive/.

## v1.38 (202612212053) — 2026-12-21
- Reply quality: complete reply sentences up to 20 words now pass the LLM phrase gate in reply mode (continuations stay short); llama reply generation raised from 14 to 40 tokens; Foundation Models few-shot example restored as a multiline prompt; iOS cloud settings picker infers the provider from the saved endpoint.
- Store readiness: iOS privacy manifests for app, keyboard, and share extensions (no tracking; BYOK cloud user content declared); iOS/fetch_deps.sh documents/fetches Deps; SearchTestActivity exported=true documented as required by the Android e2e adb script; clipboard context verified never to enter personal-history learning.

## v1.37 (202612211818) — 2026-12-21
- iPhone grammar: full-sentence reply suggestions from the shared reply prompt, sentence finishing (capitalization, standalone I, terminal punctuation) for reply candidates, and speaker-labeled conversation context (Them:/Me:, field hint first).
- iOS app-group fix: application-groups entitlement added; containing app writes context.txt to the shared group container so the keyboard can read it.
- Cloud AI replies are free and optional (bring your own key): Gemini Flash-Lite / Groq / OpenRouter free presets with explicit opt-in and consent disclosure on iOS, Android, and Mac; on-device remains the default and no key is embedded.
- Paid defaults removed: Android no longer defaults to OpenAI/gpt-4o-mini, and cloud never auto-enables from a preset endpoint alone.

## v1.36 (202612201401)
- iPhone (LINE): keep what was just typed when the host briefly reports an empty context, so the word row no longer falls back to empty-field starters (I / Hi / The).
- iPhone: with an empty field and no freshly pasted context, drop unrelated old phrases (history, replies, model); only the version pill stays.
- Dictation capitalization not included (still open).

## v1.35 (202612191859)
- Grammar guards 32-37 (Swift + Android parity): block subordinator + wh-question ("Let me know if what time is good?"), preposition + predicate-only adjective/past verb ("Thanks for glad you're here", "Thanks for held tight"), modal/do + subject + past/-ing ("Can you sent/sending"), "let me/let's" + past/-ing/adjective ("Let me checked/cheap"), "make sure" + bare imperative verb ("make sure check"), ditransitive transfer verb + object + intransitive -ing ("send you waiting"), and mental verb + "miss" ("I don't think miss the old settings").


## v1.49 (202612230120) - 2026-12-23
- Mac candidate panel: one typed letter now shows the panel with completions even with zero captured context (controller no longer requires 2 letters or a 5-character sentence; panel-show decision is pure and unit-tested).
- Casing: already-typed letters are never re-capitalized mid-word, shouted completion suffixes are lowered (typed "statemen" completes to "statements", not "statemenTS"), mid-sentence candidates lowercase unless I/proper noun/brand.
- install.sh always rebuilds (stale build/ cannot reinstall an old binary), kills the input method before syncing, restarts it, and verifies installed version matches VERSION and the process is running.
- Diagnostic: each prediction logs version, candidate count, contextCaptured Y/N to ~/Library/Application Support/AIKeyboard/panel-diagnostic.log (no typed text).- Added 18 Swift phrase-row tests covering guards 32-37 and mental verb "miss".
## v1.50 (202612230248) - 2026-12-23
- Personal frequency: a word typed often/recently now surfaces for a single-letter prefix ("D" no longer shows only Do/Did/Don't/Doctor when "done" is typed repeatedly). Personal picks rank by frequency plus recency; Swift recent promotion covers 1-letter prefixes and common words typed 3+ times over a true 3-day window; guessWords reserves slots 2-3 for top personal completions on Swift, Android, and Windows, keeping context picks first ("Tell me done" still first). Seed tests teach "done" x10 (Swift + Windows harness).


Visible version is 1.N (CFBundleShortVersionString / Android versionName, label "TemkarKey v1.N"); the timestamp stamp stays as the internal CFBundleVersion used by the tests.
N goes up by one for each build that passes e2e and is installed. Each release is tagged v1.N.

## 1.34
- Phrase-row grammar guards 27-31 (Swift + Android parity): expands Guard 27 for consecutive bare verbs ("check launch", "move shift"), tightens Guard 28b for determiner + verb-gerund + possessive/preposition ("on my checking my calendar", "on my heading to the store"), and adds Guard 29 (mental/complement verb + bare verb or inverted modal+pronoun: "I don't think want to...", "I don't think should I..."), Guard 30 (two finite past-tense verbs in a row: "Sorry I missed forgot..."), and Guard 31 (smashed double questions: "What time what hour is it?", "Are you free how about tomorrow?").
- Plural/inflection false-positive fix (Swift): dictionary-verified regular -s/-d inflections ("emails", "projects", "saved") are no longer falsely flagged by isLearnedFragmentOrTypo as stray-letter typos, restoring valid LLM and word-row suggestions containing them.
- On-device FoundationModels prompts (Mac + iOS parity): removes the hardcoded brand-name list from the system prompt style (preventing 3B model iPhone/iPad/YouTube/WhatsApp hallucination spam while deterministic brandCasing in cleanLLMLines still enforces proper casing) and adds clean inline word-completion hints from PersonalHistoryStore to mid-word prefix prompts.
- Tests: 17 new v1.34 regression checks in Tests/phrase_row.swift (187/187 pass).

## 1.33
- Phrase-row grammar guards 25-28 (Swift + Android parity): blocks conjugated/negative "be" + bare base verb ("aren't check the software version", "is install the app"), subordinating conjunction + bare imperative verb ("if check your email", "if open the support chat"), consecutive bare transitive/imperative verbs ("check open the email", "check look at", "see install the latest version"), "can"/"can't"/"cannot" + stative "want"/"need" ("I can want to grab something"), and determiner + verb-gerund + preposition ("on the preparing for the project"). Keeps predicate adjectives/participles ("is open", "are ready"), modal+stative ("will/might need"), and gerund-nouns ("the meeting at noon") allowed.
- On-device FoundationModels cleanup & iOS parity: allows clock times like "at 7:00 am." in llmPhraseIsValid while still rejecting label colons ("Option 1: ..."); drops "sentence starting with" meta-echoes and strips single-word tail echoes ("from this " + "this screen is very clear" -> "screen is very clear") in cleanLLMLines; aligns iOS FoundationModels prompts with Mac (dangling-end prohibition, conversation context passed to mid-sentence/mid-word prompts, cleanModelReply on empty-field replies).
- Tests: phrase_row v1.33 grammar and FoundationModels regression checks; fixed Tests/run_tests.sh MacAutocorrectMock compile to include CandidateAcceptance.swift.

## 1.32
- Stale context after Send: on iPhone, when Return acts as Send the text being sent is remembered for up to 3 s; if the host still reports that sent text (or the sent text followed by new typing) it is treated as cleared, and a shadow ending in the Return newline is no longer trusted when the field reports empty. On Mac, a readable caret at position 0 (field emptied or cursor at start) no longer falls back to the rolling buffer that still held the sent message. Android gets the same Send-pending check for suggestion context (not for deletions).
- Grammar guard 24 (Swift + Android): a third-person singular subject "it" / "he" / "she" followed by a bare base-form verb is rejected ("it fix it.", "he go home", "she want to go"), including when the phrase itself starts with the pronoun. "it fixes", "it fixed", "it can/did/will fix", "did it fix", "can it work", "make it work", "let it go" and imperatives stay allowed.
- Learned typo filter (Swift + Android): a learned non-dictionary word of 7+ letters that is an edit-distance 2-3 corruption of a frequent dictionary word with the same first two letters and last letter is hidden from word suggestions ("iterebary" for "itinerary"). Dictionary words, brands, capitalised names, words used 3+ times, inflections ("marketer", "completions") and compounds ("backspace") are kept; on Apple platforms a word the system spell checker accepts ("inimitable") is kept.
- Tests: phrase_row v1.32 grammar and learned-typo checks; Android LearnedCorruptionTest.

## 1.31
- Mac Electron/Chromium autocorrect when selectedRange() is NSNotFound: live logs on v1.30 confirmed Electron/Chromium apps (Grok Bot Desktop, Chrome, WhatsApp) return selectedRange().location == NSNotFound in addition to length() == 0 and nil attributedSubstring. Added an ordered FIFO CGEvent backspace+type replacer (tagged with eventSourceUserData and a short synthetic-event counter so handle() passes the synthetic events straight through in strict WindowServer order without racing insertText). Immediate Backspace undo also uses this path when selectedRange() is NSNotFound.

## 1.30
- Mac autocorrect in Electron and Chromium apps (Grok Bot Desktop, Chrome, Slack, etc.): added a rolling-buffer fallback when the app does not expose attributedSubstring or length() over IMK, reusing the same selectedRange + insertText(replacementRange:) replacement path that suggestion acceptance uses. Keeps all safety guards (skips terminals, code editors/IDEs, password managers, search launchers, secure fields, marked text, and URL/path/code tokens) and allows immediate Backspace undo when attributedSubstring is unavailable.
- Mac suggestion bar highlight: only the single pill that pressing Tab will actually accept is highlighted in blue (controlAccentColor). Removed the duplicate blue highlight on the first word pill so non-Tab suggestions use the subtle neutral style; arrow-key navigation keeps the blue highlight strictly on the one active item.

## 1.29
- Phrase-row grammar guards (Swift + Android parity): blocked verb + object pronoun + new clause verb ("Can we meet you want" / "meet me know"), modal/do + "not" + adjective or intensifier+adjective ("I could not sure yet", "I could not really good" while keeping "I am not sure yet" and "I could not really help"), "cannot"/"can't" + preposition/determiner ("I cannot of the same"), linking "be" + adjective + singular noun without article ("The meeting is good idea"), question-to-you infinitive + "you" ("Do you want to tell you" -> "tell me", while keeping "I wanted to tell you"), and preposition + standalone "a lot"/"a little" ("Thanks for a lot", "Thanks for a little").
- Dangling tail prepositions (Swift + Android): rejected standalone cut-off phrases ending in "after", "into", "about", "without", "during", "until", or "between" (e.g. "See you soon after") in both phraseIsNatural and FoundationModels validation.
- Brand casing with punctuation (Swift): tidyCasing now strips leading/trailing punctuation before checking brand casing so FoundationModels and phrase pills preserve "iPhone.", "YouTube!", "WhatsApp?" instead of lowercasing them to "iphone." / "Youtube!".
- Reply relevance & word-boundary continuation (Swift + Android parity): added thank-you replies for incoming birthday messages, and enforced a word-boundary guard when continuing a reply after a trailing space ("I " + "It's okay" no longer produces broken fragment "t's okay").

## 1.28
- Mac autocorrect and brand fixes (e.g. "iphone" -> "iPhone") now run in browsers, chat apps, Grok Bot Desktop, Office and other apps instead of only TextEdit, Notes, Mail, Messages, Pages and Stickies. Still skipped: terminals, code editors / IDEs (VS Code, Cursor, Xcode, JetBrains, Sublime, Zed, Android Studio), password managers, search launchers, secure fields, and URL / path / email / code-like tokens.
- Mac safety check for non-Cocoa apps: before replacing, the exact word before the caret is verified (unchanged); after replacing, the app's text is read back. If the app appended the fix instead of replacing, the original word is removed; if the app changed anything else, the fix is reverted where possible and autocorrect is disabled for that app for the rest of the session.
- The unfinished v1.28 routine pass (grammar guards 18-22, birthday replies, reply word-boundary fix) was not installed or fully verified, so it is set aside (git stash) and not part of this release.

## 1.27
- On-device LLM (FoundationModels) phrase continuations: rejected cut-off phrases ending on dangling articles, prepositions, conjunctions, or possessives ("meet someone at the", "your patience with"), tightened the prompt against dangling endings, and normalized brand casing in cleaned LLM output ("youtube screen" -> "YouTube screen").
- Phrase grammar guard (Swift + Android): blocked ungrammatical bare preposition + subject pronoun + finite verb continuations ("Thanks for you want", "from you are") while preserving valid continuations ("waiting for you to call").
- Extra-letter typo dictionary fix (Swift + Android): removed corrupted misspelling "carefull" from en_words_freq.txt so "carefull" now corrects/suggests "careful" on all platforms.
- Android parity with Swift/iOS v1.24-v1.26: added v1.25 standalone "i" / i-contraction ("i'm", "i'll", "i've", "i'd") auto-capitalization on space/punctuation, re-applied auto-shift when returning from 123 to ABC, suppressed repeated history sentences in empty chats without incoming conversation context, aligned isShowablePill partial-of-typed/extra-letter typo filtering, and expanded Android unit tests.

## 1.26
- Merged v1.25 iPhone hotfix (auto-capitalization fixes and empty-chat phrase-row fix) with the verified v1.24 extra-letter typo-guessing fix for Mac, iPhone, and Android.
- Extra-letter typo guessing: a typo correction shorter than what was typed that prefixes the typed letters ("untill" -> "until", "usefull" -> "useful") was previously dropped twice (as a shorter word and as a partial of what was typed); the typo correction now stays in the word row while keeping other shorter words and partials hidden.
- Measured on 96 common misspellings (typed alone and after "I am"): top-6 hit rate improved 86/96 -> 94/96 and top-1 hit rate improved 61/96 -> 67/96; phrase-row checks 88/88 and correction-learning checks 13/13 unchanged. Android already preserved the typo correction.

## 1.25
- iPhone auto-capitalization fixes: standalone "i" and lowercase i-contractions (i'm, i'll, i've, i'd) become "I"/"I'm" on space; chat apps using the .twitter keyboard type keep sentence auto-cap; returning from 123 to ABC re-applies sentence-start shift; swiped words at a sentence start are capitalized; after Send / clearing the field the keyboard no longer trusts its cached copy of the sent text for 0.8 s (only 0.15 s right after its own insert), so the next message starts with a capital.
- iPhone empty chat with no copied conversation: the phrase row no longer repeats a remembered one-off sentence from history; the word row still shows starters (I / Hi / The).

## 1.23
- Android parity with the Swift v1.13-v1.16 phrase fixes (Android had stayed at the v1.11 phrase logic):
  - Phrase chips have to continue the words already typed. A remembered or built phrase that only shares its first word with a word pill no longer shows. Where no pill can be extended, the grammatical continuation is offered ("aren't good" -> "enough now"; "to do it qui" -> "quickly as possible").
  - Grammar junction guard on phrase chips: subject-verb agreement, modals, infinitives, "let me", a/an, repeated words and comma-list spam.
  - phraseIsNatural parity: adjective + "enough"/"yet" pairs, "as possible", preposition + determiner; phrases ending on a dangling function word are rejected.
  - Held-key mash (repeated-letter spam) is no longer shown in the literal first slot and gets no phrase chips.
  - Near-duplicate phrase chips that share the same opening words are deduplicated.
- iPhone and Mac suggestion, phrase, grammar and learning code unchanged from v1.22 / v1.16.

## 1.22
- iPhone word row spacing ("There is too much gap between in the letters"): word suggestions are no longer stretched evenly across the row. They are laid out left to right, each slot hugging its word (text width + 22 pt instead of at least 44 pt), so neighbouring words sit about 22-24 pt apart including the hairline divider, close to Apple's bar. Long rows still scroll and keep the chevron; font size unchanged (26 pt).
- Literal-word highlight hugs the typed word more closely.
- Phrase row was already packed left to right and is unchanged.

## 1.21
- iPhone suggestion size ("Look at this size"): word-row text 19/20/21 -> 26/27/28 pt (standard/large/extra large), row height 38/40/44 -> 42/44/46 pt. Phrase-row text 18/19/20 -> 26/27/28 pt, row height 34 -> 40 pt. Phrase list mode uses the same 26/27/28 pt, list height 108 -> 132 pt.
- Word labels no longer shrink to fit (adjustsFontSizeToFitWidth removed); long words keep full size and the row scrolls.
- Letter keys unchanged (25/27/29 pt). Phrase row above word row, hairline dividers, literal highlight, chevron, visible Auto/list/paste/size buttons and no automatic clipboard read unchanged.

## 1.20
- iPhone text size and spacing ("still not as big as the text on the apple keyboard, its got too much space around it"):
  - Letter keys 23/25/27 -> 25/27/29 pt (standard/large/extra large); 123, space and return 16 -> 17 pt on standard. Row gap between key rows 8 -> 7 pt; key area side margins 4 -> 3 pt, bottom 6 -> 4 pt.
  - Word row 17.5/18/19 -> 19/20/21 pt, row height 42/44/48 -> 38/40/44 pt; word label side inset 6 -> 3 pt; minimum shrink 0.85 -> 0.95.
  - Phrase row 16.5/17/17.5 -> 18/19/20 pt, row height 38 -> 34 pt; phrase label side inset 10 -> 6 pt. List mode 17/17.5/18 -> 18.5/19.5/20.5 pt with tighter insets (6/12 -> 4/10).
  - Gaps: top 6 -> 3 pt, phrase-to-word 4/5 -> 3 pt, word-to-keys 6 -> 4 pt, suggestion side margins 6 -> 3 pt.
- Phrase row above word row, native plain-text rows with hairlines, literal highlight, chevron, visible Auto/list/paste/size buttons, and no automatic clipboard read are unchanged.

## 1.19
- iPhone paste prompt ("why does it ask me permission all the time to allow paste?"): the keyboard no longer reads the clipboard automatically when it opens (viewDidAppear called captureCopiedContextIfNew, which read UIPasteboard.general.string whenever the clipboard had changed). The clipboard is now read only when the paste-context button is tapped. Copied messages can still be used as reply context by tapping that button.

## 1.18
- iPhone text size ("The text isn't big like the other keyboards"): letter keys 18/23/27 -> 23/25/27 pt (standard/large/extra large); 123, space and return 14 -> 16 pt on standard; shift/delete/globe icons scaled up with them.
- iPhone word row: suggestion text 15 -> 17.5/18/19 pt; row height 34/40/46 -> 42/44/48 pt; chevron slightly larger.
- iPhone phrase row: 14.5 -> 16.5/17/17.5 pt, row height 32 -> 38 pt. Phrase list mode: 15.5 -> 17/17.5/18 pt, list height 96 -> 108 pt.
- iPhone toolbar: Auto 11.5 -> 13.5 pt (button widened 30 -> 36 pt), size letter 13 -> 14 pt, list and paste icons 13 -> 15 pt. Buttons stay visible on the right of the word row.
- Suggestion, phrase, grammar, learning, auto-capitalization and trailing-space behavior unchanged from v1.17.

## 1.17 (stamp 202612190103)
- iPhone native look: the phrase row (kept above the word row) and the word row now show plain-text suggestions separated by thin vertical hairline dividers, instead of blue phrase pills and boxed grey/white word chips. Both rows show a subtle highlight while pressed.
- iPhone word row: the literal typed first slot keeps a soft native rounded highlight; the more-words control is a compact chevron.right (chevron.left when expanded). Words spread evenly across the row when they fit.
- iPhone phrase list mode: plain rows with subtle hairline separators instead of blue boxes. A thin horizontal hairline separates the phrase row from the word row while phrases are shown.
- iPhone toolbar: Auto (persona), list, paste and size stay directly visible on the right of the word row, restyled without boxed backgrounds as compact secondary-colored text/icons. Same actions and accessibility ids.
- Suggestion, phrase, grammar, learning, auto-capitalization and trailing-space behavior unchanged from v1.16.

## 1.16
- Inverted-question modal grammar: allows determiner subjects after inverted-question modals ("When will the new update be released?", "Will the app...") while blocking WH-word restarts ("When will how...") and declarative modal+determiner clashes ("I will the...").
- Mid-word LLM cleanup & anti-spam: un-stutters hyphenated prefixes ("Ch-check..." -> "check..."), drops echoed incomplete prefix+space ("fr friends"), blocks colon/unbalanced-quote prompt echoes ("sentence: ..."), blocks comma-separated word-list spam and repeated content words, and capitalizes after sentence-ending punctuation ("Sounds good! let's..." -> "Let's...").
- Reply & chip quality: added question/modal stopwords ("where", "should", etc.) to ownReplyCandidates so unrelated memories ("Where is the coconut oil...") no longer match "Where should we meet?", and deduplicated near-identical phrase chips sharing the same opening words.

## 1.15
- Grammar junction guard (iPhone and Mac, applied to both rule phrases and on-device LLM continuations): enforces subject-verb agreement, modal/auxiliary/infinitive verb forms ("Should I am/can", "Can you should", "I can't to", "He has to the same", "It doesn't good enough", "Let me the details", "They are you going", "are Use PayPal", "from this Start..."), a/an article matching ("a as possible", "a update", "an video"), and blocks repeated-word LLM spam ("Getting, Getting, Getting").
- Mid-sentence capitalization normalizer: lowercases unnecessary sentence-initial capitals on mid-sentence LLM continuations ("I have A new project" -> "a new project", "You can Open the app" -> "open the app") while preserving "I", brands (iPhone, YouTube, PayPal, TemkarKey), acronyms, days/months, and learned proper nouns.

## 1.14
- On-device LLM continuation gate (iPhone and Mac): replaced the strict collocation-table gate for Apple FoundationModels lines with llmPhraseIsValid, so natural continuations ("clear enough", "on the screen", "later today", "message now", "if it's ready", "on YouTube") reach the phrase row and lead ahead of filler rules (behind exact recalled sentences and confirmations). Added modern words ("screenshot", "thumbnail", etc.) to protected vocabulary.
- Mid-word LLM prompt & cleanup: fixed typed-text stripping so mid-word prefix is never stripped, stripped markdown/bullets/echoes/refusals, re-attached prefix on suffix-only returns, and added concrete examples to the prompt.
- iPhone LLM cancellation & status: stopped cancelling an in-flight model call when the query key is unchanged, ignored CancellationError in status reporting, and logged "ok raw=N kept=M ms=T".
- Filler & mash cleanup: stopped offering "The same" on empty fields and after held-key mash, and filtered repeated-letter mash inside neighborTypoMatches plus re-applied isShowablePill so previously learned mash ("wwmmmmmm") cannot leak into the word row.

## 1.13
- Phrase row (iPhone and Mac): a phrase has to continue the words already typed. A remembered phrase that only shares its first word no longer leads ("good morning" after "aren't", "my other girlfriend" after "on m", "of course" after "video", "coconut oil" on an empty field). The continuation uses the preceding words (his own sentences when those same words match, otherwise a normal English continuation such as "aren't good" → "enough").
- On-device model: asked while a word is partly typed as well as after a space. A model line is shown only when it continues the typed words, behind the rule phrases that do the same. A line that starts over is dropped. Nothing is sent to a cloud model.
- Held-key mash ("smmmmmm") is not offered and is not learned. The word row is otherwise unchanged. iPhone still shows the literal typed word; Mac still does not.

## 1.12 (stamp 202612181236)
- Mac: the suggestion bar shows only real completed words and phrases, with no literal typed text in the first slot (like v1.6). iPhone and Android keep the literal typed first slot.
- Junk filter: hides learned misspellings and fragments that slipped through before ("havent", "Yesm", "is stil", recalled fragments like "th going") and shows stray mid-word capitals ("readY") in normal case. Words with apostrophes ("that's") are no longer mistaken for missing-apostrophe spellings.
- Confirmations: "Yes, correct," / "Yes, exactly," typed without a trailing space now offer "that's what I meant" / "that's right".
- Model phrases: rule-based phrases are kept and at most one model phrase is added, so the model cannot push the rule replies out.
- Test: the never-learned check ignores model phrases that were already in his history before the run.

## 1.11 (stamp 202612181131)
- iPhone: on-device Apple model phrases now lead the phrase row (1 continuation, or 2 replies on an empty field), like the Mac. Before, they were appended after the history phrases and cut to 3, so they never showed once history filled the row.
- iOS version label: a build phase writes CFBundleShortVersionString from the VERSION file for the app, keyboard and share extension, so the stale "1.1" default in project.yml can no longer appear. project.yml default updated to "1.11".

## 1.10 (stamp pending)
- Brand casing: typing "iphone" / "Iphone" suggests and autocorrects to "iPhone" (and iPad, iOS, macOS, MacBook, WhatsApp, YouTube, GitHub, LinkedIn, PayPal, ChatGPT, TemkarKey, …). Literal-first slot kept; his own mixed-case form always wins.
- Confirmation continuations: "Yes, correct," / "Yes, exactly," / "That's what" suggest "that's what I meant" and natural follow-ons without an incoming message.
- LLM layer: rule-based bar always first; Mac uses on-device FoundationModels + existing llama.cpp Metal (Qwen 1.5B) asynchronously; optional OpenAI-compatible HTTP endpoint (`TemkarKeyLLMEndpoint` / `TEMKARKEY_LLM_ENDPOINT`) on Mac/iOS for a local server or remote LLM, with 60s backoff when offline. Disabled in secure fields; never logs message or suggestion text; never learned.
- Tests: Android V18QUI-CLEAN empty-bar was test focus (fixed earlier); iOS generated-not-learned no longer silent-SKIPs when mid-word has no phrase.

## 1.9 (stamp 202612180031)
- Tab (Mac) accepts the first completion, not the literal typed fragment; Space/tap still keeps the literal + one space.
- Completions after the literal no longer re-list the typed fragment; possessives only for noun list / learned names (no Quickly's).
- Android empty field always shows sentence openers (never-empty bar).
- Mac watcher skips install when e2e is already running or stamp matches installed; still rolls back on fail.

## Unreleased (next = 1.9)

## 1.8 (stamp 202612171903)
- While typing a word: first option is the exact typed letters (his casing, highlighted); then completions; noun "'s" forms (Yesterday's); chevron expands more word options. Accepting the literal adds a trailing space and does not learn a fragment.
- Word-row cleanup / common-completion slot / sentence openers / such·rather pairs (replay gains) on Mac, iPhone and Android.
- quite/quiet default: a word counts as his usage only after he typed it 3+ times (accepted suggestions once or twice do not flip the default), so with no real usage "quite" comes first on every platform; after he really used "quiet", "quiet" comes first.
- Tests: clean-history "to do it qui" check on Android and iOS; Android results kept per stamp.
- Mac word row: no URL/link fragments as words ("com/share/..."); a long word already written in the sentence goes behind fresh ones.
- Tests: iOS simulator check that a copied message gives reply phrases (SKIP when the simulator keyboard has no Full Access).

## 1.7 (stamp 202612171459)
- Reply phrases answer the other person's latest message (questions, requests, thanks) when the keyboard can see it.
- Mac: Accessibility window text; Android: screen text + notifications + paste; iPhone: paste/share only (extension cannot read the chat UI).
- On Mac with llama, an empty-field reply can be refined by the on-device model when latency allows; rule-based replies always show first.
- "qui": without his own usage, quite ranks before quiet on all platforms (dictionary frequency).
- Incoming-message notifications as reply context: Android NotificationListener (MessagingStyle/EXTRA_TEXT, in memory only, 15 min, never logged or learned; needs Notification access once); Mac reads a Notification Center banner from the frontmost app via Accessibility; iPhone cannot read notifications (copied text only).
- Tests: Mac/Android e2e with sample chat messages (Android also via a posted test notification); learning rules unchanged (no learning of generated/accepted phrases).

## 1.6 (stamp 202612161851)
- Never suggest vulgar or offensive dictionary words (bitch, etc.) unless he typed them himself.
- "to do it qui" after he wrote "quiet": Mac and Android both put "quiet" first and Tab accepts it. With no recent "quiet", Mac still leads with "quite" and Android with "quiet" (left for 1.7).
- Tests: no-vulgar [bi]; qui follows his usage + Tab accepts that word.

## 1.5 (stamp 202612161714)
- Nearby-key typo guessing: slips such as "gjr" -> "the", "cakk" -> "call" (exact-prefix completions keep their place).
- Phrase suggestions extend the words currently shown (alignPhrases on Mac, iPhone and Android); mid-word phrases stay visible on the Mac bar.
- Singular/plural follows his own usage when there is no determiner (numberAgreeHis).
- Empty field after learning still leads with starters (I / Hi / The), not a learned name such as "Jordan".
- Tests: iOS/Android checks for nearby-key fixes, phrase-extends-words, and empty starters.
- Mac: "send the app to " offers his recent topic phrase first again ("the internal test"); the final Mac stage keeps the same layout as the first bar.
- Nearby-key fix goes first when the only completions are names he never typed ("what os" -> is), and is not added for 2 letters that start common words ("bi" -> big, bill).
- Mac: "beca" -> "because I"; "my colleague has the A" -> APK (the controller no longer glued "the A" into "theA").
- Android: his recent topic phrase after to/into/from/on (parity with Mac/iPhone); a physical or injected Enter learns the sentence like the on-screen return key.
- Tests: Mac e2e runs the Spotlight step last and reports SKIP when Cmd+Space from the test cannot open Spotlight (Spotlight app suggestions untested on Mac); "what os" is a real top-3 check; new "bi" check; Android topic/APK/beca cases.

## 1.4 (stamp 202612160710)
- His real next-word candidates come before the generic "and / is / of" guesses after an unfamiliar word, but stale generic words ("the" -> same/best) do not (bench top-1 55.1 -> 55.5, top-3 71.0 -> 71.7, keys 57.7 -> 58.3).
- Slips that were never accepted as his words ("coing") are not offered; real dictionary words ("customize") stay.
- His own phrase that comes from a single sentence (e.g. "above the typing spot") is offered only when the 3 words before it match that sentence.
- -ing pick goes 4th when the 3rd word is common ("is real" keeps "really").
- iPhone: fixed a crash when a suggestion result arrived after the keyboard closed.
- Android: singular/plural agreement; same candidate order fix.
- Mac watcher extended to 23:00 Dec 16.
- Tests: Android e2e harness scrolls twice and reads the focused field (was flaky when the keyboard was already up).

## 1.3 (stamp 202612160433)
- Singular/plural from the nearest determiner ("every 5 minutes", "these choices", "a sentence").
- After a form of "be", the -ing verb is offered ("I hope you are cont" -> "continuing").
- "based on" -> "what"; caps typed once ("YOU") no longer becomes his casing for a common word.
- Slips typed once or twice ("convertign") are not offered back; ' and ’ variants are not shown twice.
- No topic phrase after a bare "the" ("pay the Play store"); only one, after to/into/from/on.
- After "thank you ... for", only a thanks-shaped phrase ("your help"), not "the delay" / "the Play store".
- Phrase pills don't end on a modal or pronoun ("bill and I will"), or on where/when/not.
- Android: no all-caps casing, -ing after "be".

## 1.2 (stamp 202612160231)
- "me know" phrase only after let/tell/give... (no "call you me know").
- Recent-typing boost made gentler (bench top-1 was down 1.2 pts in 1.1): at most one recent word, placed second; needs stronger recency evidence; no "the X" phrase after a/that/about/with.
- iPhone: recent-topic words and phrases (parity with Mac); stale suggestion results dropped; "the office now" / "the office now." no longer both shown; version pill kept on an empty field.
- Android: recent-topic word (one, placed second) from what he typed in the last 3 days.

## 1.1 (stamp 202612160043)
- Short version numbers (1.N) on Mac, iPhone and Android; stamp kept internally.
- Mac bug fix: typing in the Grok Bot app (and ChatGPT / Claude) was never learned. Only code editors and terminals are excluded now.
- Learns from what he typed in the last 3 days (any app): recent topic words complete a prefix first, and "the Play store" style phrases follow "to / the".
- App-name suggestions in search boxes (Spotlight, Raycast, Alfred, Launchpad, iPhone search fields, Android launcher / search fields), ranked by use; picks and searches are learned separately from normal text.
- Collocations: "by the way", "and it worked", "I hope you are".
- Cleaner phrases: no dangling "much and"; relaxed-trigram join check; clause-aware n-grams.
- Status: Android e2e passed (paste and notification replies answer the sample messages); iOS sim e2e 51 PASS / 0 FAIL; installed on the iPhone 16e and the Android emulator. Mac e2e still pending (the watcher installs it once the Mac is idle); llama reply latency not measured yet.
## v1.75 - 2026-12-29

- Real-Mac root cause (Chetan terminal log): install was OK but the installer printed input sources registered: 2, expected exactly 1, and exited BEFORE launching/enabling, so the app never ran since v1.71. Count 2 is correct: parent com.local.inputmethod.TemkarKeys + mode .en. Installer now expects parent+.en, TISEnableInputSource + TISSelectInputSource, launches the app, verifies process and latest log line, and never exits on count 2. Picker greyed rows are already-enabled entries.
- Duplicate cleanup that actually scans everywhere: cleanup_duplicates.sh uses mdfind + full find + LaunchServices dump to find every TemkarKeys.app/AIKeyboard.app (~/Library/Input Methods, /Library/Input Methods, /Applications, ~/Applications, Downloads, build dirs incl. self-hosted runner _work, DerivedData, Trash), prints the list, unregisters exact paths, removes all except the final copy, runs lsregister -kill -r after deletion, re-scans, killall TextInputMenuAgent/cfprefsd, and fails only if a duplicate survives. No more ~/Applications symlink. Regression test with stub lsregister/mdfind runs in macOS CI on the self-hosted Mac.


