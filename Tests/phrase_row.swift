import Foundation

// v1.13 phrase-row checks. The distracting sentences are the kind of remembered phrases
// that used to lead the row. They are not a canned answer list: the row has to continue
// the words already typed, and these strings are only here as phrases that must not win.

var failureCount = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    if !ok { failureCount += 1 }
    print("\(ok ? "PASS" : "FAIL")|\(name)|\(detail)")
}

func phrases(_ store: PersonalHistoryStore, sentence: String, words: [String]) -> [String] {
    let hasTrailing = sentence.hasSuffix(" ") || sentence.hasSuffix("\n")
    let currentLine = String(sentence.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
    let trimmed = currentLine.trimmingCharacters(in: .whitespaces)
    let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
    let prefix = hasTrailing ? "" : (parts.last ?? "")
    let ctx: String = {
        if prefix.isEmpty { return sentence }
        if sentence.lowercased().hasSuffix(prefix.lowercased()) { return String(sentence.dropLast(prefix.count)) }
        return sentence
    }()
    let prev = prefix.isEmpty ? (parts.last ?? "") : (parts.count >= 2 ? parts[parts.count - 2] : "")
    let raw = store.sentenceMatches(startingWith: sentence, conversationContext: "", limit: 8)
    let gated = store.relevantPhrases(
        raw, sentence: sentence, hasTrailingSpace: hasTrailing, prefix: prefix,
        previousWord: prev, topWords: words, hasConversation: false, limit: 4)
    let ext = store.extendWordsToPhrases(words: words, prefix: prefix, exclude: gated, limit: 3, context: sentence)
    let aligned = store.alignPhrases(words: words, phrases: gated + ext, prefix: prefix, context: ctx, recalled: [])
    var out = aligned.phrases
    if out.isEmpty, let g = store.guessPhrase(candidates: raw, sentence: sentence, hasTrailingSpace: hasTrailing, prefix: prefix, previousWord: prev, topWords: words) {
        out = [g]
    }
    return out
}

func hit(_ phrases: [String], _ bits: [String]) -> String? {
    for p in phrases {
        let l = p.lowercased()
        for b in bits where l.contains(b) { return "[\(p)] contains [\(b)]" }
    }
    return nil
}

func leadsOK(_ phrases: [String], _ words: [String], extra: Set<String> = []) -> Bool {
    let keys = Set(words.map { $0.lowercased() }).union(extra)
    return phrases.allSatisfy { p in
        let f = p.split(separator: " ").first.map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
        return keys.contains(f)
    }
}

// Shared cross-platform vectors (Tests/shared_vectors.json). Swift asserts every kind;
// the file must exist and at least one case must assert, or this harness fails.
func runSharedVectors()
 {
// v1.64 Accessibility grant: banner state, throttle, log fields (synthetic)
do {
    typealias G = AccessibilityGrant
    let fresh = G.State()
    check("grant banner shows when untrusted", G.shouldShowBanner(trusted: false, state: fresh), "")
    check("grant banner hidden when trusted", !G.shouldShowBanner(trusted: true, state: fresh), "")
    var dismissed = fresh; dismissed.bannerDismissedThisSession = true
    check("grant banner dismissible per session", !G.shouldShowBanner(trusted: false, state: dismissed), "")
    check("grant auto prompt first launch", G.shouldRequestTrust(trusted: false, trigger: .activateServer, state: fresh, today: "2026-12-26"), "")
    var launched = fresh; launched.requestedThisLaunch = true
    check("grant auto prompt once per launch", !G.shouldRequestTrust(trusted: false, trigger: .firstKeystroke, state: launched, today: "2026-12-26"), "")
    var yesterday = fresh; yesterday.lastRequestDay = "2026-12-25"
    check("grant auto prompt again next day", G.shouldRequestTrust(trusted: false, trigger: .activateServer, state: yesterday, today: "2026-12-26"), "")
    var today = fresh; today.lastRequestDay = "2026-12-26"
    check("grant auto prompt once per day", !G.shouldRequestTrust(trusted: false, trigger: .activateServer, state: today, today: "2026-12-26"), "")
    check("grant banner click always prompts", G.shouldRequestTrust(trusted: false, trigger: .bannerClick, state: launched, today: "2026-12-26"), "")
    check("grant no prompt when trusted", !G.shouldRequestTrust(trusted: true, trigger: .bannerClick, state: fresh, today: "2026-12-26"), "")
    check("grant banner title", G.bannerTitle == "Enable Accessibility for replies", "")
    check("grant settings url", G.settingsURLString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility", "")
    let line = G.diagnosticFields(trigger: .bannerClick, trustedBefore: false, trustedAfter: false, prompted: true, bannerVisible: true)
    check("grant log fields", line == "accessibilityTrust trigger=bannerClick trustedBefore=false trustedAfter=false prompt=true banner=true", line)
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
    check("grant day key", G.dayKey(for: d, calendar: cal) == "2026-12-26", G.dayKey(for: d, calendar: cal))
}
    let envPath = ProcessInfo.processInfo.environment["SHARED_VECTORS"]
    let candidates = [envPath, "Tests/shared_vectors.json", "shared_vectors.json"].compactMap { x in x }
    var data: Data? = nil
    for path in candidates { if let d = FileManager.default.contents(atPath: path) { data = d; break } }
    guard let data = data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let cases = root["cases"] as? [[String: Any]] else {
        check("shared-vectors-load", false, "shared_vectors.json missing or unparseable; set SHARED_VECTORS or run from repo root")
        return
    }
    var asserted = 0
    func s(_ c: [String: Any], _ k: String) -> String { c[k] as? String ?? "" }
    func arr(_ c: [String: Any], _ k: String) -> [String] { c[k] as? [String] ?? [] }
    func b(_ c: [String: Any], _ k: String) -> Bool { c[k] as? Bool ?? false }
    for c in cases {
        let kind = s(c, "kind")
        let name = "shared:" + s(c, "name")
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shared_vectors_" + UUID().uuidString + ".db")
        let st = PersonalHistoryStore(databaseURL: url)
        defer { try? FileManager.default.removeItem(at: url) }
        switch kind {
        case "prefix_matches":
            for sent in arr(c, "recordSentences") { st.recordSentence(sent) }
            for w in arr(c, "recordWords") { st.recordWord(w, previousWord: "") }
            st.flush()
            let got = st.prefixMatches(prefix: s(c, "prefix"), previousWord: s(c, "previousWord"), limit: 8, includeUncensoredFallback: false, contextBefore: s(c, "contextBefore"))
            var ok = true
            if let first = c["expectFirst"] as? String { ok = ok && got.first == first }
        if let minCount = c["expectMinCount"] as? Int { ok = ok && got.count >= minCount }
            for w in arr(c, "expectContains") { ok = ok && got.contains(w) }
            for w in arr(c, "expectExcludes") { ok = ok && !got.contains(w) }
            check(name, ok, got.joined(separator: ","))
            asserted += 1
        case "relevant_phrases":
            let got = st.relevantPhrases(arr(c, "phrases"), sentence: s(c, "sentence"), hasTrailingSpace: b(c, "hasTrailingSpace"), prefix: s(c, "prefix"), previousWord: s(c, "previousWord"), topWords: arr(c, "topWords"), hasConversation: b(c, "hasConversation"))
            var ok = true
            if b(c, "expectEmpty") { ok = ok && got.isEmpty }
            for w in arr(c, "expectContains") { ok = ok && got.contains(w) }
            for w in arr(c, "expectExcludes") { ok = ok && !got.contains(w) }
            check(name, ok, got.joined(separator: " | "))
            asserted += 1
        case "llm_valid":
            let got = st.llmPhraseIsValid(context: s(c, "context"), phrase: s(c, "phrase"), prefix: s(c, "prefix"))
            check(name, got == b(c, "expectValid"), String(got))
            asserted += 1
        case "normalize_casing":
            let got = st.normalizeMidSentenceCasing(context: s(c, "context"), phrase: s(c, "phrase"))
            check(name, got == s(c, "expect"), got)
            asserted += 1
        case "tidy_casing":
            let got = st.tidyCasing(s(c, "word"))
            check(name, got == s(c, "expect"), got)
            asserted += 1
        default:
            check(name, false, "unknown kind " + kind)
        }
    }
    check("shared-vectors-asserted", asserted > 0, String(asserted) + " cases asserted")
}
@main
struct PhraseRowTests {
    static func main() {
        defer { if failureCount > 0 { print("FAILURES: " + String(failureCount)); exit(1) } }
        runSharedVectors()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("phrase_row_\(UUID().uuidString).sqlite")
        let store = PersonalHistoryStore(databaseURL: tmp); store.recordSentence("I keep seeing the same dreaded dialog every single morning."); store.flush(); let v175Mid = store.sentenceMatches(startingWith: "I keep seeing the same dreaded ", conversationContext: "", limit: 3); check("v175-personal-mid-sentence-first", v175Mid.first?.lowercased().hasPrefix("dialog") == true, v175Mid.joined(separator: " | ")); let v175Ctx = PersonalHistoryStore.contextualNextWords(for: "and all other").filter { $0.hasPrefix("pla") }; check("v175-other-pla-places-platforms", Array(v175Ctx.prefix(2)) == ["places", "platforms"], v175Ctx.joined(separator: ",")); let v175Phrase = store.sentenceMatches(startingWith: "and all other pla", conversationContext: "", limit: 3); check("v175-other-pla-phrase-first", ["places", "platforms"].contains(v175Phrase.first ?? ""), v175Phrase.joined(separator: " | ")); check("basic-you-are", PersonalHistoryStore.contextualNextWords(for: "You").first == "are", PersonalHistoryStore.contextualNextWords(for: "You").joined(separator: ",")); check("basic-my-what-is", PersonalHistoryStore.contextualNextWords(for: "My what").first == "is", PersonalHistoryStore.contextualNextWords(for: "My what").joined(separator: ",")); let v175Difi = store.guessWords(prefix: "difi", previousWord: "are", atStart: false, have: ["during", "did", "die"], count: 6); check("basic-difi", v175Difi.contains(where: { ["difficult", "different"].contains($0.lowercased()) }), v175Difi.joined(separator: ","))
        check("number-a-singular-first",
              PersonalHistoryStore.numberAgree(["days", "day"], context: "a ", prefix: "").first == "day", "")
        check("number-these-plural-first",
              PersonalHistoryStore.numberAgree(["day", "days"], context: "these ", prefix: "").first == "days", "")
        check("number-numeric-determiners",
              PersonalHistoryStore.numberAgree(["day", "days"], context: "42 ", prefix: "").first == "days" &&
              PersonalHistoryStore.numberAgree(["days", "day"], context: "1 ", prefix: "").first == "day", "")
        check("number-irregular-ending",
              PersonalHistoryStore.numberAgree(["city", "cities"], context: "three ", prefix: "").first == "cities", "")
        check("number-irregular-nouns",
              PersonalHistoryStore.numberAgree(["person", "people"], context: "twenty ", prefix: "").first == "people" &&
              PersonalHistoryStore.numberAgreementOK(context: "these ", phrase: "people") &&
              PersonalHistoryStore.numberAgreementOK(context: "these ", phrase: "fish") &&
              PersonalHistoryStore.numberAgreementOK(context: "this ", phrase: "news"), "")
        check("number-one-day",
              PersonalHistoryStore.numberAgreementOK(context: "one ", phrase: "day") &&
              !PersonalHistoryStore.numberAgreementOK(context: "one ", phrase: "days") &&
              !store.grammarJunctionOK(context: "one ", phrase: "days later"), "")
        check("number-adjective-noun",
              PersonalHistoryStore.numberAgreementOK(context: "these ", phrase: "good days") &&
              !PersonalHistoryStore.numberAgreementOK(context: "one ", phrase: "good days") &&
              !PersonalHistoryStore.numberAgreementOK(context: "these ", phrase: "good day"), "")
        check("number-autocorrect-nouns",
              store.agreementCorrection(for: "days", context: "one ") == "day" &&
              store.agreementCorrection(for: "day", context: "these ") == "days", "")
        check("number-singular-verb",
              PersonalHistoryStore.numberAgreementOK(context: "she ", phrase: "works") &&
              !PersonalHistoryStore.numberAgreementOK(context: "she ", phrase: "work") &&
              !PersonalHistoryStore.numberAgreementOK(context: "she ", phrase: "are"), "")
        check("number-plural-verb",
              PersonalHistoryStore.numberAgreementOK(context: "they ", phrase: "work") &&
              !PersonalHistoryStore.numberAgreementOK(context: "they ", phrase: "works") &&
              !PersonalHistoryStore.numberAgreementOK(context: "they ", phrase: "has"), "")
        check("number-autocorrect-verbs",
              store.agreementCorrection(for: "are", context: "she ") == "is" &&
              store.agreementCorrection(for: "has", context: "they ") == "have" &&
              store.agreementCorrection(for: "work", context: "she ") == "works" &&
              store.agreementCorrection(for: "go", context: "she ") == "goes", "")
        check("number-verb-ranking",
              PersonalHistoryStore.numberAgree(["are", "is"], context: "she ", prefix: "").first == "is" &&
              PersonalHistoryStore.numberAgree(["has", "have"], context: "they ", prefix: "").first == "have" &&
              PersonalHistoryStore.numberAgree(["work", "works"], context: "she ", prefix: "").first == "works", "")
        check("number-noun-subject-verb",
              !PersonalHistoryStore.numberAgreementOK(context: "one day ", phrase: "are") &&
              !PersonalHistoryStore.numberAgreementOK(context: "these days ", phrase: "has") &&
              !PersonalHistoryStore.numberAgreementOK(context: "one day ", phrase: "work") &&
              !PersonalHistoryStore.numberAgreementOK(context: "these days ", phrase: "works"), "")
        check("number-modal-question",
              PersonalHistoryStore.numberAgreementOK(context: "can she ", phrase: "work"), "")
        let typoPrefix = store.guessWords(prefix: "difi", previousWord: "are", atStart: false,
                                          have: ["during", "did", "die"], count: 6)
        let typoTopFive = Set(typoPrefix.prefix(5).map { $0.lowercased() })
        check("typo-prefix-completes-unfinished-word",
              typoTopFive.contains("difficult") && typoTopFive.contains("different") &&
              typoTopFive.isDisjoint(with: ["during", "did", "die"]), "\(typoPrefix)")
        let exactPrefix = store.guessWords(prefix: "qui", previousWord: "", atStart: false,
                                           have: ["quick", "quiet"], count: 6)
        check("typo-prefix-preserves-exact-completions",
              exactPrefix.prefix(2).map { $0.lowercased() } == ["quick", "quiet"], "\(exactPrefix)")
        check("typo-prefix-accept-replaces-fragment",
              CandidateAcceptance.plan(selected: "different", sentence: "You are difi", wordPrefix: "difi", nextIsSpace: false)
                == CandidateAcceptance.Plan(replaceUTF16: 4, insert: "different "), "")
        nonisolated(unsafe) var predictedTypoPrefix: [String] = []
        let predictor = PredictorEngine(store: store)
        predictor.predictSentences(sentence: "You are difi", prefix: "difi", previousWord: "are") {
            predictedTypoPrefix = $0
        }
        let predictionDeadline = Date().addingTimeInterval(5)
        while predictedTypoPrefix.isEmpty && Date() < predictionDeadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        let predictedTopFive = Set(predictedTypoPrefix.prefix(5).map { $0.lowercased() })
        check("predictor-typo-prefix-completion",
              predictedTopFive.contains("difficult") && predictedTopFive.contains("different") &&
              predictedTopFive.isDisjoint(with: ["during", "did", "die"]), "\(predictedTypoPrefix)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let distractors = [
            "man you went home yesterday",
            "coconut oil is on the shelf",
            "my other girlfriend called me",
            "good morning sweetheart",
            "good morning",
            "just asking you a question",
            "it has been a long time",
            "see you later today",
            "the next time we meet",
            "you were right about that",
            "they don't know yet",
            "right now I am busy",
            "very pretty picture",
            "vincom plaza is near here",
            "of course I will come",
            "send the app to the Play store"
        ]
        for s in distractors { store.recordSentence(s) }
        store.flush()

        let empty = phrases(store, sentence: "", words: ["I", "Hi", "The"])
        check("empty-no-unrelated", hit(empty, ["man you went", "coconut", "next time", "am busy"]) == nil && !empty.isEmpty, "\(empty)")
        check("empty-opens", leadsOK(empty, ["I", "Hi", "The", "How", "Yes", "Hey", "Can", "Sure", "Thanks"]), "\(empty)")

        let onM = phrases(store, sentence: "The suggestions on m", words: ["my", "me", "more"])
        check("on-m-no-girlfriend", hit(onM, ["girlfriend", "other girl"]) == nil, "\(onM)")
        check("on-m-extends-my", leadsOK(onM, ["my", "me", "more"]), "\(onM)")

        let arent = phrases(store, sentence: "The suggestions on my iPhone aren't ", words: ["good", "sure", "going"])
        check("arent-no-morning", hit(arent, ["morning", "sweetheart"]) == nil && arent.joined(separator: " ").lowercased().contains("enough"), "\(arent)")

        let arentG = phrases(store, sentence: "aren't g", words: ["good", "going", "great"])
        check("arent-g-enough", hit(arentG, ["morning", "sweetheart"]) == nil && arentG.joined(separator: " ").lowercased().contains("enough"), "\(arentG)")

        let arentGoo = phrases(store, sentence: "aren't goo", words: ["good", "google"])
        check("arent-goo-enough", hit(arentGoo, ["morning", "sweetheart"]) == nil && arentGoo.joined(separator: " ").lowercased().contains("enough"), "\(arentGoo)")

        let arentGood = phrases(store, sentence: "aren't good ", words: ["morning", "idea", "luck"])
        check("arent-good-no-sweetheart", hit(arentGood, ["morning", "sweetheart"]) == nil && arentGood.joined(separator: " ").lowercased().contains("enough"), "\(arentGood)")

        let asYou = phrases(store, sentence: "As you ", words: ["can", "know", "want"])
        check("as-you-no-long-time", hit(asYou, ["long time"]) == nil && leadsOK(asYou, ["can", "know", "want"]), "\(asYou)")

        let canS = phrases(store, sentence: "As you can s", words: ["see", "send", "some"])
        check("can-s-no-asking", hit(canS, ["just asking", "see you"]) == nil && !canS.isEmpty && leadsOK(canS, ["see", "send", "some"]), "\(canS)")

        let canSee = phrases(store, sentence: "As you can see", words: ["see", "seem"])
        check("can-see-no-see-you", hit(canSee, ["see you", "just asking"]) == nil, "\(canSee)")

        let canSeeSp = phrases(store, sentence: "As you can see ", words: ["from", "the", "that"])
        check("can-see-space", hit(canSeeSp, ["just asking", "see you"]) == nil && leadsOK(canSeeSp, ["from", "the", "that"]), "\(canSeeSp)")

        let fromSp = phrases(store, sentence: "As you can see from ", words: ["the", "this", "you"])
        check("from-no-next-time", hit(fromSp, ["the next time", "you were", "next time"]) == nil && leadsOK(fromSp, ["the", "this", "you"]), "\(fromSp)")

        let fromTh = phrases(store, sentence: "As you can see from th", words: ["the", "this", "they"])
        check("from-th-no-they-dont", hit(fromTh, ["they don't", "they dont"]) == nil && leadsOK(fromTh, ["the", "this", "they"]), "\(fromTh)")

        let thisSp = phrases(store, sentence: "from this ", words: ["is", "was", "video"])
        check("this-no-right-now", hit(thisSp, ["right now"]) == nil && leadsOK(thisSp, ["is", "was", "video"]), "\(thisSp)")

        let thisV = phrases(store, sentence: "from this v", words: ["video", "very", "vincom"])
        check("this-v-no-pretty-plaza", hit(thisV, ["very pretty", "vincom", "pretty"]) == nil && leadsOK(thisV, ["video", "very"]), "\(thisV)")

        let video = phrases(store, sentence: "this video", words: ["video", "videos"])
        check("video-word-no-of-course", hit(video, ["of course"]) == nil, "\(video)")

        let videoSp = phrases(store, sentence: "this video ", words: ["of", "from", "the"])
        check("video-space-no-of-course", hit(videoSp, ["of course"]) == nil && leadsOK(videoSp, ["of", "from", "the"]), "\(videoSp)")

        let quick = phrases(store, sentence: "to do it qui", words: ["quickly", "quiet", "quite"])
        check("quickly-as-possible", quick.joined(separator: " ").lowercased().contains("possible"), "\(quick)")

        let topic = phrases(store, sentence: "send the app to ", words: ["the", "a", "my"])
        check("topic-still-his", topic.joined(separator: " ").lowercased().contains("play"), "\(topic)")

        check("gate-blocks-morning", !store.phraseContinuesContext(context: "aren't ", phrase: "good morning", trustLead: true), "")
        check("gate-allows-enough", store.phraseContinuesContext(context: "aren't ", phrase: "good enough", trustLead: true), "")
        check("gate-blocks-of-course", !store.phraseContinuesContext(context: "this video ", phrase: "of course", trustLead: true), "")
        check("gate-blocks-girlfriend", !store.phraseContinuesContext(context: "The suggestions on ", phrase: "my other girlfriend", trustLead: true), "")
        check("gate-blocks-empty-coconut", !store.phraseContinuesContext(context: "", phrase: "coconut oil", trustLead: false), "")

        for mash in ["smmmmmm", "wwmmmmmm", "ikkkkkk"] {
            store.recordWord(mash, previousWord: "the")
            store.recordSentence("hello \(mash) there")
        }
        store.flush()
        let mashShown = ["smmmmmm", "wwmmmmmm", "ikkkkkk"].filter { store.isShowablePill($0, typedPrefix: $0) || store.userVocabHas($0) }
        check("mash-not-suggested", mashShown.isEmpty, "shown \(mashShown)")
        let lit = store.withLiteralAndPossessives(["some", "same"], prefix: "smmmmmm")
        check("mash-not-literal-slot", !lit.contains(where: { $0.lowercased() == "smmmmmm" }), "\(lit)")
        let goo = store.withLiteralAndPossessives(["good"], prefix: "goo")
        check("literal-fragment-kept", goo.first?.lowercased() == "goo", "\(goo)")

        let qui = store.guessWords(prefix: "qui", previousWord: "it", atStart: false, have: ["quite", "quiet", "quick"], count: 3)
        check("word-row-order-kept", qui.prefix(3).map { $0.lowercased() } == ["quite", "quiet", "quick"], "\(qui)")

        let plan = CandidateAcceptance.plan(selected: "good enough", sentence: "aren't goo", wordPrefix: "goo", nextIsSpace: false)
        check("accept-one-space", plan.insert == "d enough " && plan.replaceUTF16 == 0, "insert [\(plan.insert)]")

        // v1.14 checks: no "The same" on empty field, no mash neighbor/phrase leaks, LLM validator & cleanup
        check("empty-no-the-same", !empty.contains(where: { $0.lowercased() == "the same" }), "\(empty)")
        check("mash-no-neighbor", store.neighborTypoMatches(typed: "smmmmmm", previousWord: nil, limit: 3).isEmpty, "neighbor for smmmmmm")
        let mashPhrases = phrases(store, sentence: "smmmmmm", words: ["the", "a", "to"])
        check("mash-no-phrases", mashPhrases.isEmpty, "\(mashPhrases)")

        check("llm-allows-clear-enough", store.llmPhraseIsValid(context: "The suggestions on my iPhone aren't ", phrase: "clear enough.", prefix: ""), "")
        check("llm-allows-on-screen", store.llmPhraseIsValid(context: "As you can see ", phrase: "on the screen", prefix: ""), "")
        check("llm-allows-screenshot", store.llmPhraseIsValid(context: "As you can see from ", phrase: "the screenshot", prefix: ""), "")
        check("llm-allows-later-today", store.llmPhraseIsValid(context: "I will call you ", phrase: "later today", prefix: ""), "")
        check("llm-allows-message-now", store.llmPhraseIsValid(context: "Can you send me the ", phrase: "message now", prefix: ""), "")
        
        check("llm-allows-if-ready", store.llmPhraseIsValid(context: "Let me know ", phrase: "if it's ready", prefix: ""), "")
        check("llm-allows-on-youtube", store.llmPhraseIsValid(context: "As you can see from this video ", phrase: "on YouTube", prefix: ""), "")
        check("llm-blocks-restart", !store.llmPhraseIsValid(context: "The suggestions on my iPhone aren't good ", phrase: "I'll check later.", prefix: ""), "")
        check("llm-blocks-double-det", !store.llmPhraseIsValid(context: "As you can see from this ", phrase: "the screenshot", prefix: ""), "")
        check("llm-blocks-neg-idiom", !store.llmPhraseIsValid(context: "aren't ", phrase: "good morning", prefix: ""), "")
        check("llm-blocks-of-course", !store.llmPhraseIsValid(context: "this video ", phrase: "of course", prefix: ""), "")
        check("llm-blocks-prompt-echo", !store.llmPhraseIsValid(context: "As you can see from this ", phrase: "The text ends with: As you can see", prefix: "v"), "")

        let c1 = PersonalHistoryStore.cleanLLMLines("The suggestions on my iPhone aren't good enough.", sentence: "The suggestions on my iPhone aren't g", prefix: "g")
        check("llm-clean-keeps-prefix", c1.first == "good enough.", "\(c1)")
        let c2 = PersonalHistoryStore.cleanLLMLines("**g**uided tour", sentence: "aren't g", prefix: "g")
        check("llm-clean-markdown", c2.first == "guided tour", "\(c2)")
        let c3 = PersonalHistoryStore.cleanLLMLines("uided tour", sentence: "aren't g", prefix: "g")
        check("llm-clean-reattach-prefix", c3.first == "guided tour", "\(c3)")

        // v1.15 grammar junction, agreement, article, and mid-sentence casing tests
        check("gram-blocks-doesnt-good", !store.grammarJunctionOK(context: "It doesn't ", phrase: "good enough now"), "")
        check("gram-blocks-doesnt-is", !store.grammarJunctionOK(context: "It doesn't ", phrase: "Is it broken?"), "")
        check("gram-blocks-should-i-am", !store.grammarJunctionOK(context: "Should I ", phrase: "am on my way"), "")
        check("gram-blocks-should-i-can", !store.grammarJunctionOK(context: "Should I ", phrase: "can you send me"), "")
        check("gram-blocks-can-you-should", !store.grammarJunctionOK(context: "Can you ", phrase: "should be"), "")
        check("gram-blocks-cant-to", !store.grammarJunctionOK(context: "I can't ", phrase: "to the store"), "")
        check("gram-blocks-has-to-the", !store.grammarJunctionOK(context: "He has to ", phrase: "the same"), "")
        check("gram-blocks-let-me-the", !store.grammarJunctionOK(context: "Let me ", phrase: "the details"), "")
        check("gram-blocks-they-are-you", !store.grammarJunctionOK(context: "They are ", phrase: "you going"), "")
        check("gram-blocks-are-imperative", !store.grammarJunctionOK(context: "The suggestions are ", phrase: "Use PayPal."), "")
        check("gram-blocks-a-as", !store.grammarJunctionOK(context: "in a ", phrase: "as possible"), "")
        check("gram-blocks-a-update", !store.grammarJunctionOK(context: "a ", phrase: "update soon"), "")
        check("gram-allows-a-user", store.grammarJunctionOK(context: "a ", phrase: "user profile"), "")
        check("gram-blocks-an-video", !store.grammarJunctionOK(context: "an ", phrase: "video call"), "")
        check("gram-allows-an-hour", store.grammarJunctionOK(context: "an ", phrase: "hour ago"), "")
        check("gram-blocks-repeat-spam", !store.grammarJunctionOK(context: "I'm ", phrase: "Getting, Getting, Getting"), "")
        check("gram-blocks-know-what-about", !store.grammarJunctionOK(context: "Let me know ", phrase: "what about"), "")
        check("gram-blocks-know-because", !store.grammarJunctionOK(context: "Let me know ", phrase: "because you"), "")
        check("gram-blocks-have-went", !store.grammarJunctionOK(context: "I have ", phrase: "went there"), "")
        check("gram-blocks-sva-i-is", !store.grammarJunctionOK(context: "I ", phrase: "is going"), "")
        check("gram-blocks-sva-it-are", !store.grammarJunctionOK(context: "It ", phrase: "are working"), "")
        check("gram-blocks-thanks-for-appreciate", !store.grammarJunctionOK(context: "Thanks for ", phrase: "Appreciate your time."), "")
        check("gram-blocks-from-this-start", !store.grammarJunctionOK(context: "from this ", phrase: "Start a new project."), "")
        check("gram-blocks-checking-is", !store.grammarJunctionOK(context: "Just checking ", phrase: "Is the battery full?"), "")

        check("casing-mid-sentence-lower", store.normalizeMidSentenceCasing(context: "I have ", phrase: "A new project idea.") == "a new project idea.", "")
        check("casing-mid-sentence-keeps-I", store.normalizeMidSentenceCasing(context: "Let me know when ", phrase: "I should call") == "I should call", "")
        check("casing-mid-sentence-keeps-brand", store.normalizeMidSentenceCasing(context: "Watch it on ", phrase: "YouTube today") == "YouTube today", "")
        check("casing-start-keeps-cap", store.normalizeMidSentenceCasing(context: "", phrase: "Sounds good") == "Sounds good", "")
        check("casing-after-period-keeps-cap", store.normalizeMidSentenceCasing(context: "Done. ", phrase: "Let me know") == "Let me know", "")

        // v1.16 checks: inverted-question modals, WH-restart block, stutter/comma/colon cleanup, reply stopwords, near-dup dedupe
        check("gram-allows-when-will-the", store.grammarJunctionOK(context: "When will ", phrase: "the new update be released?"), "")
        check("gram-blocks-when-will-how", !store.grammarJunctionOK(context: "When will ", phrase: "how can I contact support?"), "")
        check("gram-blocks-i-will-the", !store.grammarJunctionOK(context: "I will ", phrase: "the new update"), "")
        check("gram-blocks-comma-list-spam", !store.grammarJunctionOK(context: "Where are ", phrase: "YouTube videos, YouTube ads, YouTube playlists."), "")
        check("gram-blocks-nonconsec-repeat", !store.grammarJunctionOK(context: "It works ", phrase: "been, Being, Been"), "")
        check("llm-blocks-colon-echo", !store.llmPhraseIsValid(context: "Not ", phrase: "sentence: \"Sent, not", prefix: "s"), "")
        let stut = PersonalHistoryStore.cleanLLMLines("Ch-check your iPhone settings.", sentence: "Let me ch", prefix: "ch")
        check("llm-clean-unstutter", stut.first == "check your iPhone settings.", "\(stut)")
        let echoFr = PersonalHistoryStore.cleanLLMLines("fr friends", sentence: "Are you fr", prefix: "fr")
        check("llm-clean-drop-echoed-prefix", echoFr.isEmpty, "\(echoFr)")
        check("casing-bang-capitalizes", store.normalizeMidSentenceCasing(context: "Sounds good! ", phrase: "let's start the project.") == "Let's start the project.", "")
        let deduped = PersonalHistoryStore.dedupeNearDuplicatePhrases(["knock on the door.", "knock on the door, please.", "let me check"], limit: 3)
        check("dedupe-near-dup", deduped == ["knock on the door.", "let me check"], "\(deduped)")
        let prefixDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("phrase_prefix_\(UUID().uuidString).sqlite")
        let prefixStore = PersonalHistoryStore(databaseURL: prefixDB)
        defer { try? FileManager.default.removeItem(at: prefixDB) }
        prefixStore.recordSentence("You slept a lot")
        prefixStore.recordSentence("You should have waited till")
        prefixStore.flush()
        let phraseContext = "Oh\nYou "
        let rawPrefixPhrases = ["You slept a lot", "slept a lot", "a lot", "should have waited till"]
        let completions = rawPrefixPhrases.compactMap {
            PersonalHistoryStore.completionPhrase($0, context: phraseContext)
        }
        let alignedPrefixPhrases = prefixStore.alignPhrases(
            words: ["slept", "should", "so"], phrases: completions,
            prefix: "s", context: phraseContext, recalled: []
        ).phrases
        check("phrase-prefix-completion-keeps-slept", alignedPrefixPhrases.contains("slept a lot"), "\(alignedPrefixPhrases)")
        check("phrase-prefix-completion-drops-you", !alignedPrefixPhrases.contains("You slept a lot"), "\(alignedPrefixPhrases)")
        check("phrase-prefix-completion-keeps-distinct", alignedPrefixPhrases.contains("should have waited till"), "\(alignedPrefixPhrases)")
        let contained = PersonalHistoryStore.dedupeNearDuplicatePhrases(
            completions, limit: 4
        )
        check("phrase-prefix-containment-dedupe", contained == ["slept a lot", "should have waited till"], "\(contained)")
        let gatedPrefixPhrases = prefixStore.relevantPhrases(
            rawPrefixPhrases, sentence: "Oh\nYou s", hasTrailingSpace: false, prefix: "s",
            previousWord: "You", topWords: ["slept", "should", "so"], hasConversation: false, limit: 4
        )
        check("phrase-prefix-gate-normalizes-before-filtering", gatedPrefixPhrases.contains("slept a lot") && !gatedPrefixPhrases.contains("You slept a lot"), "\(gatedPrefixPhrases)")
        check("phrase-prefix-gate-keeps-distinct", gatedPrefixPhrases.contains("should have waited till"), "\(gatedPrefixPhrases)")
        let generatedPrefixPhrases = phrases(prefixStore, sentence: "Oh\nYou s", words: ["slept", "should", "so"])
        check("phrase-prefix-generated-keeps-slept", generatedPrefixPhrases.contains("slept a lot"), "\(generatedPrefixPhrases)")
        check("phrase-prefix-generated-drops-you", !generatedPrefixPhrases.contains("You slept a lot"), "\(generatedPrefixPhrases)")
        check("phrase-prefix-generated-keeps-distinct", generatedPrefixPhrases.contains("should have waited till"), "\(generatedPrefixPhrases)")
        check("phrase-prefix-generated-no-containment", PersonalHistoryStore.dedupeNearDuplicatePhrases(generatedPrefixPhrases, limit: 10) == generatedPrefixPhrases, "\(generatedPrefixPhrases)")
        check("phrase-prefix-newline-boundary", PersonalHistoryStore.phraseContextWords("Oh\nYou ") == ["you"], "")
        check("phrase-prefix-no-cross-line-strip", PersonalHistoryStore.completionPhrase("Oh you slept", context: "Oh\nYou ") == "Oh you slept", "")
        let repWhere = store.replySuggestions(to: "Where should we meet?")
        check("accept-word-space", CandidateAcceptance.plan(selected: "hello", sentence: "hel", wordPrefix: "hel", nextIsSpace: false).insert == "lo ", "")
        check("accept-phrase-space", CandidateAcceptance.plan(selected: "thank you", sentence: "", wordPrefix: "", nextIsSpace: false).insert == "thank you ", "")
        check("accept-before-punctuation", CandidateAcceptance.plan(selected: "hello", sentence: "hel", wordPrefix: "hel", nextIsSpace: CandidateAcceptance.nextIsSeparator(",")).insert == "lo", "")
        for mark in ["?", ".", ",", "!", ";", ":", "%", ")", "]"] {
            let before = "word" + CandidateAcceptance.plan(selected: "word", sentence: "word", wordPrefix: "word", nextIsSpace: false).insert
            let replacement = CandidateAcceptance.punctuationReplacement(mark, hasAutoSpace: true, before: before, after: "")
            let result = String(before.dropLast()) + (replacement ?? mark)
            let expected = "word" + mark + (["?", ".", "!"].contains(mark) ? " " : "")
            check("accepted-space-punctuation-\(mark)", result == expected, result)
            check("manual-space-kept-\(mark)", CandidateAcceptance.punctuationReplacement(mark, hasAutoSpace: false, before: before, after: "") == nil, "")
        }
        check("accepted-space-letter", CandidateAcceptance.punctuationReplacement("x", hasAutoSpace: true, before: "word ", after: "") == nil, "")
        check("accepted-space-no-double-space", CandidateAcceptance.punctuationReplacement("?", hasAutoSpace: true, before: "word ", after: " next") == "?", "")
        check("accepted-space-no-space-before-next-punctuation", CandidateAcceptance.punctuationReplacement("?", hasAutoSpace: true, before: "word ", after: ")") == "?", "")
        check("reply-where-no-coconut", !repWhere.joined(separator: " ").lowercased().contains("coconut"), "\(repWhere)")
        check("reply-translated-last-them", PersonalHistoryStore.latestIncomingMessage(context: "Them: Bạn ở đâu?\nTranslator: Where are you?\nMe: Hi") == "Where are you?", "")
        check("reply-translator-not-speaker", PersonalHistoryStore.latestIncomingMessage(context: "Translator: Where are you?\nMe: Hi") == nil, "")
        check("reply-latest-them-wins", PersonalHistoryStore.latestIncomingMessage(context: "Them: Bạn ở đâu?\nTranslator: Where are you?\nThem: Thanks") == "Thanks", "")
        check("reply-comparison-first", store.replySuggestions(to: "I want to be like other people").first == "Don't compare yourself to them", "")
        check("reply-where-no-invented-location", !repWhere.contains("At home right now"), "\(repWhere)")
        check("reply-have-grammar", store.replySuggestions(to: "Have you eaten?").first == "Yes, I have", "")
        check("reply-condolence", store.replySuggestions(to: "I'm sorry to hear about your loss").first == "I'm sorry to hear that", "")
        check("reply-morning-distinct", PersonalHistoryStore.dedupeNearDuplicatePhrases(store.replySuggestions(to: "Good morning"), limit: 3).count == 3, "")
        let replyVectors: [(String, String)] = [
            ("I don't have enough money", "I'm sorry to hear that"),
            ("I need money for food", "Do you have food now?"),
            ("Thank you", "You're welcome!"),
            ("I want to be like other people", "Don't compare yourself to them"),
            ("Where are you?", "Where do you mean?"),
            ("Hello", "Hi! How are you?"),
            ("Did you eat?", "Yes, I did"),
            ("Sorry", "No worries"),
            ("What time?", "What time suits you?")
        ]
        for (incoming, expected) in replyVectors {
            let context = "Them: ข้อความ\nTranslator: \(incoming)\nMe: Ok"
            let latest = PersonalHistoryStore.latestIncomingMessage(context: context) ?? ""
            let replies = store.replySuggestions(to: latest)
            let first = replies.first?.trimmingCharacters(in: CharacterSet(charactersIn: "!"))
            check("synthetic-reply-\(incoming)", first == expected.trimmingCharacters(in: CharacterSet(charactersIn: "!")) && replies.count == 3 && Set(replies.map { $0.lowercased() }).count == 3 && replies.allSatisfy { reply in
                reply.split(whereSeparator: \.isWhitespace).count <= 10 && !reply.contains(where: \.isNumber) &&
                !["i'll send", "i will send", "i'll pay", "i will pay", "tomorrow"].contains(where: { reply.lowercased().contains($0) })
            }, "\(replies)")
        }
        check("reply-empty", store.replySuggestions(to: "").isEmpty && PersonalHistoryStore.latestIncomingMessage(context: "Me: Hi") == nil, "")
        check("reply-substring-not-thanks", !store.replySuggestions(to: "Happy Thanksgiving").contains { $0.lowercased().contains("welcome") }, "")
        check("reply-dedupe", PersonalHistoryStore.dedupeNearDuplicatePhrases(["Thanks", "Thanks!", "Thanks a lot", "No problem"], limit: 3).count == 2, "")
        check("reply-diacritics", RemoteLLM.cleanLines("Cảm ơn\nOk", sentence: "") == ["Cảm ơn", "Ok"], "")

        // v1.27: dangling-end LLM guard, brand casing in LLM cleanup, prep+pronoun+verb grammar, and carefull->careful
        check("llm-blocks-dangling-the", !store.llmPhraseIsValid(context: "Are you going to ", phrase: "meet someone at the", prefix: ""), "")
        check("llm-blocks-dangling-with", !store.llmPhraseIsValid(context: "Thanks for ", phrase: "your patience with", prefix: ""), "")
        let cb = PersonalHistoryStore.cleanLLMLines("youtube screen", sentence: "As you can see from ", prefix: "")
        check("llm-clean-brand-casing", cb.first == "YouTube screen", "\(cb)")
        check("gram-blocks-prep-pronoun-verb", !store.grammarJunctionOK(context: "Thanks for ", phrase: "you want"), "")
        check("gram-allows-prep-you-to", store.grammarJunctionOK(context: "waiting for ", phrase: "you to call"), "")
        check("typo-carefull-to-careful", store.typoCorrection(for: "carefull", isPartial: false)?.lowercased() == "careful", "\(String(describing: store.typoCorrection(for: "carefull", isPartial: false)))")

        // v1.29: grammar guards 18-23, dangling prepositions, tidyCasing punctuation, birthday reply & reply word boundary
        check("gram-blocks-meet-you-want", !store.grammarJunctionOK(context: "Can we meet ", phrase: "you want"), "")
        check("gram-blocks-meet-me-know", !store.grammarJunctionOK(context: "Can we meet ", phrase: "me know"), "")
        check("gram-blocks-could-not-sure", !store.grammarJunctionOK(context: "I could not ", phrase: "sure yet about"), "")
        check("gram-blocks-could-not-really-good", !store.grammarJunctionOK(context: "I could not ", phrase: "really good"), "")
        check("gram-allows-am-not-sure", store.grammarJunctionOK(context: "I am not ", phrase: "sure yet"), "")
        check("gram-allows-could-not-really-help", store.grammarJunctionOK(context: "I could not ", phrase: "really help"), "")
        check("gram-blocks-cannot-of-the-same", !store.grammarJunctionOK(context: "I cannot ", phrase: "of the same"), "")
        check("gram-blocks-is-good-idea", !store.grammarJunctionOK(context: "The meeting is ", phrase: "good idea"), "")
        check("gram-blocks-do-you-want-to-tell-you", !store.grammarJunctionOK(context: "Do you want to ", phrase: "tell you"), "")
        check("gram-allows-i-wanted-to-tell-you", store.grammarJunctionOK(context: "I wanted to ", phrase: "tell you"), "")
        check("gram-blocks-thanks-for-a-lot", !store.grammarJunctionOK(context: "Thanks for ", phrase: "a lot"), "")
        check("gram-blocks-thanks-for-a-little", !store.grammarJunctionOK(context: "Thanks for ", phrase: "a little"), "")
        check("gram-allows-thanks-a-lot", store.grammarJunctionOK(context: "Thanks ", phrase: "a lot"), "")
        check("natural-blocks-soon-after", !store.phraseIsNatural("soon after"), "")
        check("llm-blocks-dangling-after", !store.llmPhraseIsValid(context: "See you ", phrase: "soon after", prefix: ""), "")
        check("tidy-brand-punct-iphone", store.tidyCasing("restore the iPhone.") == "restore the iPhone.", store.tidyCasing("restore the iPhone."))
        check("tidy-brand-punct-youtube", store.tidyCasing("check YouTube!") == "check YouTube!", store.tidyCasing("check YouTube!"))
        let repBday = store.replySuggestions(to: "Happy birthday! Hope you have a great day"); let repHow = store.replySuggestions(to: "How are you?"); precondition(repHow.first == "I am good, thanks", "reply how are you: " + repHow.joined(separator: ",")); let repSee = store.replySuggestions(to: "See you tomorrow"); precondition(repSee.first == "See you then", "reply see you: " + repSee.joined(separator: ","))
        check("reply-birthday-thanks", repBday.contains { $0.lowercased().contains("thank") }, "\(repBday)")
        let repCont = PersonalHistoryStore.replyContinuation("It's okay", typed: "I ")
        check("reply-word-boundary-no-ts-okay", repCont == nil, "\(String(describing: repCont))")

        // v1.32: third-person singular subject + bare verb is rejected; agreeing, modal, do-support,
        // causative and imperative forms stay allowed.
        check("v132-gram-blocks-it-fix-it", !store.grammarJunctionOK(context: "it ", phrase: "fix it."), "")
        check("v132-gram-blocks-phrase-it-fix-it", !store.grammarJunctionOK(context: "", phrase: "it fix it."), "")
        check("v132-gram-blocks-he-go", !store.grammarJunctionOK(context: "he ", phrase: "go home."), "")
        check("v132-gram-blocks-she-want", !store.grammarJunctionOK(context: "she ", phrase: "want to go."), "")
        check("v132-gram-blocks-it-make", !store.grammarJunctionOK(context: "it ", phrase: "make sense."), "")
        check("v132-gram-blocks-if-it-work", !store.grammarJunctionOK(context: "if it ", phrase: "work"), "")
        for (c, ph) in [("it ", "fixes it."), ("it ", "fixed it."), ("it ", "can fix it."), ("it ", "did fix it."),
                        ("it ", "will fix it."), ("it ", "is fine."), ("it ", "works now."), ("he ", "said hi."),
                        ("did it ", "fix the bug?"), ("can it ", "work now?"), ("make it ", "work please"),
                        ("let it ", "go now"), ("please ", "fix it."), ("I ", "fix it."), ("you ", "fix it."),
                        ("they ", "go home."), ("it ", "does work."), ("she ", "has gone."), ("it ", "back again.")] {
            check("v132-gram-allows [\(c)] + [\(ph)]", store.grammarJunctionOK(context: c, phrase: ph), "")
        }
        // v1.32: a learned corruption of a dictionary word is not a showable word; real words and
        // inflections/compounds of dictionary words stay.
        store.recordSentence("short iterebary")
        store.recordSentence("please check the backspace key")
        store.flush()
        check("v132-learned-corruption-iterebary-hidden", !store.isShowablePill("iterebary", typedPrefix: "") && store.isLearnedFragmentOrTypo("iterebary"), "")
        check("v132-itinerary-still-showable", store.isShowablePill("itinerary", typedPrefix: "it"), "")
        for w in ["backspace", "marketer", "emulator", "inimitable", "keyboard", "separate"] {
            check("v132-keeps-legit-\(w)", !store.looksLikeLearnedCorruption(w), "")
        }

        // v1.33: grammar guards 25-28 & FoundationModels cleanup/time-colon validation
        for (c, ph) in [
            ("The suggestions on my iPhone aren't ", "check the software version."),
            ("It is ", "install the app."),
            ("Let me know if ", "check your email inbox."),
            ("Let me know if ", "open the support chat."),
            ("I'll check ", "open the email."),
            ("I'll check ", "look at the notifications."),
            ("I'll check ", "tap the settings icon."),
            ("As you can see ", "check your settings."),
            ("As you can see ", "install the latest version."),
            ("I can ", "want to grab something"),
            ("I can ", "need a moment"),
            ("I'm working on the ", "preparing for the project.")
        ] {
            check("v133-gram-blocks [\(c)] + [\(ph)]", !store.grammarJunctionOK(context: c, phrase: ph), "")
        }
        for (c, ph) in [
            ("The report is ", "done now."),
            ("We are ", "ready to go."),
            ("Let me know if ", "you need help with this."),
            ("I will ", "need a moment."),
            ("I might ", "need some help."),
            ("I would ", "want to see it."),
            ("We are at the ", "meeting at noon."),
            ("I'll check ", "open tickets later.")
        ] {
            check("v133-gram-allows [\(c)] + [\(ph)]", store.grammarJunctionOK(context: c, phrase: ph), "")
        }
        check("v133-llm-allows-clock-time", store.llmPhraseIsValid(context: "I will be there ", phrase: "at 7:00 am.", prefix: ""), "")
        check("v133-llm-blocks-label-colon", !store.llmPhraseIsValid(context: "I will be there ", phrase: "Option 1: at noon", prefix: ""), "")
        let echoCleaned = PersonalHistoryStore.cleanLLMLines("Sentence starting with \"sent\": \"sent messages on iPhone.\"", sentence: "As you can s", prefix: "s")
        check("v133-llm-drops-sentence-starting-with", echoCleaned.isEmpty, "\(echoCleaned)")
        let tailCleaned = PersonalHistoryStore.cleanLLMLines("this screen is very clear", sentence: "As you can see from this ", prefix: "")
        check("v133-llm-strips-single-tail-echo", tailCleaned == ["screen is very clear"], "\(tailCleaned)")
        // v1.34: dictionary-verified regular -s/-d inflections ("emails", "projects") must not be falsely flagged as stray-letter typos
        check("v134-plural-emails-valid", store.llmPhraseIsValid(context: "We should probably ", phrase: "check our emails.", prefix: ""), "emails plural")
        check("v134-plural-projects-valid", store.llmPhraseIsValid(context: "I haven't had a chance to ", phrase: "review my projects.", prefix: ""), "projects plural")
        // v1.34: Guard 27 expanded ("check launch", "move shift")
        check("v134-g27-blocks-check-launch", !store.grammarJunctionOK(context: "I'll check ", phrase: "launch the app."), "check launch")
        check("v134-g27-blocks-move-shift", !store.grammarJunctionOK(context: "Could we move ", phrase: "shift the files"), "move shift")
        check("v134-g27-allows-move-meeting", store.grammarJunctionOK(context: "Could we move ", phrase: "the meeting later"), "move meeting")
        // v1.34: Guard 28b tightened (determiner + verb-gerund + possessive/prep)
        check("v134-g28b-blocks-my-checking-my", !store.grammarJunctionOK(context: "I'm on my ", phrase: "checking my calendar."), "my checking my")
        check("v134-g28b-blocks-my-heading-to", !store.grammarJunctionOK(context: "I'm on my ", phrase: "heading to the store"), "my heading to")
        check("v134-g28b-allows-my-way-to", store.grammarJunctionOK(context: "I'm on my ", phrase: "way to the park"), "my way to")
        // v1.34: Guard 29 (mental verb + bare verb or inverted modal+pronoun)
        check("v134-g29-blocks-think-want", !store.grammarJunctionOK(context: "I don't think ", phrase: "want to use my phone."), "think want")
        check("v134-g29-blocks-think-should-i", !store.grammarJunctionOK(context: "I don't think ", phrase: "should I try that?"), "think should I")
        check("v134-g29-allows-think-it-will", store.grammarJunctionOK(context: "I don't think ", phrase: "it will work."), "think it will")
        // v1.34: Guard 30 (two finite past-tense verbs in a row)
        check("v134-g30-blocks-missed-forgot", !store.grammarJunctionOK(context: "Sorry I missed ", phrase: "forgot the meeting"), "missed forgot")
        check("v134-g30-allows-missed-work", store.grammarJunctionOK(context: "Sorry I missed ", phrase: "work yesterday."), "missed work")
        // v1.34: Guard 31 (smashed double questions)
        check("v134-g31-blocks-what-time-what", !store.grammarJunctionOK(context: "What time ", phrase: "what hour is it?"), "what time what")
        check("v134-g31-blocks-are-you-free-how-about", !store.grammarJunctionOK(context: "Are you free ", phrase: "how about tomorrow?"), "are you free how about")
        check("v134-g31-allows-what-time-is-it", store.grammarJunctionOK(context: "What time ", phrase: "is it now?"), "what time is it")
        check("v134-g31-allows-do-you-know-where", store.grammarJunctionOK(context: "Do you know ", phrase: "where it is?"), "do you know where")
        // v1.35: grammar guards 32-37 + mental verb "miss" guard
        check("v135-blocks-if-wh-question", !store.grammarJunctionOK(context: "Let me know if ", phrase: "what time is good?"), "")
        check("v135-blocks-if-how-can", !store.grammarJunctionOK(context: "Let me know if ", phrase: "how can I assist?"), "")
        check("v135-allows-if-you-need", store.grammarJunctionOK(context: "Let me know if ", phrase: "you need help."), "")
        check("v135-blocks-for-glad", !store.grammarJunctionOK(context: "Thanks for ", phrase: "glad you're here."), "")
        check("v135-blocks-for-held-tight", !store.grammarJunctionOK(context: "Thanks for ", phrase: "held tight."), "")
        check("v135-allows-for-sent-messages", store.grammarJunctionOK(context: "Thanks for ", phrase: "sent messages"), "")
        check("v135-allows-for-sure", store.grammarJunctionOK(context: "I will be there for ", phrase: "sure tonight."), "")
        check("v135-blocks-can-you-sent", !store.grammarJunctionOK(context: "Can you ", phrase: "sent again."), "")
        check("v135-blocks-can-you-sending", !store.grammarJunctionOK(context: "Can you ", phrase: "sending later."), "")
        check("v135-allows-can-you-send", store.grammarJunctionOK(context: "Can you ", phrase: "send now?"), "")
        check("v135-blocks-let-me-checked", !store.grammarJunctionOK(context: "Let me ", phrase: "checked the bag."), "")
        check("v135-blocks-let-me-cheap", !store.grammarJunctionOK(context: "Let me ", phrase: "cheap the meal."), "")
        check("v135-allows-let-me-check", store.grammarJunctionOK(context: "Let me ", phrase: "check the price."), "")
        check("v135-blocks-make-sure-check", !store.grammarJunctionOK(context: "Please make sure ", phrase: "check the list."), "")
        check("v135-allows-make-sure-to-check", store.grammarJunctionOK(context: "Please make sure ", phrase: "to check the list."), "")
        check("v135-blocks-send-you-waiting", !store.grammarJunctionOK(context: "I'll send you ", phrase: "waiting for reply."), "")
        check("v135-allows-send-you-the-email", store.grammarJunctionOK(context: "I'll send you ", phrase: "the email now."), "")
        check("llm-reply-10-words-ok", store.llmPhraseIsValid(context:"", phrase:"Thanks, I will check the report tonight.", prefix:""), "")
    check("llm-reply-12-words-fails", !store.llmPhraseIsValid(context: "", phrase: "Thanks, I will check the report, and send you an update tonight.", prefix: ""), "")
    // Synthetic bilingual thread (invented): Thai speaker + translator bot + short English replies.
    let syntheticThread = PersonalHistoryStore.labeledReplyContext("สวัสดีค่ะ พรุ่งนี้เจอกันไหม\nEN: Hello, shall we meet tomorrow quokka?\nMe: Ok see you then\nThem: ได้ค่ะ\nTranslation: Sure thing")
    check("reply-context-labels-voices", syntheticThread.contains("Them: สวัสดี") && syntheticThread.contains("Translator: Hello") && syntheticThread.contains("Me: Ok see you then") && syntheticThread.contains("Translator: Sure thing"), syntheticThread)
    check("reply-context-translator-not-authored", !store.userVocabHas("quokka"), "")
    check("reply-short-ack-ok", store.llmPhraseIsValid(context: "", phrase: "Ok", prefix: ""), "")
    check("reply-short-ack-yes-exactly", store.llmPhraseIsValid(context: "", phrase: "Yes, exactly", prefix: ""), "")
        let accTmp = FileManager.default.temporaryDirectory.appendingPathComponent("acceptance_\(UUID().uuidString).sqlite")
    let acc = PersonalHistoryStore(databaseURL: accTmp)
    acc.recordAcceptedSuggestion("zebra quokka lantern", context: "are you free", previousWord: "free")
    acc.flush()
    check("acceptance-not-authored", !acc.userVocabHas("zebra") && !acc.userVocabHas("quokka") && acc.acceptanceCount(context: "are you free", phrase: "zebra quokka lantern") == 1, "")
    check("acceptance-boost-positive", acc.acceptanceBoost(context: "are you free", phrase: "zebra quokka lantern") > 0, "")
    check("acceptance-boost-capped", PersonalHistoryStore.acceptanceBoostValue(count: 10000, exactContext: true) == 30 && PersonalHistoryStore.acceptanceBoostValue(count: 1, exactContext: true) < 30, "")
    acc.recordAcceptedSuggestion("itinerary", context: "see the", previousWord: "the")
    acc.flush()
    check("word-completion-learned", acc.userVocabHas("itinerary"), "")
    acc.recordAcceptance(context: "aren't", phrase: "sure yet")
    acc.flush()
    let ranked = acc.relevantPhrases(["good enough now", "sure yet"], sentence: "aren't ", hasTrailingSpace: true, prefix: "", previousWord: "aren't", topWords: ["good", "sure"], hasConversation: false, limit: 2)
    check("acceptance-boosts-ranking", ranked.first == "sure yet", "\(ranked)")
    // v1.74 synthetic: typed "My what" must never offer whatever/whatso or "What is..." phrases.
        let myWhatWords = store.numberAgreeHis(["what", "whatever", "whatso"], context: "My what", prefix: "what")
        check("v174-my-what-words", myWhatWords.first == "WhatsApp" && !myWhatWords.contains(where: { ["what", "whatever", "whatso"].contains($0.lowercased()) }), "\(myWhatWords)")
        let myWhatGuess = store.guessWords(prefix: "what", previousWord: "my", atStart: false, have: ["what", "whatever", "whatso"], count: 6)
        check("v174-my-what-guess", myWhatGuess.contains("WhatsApp") && !myWhatGuess.contains(where: { ["what", "whatever", "whatso"].contains($0.lowercased()) }), "\(myWhatGuess)")
        let myWhatPhrases = store.relevantPhrases(["Whatever happens, we will handle it.", "What is the current status?", "what is"], sentence: "My what", hasTrailingSpace: false, prefix: "what", previousWord: "my", topWords: myWhatWords, hasConversation: false)
        check("v174-my-what-phrases", !myWhatPhrases.contains(where: { $0.lowercased().hasPrefix("whatever") || $0.lowercased().hasPrefix("what is") }), "\(myWhatPhrases)")
        try? FileManager.default.removeItem(at: accTmp)
    
    }

}
