import Foundation

@main
struct TestRunner {
    static func main() {
        let tmpDB = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("aikeyboard_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmpDB) }

        let store = PersonalHistoryStore(databaseURL: tmpDB)
        store.recordWord("heading", previousWord: "am")
        store.recordWord("heading", previousWord: "am")
        store.recordWord("healthy", previousWord: "stay")
        store.recordSentence("I am heading to the coffee shop now")
        store.recordSentence("Let me know if you want to grab lunch")
        store.flush()

        let start = CFAbsoluteTimeGetCurrent()
        let words = store.prefixMatches(prefix: "hea", previousWord: "am", limit: 4)
        let sentences = store.sentenceMatches(startingWith: "I am hea", limit: 2)
        let snippets = store.recentStyleSnippets(limit: 3)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        print("Prefix matches: \(words)")
        print("Sentence matches: \(sentences)")
        print("Recent style snippets: \(snippets)")
        print(String(format: "Query latency: %.2f ms", elapsedMs))

        precondition(words.first == "heading", "Expected bigram-boosted 'heading' first, got \(words)")
        precondition(sentences.contains("I am heading to the coffee shop now"), "Expected sentence match")
        precondition(snippets.count == 2, "Expected 2 style snippets")
        precondition(elapsedMs < 5.0, "Expected < 5 ms query time, got \(elapsedMs) ms")

        for _ in 0..<10 { store.recordWord("done", previousWord: "me") }; store.flush(); let dGuess = store.guessWords(prefix: "D", previousWord: nil, have: ["do", "did", "don't", "doctor", "doctor's"], count: 6); precondition(dGuess.prefix(5).map { $0.lowercased() }.contains("done"), "Expected done x10 in D top5, got \(dGuess)"); precondition(dGuess.prefix(3).map { $0.lowercased() }.contains("done"), "Expected done x10 in D top3, got \(dGuess)"); let tellGuess = store.guessWords(prefix: "d", previousWord: "me", have: ["done", "do", "did"], count: 6); precondition(tellGuess.first?.lowercased() == "done", "Expected Tell me done first, got \(tellGuess)"); let engine = PredictorEngine(store: store)
let ctxDone = "install v1.50, type D, tell me done"; let ctxRow = PersonalHistoryStore.pinContextPick(["Do", "did", "done"], prefix: "D", context: ctxDone, atStart: true); precondition(ctxRow.first == "Done", "Expected Done first for D + tell-me-done context, got \(ctxRow)"); let ctxLower = PersonalHistoryStore.pinContextPick(["do", "did"], prefix: "d", context: ctxDone, atStart: false); precondition(ctxLower.first == "done", "Expected done first mid-sentence, got \(ctxLower)"); let ctxPersonal = PersonalHistoryStore.pinContextPick(store.guessWords(prefix: "D", previousWord: nil, have: ["Do", "did", "done"], count: 6), prefix: "D", context: ctxDone, atStart: true); precondition(ctxPersonal.first == "Done", "Expected Done first beating personal done x10, got \(ctxPersonal)")
let diagRow = PersonalHistoryStore.pinContextPick(["Do", "did", "done"], prefix: "D", context: "install it, type D, tell me done", atStart: true); precondition("v1.59 final row Done first", diagRow.first == "Done"); let diag = PersonalHistoryStore.panelDiagnosticFields(finalRow: diagRow, context: "install it, type D, tell me done", prefix: "D", atStart: true); precondition("v1.59 diagnostic topCandidate=Done pinned=Y score>0", diag.topCandidate == "Done" && diag.pinned && diag.contextScore > 0); let diagNone = PersonalHistoryStore.panelDiagnosticFields(finalRow: ["Do", "did"], context: "", prefix: "D", atStart: true); precondition("v1.59 no-context diagnostic pinned=N score=0", !diagNone.pinned && diagNone.contextScore == 0); precondition("v1.59 comparison reply", store.replySuggestions(to: "I want to be like other people, everyone else is doing well").contains("I understand. What do you want like them?") && store.replySuggestions(to: "I want to be like other people, everyone else is doing well").contains("Don't compare yourself to them"))
let longOld = (1...40).map { "older message number \($0) about dinner plans and daily work notes" }.joined(separator: " | "); let longEnd = "Visible: " + longOld + " | please install the update and tell me done | Message Muse | Send"; precondition(PersonalHistoryStore.pinContextPick(["Do", "did", "done"], prefix: "D", context: longEnd, atStart: true).first == "Done", "long window tell-me-done at end must pin Done"); let longStart = "Visible: please install the update and tell me done | " + longOld + " | Message Muse | Send"; precondition(PersonalHistoryStore.pinContextPick(["Do", "did", "done"], prefix: "D", context: longStart, atStart: true).first == "Done", "reversed-order tell-me-done at start must pin Done")
        let sema = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var predicted: [String] = []
        engine.predictSentences(sentence: "I am hea", prefix: "hea", previousWord: "am") { results in
            predicted = results
            sema.signal()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            if predicted.isEmpty { sema.signal() }
        }
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.2))
        print("PredictorEngine immediate output: \(predicted)")
        precondition(predicted.contains("heading") && predicted.contains("I am heading to the coffee shop now"))
        // v1.46 collocations + 5 options + window cleaning (synthetic only)
let slept = PersonalHistoryStore.contextualNextWords(typed: "Oh\nYou slept")
precondition(Array(PersonalHistoryStore.contextualNextWords(typed: "I am going to").prefix(4)).contains("the") && PersonalHistoryStore.contextualNextWords(typed: "I am going to").contains("bed"), "going to continuations"); precondition(PersonalHistoryStore.contextualNextWords(typed: "thank you for").first == "your", "thank you for your"); precondition(Array(PersonalHistoryStore.contextualNextWords(typed: "see you").prefix(2)) == ["tomorrow", "later"], "see you tomorrow/later"); precondition(Array(PersonalHistoryStore.contextualNextWords(typed: "I will").prefix(3)).contains("be"), "I will be"); precondition(PersonalHistoryStore.contextualNextWords(typed: "how are").first == "you", "how are you"); precondition(Array(PersonalHistoryStore.contextualNextWords(typed: "what time").prefix(2)) == ["is", "does"], "what time is/does")
check("slept a lot top3", Array(slept.prefix(3)).contains("a lot"), slept.joined(separator: ","))
check("slept five candidates", slept.count == 5, slept.joined(separator: ","))
check("slept no function words", !slept.contains(where: { ["and","is","of","of the same","can","are"].contains($0) }), slept.joined(separator: ","))
let woke = PersonalHistoryStore.contextualNextWords(typed: "I just woke up")
check("woke up continuation", woke.contains("late") || woke.contains("early"), woke.joined(separator: ","))
check("thank you so much", PersonalHistoryStore.contextualNextWords(typed: "thank you").first == "so much")
check("see you tomorrow", PersonalHistoryStore.contextualNextWords(typed: "see you").first == "tomorrow")
let aligned = PersonalHistoryStore.alignPhrases(words: slept, phrases: ["of the same", "a lot", "very well"], typed: "You slept")
check("align keeps a lot", aligned.phrases.contains("a lot"), aligned.phrases.joined(separator: ","))
let cleaned = WindowContextReader.cleanWindowTexts(["Search","Chats","09:41","3","You slept a lot last night","Translator: you slept well","Send"])
check("window clean keeps conversation", cleaned.contains("You slept a lot last night") && cleaned.contains(where: { $0.hasPrefix("Translator:") }), cleaned.joined(separator: "|"))
check("window clean drops chrome", !cleaned.contains("Search") && !cleaned.contains("09:41") && !cleaned.contains("3"), cleaned.joined(separator: "|"))
check("one letter zero context predicts", CandidatePanelDecision.shouldPredict(prefix: "d", sentence: "d"), ""); check("one letter empty sentence predicts", CandidatePanelDecision.shouldPredict(prefix: "d", sentence: ""), ""); check("no prefix short sentence waits", !CandidatePanelDecision.shouldPredict(prefix: "", sentence: "hi"), ""); check("panel shows completions", CandidatePanelDecision.shouldShow(candidates: ["do", "done", "day"], prefix: "d"), ""); check("panel hides literal only", !CandidatePanelDecision.shouldShow(candidates: ["d"], prefix: "d"), ""); check("panel hides empty", !CandidatePanelDecision.shouldShow(candidates: [], prefix: "d"), ""); check("diagnostic line", CandidatePanelDecision.diagnosticLine(version: "1.49", candidateCount: 3, contextCaptured: false, prefixCount: 1) == "TemkarKey panel diag version=1.49 candidates=3 contextCaptured=N prefixCount=1 topCandidate=- pinned=N contextScore=0.00", ""); check("statemenTS normalized", CandidateCasing.normalize(candidate: "statemenTS", typedPrefix: "statemen", context: "the") == "statements", ""); check("typed capital preserved", CandidateCasing.normalize(candidate: "Statements", typedPrefix: "Statemen", context: "") == "Statements", ""); check("typed lower preserved", CandidateCasing.normalize(candidate: "Done", typedPrefix: "d", context: "") == "done", ""); check("mid-sentence candidate lowered", CandidateCasing.normalize(candidate: "The", typedPrefix: "", context: "i said") == "the", ""); check("mid-sentence I kept", CandidateCasing.normalize(candidate: "I will", typedPrefix: "", context: "and") == "I will", ""); check("mid-sentence proper kept", CandidateCasing.normalize(candidate: "Monday", typedPrefix: "", context: "on") == "Monday", ""); check("sentence start kept", CandidateCasing.normalize(candidate: "The", typedPrefix: "", context: "") == "The", ""); check("acceptance statemenTS", CandidateAcceptance.plan(selected: "statemenTS", sentence: "statemen", wordPrefix: "statemen", nextIsSpace: false).insert == "ts ", ""); print("ALL STAGE 1 TESTS PASSED!")
    }
}
