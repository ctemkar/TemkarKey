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

        let engine = PredictorEngine(store: store)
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
        print("ALL STAGE 1 TESTS PASSED!")
    }
}
