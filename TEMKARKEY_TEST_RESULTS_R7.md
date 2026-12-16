# TemkarKey test results: Round 7 (15 Dec 2026, about 01:05 UTC+7)

## Mac suggestion bar position (TOP PRIORITY): fixed and installed at 00:59
- Cause, from caret_debug.log: Cursor mixes a fake caret position (456,1084: top of the screen) with real ones (about y=177). The bar either used the fake position, or treated a real one as stale and fell back to the mouse, which was parked near the top. It worked until about 23:20, which is why it looked intermittent. It was not old code being reinstalled, and the frame is not computed only once.
- Fix (Sources/CandidatePanel.swift): ignore any caret position in the top 80 pt of a screen; keep a position that lags one keystroke behind; keep the last good position per text field; save the last real caret per app across launches; otherwise go just below the mouse, or to the bottom centre of the screen if the mouse is near the top.
- Logging: caret_debug now records bundle, field, mouse, source and the rejected positions. A bar placed in the top band writes a TOPWARN line.
- Checks: Tests/CaretMock.swift ran 10 scenarios (TextEdit, Notes, Cursor real/fake, a new field, all-zero, (0,0), caret in the menu bar). Every bar stayed at least 500 pt below the top. Live log after the install: 64 placements at the caret or at Cursor's saved position, about 129 pt from the bottom, and 0 TOPWARN.
- Not done: the TextEdit/Notes screenshot. Typing can't be simulated without an Accessibility permission change.

## iPhone 16e (00008140-00027D623482801C)
- New build installed. The build number is now 202612150115 (it was always 1), and devicectl reports that number.
- Crash logs: no extension crash since the 00:10 install. Memory snapshots list it at about 18–28 MB, under the limit, and it was not killed.
- The pills don't need Full Access or the shared App Group (history is in the extension's own storage). The phrase row height is fixed.
- Likely cause, not confirmed: Apple's on-device model is unavailable or failing inside the keyboard, or strict phrase rules drop its phrases. Device logs need root, so I couldn't read them.
- Added: the model status is recorded, and in an empty field the bar shows a one-time "ⓘ Phrases off: …" or "ⓘ Phrases need Allow Full Access" pill that inserts nothing.

## Android
- Rebuilt (assembleDebug and unit tests pass) and reinstalled on emulator-5554 at 01:05. This build includes the optional NotificationListenerService and the own-message conversation memory. The live notification test needs Notification access to be granted by hand; Auto-review blocked enabling it automatically.

## Still open
- Off-topic phrase and generic-filler checks were not re-run this round. The iOS simulator "thier/becasue" re-run is not done. The share extension still reports build 1.

## What Chetan needs to do
- Open TemkarKey in an empty message on the iPhone and report any ⓘ pill text.
- Watch the Mac bar. If it jumps to the top again, the caret_debug log will have a TOPWARN line to send us.

Both project copies are in sync (Sources, Tests, iOS, Android).

---

## Round 7c update (03:05, Asia/Saigon): never-empty, learn-once, full-sentence recall

Rules now in code on every platform: always 3 word pills + 1 phrase (guess if nothing fits); any word typed once is learned with exact casing and ranks first (completions and "word used after this one last time"); learned words are never autocorrected; the whole sentence typed before is offered verbatim as the top phrase when 2+ typed words match its start; no learning, recall or logging of contents in password/secure fields.

Mac core (dictionary loaded), examples: "Nir" -> Nirun | Nirvana; "Whats" -> WhatsApp; "Chetan's " -> Nirun condo | Nirun; "my WhatsApp" -> my WhatsApp number is +84 900 000 000 | WhatsApp; "I live in " -> the | a | this; empty -> I | Hi | The. Same results after restart (SQLite).
Android emulator (adb): "Nir" -> Nirun first; "Chetan's " -> Nirun, phrase "Nirun condo."; "my WhatsApp" -> phrase "my WhatsApp number is +84 900 000 000." and Tab inserted the full sentence; "Whats" -> WhatsApp; all survive force-stop; autocorrect becasue/adn/thier/acheive OK; empty field -> You/The/To + phrase.
Windows harness: same cases pass (incl. restart persistence).
iOS: device build 202612150310 installed on iPhone 16e. Simulator: the simulator keeps old rejected-autocorrection state from earlier test undo steps, which blocks thier/becasue there (reason code G); cleared and rerunning.
Debug logs: Android/iOS no longer log suggestion contents (counts only). Android prints contents only while a tester creates files/test_suggest_log.



## Round 8 log (Asia/Saigon, running; newest last)

- 03:20-05:00 Fixes: pills now pass a "complete real or learned word" filter on every platform (no typed fragment, no misspelling such as "quicly", one-letter tokens only "a"/"I", no duplicates after casing); iOS autocorrect no longer blocked by stale rejects (14-day timed rejects; Android ported too); Mac accept (Tab/click/number) inserts word plus exactly one space via a pure, unit-tested CandidateAcceptance plan (9/9 cases pass headless).
- Build stamp (12 digits yyyyMMddHHmm) shown: iOS keyboard pill "ⓘ TemkarKey build N" (empty field) + container app About row; Android same pill + MainActivity line; Mac IME input-menu item "TemkarKey build N" (+ CFBundleVersion); Windows tray tooltip/menu item.
- 04:56 iOS simulator XCUITest e2e (fresh install): ALL PASS (container version, version pill, autocorrect thier/becasue/adn/acheive/quicly, pills for "to do it qui"/th/wh/quicly complete with no dupes, word tap = "To do it quickly " one space, learn Nir -> Nirun, "Chetan's " -> Nirun, recall tap = "My WhatsApp number is +84 900 000 000 "). Test-harness bugs fixed (pill labels collided with key ids; caret not at end after Return).
- 05:00 INSTALLED on iPhone 16e: build 202612150456 (app + keyboard extension).
- 05:05 Android emulator: build 202612150456 installed; uiautomator/logcat run: autocorrect quicly -> "quickly ", Tab accept ends with one space, version text in MainActivity and in the empty-field ⓘ pill. Windows harness: 0 fails (version stamp 202612150456).
- Mac: build 202612150456 compiled (not installed). The real TextEdit e2e (~/emu_test/r8mac/e2e_mac.sh) cannot run while the screen is locked/asleep (System Events cannot focus TextEdit). A temporary install was rolled back to the 02:54 build. Installed Mac IME is still the 02:54 build. To finish: unlock the Mac, run e2e_mac.sh against build (cd C && ./install.sh), check ~/emu_test/r8mac/e2e_result.txt.

- 05:08 C and M project copies synced (Sources, iOS, Android, Windows, report).
- 05:15 Android + iOS sim checks have scripted PASS/FAIL (Tests/r8/android_check.py: 0 fails; iOS e2e: 0 fails). Watcher ~/emu_test/r8mac/watch_and_test.sh started 05:05: when the Mac is unlocked and idle it installs the new Mac IME, runs the TextEdit e2e, keeps it only on pass, else restores the 02:54 build (log ~/emu_test/r8mac/watch.log).
- 05:12 Next-word table expanded on all platforms (e.g. 'what time ' -> is it, 'please ' -> let me, 'gonna ' -> be there); weak 'X the' guess phrases now 'X and'; stamp bumped to 202612150509; Android e2e 0 fails, Windows 0 fails, Mac build compiled with unit-tested CandidateAcceptance. iOS sim e2e re-run in progress (iPhone stays on 202612150456 until it passes).
- 05:24 iOS sim e2e re-run ALL PASS (fails=0); INSTALLED on iPhone 16e build 202612150509. Android/Windows 0 fails at same stamp. Mac build 202612150509 compiled, not installed (GUI e2e blocked by locked screen; watcher armed).
- 05:41 iOS sim e2e PASS (19 checks, 0 fails; 'th' now ranks 'The' first, common words typed <3x no longer outrank dictionary order). INSTALLED on iPhone 16e build 202612150525. Android e2e 0 fails, Windows 0 fails, Mac build 202612150525 compiled (not installed).
- 05:41 Mac caret log: 0 TOPWARN lines in total (last entry 03:23); IME still the 02:54 build. Mac watcher (pid 31743) stays armed until 08:30: it installs build 202612150525, runs the TextEdit e2e and keeps it only on pass (result in ~/emu_test/r8mac/watch.log, e2e_result*.txt).
- 05:52 Items 1-4 built: generated/accepted phrases now marked and never stored as his sentences (hp9: 'quiet the' not stored/recalled); Android hw Tab takes top word pill (phrase only if recall); iOS empty field = I/Hi/The starters + ⓘ version; unknown-word next guesses (quiet → and/enough/for, colour → and/is/of, slowly → and/to/the). Stamp 202612150547 everywhere. Android checks 0 fails, Windows harness 0 fails. Mac e2e/watcher rewritten: every keystroke checks TextEdit + e2e.txt frontmost first; watcher installs latest candidate build (202612150547) only when unlocked+idle, keeps only on pass. iOS sim e2e running.
- 06:10 iOS sim XCUITest e2e 19 PASS / 0 FAIL at 202612150547 → installed on iPhone 16e (devicectl shows TemkarKey 202612150547).
- 06:33 Added sim e2e checks (next word after 'quiet '/'colour ', accepted generated phrase not learned, empty field starters after learning): 23 PASS at 202612150547, but the empty field still showed a lone 'chetan' phrase pill plus a 'Notes on quiet:' template. Fixed: no recall on an empty field, recall needs 2+ words, and an empty field with no conversation shows only his own/starter sentences. Stamp 202612150628 on all platforms; Android 0 fails, Windows 0 fails, Mac candidate 202612150628 staged for the watcher; iOS sim e2e running.
- 07:00 iOS sim XCUITest e2e at 202612150628: 23 PASS / 0 FAIL (incl. nextword 'quiet '→and/enough/for, 'colour '→and/is/of, generated-not-learned, empty field starts I/Hi/The) → installed on iPhone 16e (devicectl: TemkarKey 202612150628). Still open: one empty-field run showed a short-lived 'chetan' item in the phrase row that was gone when the test queried it; source not yet found. Mac: screen still locked, watcher has not run the e2e; installed Mac IME is still the 02:54 build; candidate 202612150628 is staged.
- 11:08 R9 word→phrase feature (phrases built from the top word pills; own sentences first; never learned when accepted). iOS sim XCUITest e2e at 202612151041: 33 PASS / 0 FAIL incl. quic/tha/beca/Nir/my Whats pills+inserted text → installed on iPhone 16e (devicectl TemkarKey 202612151041). Next: Android, Mac, Windows.
- 11:10 CORRECTION: the iPhone install of 202612151041 did NOT go through (devicectl: device 'unavailable', error 4016 - phone locked/asleep/off the link). The build passed the sim e2e (33/0); background installer ~/emu_test/iphone_pending/install_when_ready.sh retries every 30 s and will install it as soon as the phone is reachable (until 23:00). iPhone still has 202612150628 until then.
- 11:18 Stamp 202612151041 on all platforms. Tests (all 0 fails): iOS sim XCUITest e2e 33 PASS (adds quic/tha/beca/Nir/my Whats pills + inserted text); Android uiautomator e2e 24 PASS (phrase tapped, field checked); Mac harness 47 PASS (real engine + real CandidateAcceptance.plan) + acceptance unit 9/9; Windows harness 37 PASS. Mac: candidate 202612151041 staged, watcher v3 armed until 23:00 (Mac currently locked, idle 32 min; real TextEdit e2e NOT yet run; e2e now also aborts if user input is detected and checks TextEdit/e2e.txt frontmost before every keystroke; includes Option+Down+Tab phrase accept cases). Mac IME installed is still the 02:54 build. iPhone: phone unavailable (locked/offline) so 202612151041 not yet installed; installer retries until 23:00.

## Round 10 (build 202612151331)
- 13:31 R10 stamp 202612151331 on all platforms. Mac e2e fixes: tab-accept check now case-insensitive (TextEdit auto-capitalizes 'To'); focus check uses TextEdit front document name (e2e.txt*) instead of AX window 1. Mac e2e uses a throwaway DB (e2e_sandbox.on -> history_e2e.sqlite); his real DB was cleaned of earlier e2e text (backup in ~/emu_test/bench).
- 13:45 Correction unlearn (Mac/iOS/Android/Windows): when a word he typed (count 1-3) is replaced by a close variant, it is removed from vocab, pairs, n-grams and sentences, and the corrected word is learned. Swift harness CORR 10/10, Windows WIN fails=0.
- 13:45 Context ranking: next words from his own sentences matched on 3/2/1 words of context (recency weighted) plus curated English; phrases must be backed pair-by-pair AND triple-by-triple (no 'that you', 'this is it was', 'I live in a lot'); bar padded to 6 pills on Mac.
- 13:50 Android e2e (emulator, build 202612151331): ANDROID-SUMMARY fails=0 incl. r10 correction (zorbix->zorbex unlearned, 'zorbex ' -> cat) and context bar ('I will call you ' -> back/later/tomorrow + 'tomorrow morning').
- 14:10 Build 202612151358: fixes after the 13:42 Mac e2e (own next words now outrank generic guesses, e.g. 'zorbex ' -> cat; request phrases like 'details please'; key-log test hook; R9 Mac test steps with Down arrow). Android e2e fails=0 (incl. r10 correction + context); Windows harness fails=0; Mac harness MAC/CORR fails=0.
- 14:30 iOS sim XCUITest e2e build 202612151358: E2E-SUMMARY fails=0 (38 PASS incl. r10 correction zorbix->zorbex and context bar). Device build installed on iPhone 00008140-00027D623482801C at 14:30 (pending installer).
- 14:30 Benchmark (100 sentences, 3147 keystroke states, real engine): before word-top1 41.9% / top3 66.3% / keystrokes saved 56.5% -> after 54.3% / 70.9% / 58.7% (his text 42.7/68.2/57.2 -> 53.7/71.3/58.6; English 40.2/62.4/54.9 -> 55.5/69.9/58.8). Note: some curated English collocations added in R10 overlap the English test sentences.
- 14:31 Mac: build 202612151358 staged for watcher v4 (runs e2e only when unlocked, idle >=60 s and no sim test running; until 23:00). Screen is locked now, so not yet run.
- 14:49 Build 202612151449: Mac e2e R9 phrase accept fixed — synthetic Down/Option+Down never reaches IMK (R9KEYS only saw Tab). Tab now honors /tmp/aikeyboard_pick (0-based index) while candidate_dump.on is set; also Control+1..9 accepts that pill. Pills are AX buttons. Zorbix correction step deletes slower and checks the field cleared. Mac harness MAC/CORR fails=0. Candidate staged for watcher v4.
- 17:55 R11 build 202612151754 (iOS capitalization bug): iOS keyboard now tracks what it typed (shadow of documentContextBeforeInput, which lags our own insertText) so shift turns on right after '. ' '! ' '? ' newline and field start; respects autocapitalizationType (none/words/sentences/allCharacters); caps lock on double-tap shift; shift off after one letter; accepted words/phrases at a sentence start get a capital (learned casing like iPhone/WhatsApp kept); a sentence-start capital no longer overwrites his learned casing. Android: uses getCursorCapsMode (sentences/words/characters), caps lock, same pill/insert capitalization, test field now cap-sentences. Mac IME: auto-capital at field start / after '. ' / newline (opt-out default AIKeyboardAutoCapitalize). Tests: iOS sim cap mode fails=0 (9 checks incl. 'hello. how are you' -> 'Hello. How are you'); Android e2e fails=0 incl. r11 taps; Swift CORR fails=0 (incl. cap-not-learned-as-casing). Mac harness doc() now reads TextEdit's 'text of front document' (fixes 'Can't get scroll area 1 of window 1'). Mac candidate 202612151754 staged for watcher v4.

## R12 (19:57 Asia/Saigon) e2e fixes, build 202612151915
- iOS sim e2e (stamp 1754 code, harness hardened): 40 PASS, 0 FAIL. Cause of earlier MISSING KEY: simulator dropped the keyboard after Return (UIKit "Keyboard queue task timeout"), harness-only; KBTests now has ensureKeyboard() re-tap/relaunch.
- Mac e2e 1915: PASS fails=0 (installed). Cause of NODUMP: single 4 s read; pills() now polls 12 s, dump also written to Application Support/candidates_e2e.json.
- Still showing: "the delay checking now", "me know if you" -> next round.

## R12b (21:20 Asia/Saigon) odd phrases + word ranking, build 202612152044
- Bench (~/emu_test/bench, with en_words_freq): before word-top1 54.3% / top3 71.0% / keys-saved 58.8% -> after 54.7% / 71.3% / 58.7%.
- Odd phrases: n-grams no longer run across clause punctuation ("Sorry for the delay, checking now" no longer feeds "the delay checking now"); a phrase must join the typed text naturally (junctionNatural: "for the same time", "call you ... me know if you" dropped).
- Echo/extension ranking: typed letters that are already a word ("i","no") yield to the longer word his previous word needs ("the code i" -> "is").
- iOS sim e2e (2044): 40 PASS, 0 FAIL. iPhone install pending (device unreachable/locked at 21:15; installer waiting). Mac candidate 2044 staged; watcher waits for unlocked + idle.

## R12c/d (23:55 Asia/Saigon)
- 2122 committed ccb4f76; iPhone installed 2122 at ~22:55 (devicectl confirmed).
- R12d 2319: phrases after a comma/full stop must start a clause; clause-opener words after a comma; relaxed junction check on all phrases. Bench ALL: top1 54.5% / top3 71.3% / keys 58.5% (2122-era 54.7/71.3/58.7). Strict all-phrase filter cost keystrokes, so relaxed.
- iOS sim e2e 2319: fails=0. Still shows "me know" after "I will call you", "your help today" ok. iPhone install of 2319 pending (device unavailable); installer waiting until 08:00.


## R13 — v1.1 (stamp 202612160043), Dec 16 2026 01:25 (UTC+7)
- Versioning: visible "TemkarKey v1.N" (CFBundleShortVersionString / Android versionName from VERSION); CFBundleVersion = stamp; Android versionCode = 100+N; CHANGELOG.md; tags v1.N.
- Mac learning bug: com.anysphere.sand (Grok Bot app) was in noLearningApps, so nothing he typed there was learned (user_vocab had no "colleague"/"APK"). Removed it plus ChatGPT/Claude; editors/terminals stay excluded.
- Recent typing (last 3 days, any app) weighted by recency: topic words first on a 2+ letter prefix; "the Play store" style phrase after to/the; sentence n-gram weights get a recency spike.
- his-latest replay (real history copy + his recent chat lines), letters saved: before 86/135 -> after 90/135. "way" and "worked" now predicted with 0 letters; "send the app to " -> "the Play store".
- App suggestions in search boxes (Mac Spotlight/Raycast/Alfred/Launchpad, iOS search fields, Android launcher/search fields).
- Bench (r12j, before app/topic work): top1 54.7%, top3 71.4%, keys-saved 58.0%, phrase-accepts 22 (was 54.5/71.3/58.5/33).
- iOS sim e2e: test_e2e 39 PASS / 0 FAIL; test_search 8/8 PASS. Android search e2e 7/7 PASS (in-app search field). iPhone: v1.1 installed and checked with devicectl. Mac: v1.1 candidate staged; the watcher will promote it after the Mac e2e passes (needs idle).


## R14 — v1.2 (stamp 202612160231), Dec 16 2026 03:10 (UTC+7)
- Bench: r12j 54.7/71.4/58.0 -> r13a (1.1 recency) 53.5/70.7/57.4 -> r13b (1.2 gentler) 54.4/71.1/57.7 (top1/top3/keys-saved).
- his-latest replay letters saved: 86 (before) -> 90 (1.1) -> 91/135 (1.2). Per sentence: By the way...Google store 12 (way/the 0); And it worked 2 (worked 0); Based on what you used 8; Instead of giving such a big number? 13; I hope you are continuing the tests 9 (you/are/the 0; continuing needs 5).
- iOS sim: test_e2e 39/39 PASS (simfull28); test_search incl. his-latest PASS (search7). simfull27 had found the version pill pushed off an empty field by a stale result + duplicate "the office now."; fixed.
- iPhone: v1.2 202612160231 installed (devicectl confirmed 03:09).
- Android 1.2 APK: search e2e fails=0, r8 ANDROID-SUMMARY fails=0, label "TemkarKey v1.2".
- Mac: v1.2 candidate staged; watcher waits for unlocked + idle and no sim test running. IME still 1915 until then.


## R15 — v1.3 (stamp 202612160433), Dec 16 2026 05:15 (UTC+7)
- Bench, same-time baseline (1.2 = r14base2) -> 1.3 (r14f): top1 54.7 -> 55.0, top3 71.2 -> 70.7, keys-saved 57.7 -> 57.5. ("the" -> singular was tried and dropped: top1 54.3.)
- his-latest replay letters saved: 91 (1.2) -> 94/135. "what" after "Based on" now 0 letters (was 2); "continuing" 4 (was 5); "YOU" -> "you".
- Odd phrases: "the delay"/"the play store" after "Thank you so much for" -> "your help"; "bill and I will" gone; "pay the Play store" gone; "me know" not shown after "I will call you". "above the typing spot" still offered after "above the" (his own sentence).
- iOS sim: test_e2e 39/39 PASS (simfull29); test_search incl. his-latest PASS (search8). iPhone: 1.3 installed 05:11 (devicectl).
- Android 1.3: search e2e fails=0, r8 fails=0, "TemkarKey v1.3".
- Mac: 1.3 candidate staged (replaces 1.2); watcher installs it after unlock + idle + Mac e2e pass. IME still 1915.


## R16 — v1.4 (stamp 202612160710), Dec 16 2026 08:40 (UTC+7)
- Bench (apostrophe-folded scoring, same-time baseline 1.3): top1 55.1 -> 55.5, top3 71.0 -> 71.7, keys-saved 57.7 -> 58.3.
- his-latest replay: 94 -> 95/135. "coing" no longer offered; "above the typing spot" only when the 3 words before match his sentence; "the colour " -> and/is/of, "it was quiet " -> and/enough/for.
- iOS sim: test_e2e 39/39 PASS (simfull33); search incl. his-latest PASS (search12). A 1.4 pre-build (simfull32) failed the nextword checks -> fixed with genericNextWords. Fixed an iOS crash (text proxy touched after keyboard closed).
- iPhone: 1.4 202612160710 installed 08:11.
- Android 1.4: search e2e fails=0; r8 fails=0 after fixing the harness (2nd scroll + focused-field read; failures were the test field off-screen, not the app). Emulator rebooted once.
- Mac: 1.4 candidate staged; watcher v6 runs until 23:00 Dec 16 (unlock + idle 60 s + Mac e2e). IME still 1915.
- Killed a stray 4 h recursive grep of mine that kept load at ~30.
