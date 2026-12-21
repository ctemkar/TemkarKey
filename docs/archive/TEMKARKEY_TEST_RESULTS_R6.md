# TemkarKey – Round 6 test results (14–15 Dec 2026, ICT)

## Urgent fixes (Mac)
- **Select-all/delete bug (22:29 report):** the 22:22 build was reverted at about 22:31. The fixed build has these guards:
  - Autocorrect runs only in native apps on an allowlist: TextEdit, Notes, Mail, Messages, Pages and Stickies.
  - It replaces only the exact last word, after checking it against the app's own text before the caret.
  - There is a kill switch: `defaults write <IME domain> AIKeyboardMacAutocorrect -bool false`.
  - Cursor, Chrome and Safari get zero writes.
  - Mock test: 10/10.
- **"Suggestions show only the typed letters" (23:38 report):**
  - **Cause:** in round 6, `isKnownWord` started treating any entry in the 44k frequency list (rank < 20000) as a real word. That list contains fragments such as th, wh, hel, pro and com. The engine then put the typed letters first. The Mac IME had also *learned* fragments from Cursor's text (for example "th" ×43 and "tha" ×4 in the history), which made it worse.
  - **Fix:** a new `shouldEchoTypedWord()` offers the typed letters only when they form a finished real word ("be", "than", "quite"). It never does this for fragments or when a longer word is more common.
  - Three-letter fragments are dropped from completions.
  - Fragments are no longer learned.
  - The same fix was applied to Android, iOS and Windows, which had the same code path.
- **Engine harness (Chetan's history copy):**

  | Typed | Before | After |
  |---|---|---|
  | th | th, the, this | the, this, that |
  | wh | wh, what, why | what, why, when |
  | hel | hel, helping, help | helping, help, hello |
  | pro | pro, problems | problems, probably, prompt |
  | com | com, coming | coming, completion, come |
  | tom | tom, tomorrow | tomorrow |
  | bec | — | because, become, be |

- **Installed:** `~/Library/Input Methods/AIKeyboard.app`, rebuilt about 23:58. install.sh kills the old process and the new one loads on the next keystroke. **No logout and no input-source reselection is needed.**
- **Window position:** the caret log showed Cursor returning garbage firstRect values and a "stuck" line rect (y=1084, the top of the screen). That was why the panel appeared high.
  - The new CaretGeometry rejects degenerate rects and detects the stuck rect. It then uses the last good caret, or the mouse position inside the window.
  - Panel placement is below the caret, or above it when there is no room below.
  - The log after the fix shows the panel just below the caret (for example caret y=188 → panel y=140, in Cocoa coordinates).
  - AIKeyboard has no Accessibility permission, so the window frame and visible text can't be read.
  - Debug log: `~/Library/Application Support/AIKeyboard/caret_debug.log`. It is switched on by `caret_debug.on`; delete that file to turn it off.

## Results by platform
| Platform | Verified |
|---|---|
| Tests/run_tests.sh | **60/60 pass**. Adds the Mac mock-autocorrect test and the Windows Core harness. |
| Mac engine | Autocorrect on space and punctuation, with backspace undo. adn→and. Uses the corrected word as context. Mock 10/10. Fragment fix verified. |
| Android (emulator) | becasue→because, adn→and, thier→their, acheive→achieve, wierd→weird, teh→the. Keeps quite, quiet, then, colour. Undo works. "I'll be there in " → five, a, 10. "quite " → a, good, well. After "quiet " it no longer suggests quiet or quite. Fragments: th→the, their…; hel→hello, help; pro→probably…; bec→because, be…. 6/6 unit tests pass. |
| iOS simulator | Autocorrect works: Because, And, Their, Achieve, Weird, The. Quite, Quiet, Then, Than and Colour are kept. Next words: Because → I, of, it; Their → own, new, house; "I'll be there in " → five, a, 10. **Phrase row now visible.** |
| iPhone 16e | Final build installed at **00:10** (devicectl: "App installed"). Bundle contains en_words_freq.txt; RequestsOpenAccess = true. |
| Windows Core | Console harness 25/25. win-x64 publish **succeeds** (TemkarKeys.exe, PE32+). The WPF app needs a real Windows PC to test. |

## iPhone phrase pills
- **Cause:**
  - The round 5 relevance gate dropped almost every on-device Apple Intelligence phrase.
  - The phrase-row height had priority 999, so the row collapsed when iOS gave the keyboard less height.
- **Fix:**
  - The row height is now required.
  - Suggestion buttons have accessibility labels, which also helps VoiceOver.
  - The new `relevantPhrases()` filter applies to both history and AI phrases. A phrase must:
    - start with one of the top 6 next words after a space, or complete the typed letters
    - have 2 or more words
    - not repeat the word just typed
    - contain no typos or fragments
    - be at most 3 per row
  - At the start of a message, phrases appear only when there is a conversation to reply to. The generic "Sounds good / Let me check" fallback was removed. No phrase is shown rather than a bad one.
- **Simulator examples after the change:**
  - "I'll be there in " → five minutes
  - "see you " → later tonight / later today!
  - "how are " → you feeling today / you doing today? / things going?
  - "I love " → this so much! / that idea! / to hear that!
  - "can you " → send me that? / let me know? / check on that?
  - "I think " → so too / we should go / that works
  - "are you " → free today? / free later?
  - "Their ", "Achieve ", "Quiet ", "I live in " and "what are you " → no phrase. Before the change these showed junk such as "hands were", "room", "time" and "a good balance".
  - "tom" → no phrase. Before: "tom for dinner".
- **Full Access:** Chetan does not need to change anything for phrase pills. Full Access is needed only for the clipboard context below.

## Conversation context (new scope)
- **iPhone:** with Full Access on, a message Chetan copies becomes context automatically for 5 minutes.
  - The clipboard is read only when it has changed.
  - Codes, links, passwords and single words are ignored.
  - Harness: a copied "Where are you? …" → On my way! / Almost there! / Just leaving now.
- **Android:** new optional Accessibility service, "TemkarKey conversation context". Chetan turns it on himself (app button 3 opens Accessibility settings).
  - It reads the visible messages of the app in front, kept in memory only for 2 minutes.
  - It skips password fields, the field being typed in, and TemkarKey's own windows.
  - Builds and installs. The live emulator test, which would have switched the service on with adb, **was blocked by Auto-review and not done**. It needs a test on Chetan's phone.
- **Mac (WindowContextReader):** the code feeds visible window text into phrases and context words. Harness: "Are you free tonight? Want to grab dinner?" → Yes, I'm free! / Sorry, I'm busy then. / What time?
  - It now skips the field being typed in and password fields.
  - **It only works if AIKeyboard has Accessibility permission, which it does not have now.** Without it, the context is just the app name and the time.
- **Windows (UI Automation):** context does reach SentenceMatches; harness: "are you free" → Yes, I'm free!
  - It now skips password fields and the field being typed in, and reads the bottom of the window (recent messages).
  - The popup can now open with short input when there is a conversation on screen.
- Reply patterns added on all platforms: are you free, want to, where are you, what time, are you coming, can you, did you, call me, congrat.

## Other changes
- Undoing an autocorrect keeps the word for the rest of the session. It is kept permanently only when undone again in a later session.
  - Earlier "one undo = forever" lists were migrated, so becasue→because comes back.
  - This was the likely cause of the Android "becasue" report.
- A typo learned a few times by mistake (acheive) is still corrected.
- Generic next-word fillers are limited to common real words, never typos.
- project.yml now includes en_words_freq.txt.
- Windows App: autocorrect on space and punctuation with backspace undo, and injected keystrokes are ignored (LLKHF_INJECTED). Not on Return.

## Still open
- Some AI or history phrases pass the filter but are off-topic: "Can you se" → "see the text / page / pen". "let me " → "know when you" (truncated).
- The simulator rejected thier and becasue in later runs. The test's clear() pressed backspace right after an autocorrect, which counts as an undo. This is a test artifact; clear() is now fixed.
- Chetan should grant AIKeyboard Accessibility on the Mac (System Settings → Privacy & Security → Accessibility → add ~/Library/Input Methods/AIKeyboard.app). This enables window context and better caret placement in Cursor and Electron apps.
- No live TextEdit or browser keystroke test: this shell has no Accessibility permission.

Backup taken before the changes: /Users/ctemkar/emu_test/backup_pre_r6_20261214_220829.tgz
