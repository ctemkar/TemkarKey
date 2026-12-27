import Foundation
import NaturalLanguage
import OSLog
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
import Carbon
#if canImport(FoundationModels)
import FoundationModels
#endif
#endif

#if canImport(llama) && !targetEnvironment(simulator)
import llama
#endif

private let engineLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys",
    category: "Predictor"
)

private final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

final class PredictorEngine: @unchecked Sendable {
    static let shared = PredictorEngine()

    private let store: PersonalHistoryStore
    private let inferenceQueue = DispatchQueue(label: "com.aikeyboard.llama", qos: .userInitiated)
    private var pendingWorkItem: DispatchWorkItem?
    private var pendingToken: CancellationToken?
    private let stateLock = NSLock()
    private var isAppBackgrounded = false

    #if canImport(llama) && !targetEnvironment(simulator)
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    #endif

    init(store: PersonalHistoryStore = .shared) {
        self.store = store
        #if canImport(FoundationModels) && os(macOS)
        if #available(macOS 26.0, *) {
            Task.detached(priority: .utility) {
                guard case .available = SystemLanguageModel.default.availability else { return }
                let s = LanguageModelSession(instructions: "Short direct chat reply.")
                s.prewarm()
            }
        }
        #endif
        #if os(iOS)
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setAppBackgrounded(true)
            self?.cancelPendingPredictions()
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.setAppBackgrounded(false)
        }
        #endif
    }

    private func setAppBackgrounded(_ value: Bool) {
        stateLock.lock()
        isAppBackgrounded = value
        stateLock.unlock()
    }

    private func appIsBackgrounded() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isAppBackgrounded
    }

    func cancelPendingPredictions() {
        pendingWorkItem?.cancel()
        pendingToken?.cancel()
    }

    deinit {
        #if canImport(llama) && !targetEnvironment(simulator)
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        llama_backend_free()
        #endif
    }

    func loadModel(at path: String, completion: (@Sendable (Bool) -> Void)? = nil) {
        #if canImport(llama) && !targetEnvironment(simulator)
        inferenceQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion?(false) }
                return
            }
            llama_backend_init()

            var mparams = llama_model_default_params()
            mparams.n_gpu_layers = 99

            guard let loadedModel = llama_model_load_from_file(path, mparams) else {
                engineLogger.error("Failed to load GGUF model at \(path, privacy: .public)")
                DispatchQueue.main.async { completion?(false) }
                return
            }

            var cparams = llama_context_default_params()
            cparams.n_ctx = 1024
            cparams.n_batch = 256
            cparams.n_threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))

            var activeModel = loadedModel
            var loadedCtx = llama_init_from_model(activeModel, cparams)
            if loadedCtx == nil {
                engineLogger.warning("Metal context init failed; retrying with CPU (n_gpu_layers = 0).")
                llama_model_free(activeModel)
                mparams.n_gpu_layers = 0
                guard let cpuModel = llama_model_load_from_file(path, mparams),
                      let cpuCtx = llama_init_from_model(cpuModel, cparams) else {
                    engineLogger.error("Failed to create llama_context on both Metal and CPU.")
                    DispatchQueue.main.async { completion?(false) }
                    return
                }
                activeModel = cpuModel
                loadedCtx = cpuCtx
            }

            self.model = activeModel
            self.ctx = loadedCtx
            self.vocab = llama_model_get_vocab(activeModel)
            engineLogger.info("GGUF model loaded (n_gpu_layers=\(mparams.n_gpu_layers)).")
            DispatchQueue.main.async { completion?(true) }
        }
        #else
        engineLogger.info("llama module not linked yet; staying in Stage 1 SQLite-only mode.")
        DispatchQueue.main.async { completion?(false) }
        #endif
    }

    func predictSentences(
        sentence: String,
        previousContext: String = "",
        prefix: String,
        previousWord: String?,
        completion originalCompletion: @escaping @Sendable ([String]) -> Void
    ) {
        pendingWorkItem?.cancel()
        pendingToken?.cancel()

        let completion: @Sendable ([String]) -> Void = { [store] items in
            #if os(macOS)
            let secure = IsSecureEventInputEnabled()
            #else
            let secure = RemoteLLM.inSecureField
            #endif
            guard !secure else { originalCompletion(items.filter { !$0.contains(" ") }); return }
            let context = !prefix.isEmpty && sentence.lowercased().hasSuffix(prefix.lowercased())
                ? String(sentence.dropLast(prefix.count)) : sentence
            let ranked = store.phrasePromptSentences(sentence: sentence, prefix: prefix, allowPersonal: true).map {
                PersonalHistoryStore.rankedPhraseDisplay($0, context: context)
            }
            var seen = Set(ranked.map { $0.lowercased() })
            let words = items.filter { !$0.contains(" ") }
            let otherPhrases = items.filter { $0.contains(" ") && seen.insert($0.lowercased()).inserted }
            originalCompletion(words + ranked + otherPhrases)
        }
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowEmptyContext = trimmed.isEmpty && !previousContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // 1.7: an empty field goes on to the work item, which answers the other person's latest message when there is one.
        guard allowEmptyContext || trimmed.isEmpty || (previousWord != nil && sentence.hasSuffix(" ")) || trimmed.count >= 5 || prefix.count >= 1 else {
            let g = store.guessWords(prefix: prefix, previousWord: previousWord ?? "", atStart: trimmed.isEmpty, have: [], count: 3)
            DispatchQueue.main.async { completion(g) }
            return
        }

        let token = CancellationToken()
        pendingToken = token

        #if canImport(UIKit)
        let (checkerCompletions, checkerGuesses): ([String], [String]) = (prefix.count >= 2 && Thread.isMainThread)
            ? MainActor.assumeIsolated {
                let checker = UITextChecker()
                let range = NSRange(location: 0, length: prefix.utf16.count)
                let completions = checker.completions(forPartialWordRange: range, in: prefix, language: "en_US") ?? []
                let guesses = checker.guesses(forWordRange: range, in: prefix, language: "en_US") ?? []
                return (Array(completions.prefix(3)), Array(guesses.prefix(5)))
            }
            : ([], [])
        #elseif canImport(AppKit)
        let (checkerCompletions, checkerGuesses): ([String], [String]) = (prefix.count >= 2 && Thread.isMainThread)
            ? MainActor.assumeIsolated {
                let checker = NSSpellChecker.shared
                let range = NSRange(location: 0, length: prefix.utf16.count)
                let completions = checker.completions(forPartialWordRange: range, in: prefix, language: "en_US", inSpellDocumentWithTag: 0) ?? []
                let guesses = checker.guesses(forWordRange: range, in: prefix, language: "en_US", inSpellDocumentWithTag: 0) ?? []
                return (Array(completions.prefix(3)), Array(guesses.prefix(5)))
            }
            : ([], [])
        #else
        let checkerCompletions: [String] = []
        let checkerGuesses: [String] = []
        #endif

        // Wait ~220 ms of typing pause so the candidate bar never flickers while typing fast
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !token.isCancelled else { return }

            let envContext = self.buildEnvironmentContext() ?? ""
            let incomingHook = self.e2eIncomingHook()
            let convContext = [previousContext, envContext, incomingHook].filter { !$0.isEmpty }.joined(separator: "\n")
            // 1.7: the other person's latest message (window text; his own lines above in this field are not it).
            #if os(macOS)
            let replyContext = WindowContextReader.shared.captureStatus.context
            #else
            let replyContext = envContext
            #endif
            let incoming: String? = PersonalHistoryStore.latestIncomingMessage(
                context: replyContext + "\n" + incomingHook,
                ownRecent: previousContext.components(separatedBy: "\n"), typed: sentence)
            let replies: [String] = incoming.map { self.store.replySuggestions(to: $0) } ?? []
            if trimmed.isEmpty && !allowEmptyContext && replies.isEmpty {
                #if os(macOS)
                let secure = IsSecureEventInputEnabled()
                let hasCapturedContext = WindowContextReader.shared.hasCapturedContext
                #else
                let secure = RemoteLLM.inSecureField
                let hasCapturedContext = false
                #endif
                let g = secure ? [] : hasCapturedContext
                    ? self.store.guessWords(prefix: prefix, previousWord: previousWord ?? "", atStart: true, have: [], count: 3)
                    : PersonalHistoryStore.greetingStarters(hour: Calendar.current.component(.hour, from: Date()), hasContext: false, secure: secure)
                DispatchQueue.main.async { guard !token.isCancelled else { return }; completion(g) }
                return
            }
            // Replies he has started typing ("Sure, " -> "I'll send you the APK tonight").
            let replyNow: [String] = trimmed.isEmpty ? replies
                : (prefix.isEmpty ? replies.compactMap { PersonalHistoryStore.replyContinuation($0, typed: sentence) } : [])
            // Use the words the user meant (autocorrected) as context, not the raw typos.
            let ctxSentence = self.store.correctedContext(sentence)
            let effectivePrevWord: String? = {
                guard prefix.isEmpty, let pw = previousWord, !pw.isEmpty else { return previousWord }
                if let fixed = self.store.typoCorrection(for: pw) { return fixed }
                if !self.store.isKnownWord(pw), let fuzzy = self.store.fuzzyWordMatches(for: pw, limit: 1).first {
                    return fuzzy
                }
                return pw
            }()
            let typoFix = !prefix.isEmpty ? self.store.typoCorrection(for: prefix, isPartial: true) : nil
            let isKnown = !prefix.isEmpty && typoFix == nil && self.store.isKnownWord(prefix)
            let typoList = typoFix.map { [$0] } ?? []
            // Echo the typed letters only when they are a finished real word, not a fragment ("th").
            let knownExact = (isKnown && !sentence.hasSuffix(" ") && self.store.shouldEchoTypedWord(prefix)) ? [prefix] : []
            let contextWords = PersonalHistoryStore.contextWordMatches(prefix: prefix, in: convContext, limit: 3)
            let multiWordNext = prefix.isEmpty ? PersonalHistoryStore.contextualNextWords(for: ctxSentence) : []
            let sqliteWords = self.store.prefixMatches(prefix: prefix, previousWord: effectivePrevWord, limit: 20, includeUncensoredFallback: false, contextBefore: ctxSentence)
            let nonHyphenCompletions = checkerCompletions.filter { !$0.contains("-") }
            let filteredCompletions = nonHyphenCompletions.isEmpty ? checkerCompletions : nonHyphenCompletions
            let nonHyphenGuesses = checkerGuesses.filter { !$0.contains("-") }
            let filteredGuesses = nonHyphenGuesses.isEmpty ? checkerGuesses : nonHyphenGuesses
            let fuzzyWords = (!isKnown && !prefix.isEmpty) ? self.store.fuzzyWordMatches(for: prefix, limit: 4) : []
            var primaryWords: [String]
            if typoFix != nil {
                primaryWords = self.deduplicate(typoList + fuzzyWords + filteredGuesses + sqliteWords + filteredCompletions)
            } else {
                primaryWords = self.deduplicate(knownExact + multiWordNext + contextWords + sqliteWords + filteredCompletions)
            }
            if !isKnown, !prefix.isEmpty {
                let ultraHighFreq: Set<String> = ["the", "and", "for", "you", "that", "this", "with", "have", "are", "not"]
                if prefix.count >= 2 && prefix.count <= 3, let topFuzzy = fuzzyWords.first,
                   !sqliteWords.contains(where: { $0.lowercased().hasPrefix(prefix.lowercased()) && TypoCorrector.shared.rank(of: $0) == nil }),
                   !primaryWords.contains(where: { $0.caseInsensitiveCompare(topFuzzy) == .orderedSame }) {
                    let insertIdx = ultraHighFreq.contains(topFuzzy.lowercased()) ? 0 : min(2, primaryWords.count)
                    primaryWords.insert(topFuzzy, at: insertIdx)
                }
                if primaryWords.count < 3 {
                    primaryWords = self.deduplicate(primaryWords + filteredGuesses + fuzzyWords)
                }
            }
            if !isKnown, primaryWords.count < 3, prefix.count >= 3 {
                primaryWords = self.deduplicate(primaryWords + PersonalHistoryStore.uncensoredPrefixMatches(prefix: prefix, limit: 3))
            }
            // 1.5: nearby-key slips. With no exact-prefix completion, the neighbour correction leads; otherwise it
            // follows the exact completions (exact-prefix matches are never dropped).
            var neighborHits: [String] = []
            if !prefix.isEmpty, prefix.count >= 2, !self.store.isKnownWord(prefix) || prefix.count == 2 {
                neighborHits = self.store.neighborTypoMatches(typed: prefix, previousWord: effectivePrevWord, limit: 3).filter { self.store.isShowablePill($0, typedPrefix: prefix) }
                if !neighborHits.isEmpty {
                    let lpN = prefix.lowercased()
                    // Only common words or his own count as real completions; names he never typed ("oswald") do not.
                    let hasExact = primaryWords.contains { $0.lowercased().hasPrefix(lpN) && $0.lowercased() != lpN && self.store.isShowablePill($0, typedPrefix: "") && self.store.isStrongWord($0) }
                    // 2 letters that start common words ("bi" -> big, bill, bit): no correction at all.
                    if hasExact && prefix.count == 2 { neighborHits = [] }
                }
                if !neighborHits.isEmpty {
                    let lpN = prefix.lowercased()
                    let hasExact = primaryWords.contains { $0.lowercased().hasPrefix(lpN) && $0.lowercased() != lpN && self.store.isShowablePill($0, typedPrefix: "") && self.store.isStrongWord($0) }
                    var seenN = Set<String>()
                    primaryWords = hasExact ? self.deduplicate(primaryWords + neighborHits)
                                            : (neighborHits + primaryWords).filter { seenN.insert($0.lowercased()).inserted }
                }
            }
            var wordMatches = self.rankWordsForSentence(primaryWords, sentence: ctxSentence, prefix: prefix)

            // Round 10: what he usually writes after these words (his sentences, 3/2/1 words of context) goes first.
            do {
                let lp = prefix.lowercased()
                let ctxWords = self.store.contextNextWordsScored(ctxSentence)
                    .filter { lp.isEmpty || ($0.word.lowercased().hasPrefix(lp) && $0.word.lowercased() != lp) }
                    .filter { $0.strong || !lp.isEmpty }
                    .prefix(lp.isEmpty ? 2 : 2).map { $0.word }
                if !ctxWords.isEmpty { wordMatches = self.deduplicate(ctxWords + wordMatches) }
            }
            // 1.2: topic words he typed in the last 3 days (any app) come first when completing a prefix.
            let topic = self.store.recentTopic(prefix: prefix, previousWord: effectivePrevWord)
            if !topic.words.isEmpty {
                let at = min(1, wordMatches.count)   // the top pick stays; his recent topic word comes right after it
                wordMatches = self.deduplicate(Array(wordMatches.prefix(at)) + topic.words + Array(wordMatches.dropFirst(at)))
            }
            // 1.3: after a form of "be", a verb in -ing is likely ("I hope you are con" -> "continuing").
            if let pw = effectivePrevWord?.lowercased(), PersonalHistoryStore.beForms.contains(pw), prefix.count >= 3,
               !wordMatches.prefix(3).contains(where: { $0.lowercased().hasSuffix("ing") }) {
                let lp = prefix.lowercased()
                // Prefer the -ing form of a word already offered ("continue" -> "continuing"), else the commonest -ing completion.
                func ingForm(_ w: String) -> String? {
                    let l = w.lowercased(); guard l.count >= 3, !l.hasSuffix("ing") else { return nil }
                    var cands = [l + "ing"]
                    if l.hasSuffix("e"), !l.hasSuffix("ee") { cands.insert(String(l.dropLast()) + "ing", at: 0) }
                    if let last = l.last, !"aeiouwxy".contains(last) { cands.append(l + String(last) + "ing") }
                    return cands.first { $0.hasPrefix(lp) && TypoCorrector.shared.rank(of: $0) != nil }
                }
                let derived = wordMatches.prefix(8).lazy.compactMap { ingForm($0) }.first
                if let ing = derived ?? TypoCorrector.shared.topCompletions(lp, limit: 40).first(where: { $0.hasSuffix("ing") && $0.count >= lp.count + 3 }) {
                    let at = PersonalHistoryStore.ingSlot(wordMatches)
                    wordMatches = self.deduplicate(Array(wordMatches.prefix(at)) + [ing] + Array(wordMatches.dropFirst(at)))
                }
            }
            // 1.3: no slip he typed once or twice ("coing", "convertign").
            if !prefix.isEmpty { wordMatches = wordMatches.filter { !self.store.isLearnedSlip($0) } }
            wordMatches = self.store.numberAgreeHis(wordMatches, context: ctxSentence, prefix: prefix)
            // Phrases must fit the sentence: none while a word is half typed (no "The pills still
            // don't show up..." after "th"), and after a space only short ones led by a top word.
            let prevTokenForPhrases = ctxSentence.split(separator: " ").last.map(String.init) ?? ""
            let hasConvSignal = !previousContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || incoming != nil
            let rawHistory = self.store.sentenceMatches(startingWith: ctxSentence, conversationContext: convContext, limit: 8)
                .map { self.clipLine($0) }.filter { !$0.isEmpty }
            var rawSentenceMatches = self.store.relevantPhrases(
                rawHistory,
                sentence: sentence, hasTrailingSpace: sentence.hasSuffix(" "), prefix: prefix,
                previousWord: prefix.isEmpty ? prevTokenForPhrases : "", topWords: Array(wordMatches.prefix(6)),
                hasConversation: hasConvSignal, maxWords: 6, limit: 2, contextText: convContext)
            // Never empty: something is better than nothing. Guess words and a phrase when the gates drop everything.
            let atStartNow = trimmed.isEmpty
            let guessPrev = prefix.isEmpty ? prevTokenForPhrases : (ctxSentence.split(separator: " ").dropLast().last.map(String.init) ?? "")
            let lpx = prefix.lowercased()
            // No words shorter than what he already typed that don't continue it ("be" for "beca").
            // v1.24: an extra-letter typo's correction can be shorter than what was typed ("untill" -> "until",
            // "usefull" -> "useful"); keep that correction instead of dropping it as a shorter word.
            let typoFixLower = typoFix?.lowercased()
            let wordPills0 = self.store.guessWords(prefix: prefix, previousWord: guessPrev, atStart: atStartNow, have: Array(wordMatches.prefix(6)), count: 6)
                .filter { w in lpx.count < 3 || w.lowercased().hasPrefix(lpx) || w.count >= lpx.count || w.lowercased() == typoFixLower }
            var wordPills = self.store.preferExtensionOverEcho(wordPills0, prefix: prefix, previousWord: guessPrev)
            wordPills = self.store.preferCommonPrefixOrder(wordPills, prefix: prefix)
            wordPills = self.store.refineWordRow(wordPills, prefix: prefix, sentence: ctxSentence)
            wordPills = self.store.withLiteralAndPossessives(wordPills, prefix: prefix)
            // 1.5: place the neighbour-key correction last, after every reranking: first when nothing completes the
            // typed letters exactly, otherwise third (exact-prefix matches keep their place).
            if let top = neighborHits.first {
                let hasExact = wordPills.contains { $0.lowercased().hasPrefix(lpx) && $0.lowercased() != lpx && self.store.isStrongWord($0) }
                wordPills.removeAll { $0.caseInsensitiveCompare(top) == .orderedSame }
                // Exact completions exist ("cont" -> continuing): the correction goes after the top 3, never displacing them.
                let litOff = (wordPills.first == prefix && !prefix.isEmpty) ? 1 : 0   // keep the literal typed text first
                if hasExact { wordPills.insert(top, at: min(3 + litOff, wordPills.count)) } else { wordPills.insert(top, at: min(litOff, wordPills.count)) }
            }
            // Round 9: phrases built from the top word pills (his own sentences stay first).
            let recalledNow = self.store.recalledSentence(startingWith: sentence).map { [$0] } ?? []
            do {
                let jctx = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
                rawSentenceMatches = rawSentenceMatches.filter { self.store.phraseIsNatural($0) && self.store.junctionNatural(context: jctx, phrase: $0) }
            }
            let extPhrases = self.store.extendWordsToPhrases(words: Array(wordPills.filter { $0.lowercased() != lpx }.prefix(3)), prefix: prefix,
                                                             exclude: rawSentenceMatches + recalledNow, limit: 3, context: ctxSentence)
            if rawSentenceMatches.isEmpty, extPhrases.isEmpty,
               let g = self.store.guessPhrase(candidates: rawHistory, sentence: sentence, hasTrailingSpace: sentence.hasSuffix(" "),
                                              prefix: prefix, previousWord: prefix.isEmpty ? prevTokenForPhrases : "", topWords: wordPills) {
                rawSentenceMatches = [g]
            }
            // Full-sentence recall comes first and is shown verbatim.
            let recalled = self.store.recalledSentence(startingWith: sentence).map { [$0] } ?? []
            // 1.8: keep literal + completions + 's forms for the chevron panel (was top-3 only).
            var wordsFinal = Array(wordPills.prefix(prefix.isEmpty ? 3 : 8))
            // De-duplicate after casing ("quickly" must not appear twice).
            do { var seenW = Set<String>(); wordsFinal = wordsFinal.filter { seenW.insert($0.lowercased().replacingOccurrences(of: "’", with: "'")).inserted } }

            var phraseCands = Array(rawSentenceMatches.prefix(2)) + extPhrases
            do {   // every phrase (also guessed ones) must join the typed text naturally
                let jctx2 = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
                let joined = phraseCands.filter { self.store.junctionNatural(context: jctx2, phrase: $0, relaxed: true) }
                if !joined.isEmpty || extPhrases.isEmpty { phraseCands = joined }
            }
            // A phrase that is just the start of another one ("a few" next to "a few minutes") is dropped.
            func normP(_ x: String) -> String { x.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces)) }
            phraseCands = topic.phrases + phraseCands   // what he just wrote about ("the Play store"), after the join filter
            // No phrase pill stops on a dangling function word ("much and") unless it ends with punctuation.
            let dangling: Set<String> = ["and", "or", "but", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "by", "from", "as", "if", "that", "than", "because", "so", "is", "are", "was", "were", "am", "my", "your", "our", "their", "his", "her", "its", "where", "when", "which", "who", "what", "not", "than", "will", "would", "can", "could", "should", "must", "i", "we", "they", "he", "she"]
            phraseCands = phraseCands.filter { p in
                guard let lc = p.last, lc.isLetter || lc.isNumber, let l = p.split(separator: " ").last else { return true }
                let toks = p.split(separator: " ").map { $0.lowercased() }
                // 1.5: "because I" / "so we" read naturally (same as iPhone and Android).
                if toks.count == 2, ["because", "so", "if", "when", "but", "and"].contains(toks[0]), ["i", "we", "they", "he", "she"].contains(toks[1]) { return true }
                return !dangling.contains(l.lowercased())
            }
            do { var seenN = Set<String>(); phraseCands = phraseCands.filter { seenN.insert(normP($0)).inserted } }
            phraseCands = phraseCands.filter { p in !phraseCands.contains { q in normP(q).count > normP(p).count && normP(q).hasPrefix(normP(p) + " ") } }
            do { let fctx = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count)); phraseCands = phraseCands.filter { self.store.ownFragmentOK(context: fctx, phrase: $0) } }
            var phraseList: [String] = Array(phraseCands.prefix(5))
            // Keep the bar full: a 4th word when there are fewer than 2 phrases.
            if phraseList.count < 3, wordPills.count > wordsFinal.count {
                // Keep literal (offset 0) plus at least 3 completions when a prefix is typed.
                let minWordOffsets = lpx.isEmpty ? 3 : 4
                var seenW = Set<String>(); wordsFinal = Array(wordPills.prefix(max(minWordOffsets, 6 - phraseList.count))).enumerated().filter { $0.offset < minWordOffsets || lpx.isEmpty || $0.element.lowercased().hasPrefix(lpx) || (neighborHits.first?.caseInsensitiveCompare($0.element) == .orderedSame) }.map { $0.element }.filter { seenW.insert($0.lowercased()).inserted }
            }
            do {
                let actx = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
                let al = self.store.alignPhrases(words: wordsFinal, phrases: phraseList, prefix: prefix, context: actx, recalled: recalled)
                wordsFinal = al.words; phraseList = Array(al.phrases.prefix(5))
            }
            wordsFinal = self.store.withLiteralAndPossessives(wordsFinal, prefix: prefix)   // keep literal/'s after align
            if !prefix.isEmpty { wordsFinal = self.store.moreCompletions(wordsFinal, prefix: prefix) }
            if !prefix.isEmpty { wordsFinal = self.store.preferCommonPrefixOrder(wordsFinal, prefix: prefix) }
        if !prefix.isEmpty { let before = String(ctxSentence.dropLast(prefix.count)); let atStart = before.trimmingCharacters(in: .whitespaces).isEmpty || ".!?".contains(before.last ?? " "); wordsFinal = PersonalHistoryStore.pinContextPick(wordsFinal, prefix: prefix, context: convContext, atStart: atStart) }
            let endsPunct = ctxSentence.last.map { ",.;:!?".contains($0) } ?? false
            let confNow: [String] = (prefix.isEmpty || endsPunct) ? PersonalHistoryStore.confirmationContinuations(sentence: ctxSentence) : []
            if !confNow.isEmpty {
                var seenC = Set<String>()
                phraseList = Array((confNow + phraseList).filter { seenC.insert($0.lowercased()).inserted }.prefix(5))
            }
            if !replyNow.isEmpty {
                var seenR = Set<String>()
                phraseList = Array((replyNow + phraseList).filter { seenR.insert($0.lowercased()).inserted }.prefix(3))
            }
            let completionContext = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
            // 1.5: mid-word the Mac bar is one row of 6; keep room for the phrases that extend the top words
            // (words came first and filled all 6 slots, so the phrases never showed).
            // 1.8: with a typed prefix keep literal + 3 completions even when phrases fill the row.
            let minWords = prefix.isEmpty ? 3 : 4
            wordsFinal = self.store.numberAgreeHis(wordsFinal, context: ctxSentence, prefix: prefix)
            let midWords: [String] = phraseList.isEmpty ? wordsFinal
                : Array(wordsFinal.prefix(max(minWords, 6 - recalled.count - min(2, phraseList.count))))
            let immediateList = recalled + (prefix.isEmpty
                ? (phraseList + wordsFinal)
                : (midWords + phraseList + Array(wordsFinal.dropFirst(midWords.count))))
            var immediate = self.showable(immediateList, recalled: recalled + replyNow + confNow, prefix: prefix, context: completionContext)
        // v1.59: pin LAST on the final row.
        if !prefix.isEmpty { let beforePrefix = String(ctxSentence.dropLast(prefix.count)); let atStart = beforePrefix.trimmingCharacters(in: .whitespaces).isEmpty || ".!?".contains(beforePrefix.trimmingCharacters(in: .whitespaces).last ?? " "); immediate = PersonalHistoryStore.pinContextPick(immediate, prefix: prefix, context: convContext, atStart: atStart) }
            if !immediate.isEmpty {
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    completion(immediate)
                }
            }

            // 1.10: optional LLM endpoint (local llama-server/Ollama or a server). The bar above is already shown;
            // a later answer only adds a phrase. Never for secure fields; nothing is logged or learned.
            #if os(macOS)
            let secureNow = IsSecureEventInputEnabled()
            #else
            let secureNow = RemoteLLM.inSecureField
            #endif
            #if canImport(FoundationModels) && os(macOS)
            // v1.13: also ask while a word is partly typed. v1.12 skipped the model then, and a full
            // row of rule phrases hid the one model phrase that did come back.
            let confirmPending = !PersonalHistoryStore.confirmationContinuations(sentence: ctxSentence).isEmpty
            let askModel = !secureNow && (prefix.isEmpty || sentence.count >= 4) && (trimmed.count >= 3 || (trimmed.isEmpty && incoming != nil) || confirmPending || (!prefix.isEmpty && sentence.count >= 4))
            if #available(macOS 26.0, *), askModel, !(RemoteLLM.shared.isEnabled && trimmed.isEmpty && incoming != nil) {
                let basePhrases = phraseList, baseWords = wordsFinal, baseRecalled = recalled, baseReply = replyNow
                let snap = ctxSentence
                let snapPrefix = prefix
                let phraseCtx = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
                Task.detached(priority: .userInitiated) { [weak self] in
                    guard let self, !token.isCancelled else { return }
                    var llm = await Self.foundationContinuations(sentence: snap, incoming: incoming, prefix: snapPrefix)
                    guard !token.isCancelled, !llm.isEmpty else { return }
                    if trimmed.isEmpty, let msg = incoming {
                        llm = llm.compactMap { PersonalHistoryStore.cleanModelReply($0, to: msg) }
                    }
                    // v1.14: validate on-device model continuations with llmPhraseIsValid (no tiny collocation table gate)
                    // and lead the phrase row with 1-2 valid model continuations behind recalled/reply/confirmations.
                    let expandedLLM: [String] = llm.compactMap { rawLine in
                        let line = self.store.normalizeMidSentenceCasing(context: phraseCtx, phrase: rawLine)
                        if self.store.llmPhraseIsValid(context: phraseCtx, phrase: line, prefix: snapPrefix) { return line }
                        if let exp = self.store.expandSingleWordLLM(line, context: phraseCtx, prefix: snapPrefix) {
                            return self.store.normalizeMidSentenceCasing(context: phraseCtx, phrase: exp)
                        }
                        return nil
                    }
                    let conf = PersonalHistoryStore.confirmationContinuations(sentence: snap.hasSuffix(" ") ? snap : snap + " ")
                    let priorityRules = basePhrases.filter { p in
                        conf.contains { $0.caseInsensitiveCompare(p) == .orderedSame }
                            || baseRecalled.contains(p) || baseReply.contains(p)
                    }
                    let otherRules = basePhrases.filter { p in
                        !priorityRules.contains(p) && self.store.phraseContinuesContext(context: phraseCtx, phrase: p, trustLead: true)
                    }
                    guard !expandedLLM.isEmpty || (priorityRules.count + otherRules.count) != basePhrases.count else { return }
                    let ph = PersonalHistoryStore.dedupeNearDuplicatePhrases(priorityRules + Array(expandedLLM.prefix(2)) + otherRules, limit: 3)
                    guard !ph.isEmpty else { return }
                    let final = self.showable(baseRecalled + ph + baseWords, recalled: baseRecalled + baseReply + Array(expandedLLM.prefix(3)), prefix: snapPrefix, context: phraseCtx)
                    DispatchQueue.main.async {
                        guard !token.isCancelled else { return }
                        completion(final)
                    }
                }
            }
            #endif
            if !secureNow, RemoteLLM.shared.isEnabled, prefix.isEmpty, trimmed.count >= 3 || (trimmed.isEmpty && incoming != nil) {
                let basePhrases = phraseList, baseWords = wordsFinal, baseRecalled = recalled
                let mine = previousContext.components(separatedBy: "\n").filter { !$0.isEmpty }.map { "Me: " + $0 }.joined(separator: "\n")
                let cloudContext = [mine, incoming.map { "Them: " + $0 } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
                RemoteLLM.shared.suggest(sentence: ctxSentence, incoming: cloudContext) { [weak self] llm in
                    guard let self, !token.isCancelled, !llm.isEmpty else { return }
                    guard self.buildEnvironmentContext(forceWindowRefresh: true) == envContext, self.e2eIncomingHook() == incomingHook else { return }
                    let phraseCtx = prefix.isEmpty ? ctxSentence : String(ctxSentence.dropLast(prefix.count))
                    let ok = trimmed.isEmpty ? llm.compactMap { PersonalHistoryStore.cleanModelReply($0, to: incoming ?? "") } : llm.filter {
                        self.store.phraseContinuesContext(context: phraseCtx, phrase: $0, trustLead: false)
                            && self.store.isShowablePill($0, typedPrefix: prefix)
                    }
                    guard !ok.isEmpty, !trimmed.isEmpty || ok.count >= 3 else { return }
                    var seenL = Set<String>()
                    let conf = PersonalHistoryStore.confirmationContinuations(sentence: ctxSentence.hasSuffix(" ") ? ctxSentence : ctxSentence + " ")
                    let rulesOK = basePhrases.filter { p in
                        conf.contains { $0.caseInsensitiveCompare(p) == .orderedSame }
                            || self.store.phraseContinuesContext(context: phraseCtx, phrase: p, trustLead: true)
                    }
                    let ph = Array(((trimmed.isEmpty ? ok : rulesOK) + (trimmed.isEmpty ? rulesOK : Array(ok.prefix(1)))).filter { seenL.insert($0.lowercased()).inserted }.prefix(3))
                    let final = self.showable(baseRecalled + ph + baseWords, recalled: baseRecalled + replyNow + Array(ok.prefix(3)), prefix: prefix, context: phraseCtx)
                    DispatchQueue.main.async {
                        guard !token.isCancelled else { return }
                        completion(final)
                    }
                }
            }

            #if canImport(llama) && !targetEnvironment(simulator)
            let hasConversationSignal = !previousContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || incoming != nil
            guard trimmed.count >= 4 || (trimmed.isEmpty && (hasConversationSignal || incoming != nil)) else { return }
            let llmStart = Date()
            let continuations = self.generateContinuations(
                for: ctxSentence,
                previousContext: incoming.map { [previousContext, "Latest message from the other person: " + $0].filter { !$0.isEmpty }.joined(separator: "\n") } ?? previousContext,
                count: 2,
                isCancelled: { token.isCancelled }
            )
            if !continuations.isEmpty, !token.isCancelled {
                // Relevance gate: keep an LLM continuation only when it agrees with the word model
                // (its first word is one of the top next-word candidates, or it completes the word
                // being typed). Generic filler like "writing notes" after "I love" is dropped.
                let agreeWords = Set(wordMatches.prefix(6).map { $0.lowercased() })
                let typedTarget = (typoFix ?? prefix).lowercased()
                let gatedContinuations = continuations.filter { cont in
                    let firstWord = cont.trimmingCharacters(in: .whitespaces)
                        .split(separator: " ").first.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
                    guard !firstWord.isEmpty else { return false }
                    if prefix.isEmpty { return agreeWords.contains(firstWord) }
                    if cont.hasPrefix(" ") { return self.store.isValidWord(prefix) }
                    let merged = (prefix + firstWord).lowercased()
                    return merged.hasPrefix(typedTarget) || firstWord.hasPrefix(typedTarget)
                }
                let llmCompletions: [String] = gatedContinuations.compactMap { cont in
                    let contTrimmed = cont.trimmingCharacters(in: .whitespaces)
                    var text = (!prefix.isEmpty && !cont.hasPrefix(" "))
                        ? self.clipLine(prefix + contTrimmed)
                        : self.clipLine(contTrimmed)
                    if !prefix.isEmpty && !text.contains(" ") && text.count <= prefix.count + 2 {
                        text = ""
                    }
                    return text.isEmpty ? nil : text
                }
                // Word slots come from the word model only; an empty slot is better than a model guess.
                let wordSuggestions = wordsFinal
                // Model output gets the same relevance rules: mid-word only single-word completions,
                // after a space only short phrases led by a top word.
                let gatedLLM: [String] = self.store.relevantPhrases(
                    llmCompletions, sentence: sentence, hasTrailingSpace: sentence.hasSuffix(" "),
                    prefix: prefix, previousWord: prevTokenForPhrases, topWords: Array(wordMatches.prefix(6)),
                    hasConversation: hasConvSignal, maxWords: 5, limit: 2, contextText: convContext)
                // 1.5: same layout as the immediate bar (words first used to push the phrases out of the 6 slots).
                _ = wordSuggestions
                // 1.7: on an empty field the model's reply to the latest message leads, when it reads like a real reply.
                var llmReplies: [String] = []
                if trimmed.isEmpty, let msg = incoming {
                    llmReplies = continuations.compactMap { PersonalHistoryStore.cleanModelReply($0, to: msg) }
                    engineLogger.info("REPLY llm ms=\(Int(Date().timeIntervalSince(llmStart) * 1000), privacy: .public) n=\(continuations.count, privacy: .public) ok=\(llmReplies.count, privacy: .public)")
                }
                var finalList = immediateList + gatedLLM
                if let lr = llmReplies.first {
                    var seenF = Set<String>()
                    let ph = Array(([lr] + phraseList).filter { seenF.insert($0.lowercased()).inserted }.prefix(3))
                    finalList = recalled + ph + wordsFinal + gatedLLM
                }
                var final = self.showable(finalList, recalled: recalled + replyNow + llmReplies.prefix(1), prefix: prefix, context: completionContext)
        // v1.59: pin LAST on the final row.
        if !prefix.isEmpty { let beforePrefix = String(ctxSentence.dropLast(prefix.count)); let atStart = beforePrefix.trimmingCharacters(in: .whitespaces).isEmpty || ".!?".contains(beforePrefix.trimmingCharacters(in: .whitespaces).last ?? " "); final = PersonalHistoryStore.pinContextPick(final, prefix: prefix, context: convContext, atStart: atStart) }
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    completion(final)
                }
            }
            #endif
        }
        pendingWorkItem = workItem
        let debounceMs = Double(ProcessInfo.processInfo.environment["AIKEYBOARD_DEBOUNCE_MS"] ?? "") ?? 220
        inferenceQueue.asyncAfter(deadline: .now() + debounceMs / 1000, execute: workItem)
    }

    private func clipLine(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 64 else { return trimmed }
        let clipped = String(trimmed.prefix(64))
        if let lastSpace = clipped.lastIndex(of: " "), lastSpace > clipped.startIndex {
            return String(clipped[..<lastSpace])
        }
        return clipped
    }


    private func rankWordsForSentence(_ candidates: [String], sentence: String, prefix: String) -> [String] {
        guard candidates.count > 1 else { return candidates }
        let lowerPrefix = prefix.lowercased()
        let beforePrefix: String = {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lowerPrefix.isEmpty, trimmed.lowercased().hasSuffix(lowerPrefix) {
                return String(trimmed.dropLast(lowerPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return trimmed
        }()
        let prevTokens = beforePrefix.lowercased()
            .split { $0.isWhitespace }
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))) }
            .filter { !$0.isEmpty }
        let prev1 = prevTokens.last ?? ""
        let prev2 = prevTokens.count >= 2 ? prevTokens[prevTokens.count - 2] : ""
        let whSet: Set<String> = ["how", "where", "what", "who", "why", "when"]

        let haveSet: Set<String> = ["have", "has", "had", "haven't", "hasn't", "hadn't", "i've", "you've", "we've", "they've"]
        let beSet: Set<String> = ["am", "is", "are", "was", "were", "be", "been", "being", "i'm", "you're", "we're", "they're", "he's", "she's", "it's"]
        let modalBaseSet: Set<String> = ["to", "will", "would", "can", "could", "shall", "should", "may", "might", "must", "don't", "doesn't", "didn't", "won't", "can't", "couldn't", "wouldn't", "shouldn't"]
        let detSet: Set<String> = ["the", "a", "an", "this", "that", "these", "those", "my", "your", "his", "her", "its", "our", "their", "some", "any", "no", "every"]
        let irregularParticiples: Set<String> = ["been", "done", "gone", "seen", "taken", "given", "made", "known", "written", "spoken", "broken", "chosen", "forgotten", "gotten", "bought", "brought", "caught", "taught", "thought", "found", "heard", "kept", "left", "lost", "met", "paid", "put", "read", "run", "said", "sent", "set", "shown", "shut", "slept", "sold", "spent", "stood", "told", "understood", "won", "worn"]

        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        let scored = candidates.enumerated().map { (idx, word) -> (String, Int, Int) in
            let w = word.lowercased()
            var score = max(0, 30 - idx * 3)

            if !lowerPrefix.isEmpty && w == lowerPrefix {
                score += 24
            }

            let probe = beforePrefix.isEmpty ? word : "\(beforePrefix) \(word)"
            tagger.string = probe
            let lastRange = probe.range(of: word, options: .backwards)
            let tag = lastRange.flatMap { tagger.tag(at: $0.lowerBound, unit: .word, scheme: .lexicalClass).0 }

            if haveSet.contains(prev1) {
                if w.hasSuffix("ed") || irregularParticiples.contains(w) || w == "been" {
                    score += 35
                } else if tag == .verb && !w.hasSuffix("ing") {
                    score -= 18
                }
            } else if beSet.contains(prev1) && !whSet.contains(prev2) {
                if w.hasSuffix("ing") || w.hasSuffix("ed") || irregularParticiples.contains(w) || tag == .adjective {
                    score += 22
                }
            } else if modalBaseSet.contains(prev1) {
                if tag == .verb && !w.hasSuffix("ed") && !w.hasSuffix("ing") && !w.hasSuffix("s") {
                    score += 25
                } else if w.hasSuffix("ed") || w.hasSuffix("ing") {
                    score -= 18
                }
            } else if detSet.contains(prev1) {
                if tag == .noun || tag == .adjective {
                    score += 20
                } else if tag == .verb {
                    score -= 15
                }
            }
            return (word, score, idx)
        }

        return scored.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return a.2 < b.2
        }.map { $0.0 }
    }

    private func deduplicate(_ items: [String]) -> [String] {
        var seen = Set<String>()
        // 1.10: a brand form ("iPhone") is its own pill next to the literal "iphone".
        return items.filter { x in
            let l = x.lowercased().replacingOccurrences(of: "’", with: "'")
            return seen.insert(PersonalHistoryStore.brandCasing[l] == x ? x : l).inserted
        }
    }

    #if canImport(llama) && !targetEnvironment(simulator)
    private func generateContinuations(
        for sentence: String,
        previousContext: String,
        count: Int = 3,
        isCancelled: () -> Bool
    ) -> [String] {
        guard !appIsBackgrounded(), !isCancelled(), let ctx, let vocab else { return [] }

        let envLine = buildEnvironmentContext() ?? ""
        let cleanPrev = previousContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullContext = [cleanPrev, envLine].filter { !$0.isEmpty }.joined(separator: "\n")

        let topicMatches = store.sentenceMatches(startingWith: "", conversationContext: fullContext, limit: 4)
        let recentSnippets = store.recentStyleSnippets(limit: 2)
        let styleExamples = deduplicate(topicMatches + recentSnippets)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .prefix(5)

        let personaDesc: String
        switch PersonalHistoryStore.effectivePersona(for: fullContext) {
        case .tech:
            personaDesc = "technical software engineering"
        case .business:
            personaDesc = "concise professional business"
        case .casual:
            personaDesc = "warm casual friendly chat"
        case .auto:
            personaDesc = "natural personal everyday messaging"
        }

        let cleanSentence = sentence.trimmingCharacters(in: .whitespaces)
        let examplesBlock = styleExamples.isEmpty ? "" : "\nUser's past phrasing examples:\n" + styleExamples.map { "- \($0)" }.joined(separator: "\n")

        let prompt: String
        if cleanSentence.isEmpty {
            let systemMsg = "You are the user's personal keyboard autocomplete (\(personaDesc)). Suggest ONE short, natural next reply (1 sentence, max 18 words) that matches the user's style and directly answers the latest message in Context. Output ONLY the reply text, no quotes or explanations.\(examplesBlock)"
            let userMsg = "Context:\n\(fullContext)\n\nWrite the user's next reply:"
            prompt = "<|im_start|>system\n\(systemMsg)<|im_end|>\n<|im_start|>user\n\(userMsg)<|im_end|>\n<|im_start|>assistant\n"
        } else {
            let trailingSpace = sentence.hasSuffix(" ") ? " " : ""
            let systemMsg = "You are a text autocomplete engine writing as the user (\(personaDesc)). Continue the user's unfinished message naturally in first person. Never reply as an AI assistant, never answer the message, and never offer help.\(examplesBlock)"
            let userMsg = fullContext.isEmpty
                ? "Continue the user's text seamlessly:"
                : "Context:\n\(fullContext)\n\nContinue the user's text seamlessly:"
            prompt = "<|im_start|>system\n\(systemMsg)<|im_end|>\n<|im_start|>user\n\(userMsg)<|im_end|>\n<|im_start|>assistant\n\(cleanSentence)\(trailingSpace)"
        }
        let tokens = tokenize(text: prompt, vocab: vocab)
        guard !tokens.isEmpty, tokens.count < 960 else { return [] }

        let configs: [(temp: Float, seed: UInt32)] = [(0.15, 42), (0.50, 137), (0.80, 256)]
        var results: [String] = []
        var seen = Set<String>()

        for (passIdx, cfg) in configs.prefix(count).enumerated() {
            if appIsBackgrounded() || isCancelled() { break }
            llama_memory_clear(llama_get_memory(ctx), true)

            guard let batch = llama_batch_ext_init(ctx) else { break }
            defer { llama_batch_ext_free(batch) }

            var promptOk = true
            for (i, tok) in tokens.enumerated() {
                let idx = llama_batch_ext_add_token(batch, 0, tok)
                guard idx >= 0 else { promptOk = false; break }
                var pos: llama_pos = Int32(i)
                llama_batch_ext_set_pos(batch, idx, &pos)
                llama_batch_ext_set_output_logits(batch, idx, i == tokens.count - 1)
            }
            if !promptOk || appIsBackgrounded() || isCancelled() { break }
            if llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 { break }

            let sparams = llama_sampler_chain_default_params()
            guard let sampler = llama_sampler_chain_init(sparams) else { break }
            defer { llama_sampler_free(sampler) }

            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(16))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(cfg.temp))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(cfg.seed + UInt32(passIdx)))

            var output = ""
            let maxTokens = cleanSentence.isEmpty ? 40 : 14 // replies need room for a complete sentence; continuations stay short

            for step in 0..<maxTokens {
                if appIsBackgrounded() || isCancelled() { break }

                let nextToken = llama_sampler_sample(sampler, ctx, -1)
                if llama_vocab_is_eog(vocab, nextToken) { break }

                let piece = tokenToString(token: nextToken, vocab: vocab)
                if piece.contains("<|") || piece.contains("|>") { break }
                if piece.contains("\n") {
                    if output.isEmpty { continue }
                    break
                }
                output += piece

                if piece.contains(".") || piece.contains("!") || piece.contains("?") {
                    break
                }

                llama_batch_ext_clear(batch)
                let stepIdx = llama_batch_ext_add_token(batch, 0, nextToken)
                guard stepIdx >= 0 else { break }
                var pos: llama_pos = Int32(tokens.count + step)
                llama_batch_ext_set_pos(batch, stepIdx, &pos)
                llama_batch_ext_set_output_logits(batch, stepIdx, true)
                if appIsBackgrounded() || isCancelled() { break }
                if llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 { break }
            }

            var cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"") && cleaned.count >= 2 {
                cleaned = String(cleaned.dropFirst().dropLast())
            }
            if !cleanSentence.isEmpty && cleaned.lowercased().hasPrefix(cleanSentence.lowercased()) {
                cleaned = String(cleaned.dropFirst(cleanSentence.count)).trimmingCharacters(in: .whitespaces)
            }
            if cleaned.isEmpty || cleaned.contains("<|") || cleaned.contains("```") { continue }
            if cleanSentence.allSatisfy(\.isASCII) && !cleaned.allSatisfy(\.isASCII) { continue }
            if seen.insert(cleaned.lowercased()).inserted {
                results.append(cleaned)
            }
        }
        return results
    }

    private func tokenize(text: String, vocab: OpaquePointer) -> [llama_token] {
        let utf8Count = text.utf8.count
        let maxTokens = utf8Count + 8
        var tokens = [llama_token](repeating: 0, count: maxTokens)
        let count = llama_tokenize(vocab, text, Int32(utf8Count), &tokens, Int32(maxTokens), true, false)
        guard count > 0 else { return [] }
        return Array(tokens.prefix(Int(count)))
    }

    private func tokenToString(token: llama_token, vocab: OpaquePointer) -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        let len = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        guard len > 0 else { return "" }
        return String(decoding: buffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    #endif

    /// 1.7 e2e only: while the test sandbox flag exists, a sample incoming chat message from e2e_incoming.txt.
    private func e2eIncomingHook() -> String {
        if let v = ProcessInfo.processInfo.environment["AIKEYBOARD_TEST_INCOMING"], !v.isEmpty { return "Visible: " + v }   // offline replay only
        guard ProcessInfo.processInfo.environment["HPDB"] == nil,
              let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return "" }
        let dir = appSupport.appendingPathComponent("TemkarKeys")
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("e2e_sandbox.on").path),
              let t = try? String(contentsOf: dir.appendingPathComponent("e2e_incoming.txt"), encoding: .utf8) else { return "" }
        let m = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "" : "Visible: " + m
    }

    private func buildEnvironmentContext(forceWindowRefresh: Bool = false) -> String? {
        var parts: [String] = []
        if ProcessInfo.processInfo.environment["HPDB"] == nil,
           let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let ctxURL = appSupport.appendingPathComponent("TemkarKeys/context.txt")
            if let custom = try? String(contentsOf: ctxURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !custom.isEmpty {
                parts.append(String(custom.prefix(320)))
            }
        }
        if parts.isEmpty {
            let tz = TimeZone.current.identifier.replacingOccurrences(of: "_", with: " ")
            parts.append("Timezone: \(tz)")
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE, h:mm a"
        parts.append("Time: \(fmt.string(from: Date()))")
        #if os(macOS)
        let winCtx = WindowContextReader.shared.currentWindowContext(forceRefresh: forceWindowRefresh)
        if !winCtx.isEmpty {
            parts.append(winCtx)
        }
        #endif
        return "[\(parts.joined(separator: " | "))]"
    }

    /// Final pass: complete words only (no fragments or misspellings), one pill per word, his exact
    /// casing, recalled sentences untouched. Never empty.
    private func showable(_ items: [String], recalled: [String], prefix: String, context: String) -> [String] {
        let typoCompletions = store.typoPrefixFallback(prefix: prefix, existing: items)
        if !typoCompletions.isEmpty {
            return Array(typoCompletions.prefix(6)).map {
                CandidateCasing.normalize(candidate: $0, typedPrefix: prefix, context: context)
            }
        }
        let recalledCompletions = recalled.compactMap { PersonalHistoryStore.completionPhrase($0, context: context) }
        let items = items.compactMap { item -> String? in
            guard item.contains(" ") else { return item }
            return PersonalHistoryStore.completionPhrase(item, context: context)
        }
        // v1.12: recalled sentences bypassed the word filter; drop them too when they carry junk/typos.
        let kept = items.filter {
            (recalledCompletions.contains($0) || self.store.isShowablePill($0, typedPrefix: prefix))
                && !self.store.pillHasJunk($0, typedPrefix: prefix)
                && (!$0.contains(" ") || PersonalHistoryStore.numberAgreementOK(context: context, phrase: $0))
        }
        var deduped = self.deduplicate(kept.map { recalledCompletions.contains($0) || (!prefix.isEmpty && $0 == prefix) ? $0 : self.ownCase($0) }).map { self.store.tidyCasing($0) }
        #if os(macOS)
        // v1.12: Mac shows only real completed words, no literal-typed first slot (iOS/Android keep it).
        if !prefix.isEmpty {
            _ = self.store.isRealCompletedWord(prefix)
            if store.userVocabCount(prefix.lowercased()) < 3 {
                deduped.removeAll { !$0.contains(" ") && $0.caseInsensitiveCompare(prefix) == .orderedSame }
            }
        }
        #endif
        var out = Array(deduped.map { CandidateCasing.normalize(candidate: $0, typedPrefix: prefix, context: context) }.prefix(6))
        if out.isEmpty { out = self.store.guessWords(prefix: prefix, previousWord: "", atStart: prefix.isEmpty, have: [], count: 3).filter { self.store.isShowablePill($0, typedPrefix: prefix) } }
        if out.isEmpty { out = ["the", "a", "to"] }
        return out
    }

    /// A single word he has typed before keeps his exact casing (WhatsApp, Maple, emails).
    private func ownCase(_ item: String) -> String {
        guard !item.contains(" "), let d = store.casedDisplay(item) else { return item }
        return d
    }

#if canImport(FoundationModels) && os(macOS)
@available(macOS 26.0, *)
private static func foundationContinuations(sentence: String, incoming: String?, prefix: String) async -> [String] {
    guard case .available = SystemLanguageModel.default.availability else { return [] }
    let clean = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
    let style = "Style: short, direct, plain everyday English, no emoji, no assistant talk. Prefer 2-5 words."
    let low = clean.lowercased()
    let isConfirm = low.hasPrefix("yes, correct") || low.hasPrefix("yes, exactly") || low.hasPrefix("yes correct") || low.hasPrefix("yes exactly")
        || low.hasPrefix("that's what") || low.hasPrefix("thats what") || low.hasPrefix("yes,")
    let tail = clean.split(separator: " ").suffix(8).joined(separator: " ")
    let instructions: String
    let prompt: String
    if clean.isEmpty {
        instructions = "You write reply suggestions for a messaging keyboard. Given a conversation, answer the last Them: line with exactly 3 distinct short replies, with the most obvious answer first. Never invent amounts, facts, or commitments. Rules: reply in the language and terse style of the Me: lines when present (English when Me: writes English to a Thai-speaking Them:), not necessarily the language of the last incoming message; lines labeled Translator: are a translation bot, not a speaker, so use them only to understand Them: and never copy their style or treat them as the user; include a short terse option such as Ok or Yes, exactly when it fits; never invent commitments, prices, or amounts not in the conversation; sound like a real person texting, casual and warm, matching the user's tone; answer questions directly; make the 3 replies meaningfully different (for example agree, decline politely, ask a follow-up) when that fits; never invent facts, times, prices, places, or commitments that are not in the conversation — if unsure, ask a clarifying question instead; each reply is at most 10 words, usually one complete grammatically correct sentence, but a short acknowledgement like Ok or Yes, exactly is allowed; no numbering, no quotes, no labels, no explanations — one reply per line, nothing else.\u{000A}Example conversation:\u{000A}Them: Are we still meeting tomorrow?\u{000A}Replies:\u{000A}Is tomorrow still good?\u{000A}Can we choose another time?\u{000A}What time were you thinking?"
        prompt = "Conversation (Them:/Translator:/Me:): \(incoming ?? "")\nWrite 3 different short replies he could send:"
    } else if isConfirm {
        instructions = "Continue a confirmation the user is typing. " + style + " Natural continuations include that's what I meant, that's right, exactly. Output ONLY the remaining words (2-6), one option per line, do not repeat what he already typed."
        prompt = "Text so far: \(clean)\nContinue:"
    } else if prefix.isEmpty {
        instructions = "Continue the user's unfinished English sentence mid-sentence with the next 2 to 5 grammatical words. Start lowercase unless a proper noun or I. Finish a complete natural phrase; never end on a dangling article, preposition, or possessive like 'the', 'a', 'with', 'of', 'at', 'for'. Do not start a new sentence or question, and do not repeat words. Only output the next words, one option per line (up to 3 options). No quotes, no numbering, no markdown, no explanations. " + style + " Do not repeat any words from the prompt."
        prompt = (incoming.map { "Their message: \($0)\n" } ?? "") + "Continue: \"\(tail) \""
    } else {
        let beforePrefix = tail.lowercased().hasSuffix(prefix.lowercased())
            ? String(tail.dropLast(prefix.count)).trimmingCharacters(in: .whitespaces)
            : tail
        let prevW = beforePrefix.split(separator: " ").last.map(String.init)
        let hints = PersonalHistoryStore.shared.prefixMatches(prefix: prefix, previousWord: prevW, limit: 6)
            .filter { w in
                let lw = w.lowercased()
                return lw.hasPrefix(prefix.lowercased()) && lw.count > prefix.count
                    && w.allSatisfy({ $0.isLetter || $0 == "'" })
            }
            .prefix(3)
        let hintStr = hints.isEmpty ? "" : " Likely words starting with '\(prefix)': \(hints.joined(separator: ", "))."
        instructions = "Complete the unfinished word at the end of the sentence (starting with '\(prefix)') into a real English word, then add 1 to 3 more natural words. Each line must start with the full completed word (never the fragment '\(prefix)' alone). Output 3 short options, one per line. No quotes, no numbering, no markdown, no explanations. " + style
        prompt = (incoming.map { "Their message: \($0)\n" } ?? "") + "Unfinished sentence: \(beforePrefix) \(prefix)...\(hintStr)\nComplete from '\(prefix)':"
    }
    do {
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.6, maximumResponseTokens: 120))
        var lines = PersonalHistoryStore.cleanLLMLines(response.content, sentence: sentence, prefix: prefix)
        if clean.isEmpty, let msg = incoming, !msg.isEmpty {
            let cleaned = lines.compactMap { PersonalHistoryStore.cleanModelReply($0, to: msg) }
            lines = cleaned.isEmpty ? lines.filter { $0.split(separator: " ").count >= 2 } : cleaned
        }
        if isConfirm {
            let conf = PersonalHistoryStore.confirmationContinuations(sentence: clean.hasSuffix(" ") || clean.hasSuffix(",") ? clean : clean + " ")
            if !conf.isEmpty {
                var seen = Set<String>()
                lines = (conf + lines).filter { seen.insert($0.lowercased()).inserted }
            }
        }
        return Array(lines.prefix(3))
    } catch { return [] }
}
#endif
}


// MARK: - Candidate panel show/hide decision (pure, unit-tested)

/// Single source of truth for whether typing may show the candidate panel.
/// v1.48 fixed PredictorEngine for one-letter prefixes, but the Mac
/// controller still gated on prefix.count >= 2, so one typed letter in a
/// short/empty field never reached the predictor and no panel appeared.
/// Keep this logic here, in a file the CI test binaries compile, so the
/// controller path itself is covered by tests.
enum CandidatePanelDecision {
    /// One typed letter is always enough to predict completions, even with
    /// zero captured context. With no prefix (next-word prediction after a
    /// space) a short sentence still needs a minimum length.
    static func shouldPredict(prefix: String, sentence: String) -> Bool {
        !prefix.isEmpty || sentence.count >= 5
    }

    /// Show the panel whenever there is at least one candidate that adds
    /// something beyond the literal typed prefix. A literal-only list is
    /// the only non-empty case that hides the panel.
    static func shouldShow(candidates: [String], prefix: String) -> Bool {
        candidates.contains { $0.lowercased() != prefix.lowercased() }
    }

    /// One support-readable diagnostic line: version, how many candidates
    /// were computed, and whether any surrounding context was captured.
    static func diagnosticLine(version: String, candidateCount: Int, contextCaptured: Bool, prefixCount: Int, topCandidate: String = "-", pinned: Bool = false, contextScore: Double = 0) -> String {
        "TemkarKeys panel diag version=\(version) candidates=\(candidateCount) contextCaptured=\(contextCaptured ? "Y" : "N") prefixCount=\(prefixCount) topCandidate=\(topCandidate) pinned=\(pinned ? "Y" : "N") contextScore=\(String(format: "%.2f", contextScore))"
    }
}


// MARK: - Candidate casing (pure, unit-tested)

/// Rule: never change the case of already-typed letters, and never shout
/// the completion. Typed "statemen" + candidate "statemenTS" must read
/// "statements", not "statemenTS". Mid-sentence candidates are lowercase
/// unless they are "I", a known proper noun, or a brand form (WhatsApp).
enum CandidateCasing {
    static let properNouns: Set<String> = ["I", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December", "WhatsApp", "iPhone", "Mac", "Apple", "Google", "GitHub"]

    static func isSentenceStart(context: String) -> Bool {
        SentenceCapitalization.shouldCapitalize(context: context, requireSeparator: false)
    }

    static func normalize(candidate: String, typedPrefix: String, context: String) -> String {
        if !typedPrefix.isEmpty, candidate.lowercased().hasPrefix(typedPrefix.lowercased()) {
            let suffix = String(candidate.dropFirst(typedPrefix.count))
            let letters = suffix.filter { $0.isLetter }
            let shouted = !letters.isEmpty && letters.allSatisfy { $0.isUppercase }
            // Typed part verbatim; a shouted suffix is lowered. A mixed-case
            // suffix (brand, e.g. WhatsApp) is kept as offered.
            return typedPrefix + (shouted ? suffix.lowercased() : suffix)
        }
        if typedPrefix.isEmpty, !isSentenceStart(context: context), let first = candidate.first, first.isUppercase {
            let firstWord = candidate.split(separator: " ").first.map(String.init) ?? candidate
            let secondIsUpper = candidate.dropFirst().first?.isUppercase ?? false
            if properNouns.contains(firstWord) || firstWord.hasPrefix("I'") || secondIsUpper { return candidate }
            return first.lowercased() + String(candidate.dropFirst())
        }
        if typedPrefix.isEmpty {
            return SentenceCapitalization.transformed(candidate, context: context)
        }
        return candidate
    }
}

// MARK: - Sentence capitalization (pure, unit-tested; v1.66)
/// Context is text before cursor; nil = host would not reveal it
/// (Electron IMK clients: NSNotFound range, nil substring). Then
/// fallbackContext (typed by this keyboard in this field, "" fresh)
/// decides instead of silently never capitalizing. Android mirrors
/// this in SentenceCapitalization.kt.
enum SentenceCapitalization {
    static let abbreviations: Set<String> = ["dr","mr","mrs","ms","prof","sr","jr","st","vs","etc","e.g","i.e","a.m","p.m","u.s","u.k","u.s.a","approx","dept","fig","figs","no","vol","pp","ed","al","inc","ltd","co","jan","feb","mar","apr","jun","jul","aug","sep","sept","oct","nov","dec","ph.d","m.d","b.a","m.a"]
    static func isURLOrEmail(_ word: String) -> Bool {
        let w = word.lowercased()
        if w.contains("@") || w.contains("://") || w.hasPrefix("www.") { return true }
        if !w.contains(" "), let dot = w.lastIndex(of: ".") {
            let tld = w[w.index(after: dot)...]; let host = w[..<dot]
            if (2...24).contains(tld.count), tld.allSatisfy({ $0.isLetter }),
               host.contains(where: { $0.isLetter || $0.isNumber }),
               host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }) { return true }
        }
        return false
    }
    static func shouldCapitalize(context: String?, fallbackContext: String = "", isSecure: Bool = false, userSuppressed: Bool = false, requireSeparator: Bool = true) -> Bool {
        if isSecure || userSuppressed { return false }
        let ctx = context ?? fallbackContext
        if ctx.isEmpty { return true }
        let token = ctx.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        let endsSpace = ctx.last?.isWhitespace ?? false
        if !endsSpace && (token.contains("@") || token.contains("://")) { return false }
        let noTrail = ctx.reversed().drop(while: { $0 == " " || $0 == "\t" })
        if let last = noTrail.first, last == "\n" || last == "\r" { return true }
        if ctx.allSatisfy({ $0 == " " || $0 == "\t" }) { return true }
        let hadSep = ctx.last.map { $0 == " " || $0 == "\t" } ?? false
        var t = ctx.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        while let last = t.last, "\"'”’)]}>".contains(last) { t.removeLast() }
        guard let last = t.last, ".!?".contains(last) else { return false }
        if requireSeparator && !hadSep { return false }
        if last == "." {
            if t.hasSuffix("..") { return true }
            let before = t.dropLast()
            let raw = before.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“‘([{<"))
            if abbreviations.contains(cleaned.lowercased()) { return false }
            if cleaned.count == 1, cleaned.first!.isLetter { return false }
            if cleaned.last?.isNumber == true { return false }
            if cleaned.contains(".") { return false }
        }
        return true
    }
    static func transformed(_ word: String, context: String?, fallbackContext: String = "", isSecure: Bool = false, userSuppressed: Bool = false) -> String {
        if isSecure || userSuppressed || word.isEmpty { return word }
        let lower = word.lowercased()
        if lower == "i" || lower.hasPrefix("i'") {
            return isURLOrEmail(word) ? word : "I" + String(word.dropFirst())
        }
        guard shouldCapitalize(context: context, fallbackContext: fallbackContext, isSecure: isSecure, userSuppressed: userSuppressed, requireSeparator: false) else { return word }
        if isURLOrEmail(word) { return word }
        guard let first = word.first, first.isLowercase else { return word }
        if word.dropFirst().contains(where: { $0.isUppercase }) { return word }
        return first.uppercased() + String(word.dropFirst())
    }
}
