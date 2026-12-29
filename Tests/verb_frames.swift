import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { print("\(ok ? "PASS" : "FAIL") \(name) \(detail)"); if !ok { failures += 1 } }
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("verbframes-\(UUID().uuidString).sqlite")
let store = PersonalHistoryStore(databaseURL: tmp)
for _ in 0..<50 { store.recordSentence("good morning sweetheart") }
for _ in 0..<20 { store.recordSentence("I will send it tomorrow") }
for _ in 0..<10 { store.recordSentence("I am waiting for people to pay me") }
store.flush()
func firstWord(_ prefix: String, _ ctx: String) -> String { store.prefixMatches(prefix: prefix, previousWord: ctx.split(separator: " ").last.map(String.init), limit: 5, contextBefore: ctx).first ?? "" }
check("waiting-people-to", firstWord("", "I am waiting for people") == "to")
check("waiting-people-t-to", firstWord("t", "I am waiting for people") == "to")
check("the-pay-me", firstWord("", "I am waiting for people the pay") == "me")
check("pay-me-s-some", firstWord("s", "I am waiting for people to pay me") == "some")
check("the-pay-me-s-some", firstWord("s", "I am waiting for people the pay me") == "some")
let phrases = store.sentenceMatches(startingWith: "I am waiting for people ", conversationContext: "", limit: 5)
print("top5 waiting: \(phrases)")
check("waiting-phrase-top", phrases.first == "to pay me", "\(phrases)")
check("sweetheart-not-top", phrases.first != "good morning sweetheart")
let iam = store.sentenceMatches(startingWith: "I am ", conversationContext: "", limit: 5)
print("top5 I am: \(iam)")
check("i-am-not-morning", iam.first != "in the morning", "\(iam)")
let repair = store.sentenceMatches(startingWith: "I am waiting for people the pay ", conversationContext: "", limit: 5)
check("repair-phrase", repair.first == "to pay me", "\(repair)")
check("repair-supported", PersonalHistoryStore.isVerbFrameRepair(typed: "I am waiting for people the pay ", selected: "to pay me"))
let someMoney = store.sentenceMatches(startingWith: "I am waiting for people to pay me s", conversationContext: "", limit: 5)
check("some-money-phrase", someMoney.first == "some money", "\(someMoney)")
let hardship = store.sentenceMatches(startingWith: "", conversationContext: "I do not have any money", limit: 5)
print("top5 hardship: \(hardship)")
check("hardship-reply", hardship.contains("I'm sorry to hear that") || hardship.contains("What do you need?"), "\(hardship)")
let common = store.sentenceMatches(startingWith: "I will send it ", conversationContext: "", limit: 5)
check("common-or-personal-tomorrow", common.first == "tomorrow", "\(common)")
let fresh = PersonalHistoryStore(databaseURL: FileManager.default.temporaryDirectory.appendingPathComponent("vf-fresh-\(UUID().uuidString).sqlite"))
let fallback = fresh.sentenceMatches(startingWith: "I will send it ", conversationContext: "", limit: 5)
check("common-fallback", fallback.first == "tomorrow", "\(fallback)")
check("contextual-to", PersonalHistoryStore.contextualNextWords(for: "I am waiting for people").first == "to")
let rankURL = FileManager.default.temporaryDirectory.appendingPathComponent("phrase-rank-\(UUID().uuidString).sqlite")
let rankedStore = PersonalHistoryStore(databaseURL: rankURL)
let synthetic = [
    "Blue lanterns glow beside the quiet garden gate tonight",
    "Silver bicycles cross the bridge",
    "Orange paper boats float downstream",
    "Purple kites circle above rooftops",
    "Green umbrellas brighten rainy streets",
    "Golden leaves cover the path",
    "White clouds drift beyond hills"
]
for (sentence, count) in zip(synthetic, [7, 6, 5, 4, 3, 3, 1]) {
    for _ in 0..<count { rankedStore.recordSentence(sentence, learnTokens: false) }
}
rankedStore.flush()
let expectedRank = [synthetic[1], synthetic[2], synthetic[3], synthetic[5], synthetic[4]] // 1.68: >6-word synthetic[0] excluded from empty-field top-5
check("overall-frequency-and-recency", rankedStore.topPhraseSentences(allowPersonal: true) == expectedRank, "\(rankedStore.topPhraseSentences(allowPersonal: true))")
check("secure-no-personal-phrases", rankedStore.topPhraseSentences(allowPersonal: false) == ["I will send it tomorrow", "Thank you very much", "Please wait a little", "I understand", "I am working on it"])
let smallStore = PersonalHistoryStore(databaseURL: FileManager.default.temporaryDirectory.appendingPathComponent("phrase-fill-\(UUID().uuidString).sqlite"))
smallStore.recordSentence("thank you very much!", learnTokens: false)
smallStore.flush()
check("common-fill-deduplicated", smallStore.topPhraseSentences(allowPersonal: true) == ["thank you very much!", "I will send it tomorrow", "Please wait a little", "I understand", "I am working on it"])
check("long-sentence-only-when-typed", !rankedStore.topPhraseSentences(allowPersonal: true).contains(synthetic[0]) && PersonalHistoryStore.isQualityPhrase(synthetic[0], allowLong: true) && !PersonalHistoryStore.isQualityPhrase(synthetic[0]))
let junkStore = PersonalHistoryStore(databaseURL: FileManager.default.temporaryDirectory.appendingPathComponent("phrase-junk-\(UUID().uuidString).sqlite"))
for junk in ["Suvarnabhumi Airport, 999, หมู่ 1, Nong Prue", "You are diff", "Good I've", "This I"] { for _ in 0..<9 { junkStore.recordSentence(junk, learnTokens: false) } }
junkStore.recordSentence("Thank you very much", learnTokens: false); junkStore.flush()
check("junk-phrases-excluded-top5", junkStore.topPhraseSentences(allowPersonal: true) == ["Thank you very much", "I will send it tomorrow", "Please wait a little", "I understand", "I am working on it"], "\(junkStore.topPhraseSentences(allowPersonal: true))")
check("junk-quality-gate", !PersonalHistoryStore.isQualityPhrase("You are diff") && !PersonalHistoryStore.isQualityPhrase("Good I've") && !PersonalHistoryStore.isQualityPhrase("This I") && !PersonalHistoryStore.isQualityPhrase("Suvarnabhumi Airport, 999, หมู่ 1, Nong Prue") && PersonalHistoryStore.isQualityPhrase("Thank you very much"))
check("long-sentence-insertion", CandidateAcceptance.plan(selected: synthetic[0], sentence: "", wordPrefix: "", nextIsSpace: false).insert == synthetic[0] + " ")
check("ranked-phrase-unmatched-insertion", CandidateAcceptance.phrasePlan(selected: synthetic[0], sentence: "I am waiting", nextIsSpace: false).insert == " " + synthetic[0] + " ")
check("ranked-phrase-prefix-insertion", CandidateAcceptance.phrasePlan(selected: synthetic[0], sentence: "Blue lan", nextIsSpace: false).insert == "terns glow beside the quiet garden gate tonight ")
check("matching-prefix-completion-display", PersonalHistoryStore.rankedPhraseDisplay(synthetic[0], context: "Blue lanterns ") == "glow beside the quiet garden gate tonight")
check("single-word-completion-display", PersonalHistoryStore.rankedPhraseDisplay("Blue lanterns glow", context: "Blue lanterns ") == "glow")
check("unmatched-prefix-full-display", PersonalHistoryStore.rankedPhraseDisplay(synthetic[0], context: "I am waiting for people ") == synthetic[0])
check("unmatched-suffix-full-display", PersonalHistoryStore.rankedPhraseDisplay(synthetic[0], context: "I see blue ") == synthetic[0])
for (hour, expected) in [(0, "Good morning"), (11, "Good morning"), (12, "Good afternoon"), (16, "Good afternoon"), (17, "Good evening"), (23, "Good evening")] {
    let starters = PersonalHistoryStore.greetingStarters(hour: hour, hasContext: false, secure: false)
    check("greeting-\(hour)", starters == [expected, "Hello", "Hi", "How are you?", "Hey"], "\(starters)")
}
check("greeting-context-preserved", PersonalHistoryStore.greetingStarters(hour: 9, hasContext: true, secure: false).isEmpty)
check("greeting-secure-suppressed", PersonalHistoryStore.greetingStarters(hour: 9, hasContext: false, secure: true).isEmpty)
check("unlabelled-window-snippet", PersonalHistoryStore.latestIncomingMessage(context: "[App: Sample | Window: Chat | Can you send it?]") == "Can you send it?")
check("metadata-is-not-incoming", PersonalHistoryStore.latestIncomingMessage(context: "[App: Sample | Window: Chat | Time: Monday]") == nil)
check("field-hint-is-not-incoming", PersonalHistoryStore.latestIncomingMessage(context: "[field: notes writing body]") == nil)
let emptyCapture = WindowContextReader.captureResult(trusted: true, hasWindow: true, textCount: 0)
let textCapture = WindowContextReader.captureResult(trusted: true, hasWindow: true, textCount: 1)
check("app-name-alone-not-captured", !emptyCapture.captured && emptyCapture.reason.contains("no visible AX text"))
check("text-captured-without-label", textCapture.captured)
check("untrusted-not-captured", !WindowContextReader.captureResult(trusted: false, hasWindow: false, textCount: 0).captured)
for _ in 0..<10 { fresh.recordWord("done", previousWord: "") }
fresh.flush()
setenv("HPDB", "1", 1)
// Secure Event Input is system-wide and may be enabled by another app on the CI Mac.
let engine = PredictorEngine(store: fresh, secureInput: { false })
func predict(_ sentence: String, _ previous: String, _ prefix: String) -> [String] {
    nonisolated(unsafe) var result: [String]? = nil
    engine.predictSentences(sentence: sentence, previousContext: previous, prefix: prefix, previousWord: nil) { result = $0 }
    let deadline = Date().addingTimeInterval(6)
    while result == nil && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return result ?? []
}
let rankedEngine = PredictorEngine(store: rankedStore, secureInput: { false })
func predictRanked(_ sentence: String, prefix: String) -> [String] {
    nonisolated(unsafe) var result: [String]? = nil
    rankedEngine.predictSentences(sentence: sentence, prefix: prefix, previousWord: nil) { result = $0 }
    let deadline = Date().addingTimeInterval(6)
    while result == nil && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return (result ?? []).filter { $0.contains(" ") }
}
check("ranked-row-unrelated-context", Array(predictRanked("Please check the ", prefix: "").prefix(5)) != expectedRank)
check("ranked-row-mid-sentence", Array(predictRanked("I am waiting for people t", prefix: "t").prefix(5)) != expectedRank)
for _ in 0..<30 { rankedStore.recordSentence("Good morning", learnTokens: false) }
rankedStore.flush()
check("personal-greeting-fixture", rankedStore.topPhraseSentences(allowPersonal: true).contains("Good morning"))
let dRow = predict("d", "", "d")
check("frequent-done-top-three", dRow.prefix(3).contains { $0.lowercased() == "done" }, "\(dRow)")
let doneRow = predict("done", "", "done")
let doneIndex = doneRow.firstIndex { $0.lowercased() == "done" }
let donnaIndex = doneRow.firstIndex { $0.lowercased() == "donna" }
check("frequent-done-before-donna", doneIndex != nil && (donnaIndex == nil || doneIndex! < donnaIndex!), "\(doneRow)")
let pinnedRow = predict("D", "install it, type D, tell me done", "D")
let fields = PersonalHistoryStore.panelDiagnosticFields(finalRow: pinnedRow, context: "install it, type D, tell me done", prefix: "D", atStart: true)
check("context-done-pinned", pinnedRow.first == "Done" && fields.pinned, "\(pinnedRow)")
setenv("AIKEYBOARD_TEST_INCOMING", "install it, type D, tell me done", 1)
let windowPinnedRow = predict("D", "", "D")
let windowFields = PersonalHistoryStore.panelDiagnosticFields(finalRow: windowPinnedRow, context: "Visible: install it, type D, tell me done", prefix: "D", atStart: true)
check("window-context-done-pinned", windowPinnedRow.first == "Done" && windowFields.pinned, "\(windowPinnedRow)")
setenv("AIKEYBOARD_TEST_INCOMING", "How are you?", 1)
let replyRow = predict("", "", "")
check("incoming-reply-not-greeting", replyRow.contains("I am good, thanks") && !replyRow.contains("Good morning"), "\(replyRow)")
let learnedReplyRow = predictRanked("", prefix: "")
let learnedPhrases = learnedReplyRow.filter { $0.contains(" ") }
check("incoming-reply-before-personal", learnedPhrases.first == "I am good, thanks", "\(learnedReplyRow)")
check("incoming-reply-no-greeting", !learnedReplyRow.contains { ["Good morning", "Good afternoon", "Good evening"].contains($0) }, "\(learnedReplyRow)")
let secureEngine = PredictorEngine(store: rankedStore, secureInput: { true })
nonisolated(unsafe) var secureRow: [String]? = nil
secureEngine.predictSentences(sentence: "", prefix: "", previousWord: nil) { secureRow = $0 }
let secureDeadline = Date().addingTimeInterval(6)
while secureRow == nil && Date() < secureDeadline {
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
}
check("secure-input-suppresses-phrases", secureRow != nil && secureRow!.allSatisfy { !$0.contains(" ") }, "\(secureRow ?? [])")
unsetenv("AIKEYBOARD_TEST_INCOMING")
unsetenv("HPDB")
if failures > 0 { print("FAILURES \(failures)"); exit(1) }
print("VERB_FRAMES_OK")
