import Foundation
@main struct BasicRegression { static func main() {
// BASIC REGRESSION SUITE (docs/BASIC_TESTS.md) — must pass every version.
var failures = 0
func check(_ name: String, _ cond: Bool, _ detail: @autoclosure () -> String = "") {
    print((cond ? "PASS " : "FAIL ") + name + (cond ? "" : " :: " + detail()))
    if !cond { failures += 1 }
}
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("basic-\(UUID().uuidString).sqlite")
let store = PersonalHistoryStore(databaseURL: tmp)
func words(_ prefix: String, _ prev: String, have: [String] = []) -> [String] {
    store.guessWords(prefix: prefix, previousWord: prev, atStart: prev.isEmpty, have: have, count: 6)
}
// 1 empty-field greeting / capitalization
check("empty-field capitalizes first letter", SentenceCapitalization.transformed("why", context: "") == "Why")
check("empty-field unreadable context capitalizes", SentenceCapitalization.shouldCapitalize(context: nil, fallbackContext: ""))
check("empty-field greeting capitalized", SentenceCapitalization.transformed("hello", context: "") == "Hello")
check("after period+space capitalizes", SentenceCapitalization.transformed("next", context: "Done. ") == "Next")
check("after question+space capitalizes", SentenceCapitalization.shouldCapitalize(context: "Ready? "))
check("after newline capitalizes", SentenceCapitalization.shouldCapitalize(context: "hello\n"))
check("abbreviation Dr. does not capitalize", !SentenceCapitalization.shouldCapitalize(context: "Dr. "))
check("abbreviation e.g. does not capitalize", !SentenceCapitalization.shouldCapitalize(context: "e.g. "))
check("url suggestion not capitalized", SentenceCapitalization.transformed("example.com", context: "") == "example.com")
check("email suggestion not capitalized", SentenceCapitalization.transformed("a@example.com", context: "") == "a@example.com")
check("secure field suppressed", !SentenceCapitalization.shouldCapitalize(context: "", isSecure: true))
check("user lowercase suppression", !SentenceCapitalization.shouldCapitalize(context: "", userSuppressed: true))
check("standalone i -> I", SentenceCapitalization.transformed("i", context: "and ") == "I")
check("selected suggestion at start capitalized", CandidateCasing.normalize(candidate: "why", typedPrefix: "", context: "") == "Why")
// 2 Done first with tell-me-done context
let ctxDone = "Them: Please tell me when it is done"
let doneWords = PersonalHistoryStore.pinContextPick(["Do", "did", "will"], prefix: "D", context: ctxDone, atStart: true)
check("Done first (tell-me-done)", doneWords.first == "Done", "\(doneWords)")
// 3 You / You are / di dif diff
let youNext = words("", "you", have: ["were", "want", "need"])
check("You -> are first, no were in first 4", youNext.first == "are" && !youNext.prefix(4).contains("were"), "\(youNext)")
let youAreNext = words("", "are", have: ["need", "welcome", "going", "d"])
check("You are -> going/welcome first few, no need/d", Array(youAreNext.prefix(3)).contains("going") && Array(youAreNext.prefix(3)).contains("welcome") && !youAreNext.prefix(4).contains("need") && !youAreNext.contains("d"), "\(youAreNext)")
for pref in ["di", "dif", "diff"] {
    let w = words(pref, "are", have: ["did", "die", "dinner", "different"])
    check("You are \(pref) -> difficult+different first few", Array(w.prefix(3)).contains("difficult") && Array(w.prefix(3)).contains("different"), "\(w)")
}
// 4 waiting for people
let waitPhrases = store.sentenceMatches(startingWith: "I am waiting for people", conversationContext: "", limit: 5)
let waitWords = words("", "people", have: ["to", "are"])
check("waiting for people -> to / to pay me", waitWords.first == "to" || waitPhrases.contains { $0.lowercased().contains("to pay me") }, "words=\(waitWords) phrases=\(waitPhrases)")
// 5 punctuation gap: word ? must not keep space before ? ; next sentence capitalizes
check("punctuation gap word? next capitalizes", SentenceCapitalization.shouldCapitalize(context: "word? "))
let punctPlan = CandidateAcceptance.plan(selected: "?", sentence: "word", wordPrefix: "", nextIsSpace: false)
check("punctuation attaches without leading space", !punctPlan.insert.hasPrefix(" "), "\(punctPlan)")
// 6 space after selection
let selPlan = CandidateAcceptance.plan(selected: "hello", sentence: "hel", wordPrefix: "hel", nextIsSpace: false)
check("space after selection", selPlan.insert.hasSuffix(" "), "\(selPlan)")
let phrasePlan = CandidateAcceptance.phrasePlan(selected: "Thank you", sentence: "", nextIsSpace: false)
check("space after phrase selection", phrasePlan.insert.hasSuffix(" "), "\(phrasePlan)")
// 7 singular/plural agreement
check("singular: one person ok, one people not", PersonalHistoryStore.numberAgreementOK(context: "one", phrase: "person") && !PersonalHistoryStore.numberAgreementOK(context: "one", phrase: "people"))
check("plural: two people ok", PersonalHistoryStore.numberAgreementOK(context: "two", phrase: "people"))
// 8 phrase rule: empty -> top5 overall; typing filters/reorders; mid-sentence continuation
let emptyPhrases = store.sentenceMatches(startingWith: "", conversationContext: "", limit: 5)
check("empty field phrase top5", emptyPhrases.count == 5, "\(emptyPhrases)")
let thankPhrases = store.sentenceMatches(startingWith: "Thank", conversationContext: "", limit: 5)
check("typing Thank filters phrases", !thankPhrases.isEmpty && thankPhrases.prefix(2).allSatisfy { $0.lowercased().contains("thank") }, "\(thankPhrases)")
check("typing reorders vs empty", thankPhrases != emptyPhrases)
let midPhrases = store.sentenceMatches(startingWith: "I will send it", conversationContext: "", limit: 5)
check("mid-sentence continuation updates", !midPhrases.isEmpty && midPhrases.contains { $0.lowercased().contains("tomorrow") }, "\(midPhrases)")
// scrollable + key-repeat guards (UI code regression checks)
let iosSrc = (try? String(contentsOfFile: "iOS/AIKeyboardExtension/KeyboardViewController.swift")) ?? ""
check("phrase row scrollable indicator", iosSrc.contains("showsHorizontalScrollIndicator = true") && iosSrc.contains("flashScrollIndicators"))
check("phrase row smaller text", iosSrc.contains("max(13, rawPhraseFontSize"))
check("key repeat cancelled on tap-up", iosSrc.contains("handledCurrentKeyTouch"))
// 9 reply obvious-first synthetic
let replies = store.replySuggestions(to: "Them: Are you coming tomorrow?")
check("reply obvious-first non-empty", !replies.isEmpty, "\(replies)")
// 10 secure already above; summary
check("v179-you-space", CandidatePanelDecision.shouldPredict(prefix: "", sentence: "You "))
check("v179-my-space", CandidatePanelDecision.shouldPredict(prefix: "", sentence: "My "))
check("v179-hi-space", CandidatePanelDecision.shouldPredict(prefix: "", sentence: "Hi "))
check("v179-i-space", CandidatePanelDecision.shouldPredict(prefix: "", sentence: "I "))
check("v179-empty-no-predict", !CandidatePanelDecision.shouldPredict(prefix: "", sentence: "  "))
check("v179-difi-case", CandidateCasing.normalize(candidate: "difficult", typedPrefix: "Difi", context: "Difi") == "Difficult")
check("v179-pla-case", CandidateCasing.normalize(candidate: "Plan", typedPrefix: "pla", context: "pla") == "plan")
check("v179-Pla-case", CandidateCasing.normalize(candidate: "plan", typedPrefix: "Pla", context: "Pla") == "Plan")
// v1.82 tense/agreement gate
check("tense will+go ok, will+went/goes/going no", SentenceGate.wordOK(typed: "I will ", prefix: "", candidate: "go") && !SentenceGate.wordOK(typed: "I will ", prefix: "", candidate: "went") && !SentenceGate.wordOK(typed: "I will ", prefix: "", candidate: "goes") && !SentenceGate.wordOK(typed: "I will ", prefix: "", candidate: "going"))
check("tense did+go ok, did+went no", SentenceGate.wordOK(typed: "Did you ", prefix: "", candidate: "go") && !SentenceGate.wordOK(typed: "You did ", prefix: "", candidate: "went"))
check("tense is+going ok, is+go no", SentenceGate.wordOK(typed: "He is ", prefix: "", candidate: "going") && !SentenceGate.wordOK(typed: "He is ", prefix: "", candidate: "go"))
check("tense has+gone ok, has+go/went no", SentenceGate.wordOK(typed: "She has ", prefix: "", candidate: "gone") && !SentenceGate.wordOK(typed: "She has ", prefix: "", candidate: "go") && !SentenceGate.wordOK(typed: "She has ", prefix: "", candidate: "went"))
check("agreement he+goes ok, he+go/are no", SentenceGate.wordOK(typed: "He ", prefix: "", candidate: "goes") && !SentenceGate.wordOK(typed: "He ", prefix: "", candidate: "go") && !SentenceGate.wordOK(typed: "He ", prefix: "", candidate: "are"))
check("agreement I+am ok, I+is/are no", SentenceGate.wordOK(typed: "I ", prefix: "", candidate: "am") && !SentenceGate.wordOK(typed: "I ", prefix: "", candidate: "is") && !SentenceGate.wordOK(typed: "I ", prefix: "", candidate: "are"))
check("tense to+go ok, to+went/going no", SentenceGate.wordOK(typed: "I want to ", prefix: "", candidate: "go") && !SentenceGate.wordOK(typed: "I want to ", prefix: "", candidate: "went") && !SentenceGate.wordOK(typed: "I want to ", prefix: "", candidate: "going"))
check("nice+to+meet ok, nice+meet no", SentenceGate.wordOK(typed: "Hey nice ", prefix: "", candidate: "to") && !SentenceGate.wordOK(typed: "Hey nice ", prefix: "", candidate: "meet") && SentenceGate.wordOK(typed: "Hey nice to ", prefix: "", candidate: "meet"))
check("literal clear first", store.withLiteralAndPossessives(["clears","clearly","clearing"], prefix: "clear").first == "clear")
check("no space after ??", CandidateAcceptance.punctuationReplacement("?", hasAutoSpace: true, before: " ", after: "") == "?")
print(failures == 0 ? "BASIC REGRESSION: ALL PASS" : "BASIC REGRESSION: \(failures) FAILURES")
if failures > 0 { exit(1) }
} }
