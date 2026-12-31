import Foundation
import SQLite3
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif
#if canImport(OSLog)
import OSLog
typealias StoreLogger = Logger
#else
struct StoreLogger {
    init(subsystem: String, category: String) {}
    func error(_ message: String) {}
    func info(_ message: String) {}
    func debug(_ message: String) {}
    func warning(_ message: String) {}
}
#endif

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private let storeLogger = StoreLogger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys",
    category: "SQLite"
)

final class PersonalHistoryStore: @unchecked Sendable {
    static let shared = PersonalHistoryStore()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.aikeyboard.sqlite", qos: .userInitiated)
    let databaseURL: URL

    init(databaseURL: URL? = nil) {
        if let customURL = databaseURL {
            self.databaseURL = customURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let dir = appSupport.appendingPathComponent("TemkarKeys", isDirectory: true)
            // While the Mac end-to-end test runs (flag file present), use a throwaway DB so test text is never
            // learned into his real history.
            let sandbox = FileManager.default.fileExists(atPath: dir.appendingPathComponent("e2e_sandbox.on").path)
            self.databaseURL = dir.appendingPathComponent(sandbox ? "history_e2e.sqlite" : "history.sqlite")
        }

        queue.sync { openDatabase() }
    }

        enum SecureCloudKey {
            private static let service = "com.temkarkey.cloud-ai"
            private static let account = "api-key"

            static func load() -> String? {
                #if canImport(Security)
                var query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne
                ]
                #if os(iOS)
                guard let group = Bundle.main.object(forInfoDictionaryKey: "TemkarKeysKeychainAccessGroup") as? String,
                      !group.isEmpty, !group.contains("$(") else {
                    storeLogger.error("Missing keychain access group in bundle configuration.")
                    return nil
                }
                query[kSecAttrAccessGroup as String] = group
                #endif
                var result: CFTypeRef?
                guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                      let data = result as? Data else { return nil }
                return String(data: data, encoding: .utf8)
                #else
                return nil
                #endif
            }

            @discardableResult
            static func save(_ key: String) -> Int32 {
                #if canImport(Security)
                var query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account
                ]
                #if os(iOS)
                guard let group = Bundle.main.object(forInfoDictionaryKey: "TemkarKeysKeychainAccessGroup") as? String,
                      !group.isEmpty, !group.contains("$(") else {
                    storeLogger.error("Missing keychain access group in bundle configuration.")
                    return Int32(errSecParam)
                }
                query[kSecAttrAccessGroup as String] = group
                #endif
                let data = Data(key.utf8)
                let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
                if update == errSecSuccess { return Int32(update) }
                guard update == errSecItemNotFound else { return Int32(update) }
                query[kSecValueData as String] = data
                #if os(iOS)
                query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                #endif
                return Int32(SecItemAdd(query as CFDictionary, nil))
                #else
                return -1
                #endif
            }

            @discardableResult
            static func remove() -> Int32 {
                #if canImport(Security)
                var query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account
                ]
                #if os(iOS)
                guard let group = Bundle.main.object(forInfoDictionaryKey: "TemkarKeysKeychainAccessGroup") as? String,
                      !group.isEmpty, !group.contains("$(") else {
                    storeLogger.error("Missing keychain access group in bundle configuration.")
                    return Int32(errSecParam)
                }
                query[kSecAttrAccessGroup as String] = group
                #endif
                let status = SecItemDelete(query as CFDictionary)
                return Int32(status == errSecItemNotFound ? errSecSuccess : status)
                #else
                return -1
                #endif
            }
        }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func openDatabase() {
        let dir = databaseURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
            storeLogger.error("Failed to open SQLite DB at \(self.databaseURL.path)")
            return
        }

        let setupSQL = """
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS ngrams (
            prev_word TEXT NOT NULL,
            word TEXT NOT NULL,
            count INTEGER NOT NULL DEFAULT 1,
            last_used REAL NOT NULL,
            PRIMARY KEY (prev_word, word)
        );
        CREATE INDEX IF NOT EXISTS idx_ngrams_word ON ngrams(word);
        CREATE TABLE IF NOT EXISTS style_sentences (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sentence TEXT NOT NULL UNIQUE,
            count INTEGER NOT NULL DEFAULT 1,
            last_used REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_sentences_last_used ON style_sentences(last_used DESC);
        CREATE TABLE IF NOT EXISTS user_vocab (lower TEXT PRIMARY KEY, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS user_pairs (prev TEXT NOT NULL, lower TEXT NOT NULL, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL, PRIMARY KEY (prev, lower));
        """
        sqlite3_exec(db, setupSQL, nil, nil, nil)
            sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS accepted_phrases (context_key TEXT NOT NULL, phrase TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL, PRIMARY KEY (context_key, phrase));", nil, nil, nil)
        let normalizeSQL = """
        UPDATE OR IGNORE ngrams SET word = lower(word) WHERE word != lower(word) AND word != 'I' AND lower(word) NOT LIKE 'i''%';
        DELETE FROM ngrams WHERE word != lower(word) AND word != 'I' AND lower(word) NOT LIKE 'i''%' AND EXISTS (SELECT 1 FROM ngrams n2 WHERE n2.prev_word = ngrams.prev_word AND lower(n2.word) = lower(ngrams.word) AND n2.word = lower(n2.word));
        """
        sqlite3_exec(db, normalizeSQL, nil, nil, nil)
        seedDefaultsIfEmpty()
    }

    private func seedDefaultsIfEmpty() {
        guard let db else { return }
        var countStmt: OpaquePointer?
        var rowCount: Int32 = 0
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM ngrams;", -1, &countStmt, nil) == SQLITE_OK {
            if sqlite3_step(countStmt) == SQLITE_ROW {
                rowCount = sqlite3_column_int(countStmt, 0)
            }
            sqlite3_finalize(countStmt)
        }

        let now = Date().timeIntervalSince1970 - 86400 // rank below user's own typed words
        if rowCount == 0 {
            let starterWords: [(String, String)] = [
                ("", "the"), ("", "that"), ("", "this"), ("", "there"), ("", "they"), ("", "their"),
                ("", "what"), ("", "when"), ("", "where"), ("", "which"), ("", "with"), ("", "would"),
                ("", "about"), ("", "after"), ("", "again"), ("", "already"), ("", "also"), ("", "always"),
                ("", "around"), ("", "because"), ("", "before"), ("", "being"), ("", "between"), ("", "building"),
                ("", "could"), ("", "doing"), ("", "going"), ("", "good"), ("", "great"), ("", "have"),
                ("", "having"), ("", "heading"), ("", "hello"), ("", "here"), ("", "home"), ("", "just"),
                ("", "know"), ("", "later"), ("", "like"), ("", "looking"), ("", "make"), ("", "maybe"),
                ("", "meeting"), ("", "morning"), ("", "much"), ("", "need"), ("", "never"), ("", "next"),
                ("", "night"), ("", "okay"), ("", "other"), ("", "people"), ("", "please"), ("", "probably"),
                ("", "really"), ("", "right"), ("", "should"), ("", "since"), ("", "some"), ("", "something"),
                ("", "soon"), ("", "still"), ("", "sure"), ("", "thanks"), ("", "thank"), ("", "think"),
                ("", "today"), ("", "tomorrow"), ("", "tonight"), ("", "want"), ("", "well"), ("", "will"),
                ("", "work"), ("", "working"), ("", "yeah"), ("", "yesterday"),
                ("i", "am"), ("am", "heading"), ("heading", "to"), ("going", "to"), ("want", "to"),
                ("need", "to"), ("have", "to"), ("thank", "you"), ("see", "you"), ("let", "me")
            ]

            let wordSQL = "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES (?, ?, 1, ?);"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, wordSQL, -1, &stmt, nil) == SQLITE_OK {
                for (prev, word) in starterWords {
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, prev, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(stmt, 2, word, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_double(stmt, 3, now)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
        }

        // Always ensure conversational bigrams and starter sentences are available via INSERT OR IGNORE
        let starterBigrams: [(String, String)] = [
            ("i", "am"), ("i", "will"), ("i", "think"), ("i", "need"),
            ("am", "going"), ("am", "on"), ("am", "heading"),
            ("going", "to"), ("heading", "to"), ("want", "to"), ("need", "to"), ("have", "to"),
            ("to", "the"), ("to", "be"), ("to", "see"), ("to", "get"),
            ("the", "office"), ("the", "meeting"), ("the", "details"),
            ("on", "my"), ("my", "way"), ("way", "there"), ("there", "soon"),
            ("let", "me"), ("me", "know"), ("know", "when"), ("when", "you"),
            ("you", "are"), ("are", "free"), ("are", "you"), ("how", "are"),
            ("see", "you"), ("you", "soon"), ("you", "later"),
            ("thank", "you"), ("thanks", "for"), ("for", "the"),
            ("sounds", "good"), ("good", "morning"), ("to", "me"),
            ("i'll", "be"), ("be", "there"), ("can", "you"), ("could", "you"),
            ("at", "the"), ("in", "the"), ("with", "you"), ("right", "now")
        ]
        let bigramSQL = "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES (?, ?, 1, ?);"
        var bStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, bigramSQL, -1, &bStmt, nil) == SQLITE_OK {
            for (prev, word) in starterBigrams {
                sqlite3_reset(bStmt)
                sqlite3_bind_text(bStmt, 1, prev, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(bStmt, 2, word, -1, SQLITE_TRANSIENT)
                sqlite3_bind_double(bStmt, 3, now)
                sqlite3_step(bStmt)
            }
            sqlite3_finalize(bStmt)
        }

        // Built-in example sentences (not typed by him): never offered as "his" replies.
        Self.starterSentenceSet = []
        let starterSentences = [
            "I am heading to the office now.",
            "On my way there soon.",
            "Let me know when you are free.",
            "Let me know if you need anything else.",
            "Thanks, sounds good to me!",
            "I'll check and get back to you.",
            "I'm on it, give me a few minutes.",
            "Can you share the latest status?",
            "What is the current status?",           
            "Everything looks good on my end.",
            "I'll take a look right now.",
            "Sounds like a good plan.",
            "Sorry for the delay, checking now.",
            "Could you send me the details?",
            "Thank you for the update!"
        ]
        Self.starterSentenceSet = Set(starterSentences.map { $0.lowercased() })
        Self.seededSentenceSet = Set(starterSentences)
        let sentSQL = "INSERT OR IGNORE INTO style_sentences (sentence, count, last_used) VALUES (?, 1, ?);"
        var sStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sentSQL, -1, &sStmt, nil) == SQLITE_OK {
            for s in starterSentences {
                sqlite3_reset(sStmt)
                sqlite3_bind_text(sStmt, 1, s, -1, SQLITE_TRANSIENT)
                sqlite3_bind_double(sStmt, 2, now)
                sqlite3_step(sStmt)
            }
            sqlite3_finalize(sStmt)
        }
    }

    func recordWord(_ word: String, previousWord: String = "", force: Bool = false) {
        recordToken(word, previous: previousWord)
        let trimmedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedWord.count >= 2 else { return }
        let lower = trimmedWord.lowercased()
        if Self.isRepeatedLetterMash(lower) { return }
        guard Self.commonTypoCorrections[lower] == nil else { return }
        // Never learn multi-word strings or fragments, and don't learn typos the corrector can fix.
        guard !lower.contains(where: { $0.isWhitespace }) else { return }
        if !force {
            if lower.count == 2 && !Self.validTwoLetterWords.contains(lower) && !Self.protectedWords.contains(lower) { return }
            // Round 7c: learn after a single use. Only obvious slips of very common words ("teh", "adn")
            // are skipped; a name, slang or a typo that stayed in the text is his word.
            if typoCorrection(for: lower) != nil { return }
            // Half-typed words read from editors ("th", "tha", "becau") are not words: a word that
            // isn't in the dictionary but starts a common one is a fragment, so don't learn it.
            if !Self.commonEnglishWordSet.contains(lower) && !Self.protectedWords.contains(lower) {
                let rank = TypoCorrector.shared.rank(of: lower)
                if lower.count == 3 && (rank ?? Int.max) >= 6000 { return }
                if rank == nil, let longer = TypoCorrector.shared.bestCompletionRank(lower), longer < 5000 { return }
                // v1.11: a committed token that is a typo/fragment of a common word is not learned either.
                if isLearnedFragmentOrTypo(lower) { return }
            }
        }
        let cleanWord = (lower == "i" || lower.hasPrefix("i'")) ? ("I" + lower.dropFirst()) : lower
        let rawPrev = previousWord.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPrev = Self.commonTypoCorrections[rawPrev] ?? rawPrev
        let now = Date().timeIntervalSince1970

        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = """
            INSERT INTO ngrams (prev_word, word, count, last_used)
            VALUES (?, ?, 1, ?)
            ON CONFLICT(prev_word, word) DO UPDATE SET
                count = count + 1,
                last_used = excluded.last_used;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, cleanPrev, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, cleanWord, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(stmt, 3, now)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Learn only what he typed (round 8): accepted suggested phrases are not his words.

    private let generatedLock = NSLock()
    private var generatedPhrases: [(text: String, at: TimeInterval)] = []

    /// Call when he accepts a multi-word suggestion. Unless it is one of his own remembered sentences
    /// (recall), its words were generated, so they are kept out of what is learned.
    /// Acceptance learning: a multi-word generated phrase he taps is a ranking
    /// signal only, stored separately in accepted_phrases (on-device) and never
    /// in authored history. A single-word completion counts like typing.
    static func acceptanceContextKey(_ context: String) -> String {
        Array(contextTokens(context).suffix(3)).joined(separator: " ")
    }
    static func acceptanceBoostValue(count: Int, exactContext: Bool) -> Double {
        guard count > 0 else { return 0 }
        let capped = min(30.0, 10.0 * log2(Double(1 + min(count, 20))))
        return exactContext ? capped : capped / 2
    }
    func recordAcceptance(context: String, phrase: String) {
        let t = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(" ") else { return }
        let key = Self.acceptanceContextKey(context)
        let lower = t.lowercased()
        let now = Date().timeIntervalSince1970
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "INSERT INTO accepted_phrases (context_key, phrase, count, last_used) VALUES (?, ?, 1, ?) ON CONFLICT(context_key, phrase) DO UPDATE SET count = min(count + 1, 20), last_used = excluded.last_used;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, lower, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(stmt, 3, now)
            sqlite3_step(stmt)
        }
    }
    func acceptanceCount(context: String, phrase: String) -> Int {
        let key = Self.acceptanceContextKey(context)
        let lower = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(count), 0) FROM accepted_phrases WHERE phrase = ? AND (context_key = ? OR context_key LIKE ?);", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, key, -1, SQLITE_TRANSIENT)
            let last = key.split(separator: " ").last.map(String.init) ?? ""
            sqlite3_bind_text(stmt, 3, "% " + last, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }
    func acceptanceBoost(context: String, phrase: String) -> Double {
        Self.acceptanceBoostValue(count: acceptanceCount(context: context, phrase: phrase), exactContext: true)
    }
    /// Three-way rule: single-word completion = typed learning; multi-word
    /// generated phrase (including one extending a typed prefix) = acceptance
    /// signal only, never authored history.
    func recordAcceptedSuggestion(_ selected: String, context: String, previousWord: String) {
        if selected.contains(" ") {
            markGenerated(selected, context: context)
        } else {
            recordWord(selected, previousWord: previousWord)
        }
    }
    func markGenerated(_ phrase: String, context: String = ""){
        let t = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(" "), !ownSentenceExists(t) else { return }
        generatedLock.lock()
        generatedPhrases.append((t, Date().timeIntervalSince1970))
        recordAcceptance(context: context, phrase: t)
        if generatedPhrases.count > 30 { generatedPhrases.removeFirst(generatedPhrases.count - 30) }
        generatedLock.unlock()
    }

    private func generatedSpan(in sentence: String) -> Range<String.Index>? {
        generatedLock.lock(); defer { generatedLock.unlock() }
        let now = Date().timeIntervalSince1970
        for g in generatedPhrases.reversed() where now - g.at < 3600 {
            if let r = sentence.range(of: g.text, options: .caseInsensitive) { return r }
        }
        return nil
    }

    func ownSentenceExists(_ s: String) -> Bool {
        queue.sync {
            guard let db else { return false }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM style_sentences WHERE lower(sentence) = lower(?) LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, s, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    func recordSentence(_ sentence: String, learnTokens: Bool = true) {
        invalidateOwnSentenceCache()
        let clean = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = generatedSpan(in: clean) {
            // Part of this sentence came from an accepted suggestion: learn only the words he typed
            // before it, and never store the sentence (so "quiet the" can't come back as his phrase).
            if learnTokens {
                var p = ""
                for t in clean[..<r.lowerBound].split(separator: " ") { recordToken(String(t), previous: p); p = String(t) }
            }
            return
        }
        let mashy = clean.split(separator: " ").contains {
            Self.isRepeatedLetterMash(String($0).lowercased().trimmingCharacters(in: .punctuationCharacters))
        }
        if mashy {
            // A held key is not something he meant. Learn the real words around it, not the mash and not the sentence.
            if learnTokens {
                var p = ""
                for t in clean.split(separator: " ") where !Self.isRepeatedLetterMash(String(t).lowercased().trimmingCharacters(in: .punctuationCharacters)) {
                    recordToken(String(t), previous: p); p = String(t)
                }
            }
            return
        }
        if learnTokens {
            // Learn once: every word and word pair in what was typed, exact casing.
            var p = ""
            for t in clean.split(separator: " ") { recordToken(String(t), previous: p); p = String(t) }
        }
        let wordCount = clean.split(separator: " ").count
        guard wordCount >= 2 else { return }
        let now = Date().timeIntervalSince1970

        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = """
            INSERT INTO style_sentences (sentence, count, last_used)
            VALUES (?, 1, ?)
            ON CONFLICT(sentence) DO UPDATE SET
                count = count + 1,
                last_used = excluded.last_used;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, clean, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(stmt, 2, now)
            sqlite3_step(stmt)
        }
    }

    static func phraseChunks(_ sentence: String) -> [String] {
        var out: [String] = []
        let clauses = sentence.split(whereSeparator: { ",;:.!?—–".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        for clause in clauses {
            let words = clause.split(separator: " ").map(String.init)
            if words.count < 2 { continue }
            if words.count <= 8 { out.append(words.joined(separator: " ")); continue }
            var i = 0
            while i < words.count - 1 && out.count < 12 {
                let w = Array(words[i..<min(words.count, i + 6)])
                if w.count >= 3 { out.append(w.joined(separator: " ")) }
                i += 3
            }
        }
        return Array(out.prefix(12))
    }

    func removeWord(_ word: String) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "DELETE FROM ngrams WHERE lower(word) = lower(?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, clean, -1, SQLITE_TRANSIENT)
            sqlite3_step(stmt)
        }
    }

    func removeSentence(_ sentence: String) {
        let clean = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "DELETE FROM style_sentences WHERE lower(sentence) = lower(?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, clean, -1, SQLITE_TRANSIENT)
            sqlite3_step(stmt)
        }
    }

    func flush() {
        queue.sync {}
    }

    /// contextBefore: the sentence typed so far. Rare/personal learned words are only offered as the
    /// next word when the user has actually written them after the same two preceding words.
    func prefixMatches(prefix: String, previousWord: String?, limit: Int = 4, includeUncensoredFallback: Bool = true, contextBefore: String? = nil) -> [String] {
        var own = userWordPicks(prefix: prefix, previousWord: previousWord, limit: limit); if prefix.isEmpty, let contextBefore { let tokens = Self.contextTokens(contextBefore); var evidence: [[String]]? = nil; own = own.filter { personalNextWordAllowed($0.lowercased(), count: max(1, userWordCount($0)), contextTokens: tokens, evidence: &evidence) } }
        let base = prefixMatchesBase(prefix: prefix, previousWord: previousWord, limit: limit, includeUncensoredFallback: includeUncensoredFallback, contextBefore: contextBefore)
        let grammar = Self.verbFrameNextWords(contextBefore: contextBefore ?? previousWord ?? "").filter { prefix.isEmpty || $0.hasPrefix(prefix.lowercased()) }
        if !grammar.isEmpty { var merged: [String] = []; for w in grammar + own + base where !merged.contains(where: { $0.lowercased() == w.lowercased() }) { merged.append(w) }; return Array(merged.prefix(max(limit, grammar.count))) }
        guard !own.isEmpty else { return base }
        var seen = Set<String>()
        return Array((own + base).filter { seen.insert($0.lowercased()).inserted }.prefix(limit))
    }

    private func prefixMatchesBase(prefix: String, previousWord: String?, limit: Int, includeUncensoredFallback: Bool, contextBefore: String?) -> [String] {
        let rawPrev = (previousWord ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prev = Self.commonTypoCorrections[rawPrev] ?? rawPrev
        if prefix.isEmpty {
            guard !prev.isEmpty else { return [] }
            let rawRows: [(String, Int32)] = queue.sync {
                guard let db else { return [] }
                let sql = """
                SELECT word, count
                FROM ngrams
                WHERE prev_word = ?
                ORDER BY count DESC, last_used DESC
                LIMIT ?;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, prev, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 2, Int32(limit * 4))

                var rows: [(String, Int32)] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0) {
                        rows.append((String(cString: cStr), sqlite3_column_int(stmt, 1)))
                    }
                }
                return rows
            }
            var contextTokens = Self.contextTokens(contextBefore ?? "")
            if contextTokens.isEmpty { contextTokens = [prev] } else { contextTokens[contextTokens.count - 1] = prev }
            var evidence: [[String]]? = nil
            var results: [String] = []
            for (w, cnt) in rawRows {
                let lw = w.lowercased()
                if Self.commonTypoCorrections[lw] != nil { continue }
                // One-off pairs are noise ("then quite"); a next word needs repeated evidence unless
                // it is a known English collocation for this word.
                let curated = Self.commonNextWordBigrams[prev]?.contains(where: { $0.lowercased() == lw }) ?? false
                let ownVocab = !(Self.commonEnglishWordSet.contains(lw) || (TypoCorrector.shared.rank(of: lw) ?? Int.max) < 1500)
                if cnt <= 1 && !curated && !ownVocab { continue }
                if !personalNextWordAllowed(lw, count: Int(cnt), contextTokens: contextTokens, evidence: &evidence) { continue }
                results.append(w)
                if results.count >= limit { break }
            }
            if let nextFallback = Self.commonNextWordBigrams[prev] {
                var seen = Set(results.map { $0.lowercased() })
                if let top = nextFallback.first {
                    results.removeAll { $0.caseInsensitiveCompare(top) == .orderedSame }
                    let strongCollocations: Set<String> = ["good", "love", "thank", "thanks", "sounds", "see", "in", "at", "on", "of", "by", "right", "no"]
                    let insertIdx = strongCollocations.contains(prev) ? 0 : min(1, results.count)
                    results.insert(top, at: insertIdx)
                    seen.insert(top.lowercased())
                }
                for w in nextFallback where seen.insert(w.lowercased()).inserted {
                    results.append(w)
                    if results.count >= limit { break }
                }
            }
            if let contextBefore, !contextBefore.isEmpty { let ctxNext = Self.contextWordMatches(prefix: "", in: contextBefore, limit: 1).filter { $0 != prev }; if !ctxNext.isEmpty { let ctxSet = Set(ctxNext); var rest = results.filter { !ctxSet.contains($0.lowercased()) }; rest.insert(contentsOf: ctxNext, at: min(2, rest.count)); results = rest } }
            return Array(results.prefix(limit))
        }
        let pattern = prefix + "%"

        var results: [String] = queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT word
            FROM ngrams
            WHERE word LIKE ? COLLATE NOCASE
              AND lower(word) != lower(?)
            GROUP BY lower(word)
            ORDER BY
                MAX(CASE WHEN prev_word = ? THEN 1 ELSE 0 END) DESC,
                SUM(count) DESC,
                MAX(last_used) DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, prefix, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, prev, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(stmt, 4, Int32(limit))

            var rows: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    rows.append(String(cString: cStr))
                }
            }
            return rows
        }

        // Drop learned fragments ("th at", "thes") and one-off typos from prefix completions.
        results = results.filter { w in
            let lw = w.lowercased()
            guard lw.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return false }
            if lw.count <= 2 { return Self.validTwoLetterWords.contains(lw) }
            // Three-letter entries in the big list are often fragments ("tha", "hel"): only common ones.
            if lw.count == 3 && !Self.commonEnglishWordSet.contains(lw) && !Self.protectedWords.contains(lw) {
                return (TypoCorrector.shared.rank(of: lw) ?? Int.max) < 6000
            }
            if Self.commonEnglishWordSet.contains(lw) || TypoCorrector.shared.contains(lw) || Self.protectedWords.contains(lw) { return true }
            return userWordCount(lw) >= 1 && typoCorrection(for: lw) == nil
        }
        let lowerPrefix = prefix.lowercased()
        var seen = Set(results.map { $0.lowercased() })

        if results.count < limit && !lowerPrefix.isEmpty {
            for w in Self.commonEnglishWords {
                let lw = w.lowercased()
                if lw.hasPrefix(lowerPrefix), lw != lowerPrefix, seen.insert(lw).inserted {
                    results.append(w)
                    if results.count >= limit * 2 { break }
                }
            }
        }

        if includeUncensoredFallback && results.count < limit && lowerPrefix.count >= 3 {
            for w in Self.uncensoredPrefixMatches(prefix: lowerPrefix, limit: limit * 2) {
                let lw = w.lowercased()
                if lw != lowerPrefix, seen.insert(lw).inserted {
                    results.append(w)
                    if results.count >= limit * 2 { break }
                }
            }
        }

        if let contextBefore, !contextBefore.isEmpty {
            let ctxWords = Self.contextWordMatches(prefix: lowerPrefix, in: contextBefore, limit: limit)
            if !ctxWords.isEmpty { let ctxSet = Set(ctxWords.map { $0.lowercased() }); results = ctxWords + results.filter { !ctxSet.contains($0.lowercased()) } }
        }
        if Self.pastParticipleAuxiliaries.contains(prev) || prev.hasSuffix("'ve") || prev.hasSuffix("'d") {
            let ordered = results.enumerated().sorted { a, b in
                let aPart = Self.looksLikePastParticiple(a.element)
                let bPart = Self.looksLikePastParticiple(b.element)
                if aPart != bPart { return aPart }
                return a.offset < b.offset
            }.map(\.element)
            return Array(ordered.prefix(limit))
        }

        return Array(results.prefix(limit))
    }

    private func personalNextWordAllowed(_ lw: String, count: Int, contextTokens: [String], evidence: inout [[String]]?) -> Bool {
        guard lw.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return false }
        if lw.count <= 2 && !Self.validTwoLetterWords.contains(lw) { return false }
        let rank = TypoCorrector.shared.rank(of: lw) ?? Int.max
        if Self.commonEnglishWordSet.contains(lw) || rank < 1500 || lw.contains("'") || lw.contains("’") { return true }
        let inDictionary = rank != Int.max || Self.protectedWords.contains(lw)
        if !inDictionary && count < 1 { return false }
        guard contextTokens.count >= 2 else { return true }
        let p2 = contextTokens[contextTokens.count - 2]
        let p1 = contextTokens[contextTokens.count - 1]
        if evidence == nil { evidence = savedSentenceTokens() }
        for toks in evidence ?? [] where toks.count >= 3 {
            for i in 0..<(toks.count - 2) where toks[i] == p2 && toks[i + 1] == p1 && toks[i + 2] == lw {
                return true
            }
        }
        return false
    }

    private func savedSentenceTokens(limit: Int = 400) -> [[String]] {
        let sentences: [String] = queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT sentence FROM style_sentences ORDER BY last_used DESC LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
            var rows: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) { rows.append(String(cString: cStr)) }
            }
            return rows
        }
        return sentences.map { Self.contextTokens($0) }
    }

    static func contextTokens(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map(String.init)
    }

    private static let pastParticipleAuxiliaries: Set<String> = [
        "have", "has", "had", "haven't", "hasn't", "hadn't",
        "been", "was", "were", "being", "get", "got"
    ]

    private static let irregularParticiples: Set<String> = [
        "been", "done", "gone", "seen", "sent", "taken", "given", "written",
        "spoken", "broken", "chosen", "known", "shown", "told", "said", "made",
        "found", "heard", "left", "kept", "felt", "paid", "met", "built",
        "bought", "brought", "thought", "caught", "taught", "read", "run"
    ]

    private static func looksLikePastParticiple(_ word: String) -> Bool {
        let lower = word.lowercased()
        return lower.hasSuffix("ed") || lower.hasSuffix("en") || irregularParticiples.contains(lower)
    }

    func sentenceMatches(startingWith text: String, conversationContext: String = "", limit: Int = 6) -> [String] { let basicTokens = Self.contextTokens(text); if basicTokens.count >= 2, basicTokens[basicTokens.count - 2] == "other" { let basicPrefix = basicTokens.last ?? ""; let basicWords = Self.contextualNextWords(for: "other").filter { $0.hasPrefix(basicPrefix) }; if !basicWords.isEmpty { return Array(basicWords.prefix(limit)) } } // v1.75 basics: and all other pla -> places/platforms phrases first, not plaza please
        let currentLine = String(text.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
        let hasTrailingSpace = currentLine.last?.isWhitespace == true
        var trimmed = currentLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasTrailingSpace, !trimmed.isEmpty {
            var parts = trimmed.split(separator: " ").map(String.init)
            if let last = parts.last, let fix = typoCorrection(for: last) {
                parts[parts.count - 1] = fix
                trimmed = parts.joined(separator: " ")
            }
        }
        let contextKeywords = Self.extractKeywords(from: conversationContext)

        let allSaved: [String] = queue.sync {
            guard let db else { return [] }
            let sql = "SELECT sentence FROM style_sentences ORDER BY last_used DESC, count DESC LIMIT 80;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    let s = String(cString: cStr)
                    let tokens = s.lowercased().split { !$0.isLetter }.map(String.init)
                    if tokens.contains(where: { Self.commonTypoCorrections[$0] != nil }) { continue }
                    rows.append(s)
                }
            }
            return rows
        }

        if trimmed.isEmpty {
            if conversationContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Array(allSaved.prefix(limit))
            }
            let lowerCtx = conversationContext.lowercased()
            // Reply triggers come from the other person's text, never from Jordan's own "Me:" lines.
            let othersCtx = lowerCtx.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("me:") }.joined(separator: "\n")
            let recentCtx = String(othersCtx.suffix(240))
            let isQuestion = conversationContext.contains("?")
            var reciprocalReplies: [String] = []
            var synthesized: [String] = []

            let reciprocalPairs: [(String, [String])] = [
                ("have any money", ["I'm sorry to hear that", "What do you need?", "How can I help?"]),
                ("no money", ["I'm sorry to hear that", "What do you need?", "How can I help?"]),
                ("good morning", ["Good morning!", "Good morning! How are you?"]),
                ("good afternoon", ["Good afternoon!"]),
                ("good evening", ["Good evening!"]),
                ("good night", ["Good night!", "Sleep well!"]),
                ("goodnight", ["Good night!", "Sleep well!"]),
                ("like other people", ["Don't compare yourself to them", "You're doing well in your own way", "What do you wish was different?"]), ("everyone else is doing", ["Don't compare yourself to them", "What do you wish was different?"]),
                ("happy birthday", ["Happy birthday!", "Thank you!"]),
                ("how are you", ["I'm doing well, thanks! How about you?", "Good, thanks! You?"]),
                ("how's it going", ["Going well, thanks! How about you?"]),
                ("thank you", ["You're welcome!", "No problem!"]),
                ("thanks", ["You're welcome!", "No problem!"]),
                // Replies to the other person's message (screen/clipboard context).
                ("are you free", ["Yes, I'm free!", "Sorry, I'm busy then.", "What time?"]),
                ("want to", ["Sounds good!", "Sure, what time?", "I'd love to!"]),
                ("where are you", ["Where do you mean?", "I'm not sure yet", "Can I tell you later?"]),
                ("what time", ["What time suits you?", "Let me check", "Can we decide later?"]),
                ("are you coming", ["Yes, on my way!", "Running a bit late."]),
                ("can you", ["Sure, no problem!", "Sorry, I can't right now."]),
                ("did you", ["Yes, I did!", "Not yet."]),
                ("call me", ["Calling you now.", "Will call you in a bit."]),
                ("congrat", ["Thank you so much!"]),
                ("sorry", ["No worries!", "It's totally fine"])
            ]
            for (trigger, replies) in reciprocalPairs where recentCtx.contains(trigger) {
                reciprocalReplies.append(contentsOf: replies)
            }

            let isSearchApp = lowerCtx.contains("search lookup query")
            let isURLField = lowerCtx.contains("website link url")
            let isEmailApp = lowerCtx.contains("email follow up details")
                || lowerCtx.contains("app: mail") || lowerCtx.contains("app: outlook") || lowerCtx.contains("app: spark")
            let isChatApp = lowerCtx.contains("chat message reply")
                || lowerCtx.contains("app: messages") || lowerCtx.contains("app: whatsapp")
                || lowerCtx.contains("app: slack") || lowerCtx.contains("app: discord") || lowerCtx.contains("app: telegram")
            let isNotesApp = lowerCtx.contains("notes writing body")
                || lowerCtx.contains("app: notes") || lowerCtx.contains("app: textedit")
                || lowerCtx.contains("app: obsidian") || lowerCtx.contains("app: notion")
            let isCodeApp = lowerCtx.contains("app: terminal") || lowerCtx.contains("app: iterm")
                || lowerCtx.contains("app: xcode") || lowerCtx.contains("app: code") || lowerCtx.contains("app: cursor")

            if isSearchApp && contextKeywords.isEmpty {
                synthesized = [
                    "How to ",
                    "What is ",
                    "Best way to ",
                    "Latest update on "
                ]
            } else if isURLField {
                synthesized = [
                    "https://",
                    "Check out this link:",
                    "Here is the link:"
                ]
            } else if let kw1 = contextKeywords.first {
                let kw2 = contextKeywords.dropFirst().first
                if isSearchApp {
                    synthesized.append("How to \(kw1)")
                    synthesized.append("What is \(kw1)")
                    synthesized.append("\(kw1) documentation")
                    if let kw2 { synthesized.append("\(kw1) \(kw2)") }
                } else if isQuestion {
                    synthesized.append("Yes, \(kw1) looks good.")
                    synthesized.append("Let me check on \(kw1) and get back to you.")
                    synthesized.append("I'll handle \(kw1) shortly.")
                    synthesized.append("Can you share more about \(kw1)?")
                } else if isEmailApp {
                    synthesized.append("Hi, following up on \(kw1).")
                    synthesized.append("Please find the \(kw1) details below.")
                    synthesized.append("Let me know if you have questions on \(kw1).")
                } else if isNotesApp {
                    synthesized.append("Notes on \(kw1):")
                    synthesized.append("Key points for \(kw1):")
                    synthesized.append("Action items for \(kw1):")
                } else if isCodeApp {
                    synthesized.append("Fix \(kw1)")
                    synthesized.append("Update \(kw1)")
                    if let kw2 { synthesized.append("Check \(kw1) \(kw2)") }
                } else {
                    synthesized.append("Let me check on \(kw1) now.")
                    synthesized.append("Sounds good on \(kw1)!")
                    synthesized.append("I'll follow up on \(kw1) shortly.")
                    if let kw2 {
                        synthesized.append("Checking \(kw1) and \(kw2) right now.")
                    }
                }
            } else if isEmailApp {
                synthesized = [
                    "Hi, following up on this.",
                    "Thanks for reaching out!",
                    "Please find the details below.",
                    "Let me know if you have any questions."
                ]
            } else if isChatApp {
                synthesized = [
                    "On my way there soon.",
                    "Sounds good to me!",
                    "I'll check and get back to you.",
                    "Let me know when you are free."
                ]
            } else if isCodeApp {
                synthesized = [
                    "git status",
                    "TODO: ",
                    "Fix ",
                    "Update "
                ]
            } else if isNotesApp {
                synthesized = [
                    "Here are the key points:",
                    "Following up on our discussion,",
                    "Action items for today:",
                    "Let me know your thoughts."
                ]
            }

            let scoredEmpty = allSaved.map { sentence -> (sentence: String, score: Int) in
                let tokens = Set(Self.extractKeywords(from: sentence).map { $0.lowercased() })
                let overlap = contextKeywords.filter { tokens.contains($0.lowercased()) }.count
                var score = overlap * 30
                let lower = sentence.lowercased()
                if isQuestion && (lower.hasPrefix("yes") || lower.hasPrefix("i") || lower.hasPrefix("sure") || lower.hasPrefix("on my") || lower.hasPrefix("let me")) {
                    score += 10
                }
                return (sentence, score)
            }
            let sortedScored = scoredEmpty.sorted { $0.score > $1.score }
            let matchingSaved = sortedScored.filter { $0.score >= 30 }.map(\.sentence)
            let otherSaved = sortedScored.filter { $0.score < 30 }.map(\.sentence)
            switch Self.effectivePersona(for: lowerCtx) {
            case .tech where !isCodeApp:
                synthesized.append(contentsOf: [
                    "Let me check the logs and get back to you.",
                    "Pushing a fix to staging now.",
                    "LGTM, ready to merge.",
                    "Can you share the stack trace or endpoint?"
                ])
            case .business:
                synthesized.append(contentsOf: [
                    "I'll send over the updated timeline shortly.",
                    "Let's align on next steps and priorities.",
                    "Thanks for the update—looping back soon."
                ])
            case .casual:
                synthesized.append(contentsOf: [
                    "Sounds good, see you soon!",
                    "No worries at all!",
                    "Haha yeah totally!"
                ])
            default:
                break
            }
            let orderedCandidates: [String] = contextKeywords.isEmpty
                ? (reciprocalReplies + sortedScored.map(\.sentence) + synthesized)
                : (matchingSaved + reciprocalReplies + synthesized + otherSaved)

            var result: [String] = []
            var seen = Set<String>()
            for item in orderedCandidates {
                if seen.insert(item.lowercased()).inserted {
                    result.append(item)
                    if result.count >= 100 { break }
                }
            }
            return result
        }

        let typedWords = trimmed.split(separator: " ").map(String.init)
        let trimmedLower = trimmed.lowercased()
        let sentenceHead = hasTrailingSpace
            ? typedWords.joined(separator: " ")
            : typedWords.dropLast().joined(separator: " ")
        let lastTypedLower = typedWords.last?.lowercased().trimmingCharacters(in: .punctuationCharacters) ?? ""

        // 1. Live n-gram chains ("see you" -> "are free") walk single-word bigrams and drift off
        //    topic, so they are no longer offered as phrases (relevance gate).

        // 2. Context-aware completion from visible conversation text
        var contextCompletions: [String] = []
        let isUserQuestion = ["what", "where", "when", "who", "why", "how", "is", "are", "do", "did", "can", "could", "would"].contains { trimmedLower.hasPrefix($0 + " ") }
        if !hasTrailingSpace && lastTypedLower.count >= 2 {
            for phrase in Self.contextPhraseMatches(prefix: lastTypedLower, in: conversationContext, limit: 3) {
                contextCompletions.append(isUserQuestion ? "\(phrase)?" : phrase)
            }
        } else if hasTrailingSpace, let kw1 = contextKeywords.first,
                  ["on", "about", "for", "with", "the", "a", "an", "this", "that", "my", "your", "checking", "regarding"].contains(lastTypedLower) {
            let kw2 = contextKeywords.dropFirst().first
            if let kw2 {
                contextCompletions.append(isUserQuestion ? "\(kw1) \(kw2)?" : "\(kw1) \(kw2)")
            }
            contextCompletions.append("\(kw1) right now.")
            contextCompletions.append("\(kw1) and update you.")
        }

        // 3. Saved sentences that continue from what the user typed, boosted by conversation keywords
        var scoredCompletions: [(completion: String, score: Int)] = []
        for sentence in allSaved {
            let sLower = sentence.lowercased()
            if sLower == trimmedLower { continue }

            let sTokens = Set(Self.extractKeywords(from: sentence).map { $0.lowercased() })
            let ctxBoost = contextKeywords.filter { sTokens.contains($0.lowercased()) }.count * 15

            if sLower.hasPrefix(trimmedLower), sentence.count > trimmed.count {
                let nextIdx = sLower.index(sLower.startIndex, offsetBy: trimmedLower.count)
                let boundaryOk = !hasTrailingSpace || sLower[nextIdx].isWhitespace
                if boundaryOk, let comp = completionSuffix(of: sentence, head: sentenceHead) {
                    scoredCompletions.append((comp, 120 + ctxBoost))
                    continue
                }
            }

            // Reuse the rest of a saved sentence mid-sentence only when the last 2-3 typed words
            // match it and include a content word; one shared word leaked unrelated personal text.
            if typedWords.count >= 2 { // v1.75: complete last word need not have trailing space yet
                let anchorWords = typedWords.suffix(min(3, typedWords.count)).map {
                    $0.lowercased().trimmingCharacters(in: .punctuationCharacters)
                }
                let hasContentWord = anchorWords.contains { $0.count >= 3 && !Self.genericAnchorStopwords.contains($0) }
                if hasContentWord {
                    let anchor = anchorWords.joined(separator: " ") + " "
                    let range = sLower.hasPrefix(anchor) ? sLower.range(of: anchor) : sLower.range(of: " " + anchor)
                    if let range {
                        let offset = sLower.distance(from: sLower.startIndex, to: range.upperBound)
                        let tail = String(sentence.dropFirst(offset)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if tail.split(separator: " ").count >= 1 { // v1.75: one-word personal tail (e.g. "dialog.") still completes
                            scoredCompletions.append((tail, 60 + ctxBoost))
                        }
                    }
                }
            }
        }
        let rankedSaved = scoredCompletions.sorted { $0.score > $1.score }.map(\.completion)
        var commonContinuations: [String] = []
        if hasTrailingSpace {
            if typedWords.count >= 3 {
                let threeWordKey = "\(typedWords[typedWords.count - 3].lowercased()) \(typedWords[typedWords.count - 2].lowercased()) \(lastTypedLower)"
                commonContinuations.append(contentsOf: Self.commonThreeWordContinuations[threeWordKey] ?? [])
            }
            if typedWords.count >= 2 {
                let twoWordKey = "\(typedWords[typedWords.count - 2].lowercased()) \(lastTypedLower)"
                commonContinuations.append(contentsOf: Self.commonTwoWordContinuations[twoWordKey] ?? [])
            }
            commonContinuations.append(contentsOf: Self.commonContinuationPhrases[lastTypedLower] ?? [])
        } else if !lastTypedLower.isEmpty {
            if typedWords.count == 1, let singleStarter = Self.commonContinuationPhrases[lastTypedLower] {
                commonContinuations.append(contentsOf: singleStarter.map { "\(typedWords[0]) \($0)" })
            }
            var pool: [String] = []
            if typedWords.count >= 4 {
                let prevThree = "\(typedWords[typedWords.count - 4].lowercased()) \(typedWords[typedWords.count - 3].lowercased()) \(typedWords[typedWords.count - 2].lowercased())"
                pool.append(contentsOf: Self.commonThreeWordContinuations[prevThree] ?? [])
            }
            if typedWords.count >= 3 {
                let prevTwo = "\(typedWords[typedWords.count - 3].lowercased()) \(typedWords[typedWords.count - 2].lowercased())"
                pool.append(contentsOf: Self.commonTwoWordContinuations[prevTwo] ?? [])
            }
            if typedWords.count >= 2 {
                let prevOne = typedWords[typedWords.count - 2].lowercased()
                pool.append(contentsOf: Self.commonContinuationPhrases[prevOne] ?? [])
            }
            commonContinuations.append(contentsOf: pool.filter { $0.lowercased().hasPrefix(lastTypedLower) })
        }

        let grammarBase = hasTrailingSpace ? currentLine : Self.verbFrameTokens(currentLine).dropLast().joined(separator: " ")
        var grammarPhrases = Self.verbFramePhrases(typed: grammarBase)
        if !hasTrailingSpace { grammarPhrases = grammarPhrases.filter { $0.lowercased().hasPrefix(lastTypedLower) } }
        let restPhrases = grammarPhrases.isEmpty ? rankedSaved + contextCompletions + Self.commonSentenceContinuations(typed: grammarBase) + commonContinuations : (rankedSaved + contextCompletions + Self.commonSentenceContinuations(typed: grammarBase) + commonContinuations).filter { !Set(Self.verbFrameTokens($0)).isDisjoint(with: Set(Self.verbFrameTokens(currentLine).suffix(3))) }
        var combined: [String] = []
        var seen = Set<String>()
        for candidate in rankedSaved + commonContinuations + grammarPhrases + restPhrases { // v1.75 basics: personal first, then context continuations (other pla -> places), then grammar // v1.75: personal typed sentences rank first
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            // Skip phrases carrying learned fragments such as "th at".
            let hasJunkToken = clean.split(separator: " ").contains { token in
                let t = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
                return !t.isEmpty && t.count <= 2 && t.allSatisfy(\.isLetter) && !Self.validTwoLetterWords.contains(t)
            }
            if hasJunkToken { continue }
            let wordCount = clean.split(separator: " ").count
            let isTerminalSingleWord = typedWords.count >= 2
            guard wordCount >= 2 || isTerminalSingleWord else { continue }
            let key = clean.lowercased()
            if seen.insert(key).inserted {
                combined.append(clean)
                if combined.count >= limit { break }
            }
        }
        return combined
    }

    private static let commonNextWordBigrams: [String: [String]] = [
        "quickly": ["as", "and", "enough", "to"],
        "as": ["possible", "soon", "well", "much", "long"],
        "possible": ["to", "for", "and", "after"],
        "soon": ["as", "after", "enough", "then"],
        "quite": ["a", "well", "good", "sure"],
        "such": ["a", "as", "an", "good"],
        "rather": ["than", "not", "be"],
        "quick": ["question", "call", "reply", "look"],
        "than": ["i", "the", "ever", "you"],
        "whatever": ["you", "happens", "is"],
        "sounds": ["good", "great", "like"],
        "looking": ["forward", "for", "at"],
        "of": ["course", "the", "all", "my", "this"],
        "no": ["problem", "worries", "way", "thanks"],
        "right": ["now", "away", "here"],
        "by": ["the", "way"],
        "forgot": ["to", "where", "what", "about", "that", "my"],
        "forget": ["to", "about", "what", "where", "that", "it"],
        "remember": ["where", "what", "when", "that", "how", "if"],
        "where": ["you", "we", "they", "it", "is", "are"],
        "what": ["is", "are", "you", "happened", "time", "do"],
        "when": ["you", "we", "it", "is", "are", "did"],
        "how": ["you", "are", "much", "long", "many", "about"],
        "why": ["you", "are", "did", "not", "is", "do"],
        "you": ["are", "can", "want", "need", "will", "should"],
        "were": ["you", "there", "going", "at", "in", "on"],
        "are": ["going", "welcome", "ready", "still", "not", "free"],
        "to": ["tell", "go", "be", "see", "get", "check"],
        "about": ["it", "that", "the", "you", "this", "what"],
        "just": ["forgot", "got", "wanted", "checked", "saw", "woke"],
        "want": ["to", "you", "it", "some", "more", "this"],
        "need": ["to", "you", "it", "some", "more", "help"],
        "going": ["to", "home", "out", "now", "back", "there"],
        "have": ["to", "you", "a", "some", "time", "it"],
        "did": ["you", "not", "it", "we", "they", "that"],
        "do": ["you", "not", "it", "we", "they", "that"],
        "think": ["about", "so", "it", "we", "you", "that"],
        "know": ["where", "what", "when", "if", "how", "that"],
        "tell": ["you", "me", "him", "her", "them", "us"],
        "see": ["you", "what", "if", "it", "that", "him"],
        "check": ["it", "with", "on", "the", "if", "that"],
        "that": ["you", "we", "is", "was", "it", "sounds"],
        "if": ["you", "we", "it", "there", "they", "anything"],
        "my": ["name", "phone", "place", "way", "car", "friend", "room"],
        "i": ["am", "was", "will", "just", "think", "forgot"],
        "i'm": ["in", "on", "at", "going", "not", "sorry"],
        "it": ["was", "is", "will", "looks", "sounds", "takes"],
        "this": ["is", "was", "weekend", "morning", "evening", "week"],
        "really": ["good", "nice", "sorry", "appreciate", "want", "need"],
        "always": ["here", "good", "welcome", "ready", "happy", "busy"],
        "never": ["mind", "been", "saw", "knew", "had", "thought"],
        "still": ["here", "at", "in", "waiting", "working", "available"],
        "already": ["done", "here", "left", "sent", "booked", "checked"],
        "not": ["sure", "yet", "really", "here", "going", "available"],
        "very": ["good", "nice", "much", "busy", "sorry", "helpful"],
        "so": ["much", "good", "sorry", "happy", "tired", "busy"],
        "can": ["you", "we", "I", "be", "do", "help"],
        "will": ["be", "do", "send", "check", "let", "call"],
        "would": ["be", "you", "like", "love", "prefer", "work"],
        "could": ["you", "be", "we", "do", "send", "check"],
        "should": ["be", "we", "I", "have", "go", "check"],
        "was": ["just", "going", "there", "good", "not", "at"],
        "is": ["it", "that", "there", "not", "good", "available"],
        "am": ["on", "in", "at", "going", "heading", "sorry", "here"],
        "be": ["there", "back", "right", "ready", "able", "fine"],
        "get": ["back", "it", "there", "home", "the", "some"],
        "got": ["it", "back", "home", "here", "the", "to"],
        "make": ["it", "sure", "sense", "a", "the", "this"],
        "take": ["care", "a", "it", "the", "some", "time"],
        "come": ["over", "back", "here", "to", "with", "by"],
        "go": ["to", "back", "home", "out", "there", "ahead"],
        "feel": ["like", "good", "better", "sorry", "free", "fine"],
        "look": ["at", "like", "for", "good", "forward", "into"],
        "call": ["you", "me", "him", "her", "later", "back"],
        "like": ["to", "it", "that", "this", "a", "the"],
        "love": ["you", "it", "to", "that", "this", "the"],
        "because": ["of", "I", "it", "the", "you", "we"],
        "hope": ["you", "it", "to", "everything", "that", "so"],
        "sorry": ["for", "about", "I", "to", "that", "we"],
        "thanks": ["for", "so", "a", "again", "everyone", "bro"],
        "thank": ["you", "so", "god", "everyone"],
        "good": ["morning", "afternoon", "evening", "night", "idea", "plan", "luck"],
        "great": ["idea", "news", "time", "work", "job", "plan"],
        "heading": ["to", "home", "out", "back", "there"],
        "probably": ["be", "not", "just", "going", "around", "tomorrow"],
        "definitely": ["be", "will", "not", "going", "worth", "the"],
        "actually": ["I", "it", "not", "just", "pretty", "really"],
        "at": ["the", "home", "work", "all", "least", "first"],
        "in": ["the", "a", "this", "that", "my", "person"],
        "on": ["my", "the", "this", "time", "it", "your"],
        "for": ["the", "a", "you", "me", "this", "that"],
        "with": ["you", "me", "the", "this", "that", "us"],
        "from": ["the", "here", "home", "work", "you", "my"],
        "time": ["is", "to", "for", "you", "do", "will"],
        "please": ["let", "send", "call", "tell", "check", "do"],
        "its": ["a", "not", "the", "going", "been", "just"],
        "it's": ["a", "not", "the", "going", "been", "just"],
        "gonna": ["be", "have", "go", "get", "need", "do"],
        "wanna": ["go", "be", "see", "get", "know", "do"],
        "ready": ["to", "for", "when", "now", "soon"],
        "able": ["to"],
        "talk": ["to", "about", "soon", "later", "with"],
        "send": ["me", "it", "the", "you", "them", "a"],
        "let": ["me", "us", "you", "him", "it", "her"],
        "nice": ["to", "one", "work", "day", "meeting", "idea"],
        "hello": ["there", "everyone", "sir", "again", "how"],
        "hey": ["there", "how", "man", "are", "what", "can"],
        "okay": ["let", "I", "so", "thanks", "sure", "great"],
        "ok": ["let", "I", "so", "thanks", "sure", "great"],
        "yes": ["I", "please", "we", "that", "of", "sure"],
        "yeah": ["I", "that", "sure", "it", "we", "me"],
        "sure": ["thing", "I", "let", "will", "no", "that"],
        "maybe": ["we", "I", "later", "tomorrow", "you", "not"],
        "tomorrow": ["morning", "at", "I", "is", "we", "afternoon"],
        "today": ["I", "is", "we", "at", "was", "it"],
        "tonight": ["I", "at", "we", "is", "after", "maybe"],
        "they": ["are", "were", "have", "will", "said", "can"],
        "we": ["are", "can", "will", "have", "should", "need"],
        "he": ["is", "was", "has", "said", "will", "would"],
        "she": ["is", "was", "has", "said", "will", "would"],
        "there": ["is", "are", "was", "will", "you", "were"],
        "here": ["is", "you", "we", "are", "it", "to"],
        "but": ["I", "it", "we", "you", "if", "then"],
        "then": ["we", "I", "you", "it", "what", "the"],
        "also": ["I", "we", "you", "the", "a", "can"],
        "im": ["not", "going", "sorry", "so", "at", "a"],
        "i'll": ["be", "let", "do", "send", "call", "check"],
        "i've": ["been", "got", "a", "just", "never", "had"],
        "don't": ["know", "worry", "forget", "have", "think", "want"],
        "can't": ["wait", "believe", "find", "make", "do", "see"],
        "live": ["in", "with", "on", "at", "near", "there"],
        "the": ["same", "best", "other", "first", "next", "one"],
        "a": ["lot", "few", "little", "bit", "good", "great"],
        "and": ["then", "I", "the", "a", "we", "you"],
        "your": ["name", "email", "phone", "number", "message", "help"],
        "me": ["know", "a", "the", "to", "your", "about"],
        "us": ["know", "to", "a", "the", "some", "your"],
        "been": ["a", "there", "to", "thinking", "working", "busy"],
        "who": ["is", "are", "was", "will", "can", "do"],
        "which": ["one", "is", "are", "of", "was", "means"],
        "give": ["me", "it", "you", "a", "the", "them"],
        "ask": ["him", "her", "them", "me", "if", "for"],
        "use": ["the", "a", "this", "your", "it", "my"],
        "work": ["on", "with", "at", "for", "out", "from"],
        "meet": ["you", "me", "at", "up", "him", "her"],
        "buy": ["a", "it", "the", "some", "me", "this"],
        "wait": ["for", "a", "until", "I", "let", "here"],
        "help": ["me", "you", "with", "us", "out", "them"],
        "free": ["to", "for", "tonight", "tomorrow", "now", "today"],
        "home": ["now", "soon", "later", "by", "at", "tomorrow"]
    ]

    // v1.46: general verb/adverbial collocations. Multiword pills rank
    // alongside single words; keyed by last word, plus two-word keys.
    static let collocationContinuations: [String: [String]] = [
        "slept": ["a lot", "very well", "well", "late", "early"],
        "woke": ["up late", "up early", "up", "up feeling"],
        "you slept": ["a lot", "very well", "well", "late", "early"],
        "woke up": ["late", "early", "feeling", "at"],
        "thank": ["you so much", "you very much", "you"],
        "thank you": ["so much", "very much", "for"],
        "see you": ["tomorrow", "later", "soon", "there"],
        "feel": ["much better", "better", "good", "tired"],
        "feeling": ["much better", "better", "good", "tired"],
        "worked": ["very hard", "hard", "late", "well"],
        "ate": ["a lot", "too much", "well"],
        "drank": ["a lot", "too much", "some water"],
        "walked": ["a lot", "home", "together"],
        "waited": ["a long time", "for you", "too long"],
        "miss": ["you so much", "you a lot", "you"],
        "love": ["you so much", "you a lot", "you"],
    ]
    // v1.60 grammar-aware verb frames outrank history recall (synthetic examples).
    static func verbFrameTokens(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter }.map(String.init) }
    static func verbFrameNextWords(contextBefore: String) -> [String] {
        let t = verbFrameTokens(contextBefore)
        guard let last = t.last else { return [] }
        let objects: Set<String> = ["people","person","him","her","them","you","us","me","everyone","someone","anyone"]
        let verbs: Set<String> = ["pay","help","call","give","send","tell","ask","meet","see","bring","show","let","make","take","get","come","go","do","finish","fix","check","read","write","visit","join"]
        if Array(t.suffix(2)) == ["i","am"] { return ["waiting","working","good","sorry","here","ready","not","going","trying"] }
        if t.count >= 3, last == "me", verbs.contains(t[t.count-2]), ["to","the"].contains(t[t.count-3]) { return ["some","the","a","more","back"] }
        if t.count >= 2, verbs.contains(last) {
            if t[t.count-2] == "to" { return ["me","you","him","her","them","us"] }
            if t[t.count-2] == "the", t.count >= 5, objects.contains(t[t.count-3]), (t[t.count-4] == "for" || ["asking","telling","wanting","expecting"].contains(t[t.count-4])) { return ["me","you","him","her","them","us"] }
        }
        if objects.contains(last) {
            if t.count >= 3, t[t.count-2] == "for", ["waiting","wait","looking","hoping","asking","praying"].contains(t[t.count-3]) { return ["to"] }
            if t.count >= 2, ["asking","telling","wanting","waiting","expecting","helping","need","want","ask","tell","expect"].contains(t[t.count-2]) { return ["to"] }
        }
        return []
    }
    static func verbFramePhrases(typed: String) -> [String] {
        let t = verbFrameTokens(typed)
        guard let last = t.last else { return [] }
        if Array(t.suffix(2)) == ["i","am"] { return ["waiting for","working on","good","sorry","here","ready"] }
        let next = verbFrameNextWords(contextBefore: typed)
        if next.first == "to" { return ["to pay me","to help me","to call me","to come"] }
        if t.count >= 2, t[t.count-2] == "the", next.first == "me" { return ["to \(last) me","me some money"] }
        if t.count >= 3, last == "me", t[t.count-2] == "pay" { return ["some money","the money","back"] }
        if next.first == "me" { return ["me some money","me"] }
        return []
    }
    static func isVerbFrameRepair(typed: String, selected: String) -> Bool {
        let t = verbFrameTokens(typed)
        guard t.count >= 2, t[t.count-2] == "the" else { return false }
        return selected.lowercased() == "to \(t[t.count-1]) me" && verbFrameNextWords(contextBefore: typed).first == "me"
    }
    // Built-in common English sentences, most frequent first (offline fallback;
    // LLM reranking, where configured, only reorders candidates asynchronously).
    static let commonSentences: [String] = ["I will send it tomorrow","Thank you very much","Please wait a little","I understand","I will see what I can do","I am waiting for people to pay me","I am working on it","I am good, thanks","Please let me know","I will call you later","See you tomorrow","Good morning","How are you?","I am sorry","No problem","I will check and let you know","Please send me the details","I need some more time","I am on my way","Talk to you later"]

    static func isQualityPhrase(_ phrase: String, allowLong: Bool = false) -> Bool { let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines); let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init); guard words.count >= 2, allowLong || words.count <= 6 else { return false }; guard !text.contains(where: { $0.isNumber || ",;:/#@\\|_<>[]{}".contains($0) }) else { return false }; let letters = text.filter { $0.isLetter }; let nonSpace = text.filter { !$0.isWhitespace }; guard !letters.isEmpty, !nonSpace.isEmpty else { return false }; guard Double(letters.filter { $0.isASCII }.count) / Double(letters.count) >= 0.9 else { return false }; guard Double(letters.count) / Double(nonSpace.count) >= 0.85 else { return false }; guard let lastRaw = words.last else { return false }; let last = lastRaw.trimmingCharacters(in: CharacterSet(charactersIn: ".!?\"'")).lowercased(); let incomplete: Set<String> = ["i", "i've", "i'm", "i'll", "i'd", "diff", "a", "an", "the", "to", "of", "and", "or", "but", "if", "because", "with", "for", "in", "on", "at", "is", "are", "was", "were", "be", "been", "have", "has", "had", "will", "would", "can", "could", "should", "my", "your", "his", "her", "our", "their"]; guard last.count >= 2, !incomplete.contains(last) else { return false }; return words.allSatisfy { $0.filter { $0.isLetter }.count >= 1 } }
    func topPhraseSentences(allowPersonal: Bool, limit: Int = 5) -> [String] {
        guard limit > 0 else { return [] }
        let personal: [String] = allowPersonal ? queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT sentence, count, last_used FROM style_sentences;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [(sentence: String, count: Int, lastUsed: Double)] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let text = sqlite3_column_text(stmt, 0) else { continue }
                let sentence = String(cString: text)
                let count = Int(sqlite3_column_int(stmt, 1)) - (Self.seededSentenceSet.contains(sentence) ? 1 : 0)
                if count > 0 { rows.append((sentence, count, sqlite3_column_double(stmt, 2))) }
            }
            return rows.sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
                return $0.sentence.localizedStandardCompare($1.sentence) == .orderedAscending
            }.map { $0.sentence }
        } : []
        var seen = Set<String>()
        return Array((personal.filter { Self.isQualityPhrase($0) } + Self.commonSentences.filter { $0.split(whereSeparator: { $0.isWhitespace }).count <= 6 }).filter {
            let key = $0.lowercased().components(separatedBy: CharacterSet.punctuationCharacters.union(.symbols).union(.whitespacesAndNewlines)).filter { !$0.isEmpty }.joined(separator: " ")
            return !key.isEmpty && seen.insert(key).inserted
        }.prefix(limit))
    }

        /// 1.67: phrase-prompt row, recomputed from CURRENT typed text on every keystroke
    /// (never cached at activate/empty). Empty -> top-5 most-used; otherwise phrases
    /// matching the typed sentence, plus mid-sentence phrases matching the current word.
    func phrasePromptSentences(sentence: String, prefix: String, allowPersonal: Bool, limit: Int = 5) -> [String] {
        let boundaries = CharacterSet(charactersIn: ".!?\n")
        let current = sentence.rangeOfCharacter(from: boundaries, options: .backwards).map { String(sentence[$0.upperBound...]) } ?? sentence
        let typed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return topPhraseSentences(allowPersonal: allowPersonal, limit: limit) }
        let candidateLimit = max(50, limit)
        var result = sentenceMatches(startingWith: typed, limit: candidateLimit).filter { Self.isQualityPhrase($0, allowLong: true) }
        let word = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !word.isEmpty, !["my", "your", "his", "her", "our", "their", "its", "the", "a", "an", "this", "that", "these", "those"].contains(typed.lowercased().split(whereSeparator: { !$0.isLetter }).dropLast().last.map(String.init) ?? ""), word.lowercased() != typed.lowercased() {
            for candidate in sentenceMatches(startingWith: word, limit: candidateLimit) where !result.contains(where: { $0.lowercased() == candidate.lowercased() }) {
                if Self.isQualityPhrase(candidate, allowLong: true) { result.append(candidate) }
                if result.count >= max(100, limit) { break }
            }
        }
        return Array(result.enumerated().filter { $0.offset == 0 || $0.element.lowercased().hasPrefix(typed.lowercased()) || (!word.isEmpty && $0.element.lowercased().hasPrefix(word.lowercased())) }.map { $0.element }.prefix(limit)) // v1.75: first result (personal tail) always kept; rest must match typed text, no unrelated fill // v1.75: sentenceMatches is relevance-ranked; mid-sentence personal tails do not start with typed text, so a hasPrefix filter here deleted them // matching only: never fill with unrelated top phrases
    }

    static func rankedPhraseDisplay(_ phrase: String, context: String) -> String {
        let boundaries = CharacterSet(charactersIn: ".!?\n")
        let current = context.rangeOfCharacter(from: boundaries, options: .backwards)
            .map { String(context[$0.upperBound...]) } ?? context
        let typed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, phrase.lowercased().hasPrefix(typed.lowercased()),
              let completion = completionPhrase(phrase, context: current) else { return phrase }
        return completion
    }
    static func commonSentenceContinuations(typed: String) -> [String] {
        let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return Array(commonSentences.prefix(5)) }
        return commonSentences.filter { $0.lowercased().hasPrefix(t) }.map { String($0.dropFirst(t.count)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func contextualNextWords(for sentence: String) -> [String] {
        let basicLast = sentence.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""; if basicLast == "other" { return ["places", "platforms", "people", "things", "options", "ways"] }; if basicLast == "you" { return ["are", "can", "have", "will", "need", "want"] }; if basicLast == "what" { return ["is", "are", "do", "if", "about", "the"] }; let grammar = verbFrameNextWords(contextBefore: sentence); if !grammar.isEmpty { return grammar } // v1.75 basics: other pla -> places/platforms, You -> are
        let words = sentence
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))) }
            .filter { !$0.isEmpty }
        if words.count >= 3 {
            let threeKey = "\(words[words.count - 3]) \(words[words.count - 2]) \(words[words.count - 1])"
            if let hit = commonThreeWordNextWords[threeKey] { return hit }
        }
        if words.count >= 2 {
            let twoKey = "\(words[words.count - 2]) \(words[words.count - 1])"
            if let hit = collocationContinuations[twoKey] { return hit }
            if let hit = commonTwoWordNextWords[twoKey] { return hit }
        }
        if let last = words.last, let hit = collocationContinuations[last] { return hit }
        if let last = words.last, let hit = commonOneWordNextWords[last] { return hit }
        return []
    }

    /// Next words after a single common word, used when no longer phrase matches.
    private static let commonOneWordNextWords: [String: [String]] = [
        "because": ["I", "of", "it", "you", "the", "we"], "other": ["places", "platforms", "people", "things", "options", "ways"],
        "their": ["own", "new", "house", "way", "work", "family"],
        "quite": ["a", "good", "well", "sure", "nice", "busy"],
        "thanks": ["for", "so", "a", "again"],
        "thank": ["you", "god", "goodness"],
        "really": ["good", "nice", "want", "need", "like", "appreciate"],
        "probably": ["not", "be", "the", "going"],
        "definitely": ["not", "will", "a", "the"],
        "tomorrow": ["morning", "at", "is", "night"],
        "until": ["the", "then", "tomorrow", "next"],
        "believe": ["me", "it", "that", "you"],
        "receive": ["the", "a", "it", "your"],
        "friend": ["of", "and", "is", "who"],
        "separate": ["from", "the", "rooms", "ways"],
        "weird": ["and", "but", "that", "thing"],
        "just": ["a", "wanted", "got", "the"],
        "know": ["what", "if", "how", "that"],
        "what": ["is", "are", "do", "about"],
        "and": ["I", "the", "then", "we"],
        "with": ["the", "you", "me", "a"]
    ]

    /// The sentence with already-finished typos fixed ("becasue " -> "because "), so next-word
    /// prediction uses the word the user meant. The word still being typed is left as is.
    func correctedContext(_ sentence: String) -> String {
        guard sentence.contains(" ") else { return sentence }
        var parts = sentence.components(separatedBy: " ")
        let start = max(0, parts.count - 4)
        for i in start..<(parts.count - 1) {
            let raw = parts[i]
            let core = raw.trimmingCharacters(in: .punctuationCharacters)
            guard core.count >= 2, core.allSatisfy({ $0.isASCII && $0.isLetter }),
                  let fix = typoCorrection(for: core), fix.lowercased() != core.lowercased() else { continue }
            let cased = core.first?.isUppercase == true ? fix.prefix(1).uppercased() + fix.dropFirst() : fix
            parts[i] = raw.replacingOccurrences(of: core, with: cased)
        }
        return parts.joined(separator: " ")
    }

    private static let commonThreeWordNextWords: [String: [String]] = [
        "where did you": ["go", "disappear", "put", "find", "get", "stay"],
        "what did you": ["say", "do", "get", "mean", "think", "buy"],
        "when did you": ["get", "leave", "arrive", "send", "come"],
        "how did you": ["do", "get", "find", "know"],
        "why did you": ["do", "say", "leave", "ask"],
        "where are you": ["going", "at", "staying", "now"],
        "what are you": ["doing", "thinking", "eating", "saying"],
        "am heading to": ["the", "work", "home", "bed", "town", "sleep"],
        "i hope you": ["are", "have", "get", "feel", "enjoy", "can"],
        "let me know": ["when", "if", "what", "how", "asap"],
        "be there in": ["five", "a", "10", "an", "the"],
        "be back in": ["five", "a", "10", "an", "the"],
        "be home in": ["five", "a", "10", "an", "the"],
        "be ready in": ["five", "a", "10", "an", "the"],
        "be done in": ["five", "a", "10", "an", "the"],
        "see you in": ["a", "the", "five", "an"]
    ]

    private static let commonTwoWordNextWords: [String: [String]] = [
        "did you": ["go", "disappear", "get", "see", "find", "put"],
        "do you": ["want", "know", "have", "need", "think"],
        "are you": ["going", "free", "here", "ready", "coming"],
        "have you": ["been", "seen", "heard", "eaten", "tried"],
        "can you": ["send", "check", "help", "tell", "let"],
        "could you": ["send", "check", "help", "tell", "let"],
        "would you": ["like", "mind", "be", "want"],
        "will you": ["be", "go", "come", "let"],
        "what is": ["the", "your", "this", "that", "it", "going"],
        "i love": ["you", "it", "that", "this", "to", "the"],
        "heading to": ["the", "work", "home", "bed", "town", "sleep"],
        "hope you": ["are", "have", "get", "feel", "enjoy", "can"],
        "how are": ["you", "things", "your", "we", "they"],
        "see you": ["soon", "later", "there", "tomorrow", "then"],
        "sounds good": ["to", "for", "with"],
        "call you": ["back", "later", "tomorrow", "when", "soon"],
        "to you": ["later", "soon", "tomorrow"],
        "send me": ["the", "a", "your", "an"],
        "me the": ["details", "link", "file", "address", "report"],
        "so much": ["for"],
        "by the": ["way"],
        "based on": ["what", "the", "your", "my", "this"],
        "and it": ["worked", "is", "was", "will"],
        "it worked": ["well", "perfectly", "fine"],
        "you are": ["welcome", "going", "doing", "right", "free"],
        "much for": ["your", "the", "everything"],
        "for your": ["help", "time", "reply", "patience"],
        "me know": ["if", "when", "what"],
        "know if": ["you"],
        "if you": ["need", "have", "can", "want", "are"],
        "you have": ["any", "a", "time"],
        "have any": ["questions", "updates"],
        "a little": ["bit", "late", "more"],
        "running a": ["little", "bit"],
        "i will": ["be", "call", "send", "check", "let"],
        "will call": ["you"],
    ]

    private static let commonThreeWordContinuations: [String: [String]] = [
        "where did you": ["go?", "disappear?", "put it?", "find it?", "get it?", "stay?"],
        "what did you": ["say?", "do?", "get?", "mean?", "think?", "buy?"],
        "when did you": ["get back?", "get here?", "leave?", "arrive?", "send it?"],
        "how did you": ["do that?", "get there?", "find it?", "know?"],
        "why did you": ["do that?", "say that?", "leave?", "ask?"],
        "where are you": ["going?", "right now?", "at?", "staying?"],
        "what are you": ["doing?", "up to?", "thinking?", "eating?"],
        "am heading to": ["the office now.", "work now.", "bed soon.", "meet you."],
        "i hope you": ["are doing well!", "have a great day!", "feel better soon!"],
        "when are you": ["coming back?", "free?", "leaving?", "getting here?"],
        "how are you": ["doing?", "feeling?", "today?"],
        "why are you": ["asking?", "laughing?", "up so late?"],
        "what do you": ["think?", "want to do?", "mean?", "need?"],
        "where do you": ["want to go?", "live?", "work?"],
        "when do you": ["want to meet?", "get off?", "leave?"],
        "how do you": ["know?", "do it?", "feel about it?"],
        "what have you": ["been up to?", "done?", "found?"],
        "where have you": ["been?", "gone?"],
        "i don't know": ["what to do", "where it is", "if I can", "yet"],
        "do you want": ["to go?", "to eat?", "some?", "me to check?"],
        "do you know": ["where it is?", "what happened?", "when it starts?"],
        "can you please": ["send me that?", "check on that?", "let me know?"],
        "let me know": ["when you're free", "what you think", "if you need anything"],
        "i'm going to": ["bed now", "get some food", "check on that", "head out soon"],
        "i need to": ["get some sleep", "go now", "check on that", "buy some"],
        "i want to": ["go home", "see you", "get something to eat"]
    ]

    private static let commonTwoWordContinuations: [String: [String]] = [
        "i am": ["on my way", "not sure yet", "going to check", "sorry for the delay"],
        "i'm not": ["sure yet", "available right now", "going to make it"],
        "i'm in": ["the car", "a meeting", "bed now", "town today"],
        "i'm on": ["my way", "the phone", "it right now"],
        "i'm at": ["home right now", "work right now", "the store"],
        "i'll be": ["there soon", "right back", "home soon", "in touch"],
        "i just": ["got home", "woke up", "forgot about that", "wanted to check"],
        "i think": ["so too", "we should go", "that works", "it looks good"],
        "i thought": ["you were there", "we could go", "about that"],
        "i hope": ["you are doing well", "everything is good", "to see you soon"],
        "i want": ["to go out", "to see you", "to check on that"],
        "i need": ["to check that", "to go now", "some help with"],
        "i have": ["to go now", "a question about", "been busy today"],
        "i don't": ["know yet", "think so", "have it right now"],
        "i didn't": ["see that", "know about that", "get a chance"],
        "i can't": ["make it today", "find it right now", "wait to see you"],
        "are you": ["free today?", "free later?", "on your way?", "available right now?"],
        "are we": ["still on?", "meeting today?", "going out?"],
        "do you": ["want to go?", "have time today?", "know where it is?"],
        "do we": ["need anything?", "have time?", "want to go?"],
        "did you": ["go?", "disappear?", "get it?", "see that?", "find it?", "make it home?"],
        "have you": ["been there?", "seen it?", "eaten yet?", "heard back?"],
        "can you": ["send me that?", "let me know?", "check on that?"],
        "could you": ["send me the details?", "let me know?", "check on that?"],
        "would you": ["like to go?", "be free later?", "mind checking?"],
        "will you": ["be free today?", "be there soon?", "let me know?"],
        "want to": ["go out later?", "meet up today?", "check it out?"],
        "need to": ["check on that", "get back to you", "head out soon"],
        "going to": ["be a little late", "check right now", "head home soon"],
        "have to": ["go right now", "check on that", "finish this first"],
        "where did": ["you go?", "you put it?", "you find it?", "that go?"],
        "what did": ["you say?", "you do?", "you get?", "they say?"],
        "when did": ["you get back?", "you leave?", "that happen?"],
        "how did": ["it go?", "you do that?", "you find it?"],
        "why did": ["you do that?", "that happen?", "you ask?"],
        "what is": ["the address?", "the plan for today?", "going on?"],
        "what are": ["you up to?", "you doing today?", "the details?"],
        "where are": ["you right now?", "you going?", "we meeting?"],
        "where were": ["you earlier?", "you going?", "we supposed to meet?"],
        "how are": ["you doing today?", "things going?", "you feeling?"],
        "how long": ["will it take?", "are you staying?", "until you're ready?"],
        "how much": ["is it?", "does it cost?", "longer will it be?"],
        "let me": ["know when you're free", "check on that", "get back to you"],
        "on my": ["way there now", "way home", "phone right now"],
        "at the": ["moment I'm busy", "hotel right now", "office right now"],
        "in the": ["morning works best", "meantime let's wait", "same place"],
        "thank you": ["so much!", "for the update!", "for letting me know!"],
        "thanks for": ["letting me know!", "the update!", "helping out!"],
        "sounds good": ["to me!", "see you then!", "let's do it!"],
        "see you": ["later today!", "in a bit!", "tomorrow!"],
        "i love": ["it!", "this so much!", "that idea!", "to hear that!"],
        "heading to": ["the office now.", "work now.", "bed soon."],
        "hope you": ["are doing well!", "have a great day!", "feel better soon!"]
    ]

    private static let commonContinuationPhrases: [String: [String]] = [
        "forgot": ["where you were", "what you said", "to tell you", "about that"],
        "forget": ["about it", "to tell you", "where you were", "what I said"],
        "remember": ["where you were", "what you said", "when we met"],
        "where": ["did you go?", "did you disappear?", "are you?", "are you going?", "is it?"],
        "what": ["is this?", "is that?", "are you doing?", "you said", "happened there", "time are you free", "do you think"],
        "when": ["you are free", "are you coming", "did you get back"],
        "know": ["where you are", "what you mean", "if you are free"],
        "think": ["about it", "we should go", "so too"],
        "want": ["to go out", "to see you", "to check on"],
        "need": ["to check that", "to go now", "to talk to you"],
        "going": ["to be there", "home now", "to check on"],
        "just": ["got home", "woke up", "checking in", "forgot about that"],
        "sorry": ["for the delay", "I missed that", "about that"],
        "thanks": ["for letting me know", "for the update", "so much"],
        "thank": ["you so much", "you for the update"]
    ]

    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "you", "are", "was", "were",
        "have", "has", "had", "not", "but", "what", "when", "where", "how", "who",
        "from", "your", "just", "now", "can", "will", "would", "could", "should",
        "timezone", "time", "app", "window", "selected", "visible", "untitled",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "http", "https", "www", "com", "org", "net", "search", "lookup", "query",
        "email", "follow", "details", "chat", "message", "reply", "website", "link", "url",
        "notes", "writing", "body", "google", "chrome", "safari", "firefox", "arc",
        "messages", "whatsapp", "slack", "discord", "telegram", "mail", "outlook",
        "spark", "textedit", "obsidian", "notion", "terminal", "iterm", "iterm2", "xcode", "cursor"
    ]

    private static let genericAnchorStopwords: Set<String> = stopWords.union([
        "to", "in", "on", "at", "of", "it", "is", "be", "do", "me", "my", "we", "am",
        "so", "if", "or", "an", "as", "by", "he", "she", "they", "love", "good", "hope", "know", "let"
    ])

    enum UserPersona: String, CaseIterable {
        case auto, tech, business, casual

        var label: String {
            switch self {
            case .auto: return "Auto"
            case .tech: return "Tech"
            case .business: return "Business"
            case .casual: return "Casual"
            }
        }
        var shortLabel: String {
            switch self {
            case .auto: return "Auto"
            case .tech: return "Tech"
            case .business: return "Biz"
            case .casual: return "Cas"
            }
        }
    }

    static var activePersona: UserPersona {
        get {
            let raw = UserDefaults.standard.string(forKey: "AIKeyboardPersona") ?? "auto"
            return UserPersona(rawValue: raw) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "AIKeyboardPersona")
        }
    }

    static func effectivePersona(for context: String) -> UserPersona {
        if activePersona != .auto { return activePersona }
        if isTechContext(context) { return .tech }
        let lower = context.lowercased()
        if ["proposal", "invoice", "meeting", "deadline", "client", "budget", "schedule", "quarter"].contains(where: { lower.contains($0) }) {
            return .business
        }
        return .auto
    }

    static func isTechContext(_ context: String) -> Bool {
        let lower = context.lowercased()
        let techApps = ["xcode", "code", "cursor", "terminal", "iterm", "github", "gitlab", "jira", "linear", "postman", "docker"]
        if techApps.contains(where: { lower.contains("app: \($0)") || lower.contains($0) }) { return true }
        let techTerms: Set<String> = [
            "api", "bug", "deploy", "build", "server", "repo", "branch", "merge", "pr",
            "docker", "kubernetes", "sql", "endpoint", "latency", "error", "crash", "stack",
            "fix", "commit", "push", "test", "swift", "python", "typescript", "react",
            "database", "staging", "production", "backend", "frontend", "logs", "timeout"
        ]
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var hits = 0
        for t in tokens where techTerms.contains(t) {
            hits += 1
            if hits >= 2 { return true }
        }
        return false
    }

    private static let techVocabulary: [String] = [
        "deploy", "deployment", "debug", "endpoint", "refactor", "latency", "payload",
        "schema", "migration", "pipeline", "container", "rollback", "merge", "branch",
        "commit", "rebase", "stacktrace", "timeout", "cache", "webhook", "auth",
        "token", "staging", "production", "hotfix", "database", "backend", "frontend",
        "async", "sync", "repository", "pull", "build", "release", "logs"
    ]

    private static let businessVocabulary: [String] = [
        "deliverable", "stakeholder", "timeline", "proposal", "alignment", "followup",
        "quarterly", "schedule", "budget", "milestone", "agenda", "approval", "review",
        "invoice", "contract", "priority", "summary", "update", "confirm", "coordinate"
    ]

    private static let casualVocabulary: [String] = [
        "awesome", "totally", "definitely", "hangout", "tonight", "weekend", "chill",
        "amazing", "excited", "laughing", "honestly", "basically", "seriously", "literally"
    ]

    /// Captured-context words ranked by salience, not dictionary frequency:
    /// recent, quoted/copy lines, imperatives, questions and names score
    /// highest. Common words ("done", "thanks") are not filtered out --
    /// extractKeywords' rank>=400 topic filter made them unreachable as
    /// completions, so "Tell me done" + "D" offered nothing.
    static func salientContextScores(in context: String) -> [(word: String, score: Double)] {
        let text = stripMetadata(from: context)
        guard !text.isEmpty else { return [] }
        var quoted = Set<String>()
        for pair in ["\"", "\u{201c}", "`"] {
            let close = pair == "\u{201c}" ? "\u{201d}" : pair
            var rest = Substring(text)
            while let a = rest.range(of: pair), let b = rest[a.upperBound...].range(of: close) {
                for w in rest[a.upperBound..<b.lowerBound].lowercased().split(whereSeparator: { !$0.isLetter }) { quoted.insert(String(w)) }
                rest = rest[b.upperBound...]
            }
        }
        let stop: Set<String> = ["the","a","an","and","or","but","if","then","of","at","by","for","with","about","into","after","over","between","out","before","under","is","are","was","were","be","been","have","has","had","will","would","should","can","could","may","might","must","i","you","he","she","it","we","they","me","him","her","us","them","my","your","his","its","our","their","this","that","these","those","am","as","in","on","to","from","so","than","too","very","just","not"]
        let imperatives: Set<String> = ["tell","say","write","type","send","reply","answer","confirm","check","please","ask","call","text","email","share","copy","paste","quote","note","remember","try","make","give","show","read","look","keep","add","remove","update","fix","run","open","close","start","stop","wait","let","use","take","put","set","get","bring","find","help"]
        struct Tok { let raw: String; let word: String; let sentence: Int; let first: Bool }
        var toks: [Tok] = []; var sentence = 0; var first = true
        var terminators: [Int: Character] = [:]; var cur = ""
        func flush() { if !cur.isEmpty { toks.append(Tok(raw: cur, word: cur.lowercased(), sentence: sentence, first: first)); first = false; cur = "" } }
        for ch in text {
            if ch.isLetter || (ch == "'" && !cur.isEmpty) { cur.append(ch) } else {
                flush()
                if ch == "." || ch == "!" || ch == "?" || ch.isNewline || ch == "|" { terminators[sentence] = ch; sentence += 1; first = true }
            }
        }
        flush()
        guard !toks.isEmpty else { return [] }
        let lastSentence = toks.map(\.sentence).max() ?? 0
        var firstWord: [Int: String] = [:]
        for t in toks where firstWord[t.sentence] == nil { firstWord[t.sentence] = t.word }
        var best: [String: Double] = [:]; var lastPos: [String: Int] = [:]; var counts: [String: Int] = [:]
        for (idx, t) in toks.enumerated() {
            let w = t.word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            guard w.count >= 2, !stop.contains(w) else { continue }
            var score = 2.0 * Double(idx + 1) / Double(toks.count)
            let segDist = lastSentence - t.sentence
            if segDist >= 0 && segDist < 5 { score += [1.5, 0.9, 0.55, 0.35, 0.2][segDist] }
            if terminators[t.sentence] == "?" { score += 1.0 }
            if let fw = firstWord[t.sentence], imperatives.contains(fw) { score += t.first ? 0.5 : 2.0 }
            if quoted.contains(w) { score += 3.0 }
            let directiveVerbs: Set<String> = ["tell", "say", "reply", "respond", "answer", "send", "type", "write"]
            if idx > 0 { let prev = toks[max(0, idx - 4)..<idx].filter { $0.sentence == t.sentence }; if prev.contains(where: { directiveVerbs.contains($0.word) }) { score = max(score, 4.8) } }
            if !t.first, let f = t.raw.first, f.isUppercase { score += 1.5 }
            if t.raw.count > 2, t.raw == t.raw.uppercased() { score += 0.5 }
            counts[w, default: 0] += 1; lastPos[w] = idx
            if score > (best[w] ?? -1) { best[w] = score }
        }
        return best.map { (word: $0.key, score: $0.value + min(0.9, 0.3 * Double(max(0, (counts[$0.key] ?? 1) - 1)))) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : (lastPos[$0.word] ?? 0) > (lastPos[$1.word] ?? 0) }
    }

    static func contextWordMatches(prefix: String, in conversationContext: String, limit: Int = 4) -> [String] {
        let lowerPrefix = prefix.lowercased()
        guard !conversationContext.isEmpty else { return [] }
        if lowerPrefix.isEmpty { return Array(salientContextScores(in: conversationContext).prefix(limit).map(\.word)) }
        return salientContextScores(in: conversationContext)
            .filter { $0.word.hasPrefix(lowerPrefix) && $0.word != lowerPrefix }
            .prefix(limit).map(\.word)
    }

    // v1.51: a salient imperative/recent context word matching the prefix is slot 1.
    // guessWords personal/dictionary slots and later rerankers must not demote it
    // (real Mac: context "tell me done", typed D, Done was not first).
    /// v1.59: diagnostic fields derived from the FINAL row actually shown.
    /// pinned is true only when re-running pinContextPick on that row keeps
    /// its first candidate and that candidate clears the pin threshold.
    static func panelDiagnosticFields(finalRow: [String], context: String, prefix: String, atStart: Bool) -> (topCandidate: String, pinned: Bool, contextScore: Double) {
        guard let top = finalRow.first else { return ("-", false, 0) }
        let score = salientContextScores(in: context).first(where: { $0.word == top.lowercased() })?.score ?? 0
        let repinned = pinContextPick(finalRow, prefix: prefix, context: context, atStart: atStart)
        return (top, score >= 3.5 && repinned.first == top, score)
    }
    static func pinContextPick(_ row: [String], prefix: String, context: String, atStart: Bool) -> [String] {
        guard let top = salientContextScores(in: context).first(where: { $0.word.hasPrefix(prefix.lowercased()) && $0.word != prefix.lowercased() }), top.score >= 3.5 else { return row }
        let pick = top.word
        let cased = (atStart || prefix.first?.isUppercase == true) ? pick.prefix(1).uppercased() + pick.dropFirst() : pick
        return [cased] + row.filter { $0.lowercased() != pick }
    }

    static func contextPhraseMatches(prefix: String, in conversationContext: String, limit: Int = 4) -> [String] {
        let lowerPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lowerPrefix.count >= 1, !conversationContext.isEmpty else { return [] }
        let stripped = stripMetadata(from: conversationContext)
        let words = stripped.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        guard words.count >= 2 else { return [] }
        var seen = Set<String>()
        var phrases: [String] = []
        for i in stride(from: words.count - 2, through: 0, by: -1) {
            let w0 = words[i].lowercased()
            if w0.hasPrefix(lowerPrefix), w0 != lowerPrefix, !stopWords.contains(w0) {
                let w1 = words[i + 1]
                let phrase = (i + 2 < words.count && !stopWords.contains(w1.lowercased()) && words[i + 2].count >= 3 && !stopWords.contains(words[i + 2].lowercased()))
                    ? "\(words[i]) \(w1) \(words[i + 2])"
                    : "\(words[i]) \(w1)"
                if seen.insert(phrase.lowercased()).inserted {
                    phrases.append(phrase)
                    if phrases.count >= limit { break }
                }
            }
        }
        return phrases
    }

    private static func stripMetadata(from text: String) -> String {
        var cleaned = text
        for pattern in ["App:\\s*[^|\\]\\n]+", "Window:\\s*[^|\\]\\n]+", "Field:\\s*[^|\\]\\n]+", "Focused:\\s*[^|\\]\\n]+", "Timezone:\\s*[^|\\]\\n]+", "Time:\\s*[^|\\]\\n]+"] {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        return cleaned
    }

    private static func extractKeywords(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let cleaned = stripMetadata(from: text)
        let rawTokens = cleaned
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { token in
                token.count >= 3 && token.count <= 24
                    && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                    && !stopWords.contains(token.lowercased())
                    // Very common function words ("already", "here") aren't topics.
                    && (TypoCorrector.shared.rank(of: token.lowercased()) ?? Int.max) >= 400
            }
        var seen = Set<String>()
        var unique: [String] = []
        for token in rawTokens.reversed() {
            let key = token.lowercased()
            if seen.insert(key).inserted {
                unique.append(token)
            }
        }
        return unique
    }

    private func completionSuffix(of fullSentence: String, head: String) -> String? {
        guard !head.isEmpty else { return fullSentence }
        let fullLower = fullSentence.lowercased()
        let headLower = head.lowercased()
        guard fullLower.hasPrefix(headLower), fullSentence.count > head.count else { return nil }
        let nextIdx = fullSentence.index(fullSentence.startIndex, offsetBy: head.count)
        guard fullSentence[nextIdx].isWhitespace else { return nil }
        let tail = String(fullSentence.dropFirst(head.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return tail.isEmpty ? nil : tail
    }

    private func buildLivePhrases(typedWords: [String], hasTrailingSpace: Bool, maxCount: Int) -> [String] {
        guard !typedWords.isEmpty else { return [] }
        let lastRaw = typedWords.last!
        let prevRaw = typedWords.count >= 2 ? typedWords[typedWords.count - 2] : ""

        var startingChains: [[String]] = []
        if hasTrailingSpace {
            let nextWords = prefixMatches(prefix: "", previousWord: lastRaw, limit: maxCount)
            for next in nextWords {
                startingChains.append(typedWords + [next])
            }
        } else {
            let completions = prefixMatches(prefix: lastRaw, previousWord: prevRaw, limit: maxCount)
            for comp in completions {
                var base = Array(typedWords.dropLast())
                let normalized = (lastRaw.first?.isUppercase == true && comp.first != nil)
                    ? (comp.first!.uppercased() + comp.dropFirst())
                    : comp
                base.append(normalized)
                startingChains.append(base)
            }
            if startingChains.isEmpty {
                startingChains.append(typedWords)
            }
        }

        var phrases: [String] = []
        for chain in startingChains {
            var words = chain
            if words.contains(where: { Self.commonTypoCorrections[$0.lowercased()] != nil }) { continue }
            var used = Set(words.map { $0.lowercased() })
            for _ in 0..<3 {
                guard let tail = words.last else { break }
                let nextCandidates = prefixMatches(prefix: "", previousWord: tail, limit: 3)
                guard let next = nextCandidates.first(where: {
                    let lw = $0.lowercased()
                    return !used.contains(lw) && Self.commonEnglishWordSet.contains(lw)
                }) else { break }
                words.append(next)
                used.insert(next.lowercased())
                if words.count >= 6 { break }
            }
            if words.count >= 3 && words.count > typedWords.count {
                phrases.append(words.joined(separator: " "))
            }
        }
        return Array(phrases.prefix(maxCount))
    }

    func recentStyleSnippets(limit: Int = 3) -> [String] {
        queue.sync {
            guard let db else { return [] }
            let sql = "SELECT sentence FROM style_sentences ORDER BY last_used DESC LIMIT ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_int(stmt, 1, Int32(limit))
            var results: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    results.append(String(cString: cStr))
                }
            }
            return results
        }
    }

    func topWords(limit: Int = 5) -> [String] {
        let raw: [String] = queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT word
            FROM ngrams
            GROUP BY lower(word)
            ORDER BY SUM(count) DESC, MAX(last_used) DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit * 4))

            var results: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    results.append(String(cString: cStr))
                }
            }
            return results
        }
        // Only real, common words as generic next-word fillers: never a typo or a rare one-off.
        let fetched: [String] = raw.filter { (w: String) -> Bool in
            let lw = w.lowercased()
            let common = Self.commonEnglishWordSet.contains(lw) || TypoCorrector.shared.isCommonWord(lw)
            return common && self.typoCorrection(for: lw) == nil
        }
        let defaults = ["the", "I", "to", "you", "and"]
        var seen = Set(fetched.map { $0.lowercased() })
        return Array((fetched + defaults.filter { seen.insert($0.lowercased()).inserted }).prefix(limit))
    }

    private static let commonEnglishWords: [String] = [
        "the", "be", "to", "of", "and", "a", "in", "that", "have", "I",
        "it", "for", "not", "on", "with", "he", "as", "you", "do", "at",
        "this", "but", "his", "by", "from", "they", "we", "say", "her", "she",
        "or", "an", "will", "my", "one", "all", "would", "there", "their", "what",
        "so", "up", "out", "if", "about", "who", "get", "which", "go", "me",
        "when", "make", "can", "like", "time", "no", "just", "him", "know", "take",
        "people", "into", "year", "your", "good", "some", "could", "them", "see", "other",
        "than", "then", "now", "look", "only", "come", "its", "over", "think", "also",
        "back", "after", "use", "two", "how", "our", "work", "first", "well", "way",
        "even", "new", "want", "because", "any", "these", "give", "day", "most", "us",
        "is", "are", "was", "were", "been", "am", "has", "had", "did", "does",
        "hello", "hi", "hey", "bye", "baby", "thanks", "thank", "please", "sorry", "okay",
        "yes", "yeah", "nope", "maybe", "sure", "great", "nice", "cool", "love", "miss",
        "home", "house", "office", "room", "car", "phone", "call", "text", "message", "email",
        "today", "tomorrow", "tonight", "yesterday", "morning", "afternoon", "evening", "night", "week", "weekend",
        "soon", "later", "already", "still", "always", "never", "often", "sometimes", "usually", "really",
        "very", "much", "many", "more", "little", "few", "long", "short", "big", "small",
        "right", "left", "here", "where", "why", "who", "whose", "whom", "before", "during",
        "going", "coming", "heading", "leaving", "working", "doing", "making", "looking", "getting", "trying",
        "waiting", "eating", "drinking", "sleeping", "walking", "driving", "running", "talking", "meeting", "calling",
        "need", "help", "find", "tell", "ask", "feel", "try", "leave", "call", "keep",
        "let", "begin", "seem", "talk", "turn", "start", "might", "show", "hear", "play",
        "run", "move", "live", "believe", "hold", "bring", "happen", "write", "provide", "sit",
        "stand", "lose", "pay", "meet", "include", "continue", "set", "learn", "change", "lead",
        "understand", "watch", "follow", "stop", "create", "speak", "read", "allow", "add", "spend",
        "grow", "open", "walk", "win", "offer", "remember", "consider", "appear", "buy", "wait",
        "serve", "die", "send", "expect", "build", "stay", "fall", "cut", "reach", "kill",
        "remain", "suggest", "raise", "pass", "sell", "require", "report", "decide", "pull", "dinner",
        "lunch", "breakfast", "coffee", "tea", "water", "food", "happy", "tired", "busy", "free",
        "ready", "done", "late", "early", "fine", "bad", "best", "better", "worse", "same",
        "different", "next", "last", "own", "able", "true", "false", "real", "full", "easy",
        "hard", "fast", "slow", "hot", "cold", "warm", "rain", "sun", "friend", "family",
        "status", "update", "check", "running", "server", "dashboard", "desk", "plan", "trade", "trades",
        "replied", "replies", "replying", "reply", "received", "responded", "returned", "reached",
        "reviewed", "removed", "reminded", "reported", "requested", "resolved", "checked", "updated",
        "tried", "started", "finished", "worked", "sent", "seen", "done", "gone", "taken", "given",
        "written", "spoken", "broken", "chosen", "known", "shown", "told", "said", "made", "found",
        "heard", "left", "kept", "felt", "paid", "met", "built", "bought", "brought", "thought",
        "forgot", "forget", "forgetting", "forgets", "forgotten", "forgive", "forgave", "forgiven",
        "remembered", "slept", "woke", "woken", "ate", "eaten", "drank", "drunk", "fell", "fallen",
        "wrote", "grew", "grown", "knew", "three", "through", "throw", "threw", "thrown", "drove", "driven", "stole", "stolen",
        "wore", "worn", "tore", "torn", "beat", "beaten", "hid", "hidden", "ran", "swam",
        "began", "begun", "sang", "sung", "rang", "rung", "shook", "shaken", "took", "gave",
        "came", "went", "got", "gotten", "sat", "stood", "understood", "lost", "won", "held",
        "led", "fed", "meant", "spent", "lent", "bent", "caught", "taught", "fought", "sought",
        "special", "arrangement", "available", "booking", "hotel", "offer", "stay",
        "everything", "something", "anything", "nothing", "everyone", "someone", "anyone", "everybody", "somebody", "nobody",
        "probably", "definitely", "actually", "honestly", "seriously", "literally", "especially", "basically", "apparently", "obviously",
        "without", "through", "against", "instead", "however", "although", "whether", "whatever", "whenever", "wherever",
        "problem", "question", "answer", "reason", "decision", "choice", "option", "options", "detail", "details",
        "promise", "promised", "expect", "expected", "arrive", "arrived", "cancel", "cancelled", "confirm", "confirmed",
        "schedule", "scheduled", "appointment", "reservation", "reserved", "reserve", "booked", "address", "location", "number",
        "minute", "minutes", "hour", "hours", "month", "months", "years", "money", "price", "cost",
        "order", "ordered", "deliver", "delivered", "delivery", "pickup", "restaurant", "hospital", "airport", "flight",
        "ticket", "tickets", "passport", "luggage", "table", "menu", "bill", "receipt", "payment", "deposit",
        "excited", "worried", "nervous", "hungry", "thirsty", "sleepy", "bored", "angry", "upset", "crazy",
        "funny", "weird", "awesome", "amazing", "terrible", "horrible", "perfect", "wonderful", "beautiful", "handsome",
        "pretty", "cute", "sweet", "smart", "helpful", "important", "possible", "impossible", "necessary", "similar",
        "serious", "careful", "comfortable", "convenient", "expensive", "cheap", "worth", "traveling", "flying", "cooking",
        "cleaning", "shopping", "watching", "reading", "listening", "playing", "studying", "learning", "teaching", "helping",
        "checking", "texting", "sending", "staying", "asking", "telling", "saying", "thinking", "knowing", "feeling",
        "wanting", "needing", "having", "taking", "giving", "finding", "keeping", "using", "showing", "putting",
        "bringing", "buying", "paying", "loving", "missing", "hoping", "wishing", "explain", "explained", "understand",
        "clear", "world", "word", "project", "beauty", "comfort", "importance", "definite",
        "spelling", "receive", "separate", "occurred", "luck", "until"
    ]

    private static let commonEnglishWordSet: Set<String> = Set(commonEnglishWords.map { $0.lowercased() })

    private static let commonTypoCorrections: [String: String] = [
        "teh": "the",
        "tehe": "the",
        "thx": "thanks",
        "helo": "hello",
        "recieve": "receive",
        "adress": "address",
        "adres": "address",
        "seperate": "separate",
        "occured": "occurred",
        "wierd": "weird",
        "definitly": "definitely",
        "definately": "definitely",
        "improtant": "important",
        "beutiful": "beautiful",
        "comforatble": "comfortable",
        "speling": "spelling",
        "wich": "which",
        "tomorow": "tomorrow",
        "tommorrow": "tomorrow",
        "untill": "until",
        "becuase": "because",
        "beleive": "believe",
        "freind": "friend"
    ]

    /// Apostrophe-less contractions; applied on commit (not while the word is still being typed).
    private static let contractionFixes: [String: String] = [
        "dont": "don't", "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't",
        "werent": "weren't", "arent": "aren't", "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't",
        "couldnt": "couldn't", "shouldnt": "shouldn't", "wouldnt": "wouldn't", "cant": "can't", "wont": "won't",
        "im": "I'm", "ive": "I've", "youre": "you're", "youve": "you've", "youll": "you'll",
        "theyre": "they're", "theyve": "they've", "thats": "that's", "whats": "what's", "theres": "there's",
        "wheres": "where's", "hows": "how's", "aint": "ain't", "wouldve": "would've", "couldve": "could've",
        "shouldve": "should've", "alot": "a lot"
    ]

    /// Chat slang, tech words and common Hinglish that must never be "corrected".
    private static let protectedWords: Set<String> = [
        "lol", "lmao", "omg", "btw", "idk", "tbh", "imo", "imho", "brb", "ttyl", "pls", "plz", "ok", "okay",
        "ya", "yea", "nah", "haha", "hahaha", "hehe", "hmm", "umm", "gonna", "wanna", "gotta", "kinda", "sorta",
        "dunno", "yep", "nope", "bro", "sis", "wifi", "app", "apps", "emoji", "ios", "android", "mac", "macbook",
        "iphone", "ipad", "google", "gmail", "whatsapp", "zoom", "uber", "grab", "ai", "api", "url", "http",
        "screenshot", "screenshots", "thumbnail", "thumbnails", "autocomplete", "autocorrect", "voicemail", "bluetooth", "podcast", "playlist", "emojis", "selfie", "livestream", "offline", "online", "chatbot", "keyboard", "keyboards", "temkarkey", "youtube", "macos", "paypal", "linkedin", "instagram", "telegram", "spotify", "netflix", "amazon", "airbnb", "agoda",
        "https", "www", "com", "github", "xcode", "gradle", "kotlin", "adb", "apk", "danang", "pattaya", "jomtien", "gemini", "chatgpt", "claude", "grok", "binance", "crypto",
        "kya", "hai", "hain", "nahi", "nahin", "haan", "acha", "accha", "achha", "theek", "thik", "kaise",
        "kaisa", "kaha", "kahan", "kab", "kyun", "kyu", "kuch", "bhi", "aur", "mein", "tum", "aap", "hum",
        "yaar", "bhai", "chalo", "abhi", "baad", "pehle", "karo", "karna", "kar", "raha", "rahi", "rahe",
        "gaya", "gayi", "hoga", "tha", "thi", "hoon", "mujhe", "tujhe", "kal", "aaj", "bas", "matlab", "sab",
        "wala", "wali", "toh", "phir", "kitna", "kitne", "kaun", "yeh", "woh", "bolo", "dekho", "samjha",
        "pata", "chahiye", "lekin", "sahi", "galat", "khana", "paani", "ghar", "dost"
    ]

    static let validTwoLetterWords: Set<String> = [
        "a", "i", "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me",
        "my", "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we", "ya", "yo", "ah", "eh", "uh"
    ]

    private let rejectionLock = NSLock()
    private static let rejectedDefaultsKey = "AIKeyboardRejectedAutocorrections"
    private static let undoneOnceDefaultsKey = "AIKeyboardUndoneOnceAutocorrections"
    private static let rejectedTSKey = "AIKeyboardRejectedAutocorrectionsTS"
    /// An undone autocorrection is respected for 14 days, then the fix comes back: a stale rejection
    /// can never block a common typo fix for good.
    private static let rejectionTTL: TimeInterval = 14 * 86400
    private lazy var rejectedAt: [String: Double] = {
        let d = UserDefaults.standard
        // Older builds kept permanent rejections; start clean so none of them blocks a fix any more.
        d.removeObject(forKey: Self.rejectedDefaultsKey)
        d.removeObject(forKey: Self.undoneOnceDefaultsKey)
        let now = Date().timeIntervalSince1970
        let stored = (d.dictionary(forKey: Self.rejectedTSKey) as? [String: Double]) ?? [:]
        return stored.filter { now - $0.value < Self.rejectionTTL }
    }()
    /// Caller holds rejectionLock.
    private func isRejected(_ lower: String) -> Bool {
        guard let t = rejectedAt[lower] else { return false }
        return Date().timeIntervalSince1970 - t < Self.rejectionTTL
    }

    /// Total times the user committed this word, in any context.
    func userWordCount(_ word: String) -> Int {
        let lower = word.lowercased()
        return queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE lower(word) = ?;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }

    /// A real word the user meant: dictionary, protected slang/tech/Hinglish, a word the user
    /// refused to have corrected, or one they have committed at least twice.
    func isValidWord(_ word: String) -> Bool {
        let lower = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if userVocabHas(lower) { return true }
        if Self.commonTypoCorrections[lower] != nil || Self.contractionFixes[lower] != nil { return false }
        if Self.commonEnglishWordSet.contains(lower) || TypoCorrector.shared.contains(lower) { return true }
        if Self.protectedWords.contains(lower) { return true }
        rejectionLock.lock()
        let rejected = isRejected(lower)
        rejectionLock.unlock()
        if rejected { return true }
        return userWordCount(lower) >= 1
    }

    private func isDictionaryOrProtected(_ lower: String) -> Bool {
        if Self.commonEnglishWordSet.contains(lower) || TypoCorrector.shared.contains(lower) || Self.protectedWords.contains(lower) {
            return true
        }
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        return isRejected(lower)
    }

    /// True when the correction comes from the hand-written override map (always trusted).
    func isOverrideCorrection(_ word: String) -> Bool {
        let lower = word.lowercased()
        return Self.commonTypoCorrections[lower] != nil || Self.contractionFixes[lower] != nil
    }

    /// Typo fix for a word. Override map first, then the general dictionary corrector when the
    /// word is not a real word and the best candidate is a clear winner. isPartial: the word is
    /// still being typed, so skip it while it can still grow into a dictionary word.
    func typoCorrection(for word: String, isPartial: Bool = false) -> String? {
        let lower = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Never autocorrect a word he has typed before.
        if userVocabHas(lower) { return nil }
        if let fixed = Self.commonTypoCorrections[lower] { return fixed }
        if !isPartial, let fixed = Self.contractionFixes[lower] { return fixed }
        guard lower.count >= 3, lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        if isDictionaryOrProtected(lower) { return nil }
        let corrector = TypoCorrector.shared
        guard let best = corrector.bestCorrection(for: lower), best.confident else { return nil }
        // While a word is still being typed, leave it alone if it can grow into a real word, unless
        // it is an obvious slip of a very common word and every possible completion is rare
        // ("adn" -> "and", even though the rare "adnan" starts with "adn").
        if isPartial, let completionRank = corrector.bestCompletionRank(lower),
           !(best.distance <= 0.6 && best.rank < 1000 && completionRank > 20000) {
            return nil
        }
        // Words the user has typed repeatedly count as theirs, except obvious slips of very common
        // words (swapped/doubled letters such as "hte", "wiht", "thsi") that the history learned by mistake.
        // (A typo learned a few times by mistake, e.g. "acheive", still gets fixed; only a word typed
        // many times is treated as deliberate.)
        let uses = userWordCount(lower)
        if uses >= 1 && !(best.distance <= 0.6 && (best.rank < 1000 || (best.rank < 10000 && uses < 6))) { return nil }
        return best.word
    }

    /// Correction to write into the text field when a word is committed (space/punctuation/return).
    func autocorrection(for word: String) -> String? {
        typoCorrection(for: word, isPartial: false)
    }

    func agreementCorrection(for word: String, context: String) -> String? {
        let lower = word.lowercased()
        rejectionLock.lock()
        let rejected = isRejected(lower)
        rejectionLock.unlock()
        guard !rejected, !Self.numberAgreementOK(context: context, phrase: lower) else { return nil }
        let tokens = Self.ctxTokens(context).map { $0.lowercased() }
        guard let last = tokens.last else { return nil }
        let singular: [String: String] = ["are": "is", "have": "has", "do": "does"]
        let plural: [String: String] = ["is": "are", "has": "have", "does": "do"]
        var proposed: String?
        if ["he", "she", "it"].contains(last) {
            proposed = singular[lower]
            if proposed == nil, Self.thirdPersonBareVerbs.contains(lower) { proposed = Self.thirdPersonForm(lower) }
        } else if ["you", "we", "they"].contains(last) {
            proposed = plural[lower]
            if proposed == nil {
                proposed = Self.thirdPersonBareVerbs.first { Self.thirdPersonForm($0) == lower }
            }
        } else if last == "i" {
            proposed = lower == "is" || lower == "are" ? "am" : plural[lower]
        } else if let wantsPlural = Self.determinerNumber(last), !Self.adjectiveLike.contains(lower) {
            proposed = wantsPlural ? Self.pluralForm(lower) : Self.singularForm(lower)
        }
        guard let fix = proposed, fix != lower,
              TypoCorrector.shared.rank(of: fix) != nil,
              Self.numberAgreementOK(context: context, phrase: fix) else { return nil }
        return fix
    }

    /// The user undid an autocorrect. Their word is kept for the rest of this session; it is kept
    /// for good (and learned) only when they undo the same fix again in a later session, so one
    /// stray backspace doesn't switch off a correction like "becasue" -> "because" forever.
    func rejectAutocorrection(original: String) {
        let lower = original.lowercased()
        rejectionLock.lock()
        rejectedAt[lower] = Date().timeIntervalSince1970
        // Keep the 500 most recent.
        if rejectedAt.count > 500 {
            for k in rejectedAt.sorted(by: { $0.value < $1.value }).prefix(rejectedAt.count - 500).map({ $0.key }) { rejectedAt[k] = nil }
        }
        UserDefaults.standard.set(rejectedAt, forKey: Self.rejectedTSKey)
        rejectionLock.unlock()
    }

    /// Phrase suggestions that fit the sentence (round 7b policy, same on every platform):
    /// - mid-word ("Can you se"): a phrase may show when its first word completes the typed letters
    ///   and the rest fits (every later word is common, in the conversation, or one Jordan uses)
    /// - after a space: the first word must be among the top 6 next words or a strong bigram
    ///   (curated collocation, or used after the previous word at least twice)
    /// - at the start of a message: with a conversation to reply to, or a short phrase of common words
    /// - always: 2...maxWords words (1 at the start), no repeat of the previous word, no typos or
    ///   fragments, and no off-topic tails such as "see the pen". Saved sentences longer than
    ///   maxWords (old prompts, notes) never show. None beats a bad one.
    func relevantPhrases(_ phrases: [String], sentence: String, hasTrailingSpace: Bool, prefix: String,
                         previousWord: String, topWords: [String], hasConversation: Bool,
                         maxWords: Int = 6, limit: Int = 3, contextText: String = "") -> [String] {
        let atStart = sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let midWord = !atStart && !hasTrailingSpace && !prefix.isEmpty
        let agree = Set(topWords.prefix(6).map { $0.lowercased() })
        let prev = previousWord.lowercased()
        let typed = prefix.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let maxWords = min(maxWords, 6) // hard cap: phrase suggestions <= 6 words
        let phrases = phrases.enumerated().sorted { a, b in let ba = acceptanceBoost(context: sentence.isEmpty ? contextText : sentence, phrase: a.element); let bb = acceptanceBoost(context: sentence.isEmpty ? contextText : sentence, phrase: b.element); return ba != bb ? ba > bb : a.offset < b.offset }.map { $0.element }
        let ctxTokens = Set(contextText.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init))
        let phraseCtx: String = {
            if atStart { return "" }
            if midWord, sentence.lowercased().hasSuffix(typed), !typed.isEmpty { return String(sentence.dropLast(typed.count)) }
            return sentence
        }()
        var seen = Set<String>()
        var out: [String] = []
        for raw in phrases {
            guard let completion = Self.completionPhrase(raw, context: phraseCtx) else { continue }
            let phrase = completion.trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = phrase.split(separator: " ").map {
                $0.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            }.filter { !$0.isEmpty }
            guard let first = tokens.first, tokens.count <= maxWords, seen.insert(phrase.lowercased()).inserted else { continue }
            if midWord {
                guard tokens.count >= 2, first.hasPrefix(typed), first != typed else { continue }
                guard agree.contains(first) || (!["my", "your", "his", "her", "our", "their", "its", "the", "a", "an", "this", "that", "these", "those"].contains(prev) && (TypoCorrector.shared.rank(of: first) ?? Int.max) < 3000) else { continue }
            } else if !atStart {
                guard tokens.count >= 2 else { continue }
                guard agree.contains(first) || isStrongBigram(prev, first) else { continue }
                if !prev.isEmpty && tokens.contains(prev) { continue }
            }
            // Off-topic guard: every word after the first (all words at a start without
            // conversation) must be common, mentioned in the conversation, or one Jordan really uses.
            if !(atStart && hasConversation) {
                let checked = atStart ? tokens : Array(tokens.dropFirst())
                let supported = checked.allSatisfy { t in
                    let letters = t.filter { $0.isLetter || $0 == "'" || $0 == "’" }
                    if letters.isEmpty || t.contains(where: { $0.isNumber }) { return true }
                    if (TypoCorrector.shared.rank(of: letters) ?? Int.max) < 1500 { return true }
                    if ctxTokens.contains(letters) { return true }
                    return userWordCount(letters) >= 1 || userVocabHas(letters)
                }
                guard supported else { continue }
            }
            let clean = tokens.allSatisfy { t in
                let letters = t.filter { $0.isLetter || $0 == "'" || $0 == "’" }
                if letters.isEmpty || t.contains(where: { $0.isNumber }) { return true }
                if letters.contains("'") || letters.contains("’") { return true }
                if typoCorrection(for: letters) != nil { return false }
                return letters.count == 1 || isValidWord(letters)
            }
            guard clean else { continue }
            // v1.13: the phrase has to continue the words already typed, not merely start with a common word.
            let leadIsPill = agree.contains(first) || (midWord && first.hasPrefix(typed))
            guard phraseContinuesContext(context: phraseCtx, phrase: phrase, trustLead: leadIsPill) else { continue }
            out.append(phrase)
            if out.count == limit { break }
        }
        return out
    }

    /// Full-sentence recall: when the typed text (2+ words) is the start of a sentence typed before,
    /// the whole original sentence, verbatim (digits, +, emails, addresses). Stays on the device.
    func recalledSentence(startingWith typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.split(separator: " ").count >= 2 else { return nil }
        let escaped = t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        return queue.sync {
            guard let db else { return nil }
            var stmt: OpaquePointer?
            let sql = "SELECT sentence FROM style_sentences WHERE sentence LIKE ? || '%' ESCAPE '\\' AND length(sentence) > ? ORDER BY count DESC, last_used DESC LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, escaped, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(stmt, 2, Int32(t.count))
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: c)
        }
    }

    // MARK: - Learn once: exact-casing vocabulary and word pairs

    /// Token as typed: surrounding punctuation trimmed, + @ . # kept inside/leading, no whitespace.
    static func cleanToken(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead: Set<Character> = ["(", "\"", "“", "[", "{", "<", "'", "‘"]
        let trail: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "\"", "”", "]", "}", ">", "'", "’", "‘"]
        while let f = t.first, lead.contains(f) { t.removeFirst() }
        while let l = t.last, trail.contains(l) { t.removeLast() }
        guard t.count >= 2, t.count <= 64, !t.contains(where: { $0.isWhitespace }) else { return nil }
        guard t.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return t
    }

    /// Learn a word after a single use, keeping its exact casing (names, WhatsApp, emails, +84...).
    func recordToken(_ raw: String, previous: String = "") {
        guard let tok = Self.cleanToken(raw) else { return }
        let lower = tok.lowercased()
        if Self.isRepeatedLetterMash(lower) { return }
        guard Self.commonTypoCorrections[lower] == nil else { return }
        let letterish = tok.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
        if letterish {
            if lower.count == 2 && !Self.validTwoLetterWords.contains(lower) && !Self.protectedWords.contains(lower) { return }
            if typoCorrection(for: lower) != nil { return }
            if !Self.commonEnglishWordSet.contains(lower) && !Self.protectedWords.contains(lower) {
                let rank = TypoCorrector.shared.rank(of: lower)
                if lower.count == 3 && (rank ?? Int.max) >= 6000 { return }
                if rank == nil, let longer = TypoCorrector.shared.bestCompletionRank(lower), longer < 5000 { return }
                // v1.11: a committed token that is a typo/fragment of a common word is not learned either.
                if isLearnedFragmentOrTypo(lower) { return }
            }
        }
        // Sentence-start capital on an ordinary dictionary word is not his casing.
        var display = tok
        if tok.first?.isUppercase == true, tok.dropFirst().allSatisfy({ !$0.isUppercase }),
           Self.commonEnglishWordSet.contains(lower) || TypoCorrector.shared.contains(lower) { display = lower }
        if lower == "i" || lower.hasPrefix("i'") { display = "I" + lower.dropFirst() }
        let prevLower = Self.cleanToken(previous)?.lowercased() ?? ""
        // Round 11: a capital at the start of a sentence is the keyboard's auto-capital, not his casing for the word:
        // keep whatever casing he already has for it.
        if prevLower.isEmpty, display == tok, tok.first?.isUppercase == true, tok.dropFirst().allSatisfy({ !$0.isUppercase }), lower != "i", !lower.hasPrefix("i'"),
           let existing = userDisplay(lower) { display = existing }
        let now = Date().timeIntervalSince1970
        let disp = Self.unshout(display)
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT INTO user_vocab (lower, display, count, last_used) VALUES (?, ?, 1, ?) ON CONFLICT(lower) DO UPDATE SET display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END, count = count + 1, last_used = excluded.last_used;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, disp, -1, SQLITE_TRANSIENT)
                sqlite3_bind_double(stmt, 3, now)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
            if !prevLower.isEmpty {
                var s2: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT INTO user_pairs (prev, lower, display, count, last_used) VALUES (?, ?, ?, 1, ?) ON CONFLICT(prev, lower) DO UPDATE SET display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END, count = count + 1, last_used = excluded.last_used;", -1, &s2, nil) == SQLITE_OK {
                    sqlite3_bind_text(s2, 1, prevLower, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(s2, 2, lower, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(s2, 3, disp, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_double(s2, 4, now)
                    sqlite3_step(s2)
                }
                sqlite3_finalize(s2)
            }
        }
    }

    /// 1.3: a word that is not in the dictionary, that he typed fewer than 3 times, and that is a confident typo of a real word.
    func isLearnedSlip(_ word: String) -> Bool {
        let l = word.lowercased()
        guard l.count >= 4, l.allSatisfy({ $0.isASCII && $0.isLetter }), TypoCorrector.shared.rank(of: l) == nil,
              !TypoCorrector.shared.contains(l), !Self.commonEnglishWordSet.contains(l),
              !(l.first.flatMap { Self.uncensoredByFirstChar[$0] }?.contains(l) ?? false),   // a real word ("customize")
              Self.protectedWords.contains(l) == false else { return false }
        let n: Int = queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT count FROM user_vocab WHERE lower = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, l, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
        let g = userWordCount(l)
        // 1.4: never accepted as his word (not in his vocabulary) and seen fewer than 3 times: a slip ("coing").
        if n == 0 && g < 3, let b = TypoCorrector.shared.bestCorrection(for: l), b.word != l, b.distance <= 1.0 { return true }
        guard n < 3, g < 3, let b = TypoCorrector.shared.bestCorrection(for: l), b.confident, b.word != l else { return false }
        return true
    }

    /// 1.4: where the -ing pick goes: third, unless the third word is a common word ("really"), then fourth.
    static func ingSlot(_ words: [String]) -> Int {
        guard words.count >= 3 else { return words.count }
        let w3 = words[2].lowercased()
        return (commonEnglishWordSet.contains(w3) || (TypoCorrector.shared.rank(of: w3) ?? Int.max) < 1500) ? 3 : 2
    }

    /// 1.4: a phrase that is only a piece of ONE of his sentences (typed once) is offered only when the 3 words before it
    /// match that sentence too ("instead of above the typing spot" -> not after "Put it above the").
    func ownFragmentOK(context: String, phrase: String) -> Bool {
        let p = Self.ctxTokens(phrase).map { $0.lowercased() }
        guard p.count >= 2 else { return true }
        var c = Self.ctxTokens(context).map { $0.lowercased() }
        if !(context.last?.isWhitespace ?? true), !c.isEmpty { c.removeLast() }
        if c.isEmpty { return true }
        if p.count >= c.count, Array(p.prefix(c.count)) == c { return true }   // whole-sentence recall that repeats what he typed
        let needle = "%" + phrase.lowercased().replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%"
        let rows: [(String, Int)] = queue.sync {
            guard let db else { return [] }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT sentence, count FROM style_sentences WHERE lower(sentence) LIKE ? LIMIT 6;", -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, needle, -1, SQLITE_TRANSIENT)
            var out: [(String, Int)] = []
            while sqlite3_step(st) == SQLITE_ROW { if let t = sqlite3_column_text(st, 0) { out.append((String(cString: t), Int(sqlite3_column_int(st, 1)))) } }
            return out
        }
        guard rows.count == 1, rows[0].1 < 2 else { return true }   // not his, or a phrase he uses more than once
        if Self.extraTrigrams.contains(p.prefix(3).joined(separator: " ")) { return true }
        let s = Self.ctxTokens(rows[0].0).map { $0.lowercased() }
        let need = min(3, c.count)
        let tail = Array(c.suffix(need))
        guard s.count >= p.count else { return true }
        for i in 0...(s.count - p.count) where Array(s[i..<(i + p.count)]) == p {
            if i >= need, Array(s[(i - need)..<i]) == tail { return true }
            if i < need, i == c.count, Array(s[0..<i]) == tail { return true }
        }
        return false
    }

    /// How often he typed this word after any previous word (ngram table).
    func typedWordCount(_ lower: String) -> Int {
        queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(count),0) FROM ngrams WHERE word = ? COLLATE NOCASE;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }
    func userVocabCount(_ lower: String) -> Int {
        queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT count FROM user_vocab WHERE lower = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }

    func userVocabHas(_ lower: String) -> Bool {
        queue.sync {
            guard let db else { return false }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM user_vocab WHERE lower = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    /// Exact casing of a word he has typed (nil if never typed).
    /// 1.3: "YOU" typed in caps once is not his casing for a common word.
    /// 1.3: after a form of "be", the -ing verb to offer ("are cont" -> "continuing"), or nil when one is already in the top 3.
    static func ingPick(words: [String], prefix: String, previousWord: String?) -> String? {
        guard let pw = previousWord?.lowercased(), beForms.contains(pw), prefix.count >= 3,
              !words.prefix(3).contains(where: { $0.lowercased().hasSuffix("ing") }) else { return nil }
        let lp = prefix.lowercased()
        func ingForm(_ w: String) -> String? {
            let l = w.lowercased(); guard l.count >= 3, !l.hasSuffix("ing") else { return nil }
            var cands = [l + "ing"]
            if l.hasSuffix("e"), !l.hasSuffix("ee") { cands.insert(String(l.dropLast()) + "ing", at: 0) }
            if let last = l.last, !"aeiouwxy".contains(last) { cands.append(l + String(last) + "ing") }
            return cands.first { $0.hasPrefix(lp) && TypoCorrector.shared.rank(of: $0) != nil }
        }
        return words.prefix(8).lazy.compactMap { ingForm($0) }.first
            ?? TypoCorrector.shared.topCompletions(lp, limit: 40).first(where: { $0.hasSuffix("ing") && $0.count >= lp.count + 3 })
    }

    /// 1.3: singular vs plural from the nearest determiner ("the full sentence", "every 5 minutes", "these choices").
    /// 1.5: no determiner -> the form he types more often (2x), e.g. "the sentence suggestion".
    func numberAgreeHis(_ words: [String], context: String, prefix: String) -> [String] {
        // v1.74: final guard - after a possessive ("My what") drop question/function
        // words refilled by prefix-only steps; offer nouns (WhatsApp/name/number).
        var ctxTokens = context.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        if ctxTokens.last == prefix.lowercased() { ctxTokens.removeLast() }
        if let prev = ctxTokens.last, ["my", "your", "his", "her", "our", "their", "its"].contains(prev) {
            let banned: Set<String> = ["what", "whatever", "whatsoever", "whatso", "when", "where", "why", "who", "which", "while", "is", "are", "was", "were", "the", "a", "an"]
            let lp = prefix.lowercased()
            let nouns = ["WhatsApp", "name", "number", "phone", "email", "address", "wife", "husband", "friend", "family", "home", "work", "office", "car", "brother", "sister", "mother", "father"]
            var out = nouns.filter { lp.isEmpty || $0.lowercased().hasPrefix(lp) }
            for w in words where !banned.contains(w.lowercased()) && !out.contains(where: { $0.lowercased() == w.lowercased() }) { out.append(w) }
            return out
        }
        return Self.numberAgree(words, context: context, prefix: prefix, byUse: { a, b in
            let na = self.userWordCount(a), nb = self.userWordCount(b)
            guard max(na, nb) >= 3 else { return nil }
            let aIsPlural = Self.pluralForm(b) == a
            if na >= 2 * max(nb, 1) { return aIsPlural }
            if nb >= 2 * max(na, 1) { return !aIsPlural }
            return nil
        })
    }

    private static let singularDeterminers: Set<String> = ["a", "an", "one", "each", "every", "this", "that", "another", "single"]
    private static let pluralDeterminers: Set<String> = ["zero", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "many", "several", "these", "those", "few", "both", "multiple", "various"]
    private static let irregularPlurals: [String: String] = [
        "person": "people", "child": "children", "man": "men", "woman": "women",
        "foot": "feet", "tooth": "teeth", "mouse": "mice", "goose": "geese", "ox": "oxen"
    ]
    private static let invariantNouns: Set<String> = ["fish", "sheep", "deer", "species", "series", "news"]

    private static func determinerNumber(_ word: String) -> Bool? {
        if singularDeterminers.contains(word) { return false }
        if pluralDeterminers.contains(word) { return true }
        if let n = Double(word), n >= 0 { return n != 1 }
        let parts = word.split(separator: "-").map(String.init)
        if parts.count > 1, parts.allSatisfy({ singularDeterminers.contains($0) || pluralDeterminers.contains($0) }) {
            return true
        }
        return nil
    }

    private static func pluralForm(_ word: String) -> String {
        if let irregular = irregularPlurals[word] { return irregular }
        if word.hasSuffix("y"), word.count > 1, let before = word.dropLast().last, !"aeiou".contains(before) {
            return String(word.dropLast()) + "ies"
        }
        if ["s", "x", "z", "ch", "sh"].contains(where: { word.hasSuffix($0) }) { return word + "es" }
        return word + "s"
    }

    private static func thirdPersonForm(_ word: String) -> String {
        if word == "have" { return "has" }
        if word.hasSuffix("o") { return word + "es" }
        return pluralForm(word)
    }

    private static func singularForm(_ word: String) -> String? {
        if let irregular = irregularPlurals.first(where: { $0.value == word }) { return irregular.key }
        var candidates: [String] = []
        if word.hasSuffix("ies"), word.count > 3 { candidates.append(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("es"), word.count > 3 { candidates.append(String(word.dropLast(2))) }
        if word.hasSuffix("s"), word.count > 2 { candidates.append(String(word.dropLast())) }
        return candidates.first {
            pluralForm($0) == word && TypoCorrector.shared.rank(of: $0) != nil
        }
    }

    /// Reject definite number conflicts without rewriting the user's text.
    static func numberAgreementOK(context: String, phrase: String) -> Bool {
        let contextWords = ctxTokens(context).map { $0.lowercased() }
        let phraseWords = ctxTokens(phrase).map { $0.lowercased() }
        let words = contextWords + phraseWords
        guard !phraseWords.isEmpty, words.count >= 2 else { return true }
        let singularSubjects: Set<String> = ["he", "she", "it"]
        let pluralSubjects: Set<String> = ["you", "we", "they"]
        let singularVerbs: Set<String> = ["is", "has", "does"]
        let pluralVerbs: Set<String> = ["are", "have", "do"]
        for i in 1..<words.count where i >= contextWords.count {
            let prev = words[i - 1], word = words[i]
            if let plural = determinerNumber(prev) {
                if singularVerbs.contains(word) || pluralVerbs.contains(word) {
                    if plural && singularVerbs.contains(word) { return false }
                    if !plural && pluralVerbs.contains(word) { return false }
                    continue
                }
                if !plural, !invariantNouns.contains(word), singularForm(word) != nil,
                   !thirdPersonSingularVerbs.contains(word) { return false }
                if plural, singularForm(word) == nil,
                   !invariantNouns.contains(word),
                   !adjectiveLike.contains(word),
                   TypoCorrector.shared.rank(of: pluralForm(word)) != nil,
                   i == words.count - 1 { return false }
            }
            if singularSubjects.contains(prev) || pluralSubjects.contains(prev) || prev == "i" {
                let bareLicensed = i >= 2 && (allModals.contains(words[i - 2]) || bareVerbLicensers.contains(words[i - 2]))
                if singularSubjects.contains(prev) {
                    if bareLicensed {
                        if singularVerbs.contains(word) || thirdPersonSingularVerbs.contains(word) { return false }
                        continue
                    }
                    if singularVerbs.contains(word) { continue }
                    if pluralVerbs.contains(word) || thirdPersonBareVerbs.contains(word) { return false }
                } else {
                    if singularVerbs.contains(word) || thirdPersonSingularVerbs.contains(word)
                        || thirdPersonBareVerbs.contains(where: { thirdPersonForm($0) == word }) { return false }
                }
            }
            if i >= 2, !adjectiveLike.contains(prev), let plural = determinerNumber(words[i - 2]) {
                if plural && singularVerbs.contains(word) { return false }
                if !plural && pluralVerbs.contains(word) { return false }
                if !plural && thirdPersonBareVerbs.contains(word) { return false }
                if plural && thirdPersonBareVerbs.contains(where: { thirdPersonForm($0) == word }) { return false }
            }
            if i >= 2, adjectiveLike.contains(prev), let plural = determinerNumber(words[i - 2]),
               !adjectiveLike.contains(word), !invariantNouns.contains(word) {
                if !plural, singularForm(word) != nil, !thirdPersonSingularVerbs.contains(word) { return false }
                if plural, singularForm(word) == nil,
                   TypoCorrector.shared.rank(of: pluralForm(word)) != nil,
                   i == words.count - 1 { return false }
            }
        }
        return true
    }

    static func numberAgree(_ words: [String], context: String, prefix: String, byUse: ((String, String) -> Bool?)? = nil) -> [String] {
        guard words.count >= 2 else { return words }
        let before = !prefix.isEmpty && context.hasSuffix(prefix) ? String(context.dropLast(prefix.count)) : context
        let forms: [(String, String)] = [("is", "are"), ("has", "have"), ("does", "do")]
        let first = words[0].lowercased()
        if let pair = forms.first(where: { $0.0 == first || $0.1 == first }),
           let j = words.firstIndex(where: { $0.lowercased() == (pair.0 == first ? pair.1 : pair.0) }),
           !numberAgreementOK(context: before, phrase: words[0]),
           numberAgreementOK(context: before, phrase: words[j]) {
            var result = words
            result.swapAt(0, j)
            return result
        }
        if let j = words.firstIndex(where: { candidate in
            let other = candidate.lowercased()
            return (thirdPersonBareVerbs.contains(first) && thirdPersonForm(first) == other)
                || (thirdPersonBareVerbs.contains(other) && thirdPersonForm(other) == first)
        }), j != 0, !numberAgreementOK(context: before, phrase: words[0]),
           numberAgreementOK(context: before, phrase: words[j]) {
            var result = words
            result.swapAt(0, j)
            return result
        }
        let lw = words.map { $0.lowercased() }
        func pairIdx() -> Int? {
            for i in 1..<lw.count { let a = lw[0], b = lw[i]; if min(a.count, b.count) < 2 { continue }; if pluralForm(a) == b || pluralForm(b) == a { return i } }
            return nil
        }
        guard let j = pairIdx() else { return words }
        var toks = ctxTokens(context).map { $0.lowercased() }
        if !prefix.isEmpty, !(context.last?.isWhitespace ?? true), !toks.isEmpty { toks.removeLast() }
        var want: Bool? = nil   // true = plural
        for t in toks.reversed().prefix(3) {
            if let number = determinerNumber(t) { want = number; break }
        }
        guard let plural = want ?? byUse?(lw[0], lw[j]) else { return words }
        let firstIsPlural = pluralForm(lw[j]) == lw[0]
        if firstIsPlural == plural { return words }
        var w = words; w.swapAt(0, j); return w
    }

    static let beForms: Set<String> = ["are", "is", "am", "was", "were", "be", "been", "being", "i'm", "you're", "we're", "they're", "he's", "she's", "it's", "im", "youre"]
    static func unshout(_ w: String) -> String {
        let l = w.lowercased()
        guard w.count >= 2, w != l, w == w.uppercased(), w.contains(where: { $0.isLetter }) else { return w }
        if commonEnglishWordSet.contains(l) || (TypoCorrector.shared.rank(of: l) ?? Int.max) < 3000 { return l }
        return w
    }

    // MARK: - 1.10 brand casing and confirmation continuations

    /// Proper casing for brand / product words ("iphone" -> "iPhone"). His own mixed-case form always wins.
    nonisolated static let brandCasing: [String: String] = {
        let forms = ["iPhone", "iPhones", "iPad", "iPads", "iOS", "macOS", "iPadOS", "watchOS", "tvOS", "visionOS", "iCloud", "iMessage",
                     "iTunes", "iMac", "AirPods", "AirDrop", "AirPlay", "FaceTime", "MacBook", "MacBooks", "WhatsApp", "YouTube",
                     "GitHub", "GitLab", "LinkedIn", "PayPal", "ChatGPT", "OpenAI", "TemkarKeys", "TikTok", "eBay", "JavaScript",
                     "TypeScript", "PowerPoint", "OneDrive", "SharePoint", "WordPress", "DeepSeek", "TrueMoney", "WeChat",
                     "PlayStation", "AirBnb", "SoundCloud", "Wi-Fi", "macBook"]
        var m: [String: String] = [:]
        for f in forms where f != "macBook" && f != "AirBnb" { m[f.lowercased()] = f }
        m["wifi"] = "Wi-Fi"; m["ios"] = "iOS"; m["macos"] = "macOS"
        return m
    }()

    /// Display form for a single word: his own mixed-case form, else brand casing, else his form (nil if none).
    /// v1.12: stray mid-word capitals he typed by accident ("YOu", "BahT", "readY") are shown in normal case.
    func tidyCasing(_ item: String) -> String {
        func fix(_ tok: String) -> String {
            let lead = String(tok.prefix(while: { $0.isPunctuation }))
            let tail = String(tok.reversed().prefix(while: { $0.isPunctuation }).reversed())
            let coreEnd = tok.count - tail.count
            guard lead.count < coreEnd else { return tok }
            let core = String(tok.dropFirst(lead.count).dropLast(tail.count))
            let lw = core.lowercased()
            if let brand = Self.brandCasing[lw] { return lead + brand + tail }
            if core == core.uppercased() { return tok }
            let rest = core.dropFirst()
            guard rest.contains(where: { $0.isUppercase }) else { return tok }
            // Camel-case brand-like words he uses consistently (iPhone) keep their form.
            if core.first?.isLowercase == true && rest.filter({ $0.isUppercase }).count == 1 && core.last?.isLowercase == true { return tok }
            let fixed = core.first?.isUppercase == true ? lw.prefix(1).uppercased() + lw.dropFirst() : lw
            return lead + fixed + tail
        }
        return item.split(separator: " ", omittingEmptySubsequences: false).map { fix(String($0)) }.joined(separator: " ")
    }

    func casedDisplay(_ word: String) -> String? {
        let lower = word.lowercased()
        let own = userDisplay(lower)
        if let own, own.dropFirst().contains(where: { $0.isUppercase }), own != own.uppercased() { return own }
        if let b = Self.brandCasing[lower] { return b }
        return own
    }

    /// Autocorrect-on-space casing fix ("iphone" / "Iphone" -> "iPhone"); nil when nothing to change or he typed it his way.
    func brandFix(for word: String) -> String? {
        let lower = word.lowercased()
        guard let b = Self.brandCasing[lower], b != word else { return nil }
        // His own different mixed-case form ("IPhone", "WHATSAPP" custom) wins; the brand form itself does not block a fix.
        if let own = userDisplay(lower), own != b, own != lower,
           own.dropFirst().contains(where: { $0.isUppercase }) { return nil }
        // Mid-word capitals he just typed ("IPhone", "WhatSapp") — leave; sentence-case "Iphone" still fixes.
        if word.dropFirst().contains(where: { $0.isUppercase }) { return nil }
        // Brand casing is not a typo rejection: undoing via Backspace/clear must not block "iphone"->"iPhone".
        return b
    }

    /// Natural continuations after a confirmation opening ("Yes, correct," -> "that's what I meant"), without any
    /// incoming message. Curated English, never learned.
    nonisolated static func confirmationContinuations(sentence: String) -> [String] {
        var t = sentence.lowercased().replacingOccurrences(of: "’", with: "'")
        while t.hasSuffix(" ") { t.removeLast() }
        guard !t.isEmpty else { return [] }
        let tail = String(t.suffix(40))
        let comma = tail.hasSuffix(",")
        let base = comma ? String(tail.dropLast()) : tail
        func ends(_ xs: [String]) -> Bool { xs.contains { base == $0 || base.hasSuffix(" " + $0) || base.hasSuffix(". " + $0) } }
        let toks = base.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        if ends(["that's what", "thats what", "that is what"])
            || (toks.suffix(2) == ["thats", "what"] || toks.suffix(2) == ["that's", "what"] || toks.suffix(2) == ["that", "what"]) {
            return ["I meant", "I said", "I was thinking"]
        }
        if ends(["yes that's", "yes, that's", "yeah that's", "that's"]) && !comma { return ["right", "what I meant", "correct"] }
        if ends(["yes, correct", "yes correct", "correct", "yes, exactly", "yes exactly", "exactly", "yes, right", "yes right",
                 "right", "yes", "yeah", "yep", "true", "got it", "ok", "okay", "sure", "absolutely", "precisely", "indeed"]) {
            // "right" / "sure" / "ok" alone need the comma so a normal sentence ("turn right") is not hijacked.
            let needsComma: Set<String> = ["right", "true", "ok", "okay", "sure", "yes", "yeah", "yep", "indeed"]
            let last = base.split(separator: " ").last.map(String.init) ?? base
            if needsComma.contains(last) && !comma && !base.contains("yes") { return [] }
            if !comma && !(base.hasSuffix("correct") || base.hasSuffix("exactly")) { return [] }
            return ["that's what I meant", "that's right", "thanks"]
        }
        return []
    }

    func userDisplay(_ word: String) -> String? {
        let lower = word.lowercased()
        return queue.sync {
            guard let db else { return nil }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT display FROM user_vocab WHERE lower = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
            return Self.unshout(String(cString: c))
        }
    }

    /// Words he typed before, first in the bar: completions of the prefix (pair-matched ones first),
    /// or, after a space, the word he used after the previous word last time.
    func userWordPicks(prefix: String, previousWord: String?, limit: Int = 3) -> [String] {
        let prev = Self.cleanToken(previousWord ?? "")?.lowercased() ?? ""
        return queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            var rows: [String] = []
            if prefix.isEmpty {
                guard !prev.isEmpty,
                      sqlite3_prepare_v2(db, "SELECT display FROM user_pairs WHERE prev = ? ORDER BY last_used DESC, count DESC LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return [] }
                sqlite3_bind_text(stmt, 1, prev, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 2, Int32(limit))
            } else {
                let esc = prefix.lowercased().replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                let sql = "SELECT v.display, v.count, v.last_used FROM user_vocab v WHERE v.lower LIKE ? || '%' ESCAPE '\\' AND (v.lower != ? OR v.count >= 3) ORDER BY (SELECT COUNT(*) FROM user_pairs p WHERE p.prev = ? AND p.lower = v.lower) DESC, (v.count + CASE WHEN v.last_used > strftime('%s','now') - 86400 THEN 12 WHEN v.last_used > strftime('%s','now') - 259200 THEN 8 WHEN v.last_used > strftime('%s','now') - 604800 THEN 4 ELSE 0 END) DESC, v.last_used DESC LIMIT ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                sqlite3_bind_text(stmt, 1, esc, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, prefix.lowercased(), -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 3, prev, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 4, Int32(limit * 12))
            }
            defer { sqlite3_finalize(stmt) }
            var recentRows: [String] = []
            let recentCut = Date().timeIntervalSince1970 - 3 * 86400
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let c = sqlite3_column_text(stmt, 0) else { continue }
                let w = String(cString: c)
                let lastUsed = prefix.isEmpty ? 0 : sqlite3_column_double(stmt, 2)
                if prefix.count >= 1, recentRows.count < 1, lastUsed > recentCut {
                    // A word he typed in the last 3 days (any app) is a current topic word: it goes first, whatever its count.
                    let lw = w.lowercased()
                    let nRecent = Int(sqlite3_column_int(stmt, 1)); if nRecent >= 3 || !(Self.commonEnglishWordSet.contains(lw) || (TypoCorrector.shared.rank(of: lw) ?? Int.max) < 1500) { recentRows.append(w); continue }
                }
                if !prefix.isEmpty {
                    // A common dictionary word he has typed only once or twice ("their", "do") is not "his"
                    // word yet: it must not outrank the normal ranking ("the" for "th").
                    let lw = w.lowercased()
                    let n = Int(sqlite3_column_int(stmt, 1))
                    if n < 3 && (Self.commonEnglishWordSet.contains(lw) || (TypoCorrector.shared.rank(of: lw) ?? Int.max) < 1500) { continue }
                    // 1.3: a slip he typed once or twice ("coing", "convertign") is not offered back.
                    if n < 3, lw.count >= 4, TypoCorrector.shared.rank(of: lw) == nil, let b = TypoCorrector.shared.bestCorrection(for: lw), b.confident, b.word != lw { continue }
                }
                rows.append(Self.unshout(w))
            }
            rows = rows.isEmpty ? recentRows : [rows[0]] + recentRows + rows.dropFirst()   // top pick stays, his recent word comes second
            return Array(rows.prefix(limit))
        }
    }

    // MARK: - Never empty (round 7c: "something is better than nothing", "at least guess")

    /// 1.4: words that are only the generic next word after a little word ("the" -> same/best, "was" -> just/going).
    static let genericNextWords: Set<String> = {
        var g = Set(defaultNextWord.values.map { $0.lowercased() })
        for f in ["the", "a", "an", "was", "is", "it", "to", "of", "and", "i", "you", "in", "on", "for", "my", "we", "be", "are", "that", "this"] {
            for w in commonNextWordBigrams[f] ?? [] { g.insert(w.lowercased()) }
        }
        return g
    }()
    static let starterWords = ["I", "Hi", "The", "Thanks", "Yes", "Hey", "Can", "Sure"]
    private static let fillerWords = ["the", "a", "to", "I", "you", "and", "it", "is", "that", "of"]
    private static let defaultNextWord = ["the": "same", "a": "lot", "to": "be", "you": "can", "i": "think", "and": "then", "it": "is", "that": "is", "of": "the", "is": "it", "in": "the", "my": "own"]
    private static let starterPhrases = ["How are you?", "Sounds good!", "Thanks, I'll check"]

    /// Pads the word pills to at least `count` with guesses: starters at the start of a message,
    /// next-word n-grams after a word, the most frequent completions mid-word (then the typed word and
    /// the closest dictionary matches for an unknown prefix), then frequent words. Good picks stay first.
    /// Next words after a content word nothing else knows about ("quiet ", "colour "): plausible by word
    /// shape instead of the generic "you / the / to". Nil when the tables or his own history know the word.
    func contentWordFallback(previousWord raw: String) -> [String]? {
        let p = raw.lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard p.count >= 3, p.allSatisfy({ $0.isLetter }) else { return nil }
        if Self.commonNextWordBigrams[p] != nil || !Self.contextualNextWords(for: p).isEmpty { return nil }
        if Self.functionWords.contains(p) { return nil }
        if !userWordPicks(prefix: "", previousWord: p, limit: 1).isEmpty { return nil }
        if p.hasSuffix("ly") { return ["and", "to", "the"] }
        let adj = ["ful", "ous", "ive", "able", "ible", "less", "ic", "al", "ish", "est", "er"]
        if Self.adjectiveWords.contains(p) || adj.contains(where: { p.hasSuffix($0) }) { return ["and", "enough", "for"] }
        if p.hasSuffix("ing") { return ["the", "to", "a"] }
        if p.hasSuffix("ed") { return ["to", "the", "by"] }
        return ["and", "is", "of"]
    }
    private static let functionWords: Set<String> = ["the", "and", "but", "for", "nor", "yet", "with", "from", "into", "onto", "upon", "about", "over", "under", "after", "before", "than", "then", "that", "this", "these", "those", "there", "their", "they", "them", "your", "yours", "ours", "his", "her", "hers", "its", "our", "who", "whom", "whose", "which", "what", "when", "where", "why", "how", "are", "was", "were", "been", "being", "has", "had", "having", "does", "did", "doing", "can", "could", "will", "would", "shall", "should", "may", "might", "must", "not", "also", "very", "just", "only"]
    private static let adjectiveWords: Set<String> = ["quiet", "nice", "good", "bad", "big", "small", "happy", "sad", "busy", "free", "cool", "warm", "cold", "hot", "new", "old", "great", "fine", "late", "early", "safe", "clean", "cheap", "expensive", "beautiful", "pretty", "quick", "slow", "fast", "easy", "hard", "close", "far", "full", "empty", "tired", "sick", "ready", "sure", "glad", "sorry", "calm", "loud", "soft", "dark", "bright", "huge", "tiny", "rich", "poor", "young", "true", "real", "perfect", "amazing", "awesome", "lovely", "strange", "weird", "funny", "serious", "simple"]


    // MARK: - Round 10: corrections unlearn the wrong word ("teh cat" fixed to "the cat")
    private var lastFieldText = ""
    private let fieldLock = NSLock()

    /// Damerau-Levenshtein distance (small words only).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }; if y.isEmpty { return x.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }; for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count { for j in 1...y.count {
            let c = x[i-1] == y[j-1] ? 0 : 1
            d[i][j] = min(d[i-1][j] + 1, d[i][j-1] + 1, d[i-1][j-1] + c)
            if i > 1, j > 1, x[i-1] == y[j-2], x[i-2] == y[j-1] { d[i][j] = min(d[i][j], d[i-2][j-2] + 1) }
        } }
        return d[x.count][y.count]
    }

    /// A word he typed earlier in the same text was replaced by a close variant: (wrong, corrected, previous word).
    static func correctionPair(old: String, new: String) -> (wrong: String, corrected: String, previous: String)? {
        let strip = CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))
        let o = old.split(whereSeparator: { $0.isWhitespace }).map { $0.trimmingCharacters(in: strip) }.filter { !$0.isEmpty }
        let n = new.split(whereSeparator: { $0.isWhitespace }).map { $0.trimmingCharacters(in: strip) }.filter { !$0.isEmpty }
        var i = 0
        while i < o.count, i < n.count, o[i].lowercased() == n[i].lowercased() { i += 1 }
        guard i < o.count, i < n.count else { return nil }
        var oe = o.count, ne = n.count
        while oe > i + 1, ne > i + 1, o[oe-1].lowercased() == n[ne-1].lowercased() { oe -= 1; ne -= 1 }
        let w = o[i], c = n[i]
        let lw = w.lowercased(), lc = c.lowercased()
        guard lw != lc, lw.allSatisfy({ $0.isLetter || $0 == "'" }), lc.allSatisfy({ $0.isLetter || $0 == "'" }) else { return nil }
        let dist = editDistance(lw, lc)
        guard dist <= (max(lw.count, lc.count) <= 4 ? 1 : 2) else { return nil }
        return (w, c, i > 0 ? n[i-1] : "")
    }

    /// Call with the current paragraph/field text whenever a word is committed. When a word he typed earlier was
    /// replaced by a close variant, the wrong word is unlearned (only if it was learned from his typing, count <= 3).
    @discardableResult
    func observeFieldText(_ text: String) -> (wrong: String, corrected: String)? {
        fieldLock.lock(); let old = lastFieldText; lastFieldText = text; fieldLock.unlock()
        guard !old.isEmpty, let p = Self.correctionPair(old: old, new: text) else { return nil }
        return unlearnCorrection(wrong: p.wrong, corrected: p.corrected, previous: p.previous) ? (p.wrong, p.corrected) : nil
    }
    func resetFieldText() { fieldLock.lock(); lastFieldText = ""; fieldLock.unlock() }

    /// Removes a mistyped word he corrected: vocab, pairs, learned n-grams and the token inside remembered sentences
    /// (replaced by the correction). Established words (typed 4+ times) are left alone.
    @discardableResult
    func unlearnCorrection(wrong: String, corrected: String, previous: String) -> Bool {
        let lw = wrong.lowercased(), lc = corrected.lowercased()
        guard lw != lc, !lw.isEmpty, !lc.isEmpty else { return false }
        let count: Int = queue.sync {
            guard let db else { return -1 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT count FROM user_vocab WHERE lower = ?;", -1, &stmt, nil) == SQLITE_OK else { return -1 }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lw, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : -1
        }
        guard count >= 1, count <= 3 else { return false }
        let sentences: [(Int64, String)] = queue.sync {
            guard let db else { return [] }
            func run(_ sql: String, _ args: [String]) {
                var st: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
                for (k, a) in args.enumerated() { sqlite3_bind_text(st, Int32(k + 1), a, -1, SQLITE_TRANSIENT) }
                sqlite3_step(st); sqlite3_finalize(st)
            }
            run("DELETE FROM user_vocab WHERE lower = ?;", [lw])
            run("DELETE FROM user_pairs WHERE prev = ? OR lower = ?;", [lw, lw])
            run("DELETE FROM ngrams WHERE (lower(word) = ? OR prev_word = ?) AND count <= 3;", [lw, lw])
            var st: OpaquePointer?
            var rows: [(Int64, String)] = []
            if sqlite3_prepare_v2(db, "SELECT id, sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', ?) > 0 OR instr(' ' || lower(sentence) || ' ', ?) > 0;", -1, &st, nil) == SQLITE_OK {
                sqlite3_bind_text(st, 1, " " + lw + " ", -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(st, 2, " " + lw + ".", -1, SQLITE_TRANSIENT)
                while sqlite3_step(st) == SQLITE_ROW { rows.append((sqlite3_column_int64(st, 0), String(cString: sqlite3_column_text(st, 1)))) }
                sqlite3_finalize(st)
            }
            for (id, s) in rows {
                let fixed = s.split(separator: " ", omittingEmptySubsequences: false).map { tok -> String in
                    let t = String(tok)
                    let core = t.trimmingCharacters(in: .punctuationCharacters)
                    guard core.lowercased() == lw, let r = t.range(of: core) else { return t }
                    return t.replacingCharacters(in: r, with: corrected)
                }.joined(separator: " ")
                run("UPDATE OR REPLACE style_sentences SET sentence = ? WHERE id = ?;", [fixed, String(id)])
            }
            return rows
        }
        _ = sentences
        invalidateOwnSentenceCache()
        storeLogger.info("unlearned a corrected word")
        return true
    }


    // MARK: - Round 10: context n-grams from his own sentences (3/2/1 words of context, recency weighted)
    private var ownSentenceCache: (at: TimeInterval, rows: [(toks: [String], disp: [String], w: Double)], pos: [String: [(Int, Int)]], bigrams: Set<String>, trigrams: Set<String>)?
    private let ownCacheLock = NSLock()
    func invalidateOwnSentenceCache() { ownCacheLock.lock(); ownSentenceCache = nil; ownCacheLock.unlock() }

    private static func ctxTokens(_ s: String) -> [String] {
        let strip = CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))
        return s.split(whereSeparator: { $0.isWhitespace }).map { $0.trimmingCharacters(in: strip) }.filter { !$0.isEmpty }
    }

    /// Tokens with a flag that the token ended a clause ("delay," / "now."): n-grams must not run across it.
    private static func ctxTokensMarked(_ s: String) -> [(tok: String, brk: Bool)] {
        let strip = CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))
        let enders = CharacterSet(charactersIn: ".,!?;:")
        return s.split(whereSeparator: { $0.isWhitespace }).compactMap { raw in
            let t = raw.trimmingCharacters(in: strip)
            guard !t.isEmpty else { return nil }
            let brk = raw.unicodeScalars.last.map { enders.contains($0) || $0 == "\u{2026}" } ?? false
            return (t, brk)
        }
    }

    private func ownSentenceRows() -> (at: TimeInterval, rows: [(toks: [String], disp: [String], w: Double)], pos: [String: [(Int, Int)]], bigrams: Set<String>, trigrams: Set<String>) {
        let now = Date().timeIntervalSince1970
        ownCacheLock.lock()
        if let c = ownSentenceCache, now - c.at < 20 { ownCacheLock.unlock(); return c }
        ownCacheLock.unlock()
        let raw: [(String, Int, Double)] = queue.sync {
            guard let db else { return [] }
            var st: OpaquePointer?
            var out: [(String, Int, Double)] = []
            guard sqlite3_prepare_v2(db, "SELECT sentence, count, last_used FROM style_sentences ORDER BY last_used DESC LIMIT 3000;", -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            while sqlite3_step(st) == SQLITE_ROW {
                guard let c = sqlite3_column_text(st, 0) else { continue }
                out.append((String(cString: c), Int(sqlite3_column_int(st, 1)), sqlite3_column_double(st, 2)))
            }
            return out
        }
        let rows = raw.map { (s, n, t) -> (toks: [String], disp: [String], w: Double) in
            var low: [String] = [], d: [String] = []
            for (tok, brk) in Self.ctxTokensMarked(s) {
                low.append(tok.lowercased()); d.append(tok)
                if brk { low.append("|"); d.append("|") }   // clause boundary marker: no n-gram spans it
            }
            let days = max(0, (now - t) / 86400)
            return (low, d, Double(min(n, 5)) * (1 + 2 / (1 + days) + 3 * pow(0.5, days * 4)))
        }
        var pos: [String: [(Int, Int)]] = [:]
        var bigrams = Set<String>(), trigrams = Set<String>()
        for (ri, r) in rows.enumerated() {
            for (j, t) in r.toks.enumerated() {
                pos[t, default: []].append((ri, j))
                if j + 1 < r.toks.count { bigrams.insert(t + " " + r.toks[j + 1]) }
                if j + 2 < r.toks.count { trigrams.insert(t + " " + r.toks[j + 1] + " " + r.toks[j + 2]) }
            }
        }
        let c = (at: now, rows: rows, pos: pos, bigrams: bigrams, trigrams: trigrams)
        ownCacheLock.lock(); ownSentenceCache = c; ownCacheLock.unlock()
        return c
    }

    /// Next words after the typed context (complete words only), best first, with a support score:
    /// 3-word and 2-word matches in his own sentences weigh most, then curated English continuations,
    /// then 1-word matches. strong = backed by 2+ words of context or a curated continuation.
    func contextNextWordsScored(_ sentence: String) -> [(word: String, score: Double, strong: Bool)] {
        var marked = Self.ctxTokensMarked(sentence)
        if !sentence.isEmpty, !(sentence.last?.isWhitespace ?? true), !marked.isEmpty { marked.removeLast() }
        // Only the current clause counts as context ("Sorry for the delay, " starts afresh after the comma).
        if let lastBrk = marked.lastIndex(where: { $0.brk }) { marked = Array(marked[(lastBrk + 1)...]) }
        let toks = marked.map { $0.tok }
        guard !toks.isEmpty else { return [] }
        let low = toks.map { $0.lowercased() }
        var score: [String: Double] = [:], strong: Set<String> = [], disp: [String: String] = [:]
        let cache = ownSentenceRows()
        let rows = cache.rows
        for n in stride(from: min(3, low.count), through: 1, by: -1) {
            let key = Array(low.suffix(n))
            let wN: Double = n == 3 ? 9 : (n == 2 ? 4 : 1)
            for (ri, j) in cache.pos[key[0]] ?? [] {
                let r = rows[ri]
                guard j + n < r.toks.count, Array(r.toks[j..<(j + n)]) == key else { continue }
                let nx = r.toks[j + n]
                if nx == "|" { continue }
                score[nx, default: 0] += wN * r.w
                if n >= 2 { strong.insert(nx) }
                if disp[nx] == nil { disp[nx] = r.disp[j + n] }
            }
        }
        let curated = Self.contextualNextWords(for: low.suffix(3).joined(separator: " ")) + (Self.commonNextWordBigrams[low.last!] ?? [])
        for (k, c) in curated.enumerated() {
            let lc = c.lowercased()
            score[lc, default: 0] += max(0.5, 3 - Double(k) * 0.4); strong.insert(lc)
            if disp[lc] == nil { disp[lc] = c }
        }
        return score.sorted { $0.value > $1.value }.compactMap { (k, v) in
            let d = disp[k] ?? k
            let shown = k == "i" ? "I" : (casedDisplay(k) ?? d)
            guard isShowablePill(shown, typedPrefix: ""), !shown.contains(where: { $0.isNumber }) else { return nil }
            return (shown, v, strong.contains(k))
        }
    }

    /// A phrase reads naturally: every word pair is backed by his sentences, a curated continuation or a learned n-gram.
    func phraseIsNatural(_ phrase: String) -> Bool {
        let t = Self.ctxTokens(phrase).map { $0.lowercased() }
        guard t.count >= 2 else { return false }
        // A phrase never stops on a dangling function word ("much and", "see you at"), unless it ends with punctuation.
        if let l = t.last, let lc = phrase.last, lc.isLetter || lc.isNumber,
           ["and", "or", "but", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "by", "from", "as", "if", "that", "than", "because", "so", "is", "are", "was", "were", "am", "my", "your", "our", "their", "his", "her", "its", "after", "into", "about", "without", "during", "until", "between"].contains(l) { return false }
        let cache = ownSentenceRows()
        var curatedPair: [Bool] = []
        for k in 0..<(t.count - 1) {
            let a = t[k], b = t[k + 1]
            let cur = isStrongBigram(a, b) || Self.phrasePairOK(a, b)
            curatedPair.append(cur)
            if cur || cache.bigrams.contains(a + " " + b) { continue }
            return false
        }
        // 3+ words: every word triple must be one he has typed, or be made of two curated English pairs
        // (stops chains like "be there is it" / "this is it was" that only work pair by pair).
        if t.count >= 3 {
            for k in 0..<(t.count - 2) {
                if cache.trigrams.contains(t[k] + " " + t[k + 1] + " " + t[k + 2]) { continue }
                if Self.extraTrigrams.contains(t[k] + " " + t[k + 1] + " " + t[k + 2]) { continue }
                let pairKey = t[k] + " " + t[k + 1]
                if curatedPair[k], Self.commonTwoWordNextWords[pairKey]?.contains(where: { $0.lowercased() == t[k + 2] }) == true { continue }
                if curatedPair[k], Self.phraseCollocations[pairKey]?.contains(where: { $0.lowercased() == t[k + 2] }) == true { continue }
                if t[k + 1] == "as", t[k + 2] == "possible" { continue }
                if Self.prepositionWords.contains(t[k + 1]), Self.determinerWords.contains(t[k + 2]) { continue }
                return false
            }
        }
        return true
    }

    /// The phrase must join the text before the cursor naturally: the trigram (two words before + the phrase's first word)
    /// is one he has typed or a curated pair, or (one word of context) the pair is known. Stops "for the same time",
    /// "call you are typing ..." that are fine inside their own sentence but not after this context.
    func junctionNatural(context: String, phrase: String, relaxed: Bool = false) -> Bool {
        let context = String(context.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
        var marked = Self.ctxTokensMarked(context)
        if !context.isEmpty, !(context.last?.isWhitespace ?? true), !marked.isEmpty { marked.removeLast() }
        if let b = marked.lastIndex(where: { $0.brk }) { marked = Array(marked[(b + 1)...]) }
        let hadBreak = marked.isEmpty && !Self.ctxTokensMarked(context).isEmpty
        let c = marked.map { $0.tok.lowercased() }
        let p = Self.ctxTokens(phrase).map { $0.lowercased() }
        // "me know ..." is only the tail of "let me know": it needs a word before it that takes an object ("let", "tell", "give" ...).
        if p.first == "me", let c1 = c.last,
           !["let", "give", "send", "tell", "show", "call", "text", "remind", "help", "bring", "get", "ask", "hey", "hi", "for", "with", "to", "by", "about", "from", "at", "like", "but", "and", "so", "email", "message"].contains(c1) { return false }
        // Right after a comma / full stop a phrase has to read like the start of a clause ("so I will", not "morning back when").
        if hadBreak, let f = p.first {
            let starters: Set<String> = ["i", "we", "you", "it", "the", "so", "and", "but", "let", "please", "thanks", "thank", "if", "can", "could", "would", "will", "do", "what", "how", "when", "where", "why", "this", "that", "there", "he", "she", "they", "my", "your", "just", "also", "then", "yes", "no", "sure", "ok", "okay", "hi", "hello", "see", "sorry", "or", "because", "since", "maybe", "i'm", "i'll", "it's", "that's", "don't", "can't", "just"]
            return starters.contains(f) && phraseIsNatural(phrase)
        }
        guard let p0 = p.first, let c1 = c.last else { return true }
        // 1.3: after "thank you (so much) for" only a thanks-shaped phrase ("your help", "the update"), not "the delay" / "the Play store".
        if c1 == "for", c.count >= 2, c.contains(where: { $0 == "thank" || $0 == "thanks" || $0 == "thx" }) {
            let okFirst: Set<String> = ["your", "the", "everything", "all", "being", "taking", "sharing", "helping", "letting", "this", "that", "such", "our", "my", "a", "coming", "checking", "sending", "understanding"]
            guard okFirst.contains(p0) else { return false }
            if p0 == "the" || p0 == "a", p.count >= 2 {
                let thanksNouns: Set<String> = ["help", "update", "info", "information", "quick", "reply", "support", "feedback", "gift", "invite", "invitation", "tip", "link", "offer", "lovely", "kind", "great", "ride", "food", "advice", "heads", "reminder", "details", "photos", "pictures", "call", "chat", "meeting", "opportunity", "warm", "wonderful", "nice", "delicious", "fast", "prompt"]
                if !thanksNouns.contains(p[1]) { return false }
            }
        }
        let cache = ownSentenceRows()
        if relaxed {
            guard cache.bigrams.contains(c1 + " " + p0) || isStrongBigram(c1, p0) else { return false }
            // A phrase that opens with a little word ("me know", "the delay") has to fit the two words before it.
            if p.count >= 2, Self.phraseFunctionWords.contains(p0) {
                let t3 = c1 + " " + p0 + " " + p[1]
                return cache.trigrams.contains(t3) || Self.extraTrigrams.contains(t3)
                    || Self.commonTwoWordNextWords[c1 + " " + p0]?.contains(where: { $0.lowercased() == p[1] }) == true
            }
            return true
        }
        // (last context word + first two phrase words) must be a known trigram too: "for the update", not "for the same time".
        if p.count >= 2 {
            let p1 = p[1]
            let t3 = c1 + " " + p0 + " " + p1
            let okT3 = cache.trigrams.contains(t3) || Self.extraTrigrams.contains(t3)
                || Self.commonTwoWordNextWords[c1 + " " + p0]?.contains(where: { $0.lowercased() == p1 }) == true
            if !okT3 { return false }
        }
        if c.count >= 2 {
            let c2 = c[c.count - 2]
            let tri = c2 + " " + c1 + " " + p0
            if cache.trigrams.contains(tri) || Self.extraTrigrams.contains(tri) { return true }
            if Self.commonTwoWordNextWords[c2 + " " + c1]?.contains(where: { $0.lowercased() == p0 }) == true { return true }
            return false
        }
        return cache.bigrams.contains(c1 + " " + p0) || isStrongBigram(c1, p0)
    }

    /// The typed letters are already a word ("i", "no", "to") but the word before them only works with a longer one
    /// ("the code i" -> "is"): move that longer candidate in front of the echo.
    func preferExtensionOverEcho(_ words: [String], prefix: String, previousWord: String) -> [String] {
        let lp = prefix.lowercased()
        let prev = previousWord.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
        guard !lp.isEmpty, !prev.isEmpty, words.count >= 2 else { return words }
        let cache = ownSentenceRows()
        func fits(_ w: String) -> Bool { cache.bigrams.contains(prev + " " + w.lowercased()) || isStrongBigram(prev, w.lowercased()) }
        // Stable partition of the top four: words that follow his previous word (his own pairs / curated pairs) first.
        let head = Array(words.prefix(4)), tail = Array(words.dropFirst(4))
        let good = head.filter { $0.lowercased().hasPrefix(lp) && fits($0) }
        guard !good.isEmpty else { return words }
        return good + head.filter { w in !good.contains(where: { $0 == w }) } + tail
    }

    static let phraseFunctionWords: Set<String> = ["the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "was", "were", "be", "been", "but", "or", "by", "as", "if", "so", "my", "your", "i", "you", "it", "that", "this", "we", "he", "she", "they", "me", "him", "her", "them", "us", "there", "here", "then", "than", "not", "do", "did", "have", "has", "had", "will", "would", "can", "could", "what", "which", "who", "when", "am"]
    static let extraTrigrams: Set<String> = ["and it worked", "i hope you", "hope you are", "it worked well", "as soon as", "as much as", "as well as", "let me know", "thank you so", "thank you for", "see you soon", "see you later", "talk to you", "on my way", "a lot of", "in a few", "a few minutes", "at the moment", "by the way", "in the morning", "for the update", "how are you", "what do you", "do you want", "do you have", "i am going", "i will be", "i have been", "it is not", "is it possible"]
    private func ownBigramFrequent(_ a: String, _ b: String) -> Bool {
        queue.sync {
            guard let db else { return false }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE prev_word = ? AND lower(word) = ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, a, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, b, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) >= 5
        }
    }

    /// The longest leading part (2+ words) of a phrase that reads naturally, without a dangling tail word.
    func naturalPrefix(_ phrase: String) -> String? {
        var toks = phrase.split(separator: " ").map(String.init)
        while toks.count >= 2 {
            while toks.count > 2, let l = toks.last, Self.phraseTailStop.contains(l.lowercased().trimmingCharacters(in: .punctuationCharacters)) { toks.removeLast() }
            let cand = toks.joined(separator: " ")
            let tail = toks.last!.lowercased().trimmingCharacters(in: .punctuationCharacters)
            let head = toks.first!.lowercased().trimmingCharacters(in: .punctuationCharacters)
            // Two little words ("that you", "and I") say nothing unless he types that pair often.
            let bothFunction = toks.count == 2 && Self.phraseFunctionWords.contains(head) && Self.phraseFunctionWords.contains(tail) && !ownBigramFrequent(head, tail)
            if !(toks.count == 2 && Self.phraseTailStop.contains(tail) && tail != "i"), !bothFunction, phraseIsNatural(cand) { return cand }
            toks.removeLast()
        }
        return nil
    }

    /// Extends a lead word with the words that follow it given the words already typed.
    /// A canned bigram of the lead alone ("good" → "morning", "of" → "course") is not enough
    /// when the words before the lead call for a different continuation.
    func contextPhrase(context: String, lead: String, maxWords: Int = 4) -> String? {
        var toks = [lead]
        var ctx = Self.phraseContextWords(context)
        let fresh = ctx.isEmpty
        ctx.append(lead.lowercased())
        while toks.count < maxWords {
            let used = Set(toks.map { $0.lowercased() })
            guard let nx = phraseNextWords(ctx, allowPersonal: !fresh).first(where: { !used.contains($0.lowercased()) }) else { break }
            let trial = toks + [nx]
            if trial.count >= 3, !phraseIsNatural(trial.joined(separator: " ")) { break }
            toks.append(nx)
            ctx.append(nx.lowercased())
        }
        while toks.count > 2, let l = toks.last, Self.phraseTailStop.contains(l.lowercased()) { toks.removeLast() }
        guard toks.count >= 2 else { return nil }
        let phrase = toks.joined(separator: " ")
        guard phraseContinuesContext(context: context, phrase: phrase, trustLead: true) else { return nil }
        return phrase
    }

    // MARK: - v1.13: a phrase continues the words already typed

    /// Clause-level English idioms. They may open a sentence. They are not a continuation of an
    /// unrelated left context ("aren't" + "good morning", "video" + "of course", "you" + "long time").
    static let clauseIdioms: Set<String> = [
        "good morning", "good afternoon", "good evening", "good night", "good day", "good grief",
        "see you", "thank you", "thanks so", "of course", "right now", "right away",
        "long time", "long story", "no problem", "no worries", "just asking", "just checking",
        "you were", "you are", "next time", "how are", "nice to", "sounds good"
    ]
    static let adjectiveLike: Set<String> = [
        "good", "bad", "sure", "ready", "able", "free", "clear", "fine", "great", "nice", "right", "wrong",
        "late", "early", "hard", "easy", "busy", "available", "possible", "true", "happy", "sorry", "done",
        "long", "short", "big", "small", "new", "old", "same", "real", "ok", "okay", "tired", "sick",
        "better", "worse", "open", "full", "strong", "safe", "glad", "afraid"
    ]
    static let beNegations: Set<String> = [
        "not", "never", "aren't", "isn't", "wasn't", "weren't", "ain't",
        "arent", "isnt", "wasnt", "werent"
    ]
    static let doNegations: Set<String> = [
        "don't", "doesn't", "didn't", "dont", "doesnt", "didnt"
    ]
    static let negationWords: Set<String> = [
        "not", "no", "never", "aren't", "isn't", "wasn't", "weren't", "ain't", "don't", "doesn't", "didn't",
        "can't", "won't", "couldn't", "wouldn't", "shouldn't", "haven't", "hasn't", "hadn't", "cannot",
        "arent", "isnt", "wasnt", "werent", "dont", "doesnt", "didnt", "cant", "wont"
    ]
    static let looseLinkers: Set<String> = ["and", "but", "so", "then", "or", "because", "if", "when", "also"]
    static let prepositionWords: Set<String> = ["of", "from", "to", "for", "with", "on", "in", "at", "by", "about", "into", "over", "after", "before"]
    static let determinerWords: Set<String> = ["the", "a", "an", "this", "that", "these", "those", "my", "your", "his", "her", "our", "their", "its"]
    static let modalVerbs: Set<String> = ["can", "could", "will", "would", "should", "may", "might", "must"]
    static let modalComplements: Set<String> = ["see", "do", "get", "go", "be", "call", "check", "send", "help", "make", "let", "have", "know", "try", "find", "tell"]
    /// Sentence openers. An empty field may offer these, not a random remembered phrase.
    static let phraseOpeners: Set<String> = [
        "i", "hi", "hello", "hey", "the", "thanks", "thank", "yes", "no", "ok", "okay", "can", "could",
        "sure", "please", "sorry", "let", "we", "you", "it", "this", "that", "how", "what", "when", "where",
        "why", "just", "so", "and", "but", "oh", "well", "maybe", "i'm", "i'll", "it's"
    ]
    /// Phrase-only collocations (previous word + lead → next). Not used for the word row.
    static let phraseCollocations: [String: [String]] = [
        "on my": ["way", "phone", "end", "side"],
        "on the": ["way", "phone", "other", "same"],
        "from the": ["start", "beginning", "same", "other", "last"],
        "from this": ["one", "point", "moment", "side"],
        "in the": ["morning", "meantime", "office", "end"],
        "you can": ["see", "do", "get", "call", "check", "send"],
        "can see": ["the", "it", "that", "how"],
        "as you": ["can", "know", "said", "wish", "want"],
        "to the": ["same", "office", "store", "next", "other"],
        "of the": ["same", "other", "way", "one"],
        "see the": ["same", "other", "rest"],
        "the same": ["one", "way", "thing"],
        "good enough": ["now", "today"],
        "sure yet": ["about"],
        "my phone": ["number"],
        "my way": ["there", "home", "over"]
    ]

    static func isRepeatedLetterMash(_ word: String) -> Bool {
        let lw = word.lowercased()
        guard lw.count >= 3, lw.allSatisfy({ $0.isLetter }) else { return false }
        var run = 1
        let chars = Array(lw)
        for i in 1..<chars.count {
            run = chars[i] == chars[i - 1] ? run + 1 : 1
            if run >= 3 { return true }
        }
        return false
    }

    /// A negation ("aren't", "not") plus an adjective takes a complement ("enough", "yet"),
    /// not a greeting or another canned idiom of the adjective.
    static func selectsComplement(_ prev: String, _ lead: String) -> Bool {
        let p = prev.lowercased(), l = lead.lowercased()
        if negationWords.contains(p), adjectiveLike.contains(l) { return true }
        let degree: Set<String> = ["very", "really", "so", "too", "quite", "pretty", "rather"]
        if degree.contains(p), adjectiveLike.contains(l) { return true }
        return false
    }

    static func grammaticalComplements(_ prev: String, _ lead: String) -> [String]? {
        let p = prev.lowercased(), l = lead.lowercased()
        guard beNegations.contains(p), adjectiveLike.contains(l) else { return nil }
        if l == "sure" || l == "ready" || l == "done" || l == "available" { return ["yet", "enough", "now"] }
        return ["enough", "yet", "anymore", "now", "today"]
    }

    static func phrasePairOK(_ a: String, _ b: String) -> Bool {
        if phraseCollocations[a]?.contains(where: { $0.lowercased() == b }) == true { return true }
        if adjectiveLike.contains(a), ["enough", "yet", "anymore", "really"].contains(b) { return true }
        if ["enough", "yet"].contains(a), ["now", "today"].contains(b) { return true }
        if modalVerbs.contains(a), modalComplements.contains(b) { return true }
        if prepositionWords.contains(b), !phraseFunctionWords.contains(a) { return true }
        if prepositionWords.contains(a), determinerWords.contains(b) { return true }
        if determinerWords.contains(b), ["see", "get", "send", "check", "call", "want", "know", "tell", "find", "use", "read", "watch"].contains(a) { return true }
        return false
    }

    static func phraseContextWords(_ context: String) -> [String] {
        let context = String(context.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
        var marked = ctxTokensMarked(context)
        if !context.isEmpty, !(context.last?.isWhitespace ?? true), !marked.isEmpty { marked.removeLast() }
        if let b = marked.lastIndex(where: { $0.brk }) { marked = Array(marked[(b + 1)...]) }
        return marked.map { $0.tok.lowercased() }
    }

    /// Next words that actually follow this context, best first. Personal memory counts only when
    /// the same preceding words match, not when a shorter slice of some other sentence does.
    func phraseNextWords(_ ctx: [String], allowPersonal: Bool = true) -> [String] {
        guard let lead = ctx.last?.lowercased(), !lead.isEmpty else { return [] }
        let prev = ctx.count >= 2 ? ctx[ctx.count - 2].lowercased() : nil
        var out: [String] = []
        func add(_ w: String) {
            let l = w.lowercased()
            guard !l.isEmpty, l != lead, !out.contains(where: { $0.lowercased() == l }) else { return }
            guard wordFollowsContext(ctx, l, allowPersonal: allowPersonal) else { return }
            out.append(w)
        }
        if allowPersonal, ctx.count >= 3 { ownNextWords(Array(ctx.suffix(3)), limit: 4).forEach(add) }
        if allowPersonal, ctx.count == 2 { ownNextWords(Array(ctx.suffix(2)), limit: 4).forEach(add) }
        if let prev {
            let two = prev + " " + lead
            (Self.phraseCollocations[two] ?? []).forEach(add)
            (Self.commonTwoWordNextWords[two] ?? []).forEach(add)
            if ctx.count >= 3 {
                let three = ctx[ctx.count - 3].lowercased() + " " + two
                (Self.commonThreeWordNextWords[three] ?? []).forEach(add)
            }
            (Self.grammaticalComplements(prev, lead) ?? []).forEach(add)
        }
        (Self.commonNextWordBigrams[lead] ?? []).forEach(add)
        Self.contextualNextWords(for: lead).forEach(add)
        for p in ["now", "again", "please"] { add(p) }
        return out
    }

    private func ownNextWords(_ key: [String], limit: Int) -> [String] {
        guard key.count >= 2 else { return [] }
        let low = key.map { $0.lowercased() }
        let cache = ownSentenceRows()
        var score: [String: Double] = [:]
        var disp: [String: String] = [:]
        for (ri, j) in cache.pos[low[0]] ?? [] {
            let r = cache.rows[ri]
            guard j + low.count < r.toks.count, Array(r.toks[j..<(j + low.count)]) == low else { continue }
            let nx = r.toks[j + low.count]
            if nx == "|" || nx.isEmpty { continue }
            score[nx, default: 0] += r.w
            if disp[nx] == nil { disp[nx] = r.disp[j + low.count] }
        }
        return score.sorted { $0.value > $1.value }.prefix(limit).map { disp[$0.key] ?? $0.key }
    }

    /// True when `word` is a real continuation of the words in `context` (the words before it).
    func wordFollowsContext(_ context: [String], _ word: String, allowPersonal: Bool = true) -> Bool {
        let w = word.lowercased()
        guard !w.isEmpty, !Self.isRepeatedLetterMash(w) else { return false }
        guard let lead = context.last?.lowercased(), !lead.isEmpty, w != lead else { return false }
        let prev = context.count >= 2 ? context[context.count - 2].lowercased() : nil
        if let prev, w == prev { return false }
        if let prev {
            let two = prev + " " + lead
            if Self.commonTwoWordNextWords[two]?.contains(where: { $0.lowercased() == w }) == true { return true }
            if Self.phraseCollocations[two]?.contains(where: { $0.lowercased() == w }) == true { return true }
            if context.count >= 3 {
                let three = context[context.count - 3].lowercased() + " " + two
                if Self.commonThreeWordNextWords[three]?.contains(where: { $0.lowercased() == w }) == true { return true }
                if allowPersonal, ownNextWords(Array(context.suffix(3)), limit: 6).contains(where: { $0.lowercased() == w }) { return true }
            }
            if allowPersonal, context.count == 2, ownNextWords([prev, lead], limit: 6).contains(where: { $0.lowercased() == w }) { return true }
            if let comps = Self.grammaticalComplements(prev, lead), comps.contains(w) { return true }
        }
        if isStrongBigram(lead, w) {
            if prev == nil { return true }
            if Self.clauseIdioms.contains(lead + " " + w) { return false }
            if Self.selectsComplement(prev!, lead) { return false }
            if isStrongBigram(prev!, lead) || Self.looseLinkers.contains(prev!) { return true }
            // An adverb keeps its own continuation ("quickly as", "really good") after whatever it follows.
            if lead.hasSuffix("ly") { return true }
        }
        if prev == nil || !Self.selectsComplement(prev!, lead) {
            // A normal word can take a preposition ("see from", "quickly as"). A rare learned name ("vincom") cannot.
            let leadKnown = Self.commonEnglishWordSet.contains(lead) || Self.commonNextWordBigrams[lead] != nil
                || TypoCorrector.shared.rank(of: lead) != nil
            if Self.prepositionWords.contains(w), !Self.phraseFunctionWords.contains(lead), leadKnown { return true }
            if Self.prepositionWords.contains(lead), Self.determinerWords.contains(w) { return true }
        }
        return false
    }

    /// The phrase continues `context` (the text before the phrase, partial word already removed).
    /// `trustLead` is set when the first word is already a word-row pill. The words after it still
    /// have to follow the preceding words. A remembered phrase that only shares that first word does not.
    func phraseContinuesContext(context: String, phrase: String, trustLead: Bool = false) -> Bool {
        let p = Self.ctxTokens(phrase).map { $0.lowercased() }
        guard p.count >= 2, !p.contains(where: { Self.isRepeatedLetterMash($0) }) else { return false }
        let c = Self.phraseContextWords(context)
        if c.isEmpty {
            // An empty field gets a short opener, not a remembered sentence that happens to start with "The"
            // and never generic filler like "The same".
            guard p.count <= 3, let f = p.first, Self.phraseOpeners.contains(f) else { return false }
            if p == ["the", "same"] { return false }
        }
        var grown = c
        for (i, w) in p.enumerated() {
            if i == 0, trustLead || c.isEmpty {
                if let last = grown.last, last == w { return false }
                grown.append(w)
                continue
            }
            if !wordFollowsContext(grown, w, allowPersonal: !c.isEmpty) { return false }
            grown.append(w)
        }
        guard grammarJunctionOK(context: context, phrase: phrase) else { return false }
        return phraseIsNatural(phrase)
    }

    // MARK: - v1.14: on-device LLM cleanup & continuation validation

    private static let llmEchoOrRefusalFragments: [String] = [
        "here are", "the text ends with", "unfinished word", "write only", "output only",
        "sentence before", "completions:", "options:", "suggestions:", "sorry,",
        "i can't", "i cannot", "as an ai", "sure, here", "got it.", "i'm sorry",
        "type a new message", "type your password", "sentence:", "sentence 1:", "sentence 2:", "sentence 3:", "sentence one:", "sentence two:", "sentence three:", "option 1:", "option 2:", "option one:", "line 1:", "line 2:", "sentence starting with"
    ]

    private static let llmRestartOpeners: Set<String> = [
        "i'll", "i'm", "maybe", "sure", "sorry", "yes", "no", "thanks", "thank", "hi", "hello", "hey"
    ]

    private static let llmClauseIntroducers: Set<String> = [
        "and", "but", "so", "then", "or", "because", "if", "when", "also", "that",
        "know", "think", "hope", "guess", "said", "told", "ask", "asked", "wonder", "see", "hear", "mean", "means"
    ]

    /// Cleans raw lines returned by Apple's on-device FoundationModels (both iPhone and Mac).
    /// Strips markdown/bullets/quotes, drops prompt echoes/refusals, strips only the context *before*
    /// prefix when mid-word (never stripping prefix itself), and re-attaches prefix if the model
    /// returned only the suffix of the unfinished word (e.g. "uided" for "g" -> "guided").
    static func cleanLLMLines(_ raw: String, sentence: String, prefix: String) -> [String] {
        let cleanSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let lp = prefix.lowercased()
        let beforePrefix: String = {
            guard !lp.isEmpty else { return cleanSentence }
            if cleanSentence.lowercased().hasSuffix(lp) {
                return String(cleanSentence.dropLast(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            return cleanSentence
        }()
        let tailWords = cleanSentence.split(separator: " ").map(String.init)
        var results: [String] = []
        var seen = Set<String>()
        for rawLine in raw.split(whereSeparator: { $0 == "\n" }) {
            var line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            // Strip markdown bold/italic/backticks
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "__", with: "")
            line = line.replacingOccurrences(of: "\u{60}", with: "")
            // Strip numbering / bullets / quotes
            line = line.replacingOccurrences(of: "^[0-9]+[\\.\\)]\\s*", with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: "^[-•*]\\s*", with: "", options: .regularExpression)
            while let f = line.first, "\"'“”".contains(f) { line.removeFirst() }
            while let l = line.last, "\"'“”".contains(l) { line.removeLast() }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let low0 = line.lowercased()
            if llmEchoOrRefusalFragments.contains(where: { low0.contains($0) }) { continue }

            if !lp.isEmpty {
                // Mid-word: strip only the context *before* prefix, never prefix itself.
                if !beforePrefix.isEmpty && line.lowercased().hasPrefix(beforePrefix.lowercased()) {
                    let rest = String(line.dropFirst(beforePrefix.count)).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { line = rest }
                } else {
                    let bpWords = beforePrefix.split(separator: " ").map(String.init)
                    if bpWords.count >= 2 {
                        for k in stride(from: min(6, bpWords.count), through: 2, by: -1) {
                            let sub = bpWords.suffix(k).joined(separator: " ")
                            if line.lowercased().hasPrefix(sub.lowercased() + " ") {
                                let rest = String(line.dropFirst(sub.count)).trimmingCharacters(in: .whitespaces)
                                if !rest.isEmpty { line = rest; break }
                            }
                        }
                    }
                }
                // Un-stutter hyphenated prefix ("Ch-check your iPhone settings." -> "check your iPhone settings.")
                if line.lowercased().hasPrefix(lp + "-") {
                    let afterDash = String(line.dropFirst(lp.count + 1))
                    if afterDash.lowercased().hasPrefix(lp) { line = afterDash }
                }
                // Drop degenerate "s sure..." / "fr friends" where the model echoed an incomplete prefix + space
                if line.lowercased().hasPrefix(lp + " ") && lp != "a" && lp != "i" && !commonEnglishWordSet.contains(lp) { continue }
                // Re-attach prefix if model returned only the suffix ("uided" for "g" -> "guided")
                if !line.lowercased().hasPrefix(lp) {
                    let firstTok = line.split(separator: " ").first.map(String.init) ?? ""
                    let cleanFirst = firstTok.lowercased().trimmingCharacters(in: .punctuationCharacters)
                    let combined = lp + cleanFirst
                    if !cleanFirst.isEmpty,
                       (commonEnglishWordSet.contains(combined) || TypoCorrector.shared.contains(combined) || protectedWords.contains(combined)) {
                        line = prefix + line
                    }
                }
            } else if !cleanSentence.isEmpty {
                if line.lowercased().hasPrefix(cleanSentence.lowercased()) {
                    let rest = String(line.dropFirst(cleanSentence.count)).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { line = rest }
                } else if tailWords.count >= 2 {
                    var strippedTail = false
                    for k in stride(from: min(8, tailWords.count), through: 2, by: -1) {
                        let sub = tailWords.suffix(k).joined(separator: " ")
                        if line.lowercased().hasPrefix(sub.lowercased() + " ") {
                            let rest = String(line.dropFirst(sub.count)).trimmingCharacters(in: .whitespaces)
                            if !rest.isEmpty { line = rest; strippedTail = true; break }
                        }
                    }
                    if !strippedTail, let lastTail = tailWords.last, !lastTail.isEmpty,
                       line.lowercased().hasPrefix(lastTail.lowercased() + " ") {
                        let rest = String(line.dropFirst(lastTail.count)).trimmingCharacters(in: .whitespaces)
                        if rest.split(separator: " ").count >= 2 { line = rest }
                    }
                } else if let lastTail = tailWords.last, !lastTail.isEmpty,
                          line.lowercased().hasPrefix(lastTail.lowercased() + " ") {
                    let rest = String(line.dropFirst(lastTail.count)).trimmingCharacters(in: .whitespaces)
                    if rest.split(separator: " ").count >= 2 { line = rest }
                }
            }

            // Strip stray leading punctuation
            while let f = line.first, ",:;-–—".contains(f) { line.removeFirst(); line = line.trimmingCharacters(in: .whitespaces) }
            guard !line.isEmpty, line.count <= 80 else { continue }
            // v1.27: enforce proper brand casing ("youtube screen" -> "YouTube screen", "iphone" -> "iPhone").
            line = line.split(separator: " ", omittingEmptySubsequences: false).map { rawTok -> String in
                let s = String(rawTok)
                let lead = String(s.prefix(while: { $0.isPunctuation }))
                let tail = String(s.reversed().prefix(while: { $0.isPunctuation }).reversed())
                let coreEnd = s.count - tail.count
                guard lead.count < coreEnd else { return s }
                let core = String(s.dropFirst(lead.count).dropLast(tail.count))
                if let brand = brandCasing[core.lowercased()] { return lead + brand + tail }
                return s
            }.joined(separator: " ")
            let lowFinal = line.lowercased()
            if llmEchoOrRefusalFragments.contains(where: { lowFinal.contains($0) }) { continue }
            if seen.insert(lowFinal).inserted {
                results.append(line)
                if results.count >= 3 { break }
            }
        }
        return results
    }

    /// True when a word inside an on-device LLM continuation is a clean, real English/brand/learned word.
    private func llmWordOK(_ rawToken: String) -> Bool {
        let lw = rawToken.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        if lw.isEmpty { return true }
        if Self.isRepeatedLetterMash(lw) { return false }
        if lw.contains("@") || lw.contains(where: { $0.isNumber }) { return true }
        if lw.contains("'") || lw.contains("’") {
            let parts = lw.replacingOccurrences(of: "’", with: "'").split(separator: "'").map(String.init)
            guard !parts.isEmpty, parts.allSatisfy({ !Self.isRepeatedLetterMash($0) }) else { return false }
            return true
        }
        if lw.count == 1 { return lw == "a" || lw == "i" }
        if TypoCorrector.vulgarWords.contains(lw) { return userVocabHas(lw) }
        if Self.brandCasing[lw] != nil || Self.protectedWords.contains(lw) || userVocabHas(lw) { return true }
        if isLearnedFragmentOrTypo(lw) { return false }
        if isKnownWord(lw) { return true }
        if lw.count >= 4, lw.allSatisfy({ $0.isLetter }), lw.contains(where: { "aeiouy".contains($0) }),
           typoCorrection(for: lw) == nil { return true }
        return false
    }

    // MARK: - v1.15: grammatical junction, agreement, article & mid-sentence casing

    private static let imperativeVerbs: Set<String> = [
        "use", "open", "send", "start", "try", "check", "click", "tap", "launch", "record",
        "buy", "call", "go", "make", "take", "give", "get", "show", "tell", "ask", "appreciate", "install", "update", "create", "delete", "remove", "add", "edit", "save", "share", "copy", "paste"
    ]
    private static let conjugatedBe: Set<String> = ["am", "is", "are", "was", "were"]
    private static let allModals: Set<String> = [
        "can", "could", "will", "would", "should", "may", "might", "must",
        "can't", "couldn't", "won't", "wouldn't", "shouldn't", "cannot"
    ]
    private static let thirdPersonSingularVerbs: Set<String> = [
        "goes", "makes", "works", "shows", "seems", "takes", "gives", "comes",
        "wants", "needs", "likes", "looks", "feels", "says", "knows", "thinks", "does", "has", "is"
    ]
    private static let toInfinitiveTriggers: Set<String> = [
        "want", "wants", "wanted", "need", "needs", "needed", "have", "has", "had",
        "going", "try", "trying", "tried", "like", "love", "hope", "plan", "decide", "decided",
        "ready", "able", "used", "supposed", "forgot", "remember", "how", "seem", "seems", "seemed"
    ]
    private static let vowelSoundExceptionConsonant: [String] = [
        "user", "use", "useful", "useless", "usual", "usually", "unit", "unique", "universal", "university", "union", "one", "once", "euro", "european"
    ]
    private static let consonantSoundExceptionVowel: Set<String> = [
        "hour", "hours", "hourly", "honest", "honestly", "honor", "honour", "heir", "herb"
    ]
    private static let daysAndMonths: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"
    ]
    private static let subjectPronouns: Set<String> = ["i", "you", "he", "she", "it", "we", "they"]
    private static let whWords: Set<String> = ["what", "when", "where", "why", "how", "who", "which"]
    /// v1.32: words before "it"/"he"/"she" after which a bare verb is grammatical
    /// (do-support and questions "did it fix", "to" infinitives, causatives "make it work", "let it be").
    private static let bareVerbLicensers: Set<String> = [
        "do", "does", "did", "don't", "doesn't", "didn't", "to",
        "let", "lets", "make", "makes", "made", "making", "help", "helps", "helped", "helping",
        "see", "sees", "saw", "seen", "watch", "watched", "hear", "heard", "feel", "felt",
        "notice", "noticed", "have", "has", "had", "having"
    ]
    /// v1.32: base-form verbs that need an -s/-es ending after the subject "it" / "he" / "she". Words that are
    /// commonly nouns, adjectives or adverbs after a pronoun ("it home", "it back", "he there") are left out.
    private static let thirdPersonBareVerbs: Set<String> = [
        "fix", "make", "go", "want", "need", "know", "think", "say", "get", "take", "come", "give", "see", "look",
        "seem", "become", "happen", "work", "feel", "try", "ask", "tell", "call", "help", "send", "show", "mean",
        "keep", "begin", "start", "hear", "play", "run", "move", "live", "believe", "bring", "write", "sit",
        "stand", "lose", "pay", "meet", "include", "continue", "learn", "change", "understand", "follow",
        "stop", "speak", "read", "spend", "grow", "open", "walk", "win", "offer", "remember", "love", "consider",
        "appear", "buy", "wait", "serve", "expect", "build", "stay", "fall", "reach", "remain",
        "suggest", "raise", "pass", "sell", "require", "decide", "pull", "break", "receive", "agree", "eat",
        "cover", "choose", "cause", "hope", "develop", "carry", "thank", "accept", "arrive",
        "depend", "describe", "explain", "forget", "enjoy", "check", "pick", "wear", "prefer", "drive", "sing",
        "sleep", "teach", "throw", "wake", "wish", "worry", "apply", "belong", "contain", "exist", "matter",
        "sound", "fit", "cost", "hurt", "allow", "answer", "avoid", "borrow",
        "charge", "collect", "compare", "complain", "confirm", "connect", "copy", "count", "deliver", "download",
        "earn", "enter", "fail", "fill", "finish", "handle", "hate", "improve", "install", "join",
        "laugh", "listen", "manage", "miss", "notice", "own", "prepare", "protect", "provide",
        "push", "realize", "refuse", "remove", "repeat", "replace", "reply", "report", "return",
        "save", "share", "sign", "solve", "study", "succeed", "support", "suppose", "travel", "trust",
        "turn", "upload", "use", "visit", "watch", "wonder", "like", "deserve", "mention", "recommend",
        "update", "verify", "load", "restart", "reset", "sync", "scroll"
    ]

    private static func startsWithVowelSound(_ word: String) -> Bool {
        let lw = word.lowercased()
        guard let first = lw.first, first.isLetter else { return false }
        if consonantSoundExceptionVowel.contains(lw) { return true }
        if vowelSoundExceptionConsonant.contains(where: { lw.hasPrefix($0) }) { return false }
        return "aeiou".contains(first)
    }

    /// Checks grammatical agreement, verb form, article (a/an), and word repetition at the
    /// junction between context and phrase. Applied to BOTH rule phrases and LLM continuations.
    func grammarJunctionOK(context: String, phrase: String) -> Bool {
        guard Self.numberAgreementOK(context: context, phrase: phrase) else { return false }
        let p = phrase.split(separator: " ").map {
            String($0).lowercased().replacingOccurrences(of: "’", with: "'")
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
        }.filter { !$0.isEmpty }
        guard !p.isEmpty else { return false }

        // 1. No consecutive repeated words ("been, been, been"), comma-list spam ("YouTube videos, YouTube ads, YouTube playlists."),
        // or repeated content words inside a short continuation.
        for i in 1..<p.count {
            if p[i] == p[i - 1] { return false }
        }
        if p.count >= 3 && Set(p).count == 1 { return false }
        if phrase.filter({ $0 == "," }).count >= (p.count > 6 ? 4 : 2) { return false }
        var seenContent = Set<String>(); var repeatedContent = 0
        for w in p where !Self.phraseFunctionWords.contains(w) && w.count >= 3 {
            if !seenContent.insert(w).inserted { repeatedContent += 1; if repeatedContent > (p.count > 6 ? 1 : 0) { return false } }
        }

        let c = Self.phraseContextWords(context)
        // 24. v1.32 (also checked when the context is empty and the phrase itself starts with the pronoun): third-person singular subject "it" / "he" / "she" needs an agreeing verb, not a bare
        // base-form verb ("it " + "fix it.", "he go home", "she want to go"). Fine: "it fixes", "it fixed",
        // "it can/did/will fix", "it is", questions and do-support ("did it fix", "can he go"), causatives
        // ("let it be", "make it work", "saw her go"), and imperatives with no subject ("please fix it").
        do {
            let toks = c + p
            if toks.count >= 2 {
                for i in 0..<(toks.count - 1) {
                    let subj = toks[i]
                    guard ["it", "he", "she"].contains(subj) else { continue }
                    let verb = toks[i + 1]
                    guard Self.thirdPersonBareVerbs.contains(verb) else { continue }
                    // Only the junction or the inside of the phrase matters; earlier context is already written.
                    if i + 1 < c.count { continue }
                    if i > 0 {
                        let b = toks[i - 1]
                        if Self.allModals.contains(b) || Self.bareVerbLicensers.contains(b) { continue }
                    }
                    return false
                }
            }
        }

        guard let lastCtx = c.last else { return true }
        let prevCtx = c.count >= 2 ? c[c.count - 2] : nil
        let first = p[0]
        let second = p.count >= 2 ? p[1] : nil

        // 2. Never repeat the last context word
        if first == lastCtx { return false }

        // 3. Article a / an agreement and invalid words after a/an
        if lastCtx == "a" || lastCtx == "an" {
            if Self.prepositionWords.contains(first) || Self.determinerWords.contains(first)
                || Self.conjugatedBe.contains(first) || first == "as" || first == "that" { return false }
            if first.first?.isLetter == true {
                let vowel = Self.startsWithVowelSound(first)
                if lastCtx == "a" && vowel { return false }
                if lastCtx == "an" && !vowel { return false }
            }
        }

        // 4. Determiner clashes ("the the", "this the", "this on", "from this Start a new project.")
        if Self.determinerWords.contains(lastCtx) {
            if Self.determinerWords.contains(first) || Self.prepositionWords.contains(first) { return false }
            if Self.imperativeVerbs.contains(first) && phrase.trimmingCharacters(in: .whitespaces).hasSuffix(".") {
                return false
            }
        }

        // 5. Preposition clashes & invalid verbs after prepositions ("Thanks for Appreciate your time.")
        if Self.prepositionWords.contains(lastCtx) {
            if Self.prepositionWords.contains(first) { return false }
            if Self.conjugatedBe.contains(first) || first == "did" || first == "does" || first == "appreciate" { return false }
            if lastCtx == "for" && Self.imperativeVerbs.contains(first) { return false }
            // v1.27: bare preposition + subject pronoun + finite verb ("Thanks for you want", "from you are")
            if let s2 = second,
               ["for", "from", "with", "of", "at", "by", "into", "about"].contains(lastCtx),
               Self.subjectPronouns.contains(first),
               ["want", "wants", "need", "needs", "know", "knows", "think", "thinks", "like", "likes",
                "am", "is", "are", "was", "were", "have", "has", "can", "will", "would", "could", "should",
                "do", "does", "did", "got"].contains(s2) {
                return false
            }
        }

        // 6. Infinitive "to" after triggers ("He has to the same", "want to going", "want to went")
        if lastCtx == "to", let prev = prevCtx, Self.toInfinitiveTriggers.contains(prev) {
            if Self.determinerWords.contains(first) || Self.conjugatedBe.contains(first)
                || Self.thirdPersonSingularVerbs.contains(first)
                || ["to", "going", "went", "did", "done"].contains(first) { return false }
        }

        // 7. "let me" / "let us" / "let's" must be followed by a bare verb, not a determiner or preposition
        if (lastCtx == "me" || lastCtx == "us") && prevCtx == "let" || lastCtx == "let's" {
            if Self.determinerWords.contains(first) || Self.prepositionWords.contains(first)
                || Self.conjugatedBe.contains(first) || Self.thirdPersonSingularVerbs.contains(first) { return false }
        }

        // 8. Subject-verb agreement & modal+subject questions ("Should I am", "Should I can", "Can you should")
        if lastCtx == "i" {
            if let prev = prevCtx, Self.allModals.contains(prev) {
                if Self.conjugatedBe.contains(first) || Self.allModals.contains(first)
                    || Self.thirdPersonSingularVerbs.contains(first) || first == "did" { return false }
            }
            if ["is", "are", "has", "does"].contains(first) { return false }
            if Self.allModals.contains(first), let s2 = second, Self.subjectPronouns.contains(s2) { return false }
        } else if lastCtx == "you" || lastCtx == "we" || lastCtx == "they" {
            if let prev = prevCtx, Self.allModals.contains(prev) {
                if Self.conjugatedBe.contains(first) || Self.allModals.contains(first)
                    || Self.thirdPersonSingularVerbs.contains(first) || first == "did" { return false }
            } else {
                if ["is", "am", "was", "has", "does"].contains(first) { return false }
            }
        } else if lastCtx == "he" || lastCtx == "she" || lastCtx == "it" {
            if let prev = prevCtx, Self.allModals.contains(prev) {
                if Self.conjugatedBe.contains(first) || Self.allModals.contains(first)
                    || Self.thirdPersonSingularVerbs.contains(first) || first == "did" { return false }
            } else {
                if ["am", "are", "were", "have", "do", "don't"].contains(first) { return false }
            }
        }

        // 9. After conjugated be ("They are you going", "The suggestions are Use PayPal.", "is are")
        if Self.conjugatedBe.contains(lastCtx) {
            if Self.conjugatedBe.contains(first) { return false }
            if prevCtx != nil {
                if first == "you" { return false }
                if Self.imperativeVerbs.contains(first) { return false }
            }
        }

        // 10. After do-negations ("It doesn't good enough", "It doesn't Is it broken?") & modals ("I can't to the same")
        if Self.doNegations.contains(lastCtx) || lastCtx == "do" || lastCtx == "does" || lastCtx == "did" {
            if Self.determinerWords.contains(first) || Self.conjugatedBe.contains(first)
                || Self.allModals.contains(first) || Self.thirdPersonSingularVerbs.contains(first)
                || first == "to" || first == "did" { return false }
            if Self.doNegations.contains(lastCtx) && (Self.adjectiveLike.contains(first) || Self.subjectPronouns.contains(first)) { return false }
            if phrase.trimmingCharacters(in: .whitespaces).hasSuffix("?") && Self.doNegations.contains(lastCtx) { return false }
        }
        if Self.allModals.contains(lastCtx) {
            if first == "to" || Self.conjugatedBe.contains(first)
                || Self.allModals.contains(first) || Self.thirdPersonSingularVerbs.contains(first)
                || Self.whWords.contains(first) { return false }
            // Inverted questions ("When will the new update...", "Will the app...") take a determiner subject;
            // declarative subject+modal ("I will the...") does not.
            let isInvertedQ = prevCtx == nil || Self.whWords.contains(prevCtx!)
            if !isInvertedQ && Self.determinerWords.contains(first) { return false }
            if Self.adjectiveLike.contains(first) { return false }
        }

        // 11. After have/has/had ("have went", "has go", "has to the same")
        if lastCtx == "have" || lastCtx == "has" || lastCtx == "had" {
            if ["went", "go", "is", "am", "are", "was", "were", "does", "did", "make", "take", "give", "see", "do"].contains(first) { return false }
            if first == "to", let s2 = second, Self.determinerWords.contains(s2) { return false }
        }

        // 12. After "much" ("It is much been")
        if lastCtx == "much" && ["been", "is", "are", "was", "were"].contains(first) { return false }

        // 13. After "know" ("Let me know what about", "Let me know because you")
        if lastCtx == "know" {
            if first == "because" { return false }
            if first == "what" && second == "about" { return false }
        }

        // 14. After "checking" ("Just checking Is the battery...") -> needs "if"/"in"/"on"/"the"/etc., not an unlinked question
        if lastCtx == "checking" && ["is", "are", "was", "were", "did", "do", "does", "can", "will"].contains(first) {
            return false
        }

        // 15. Singular "my iPhone" / "this video" + plural "aren't" / "are"
        if first == "iphone" && (second == "aren't" || second == "are") { return false }

        // 16. After object "you" ("call you ", "see you ", "thank you "): reject subject-verb continuations ("will you", "want to")
        if lastCtx == "you", let prev = prevCtx, ["call", "see", "thank", "help", "tell", "ask", "meet", "text", "email", "message", "contact", "update", "ping", "reach", "send"].contains(prev) {
            if Self.allModals.contains(first) || ["want", "need", "have", "are", "were", "do", "don't", "lie"].contains(first) { return false }
        }
        // 17. Generic filler "the same" after prepositions/verbs ("Thanks for the same", "He has to the same")
        if p == ["the", "same"] && ["for", "to", "of", "see"].contains(lastCtx) { return false }

        // 18. v1.28: verb + object pronoun + new clause verb. The phrase starts with the object pronoun
        // ("Can we meet " + "you want", "meet " + "me know"), so rule 16 did not see it.
        let objectVerbs: Set<String> = ["call", "see", "thank", "help", "tell", "ask", "meet", "text", "email", "message", "contact", "update", "ping", "reach", "send"]
        if objectVerbs.contains(lastCtx), ["you", "me", "him", "her", "us", "them"].contains(first), let s2 = second {
            if Self.allModals.contains(s2) || ["want", "wants", "need", "needs", "know", "knows", "have", "has", "are", "were", "do", "don't", "think", "like"].contains(s2) { return false }
        }

        // 19. v1.29: modal / do-support + "not" takes a base verb, not an adjective or intensifier+adjective
        // ("I could not sure yet", "I could not really good", "He did not really nice").
        // "be not" + adjective ("I am not sure yet") and modal + "not really" + verb ("I could not really help") stay fine.
        if lastCtx == "not", let prev = prevCtx,
           Self.allModals.contains(prev) || ["do", "does", "did"].contains(prev) {
            if Self.adjectiveLike.contains(first) { return false }
            let intensifiers: Set<String> = ["really", "very", "so", "too", "quite", "pretty", "super", "extremely", "totally"]
            if intensifiers.contains(first), let s2 = second, Self.adjectiveLike.contains(s2) { return false }
        }

        // 20. v1.28: "cannot" / "can't" take a base verb, not a preposition or determiner ("I cannot of the same").
        if ["cannot", "can't", "cant"].contains(lastCtx) {
            if Self.prepositionWords.contains(first) || Self.determinerWords.contains(first) { return false }
        }

        // 21. v1.28: linking "be" + adjective + singular noun needs an article ("The meeting is good idea").
        if Self.conjugatedBe.contains(lastCtx), let s2 = second,
           ["good", "bad", "great", "nice", "terrible", "horrible", "brilliant", "stupid", "excellent"].contains(first),
           ["idea", "thing", "plan", "day", "time", "question", "place", "movie", "book", "person", "problem", "choice", "start", "way"].contains(s2) { return false }

        // 22. v1.28: in a question to "you", an infinitive must not take "you" as its object
        // ("Do you want to tell you" -> should be "tell me").
        if lastCtx == "to", let prev = prevCtx, Self.toInfinitiveTriggers.contains(prev), second == "you",
           ["tell", "call", "see", "help", "ask", "meet", "text", "email", "message", "contact", "send", "give", "show", "remind", "join", "visit", "pick"].contains(first) {
            let asksYou = zip(c, c.dropFirst()).contains { a, b in
                ["do", "would", "will", "can", "could", "did", "should"].contains(a) && b == "you"
            }
            if asksYou { return false }
        }

        // 23. v1.29: preposition + standalone "a lot" / "a little" ("Thanks for a lot", "Thanks for a little").
        // "Thanks a lot" (no preposition) and "Thanks for a lot of help" (3+ words with "of") stay valid.
        if ["for", "to", "of", "with", "about", "from", "at", "on", "in"].contains(lastCtx),
           (p == ["a", "lot"] || p == ["a", "little"]) { return false }

        // 25. v1.33: conjugated/negative "be" + bare base verb ("aren't check the software version",
        // "is install the app", "was go home"). Predicate adjectives/participles like "open", "ready",
        // "done", "free", "clean", "clear", "set" are intentionally excluded.
        let bareActionVerbs: Set<String> = [
            "check", "install", "send", "tell", "ask", "give", "take", "make", "find", "show",
            "try", "use", "leave", "bring", "turn", "click", "tap", "fix", "update", "restart",
            "download", "delete", "remove", "create", "save", "buy", "pay", "eat", "drink", "sleep",
            "come", "go", "want", "need", "know", "think", "see", "hear", "feel", "say", "do",
            "have", "get", "keep", "remember", "forget", "explain", "confirm", "verify", "submit",
            "cancel", "finish", "decide", "choose", "prefer", "enjoy", "hope", "wish", "expect",
            "believe", "understand", "agree", "disagree", "wait", "listen", "speak", "talk", "walk",
            "sit", "stand", "write", "learn", "teach", "spend", "afford", "manage", "avoid", "allow",
            "require", "suggest", "recommend", "mention", "notice", "realize", "assume", "suppose",
            "consider", "include", "involve", "contain", "depend", "belong", "exist", "happen",
            "occur", "seem", "appear", "become", "remain", "stay"
        ]
        let beForms: Set<String> = [
            "am", "is", "are", "was", "were", "isn't", "aren't", "wasn't", "weren't",
            "isnt", "arent", "wasnt", "werent", "i'm", "he's", "she's", "it's", "we're", "they're", "you're"
        ]
        if beForms.contains(lastCtx) && bareActionVerbs.contains(first) { return false }

        // 26. v1.33: subordinating conjunction + bare imperative verb without a subject
        // ("Let me know if check your email", "if open the support chat"). Allows "if you need help",
        // "if needed", "if possible", and elliptical "if open, come in".
        let subordinators: Set<String> = ["if", "because", "unless", "although", "though", "whenever", "whereas"]
        let detStarts: Set<String> = ["the", "a", "an", "your", "my", "this", "that", "our", "their", "his", "her"]
        if subordinators.contains(lastCtx) {
            if bareActionVerbs.contains(first) { return false }
            if (first == "open" || first == "close"), let sec = second, detStarts.contains(sec) { return false }
        }

        // 27. v1.33: two bare transitive/imperative verbs in a row without "and"/"to"/subject
        // ("I'll check open the email", "I'll check look at", "As you can see check your settings",
        // "As you can see install the latest version"). Allows "go get", "come see", "help fix", "let go",
        // "check open tickets", and "check update status".
        let leadActionVerbs: Set<String> = [
            "check", "see", "send", "tell", "ask", "find", "get", "take", "give", "show",
            "open", "close", "read", "write", "call", "email", "text", "message", "fix", "update",
            "install", "download", "delete", "remove", "save", "click", "tap", "buy", "pay",
            "use", "bring", "leave", "keep", "put", "start", "finish", "try",
            "move", "schedule", "cancel", "review", "test", "build", "run", "push", "pull",
            "merge", "deploy", "share", "copy", "paste"
        ]
        let followImperativeVerbs: Set<String> = [
            "check", "look", "tap", "click", "install", "restart", "download", "delete", "remove",
            "create", "save", "send", "tell", "ask", "find", "show", "try", "use", "go", "come",
            "want", "need", "know", "think", "see", "have", "do", "make", "take", "give", "get",
            "buy", "pay", "write", "read",
            "launch", "shift", "move", "review", "schedule", "cancel", "share", "copy", "paste",
            "add", "edit", "start", "stop", "run", "test", "build", "push", "pull", "update", "fix",
            "call", "email", "text", "message"
        ]
        if leadActionVerbs.contains(lastCtx) {
            if followImperativeVerbs.contains(first) { return false }
            if (first == "open" || first == "close"), let sec = second, detStarts.contains(sec) { return false }
        }

        // 28. v1.33/v1.34: (a) "can"/"can't"/"cannot" + stative "want"/"need" ("I can want to grab something",
        // "I can need a moment"); (b) determiner + verb-gerund + prep/determiner/object pronoun
        // ("on the preparing for the project", "on my checking my calendar", "on my relaxing after work").
        if ["can", "can't", "cant", "cannot"].contains(lastCtx), (first == "want" || first == "need") { return false }
        let verbGerunds: Set<String> = [
            "preparing", "getting", "going", "trying", "checking", "looking", "coming", "making",
            "taking", "using", "doing", "saying", "being", "having", "sending", "wanting", "needing",
            "hoping", "asking", "telling", "showing", "calling", "putting", "keeping", "leaving",
            "bringing", "giving", "helping", "waiting", "watching", "talking", "walking", "running",
            "sitting", "standing", "working", "searching", "reviewing", "updating", "installing",
            "thinking", "relaxing", "heading"
        ]
        let gerundBadFollow: Set<String> = [
            "for", "to", "on", "in", "at", "with", "about", "from", "after", "before",
            "the", "a", "an", "my", "your", "our", "their", "his", "her", "this", "that",
            "it", "me", "you", "him", "us", "them"
        ]
        if Self.determinerWords.contains(lastCtx), verbGerunds.contains(first),
           let sec = second, gerundBadFollow.contains(sec) {
            return false
        }

        // 29. v1.34: mental/complement verbs ("think", "believe", "hope", "guess", "suppose", "know", "feel", ...)
        // cannot be followed directly by a bare verb ("I don't think want to use...") or an inverted question
        // ("I don't think should I try..."). Allows "I don't think so", "I don't think it will", "I don't think I can".
        let mentalVerbs: Set<String> = [
            "think", "believe", "hope", "guess", "suppose", "assume", "know", "feel",
            "mean", "wish", "realize", "notice", "wonder", "doubt"
        ]
        if mentalVerbs.contains(lastCtx) {
            if bareActionVerbs.contains(first) { return false }
            if first == "miss", let sec = second, detStarts.contains(sec) || ["it", "you", "him", "her", "them", "us", "me"].contains(sec) { return false }
            if let sec = second, Self.allModals.contains(first) || ["do", "does", "did", "am", "is", "are", "was", "were"].contains(first),
               Self.subjectPronouns.contains(sec) {
                return false
            }
        }

        // 30. v1.34: two finite past-tense verbs directly in a row ("Sorry I missed forgot the meeting").
        let pastTransitiveVerbs: Set<String> = [
            "missed", "forgot", "sent", "checked", "called", "asked", "told", "saw", "heard",
            "found", "got", "took", "gave", "made", "left", "lost", "finished", "started",
            "tried", "used", "wrote", "bought", "paid"
        ]
        let pastFollowVerbs: Set<String> = [
            "forgot", "missed", "went", "did", "said", "got", "took", "gave", "made", "came",
            "saw", "found", "sent", "told", "asked", "checked", "called", "tried", "used",
            "started", "finished", "left", "lost", "bought", "paid"
        ]
        if pastTransitiveVerbs.contains(lastCtx) && pastFollowVerbs.contains(first) { return false }

        // 31. v1.34: smashed double questions:
        // (a) short wh-question ("What time", "How much") + another wh-word ("what hour is it?", "how late is it?");
        // (b) yes/no question ("Are you free") + new question word ("how about tomorrow?") unless ending in a wh-clause trigger.
        let whWords: Set<String> = ["what", "where", "when", "who", "why", "how", "which"]
        if whWords.contains(first) {
            if let firstCtx = c.first, whWords.contains(firstCtx), c.count <= 3 {
                return false
            }
            if c.count >= 2 {
                let startsYN = ["are", "is", "do", "does", "did", "can", "could", "will", "would", "have", "has", "were", "was"].contains(c[0])
                    && ["you", "it", "he", "she", "we", "they", "i"].contains(c[1])
                let whClauseTriggers: Set<String> = [
                    "know", "tell", "me", "us", "see", "ask", "remember", "wonder", "explain",
                    "check", "find", "guess", "imagine", "understand", "hear", "believe", "think",
                    "say", "show", "care", "matter", "mind", "about", "for", "of", "on", "in", "at", "to"
                ]
                if startsYN && !whClauseTriggers.contains(lastCtx) &&
                   (phrase.trimmingCharacters(in: .whitespaces).hasSuffix("?") || (first == "how" && second == "about")) {
                    return false
                }
            }
        }

        // 32. v1.35: subordinating conjunction + wh-question / inverted question
        // ("Let me know if what time is good?", "Let me know if how can I assist?").
        let whAuxFollow: Set<String> = ["can", "could", "will", "would", "should", "do", "does", "did", "is", "are", "was", "were", "have", "has", "had"]
        if subordinators.contains(lastCtx), whWords.contains(first) {
            let endsQ = phrase.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
            if endsQ || (second != nil && whAuxFollow.contains(second!)) || (first == "how" && second == "about") {
                return false
            }
        }

        // 33. v1.35: preposition + predicate-only adjective ("Thanks for glad you're here.")
        // or finite past-tense verb ("Thanks for held tight.", "Thanks for went home.").
        // Preserves pre-nominal participles ("for sent messages", "for missed calls") and idioms ("for sure", "for free").
        let prepCtx: Set<String> = ["for", "with", "about", "from", "at", "on", "in", "by", "without", "of"]
        let predicateOnlyAdj: Set<String> = [
            "glad", "sorry", "ready", "aware", "afraid", "ashamed", "grateful", "thankful",
            "pleased", "thrilled", "excited", "eager", "unable", "willing", "unwilling"
        ]
        let purePastVerbs: Set<String> = [
            "went", "came", "did", "was", "were", "had", "took", "gave", "told", "said",
            "got", "saw", "wrote", "forgot", "tried", "helped", "worked", "started", "asked", "called"
        ]
        let ambigPastVerbs: Set<String> = [
            "held", "sent", "checked", "missed", "paid", "found", "made", "bought", "brought", "finished"
        ]
        let pastAdverbOrObj: Set<String> = [
            "tight", "on", "up", "out", "in", "back", "again", "soon", "now", "later",
            "today", "yesterday", "it", "me", "you", "him", "her", "us", "them"
        ]
        if prepCtx.contains(lastCtx) {
            if predicateOnlyAdj.contains(first) { return false }
            if purePastVerbs.contains(first) { return false }
            if ambigPastVerbs.contains(first), (second == nil || pastAdverbOrObj.contains(second!)) { return false }
        }

        // 34. v1.35: modal/do-support + subject pronoun requires a bare base verb, not a past-tense verb
        // or -ing gerund ("Can you sent again.", "Can you sending later.").
        let pastTenseAll: Set<String> = purePastVerbs.union(ambigPastVerbs).union([
            "left", "kept", "looked", "needed", "wanted", "used", "opened", "closed", "fixed",
            "updated", "installed", "deleted", "saved", "created", "moved", "shared", "copied",
            "pasted", "reviewed", "tested", "built", "ran", "pushed", "pulled", "merged", "deployed"
        ])
        let gerundAll: Set<String> = verbGerunds.union([
            "meeting", "emailing", "texting", "messaging", "downloading", "fixing", "testing",
            "building", "sharing", "opening", "closing", "writing", "reading", "buying", "paying",
            "starting", "finishing"
        ])
        if let prev = prevCtx,
           (Self.allModals.contains(prev) || ["do", "does", "did"].contains(prev)),
           Self.subjectPronouns.contains(lastCtx) {
            if pastTenseAll.contains(first) || gerundAll.contains(first) { return false }
        }

        // 35. v1.35: "let + object pronoun" / "let's" requires a bare base verb, not a past-tense verb,
        // -ing gerund, or adjective ("Let me checked the bag.", "Let me cheap the meal.").
        let letObj: Set<String> = ["me", "us", "him", "her", "them", "it"]
        let adjAfterLet: Set<String> = Self.adjectiveLike.union([
            "cheap", "expensive", "quick", "fast", "slow", "big", "small", "old", "new", "young",
            "long", "short", "high", "low", "hot", "cold", "warm", "cool", "dark", "light",
            "hard", "soft", "easy", "difficult", "simple", "smart", "funny", "weird", "strange",
            "crazy", "awesome", "amazing", "wonderful", "perfect", "correct", "wrong", "true", "false"
        ])
        if (prevCtx == "let" && letObj.contains(lastCtx)) || lastCtx == "let's" || lastCtx == "lets" {
            if pastTenseAll.contains(first) || gerundAll.contains(first) || adjAfterLet.contains(first) { return false }
        }

        // 36. v1.35: "make sure" / "be sure" cannot take a bare imperative verb without "to" or a subject
        // ("Please make sure check the list.").
        let sureLeads: Set<String> = ["make", "making", "made", "be", "am", "is", "are", "was", "were", "i'm", "you're", "we're", "they're"]
        if lastCtx == "sure", let prev = prevCtx, sureLeads.contains(prev) {
            if bareActionVerbs.contains(first) { return false }
            if (first == "open" || first == "close"), let sec = second, detStarts.contains(sec) { return false }
        }

        // 37. v1.35: ditransitive transfer verb + object pronoun cannot be followed by an intransitive/mental -ing participle
        // ("I'll send you waiting for reply.").
        let transferVerbs: Set<String> = [
            "send", "sent", "sending", "give", "gave", "giving", "bring", "brought", "bringing",
            "email", "emailed", "text", "texted", "message", "messaged", "mail", "mailed",
            "forward", "forwarded", "hand", "handed", "pass", "passed", "offer", "offered",
            "lend", "lent", "owe", "owed", "pay", "paid", "buy", "bought"
        ]
        let badTransferIng: Set<String> = [
            "waiting", "looking", "hoping", "trying", "going", "coming", "thinking", "asking",
            "telling", "checking", "working", "talking", "walking", "running", "sitting", "standing",
            "relaxing", "heading", "preparing", "wondering", "feeling", "knowing", "wanting",
            "needing", "being", "having"
        ]
        if let prev = prevCtx, transferVerbs.contains(prev),
           ["you", "me", "him", "her", "us", "them"].contains(lastCtx),
           badTransferIng.contains(first) {
            return false
        }

        return true
    }

    /// Lowercases an unnecessary sentence-initial capital on a mid-sentence continuation
    /// ("I have " + "A new project idea." -> "a new project idea."), while preserving "I",
    /// brands (iPhone, YouTube, PayPal...), acronyms (AI, API), days/months, and learned proper nouns.
    func normalizeMidSentenceCasing(context: String, phrase: String) -> String {
        var out = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { return out }
        while out.hasSuffix(",") { out.removeLast(); out = out.trimmingCharacters(in: .whitespaces) }
        guard !out.isEmpty else { return out }
        let trimmedCtx = context.trimmingCharacters(in: .whitespaces)
        if trimmedCtx.isEmpty || (trimmedCtx.last.map({ ".!?\n".contains($0) }) == true) {
            // Sentence start: ensure first letter is capitalized unless brand casing starts lowercase (iPhone, iPad, macOS, iOS)
            let firstTok0 = out.split(separator: " ").first.map(String.init) ?? ""
            let lower0 = firstTok0.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
            if Self.brandCasing[lower0] != nil { return out }
            if let f = out.first, f.isLowercase { return out.prefix(1).uppercased() + out.dropFirst() }
            return out
        }
        let firstTok = out.split(separator: " ").first.map(String.init) ?? ""
        let cleanFirst = firstTok.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
        guard let ch = cleanFirst.first, ch.isUppercase else { return out }
        let lower = cleanFirst.lowercased()
        if lower == "i" || lower.hasPrefix("i'") || lower.hasPrefix("i’") { return out }
        if cleanFirst.count >= 2 && cleanFirst == cleanFirst.uppercased() { return out }
        if Self.brandCasing[lower] != nil || Self.daysAndMonths.contains(lower) { return out }
        if let own = userDisplay(lower), let of = own.first, of.isUppercase { return out }
        return out.prefix(1).lowercased() + out.dropFirst()
    }

    /// Validates an on-device FoundationModels continuation without requiring every word pair to be
    /// in the small collocation tables. Rejects junk, mash, prompt echoes, clear restarts,
    /// grammatical junction errors, and unrelated clause idioms.
    static func isShortAcknowledgement(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        return ["ok", "okay", "yes", "yes, exactly", "exactly", "sure", "thanks", "thank you"].contains(clean)
    }

    /// Labels each context line by voice. Translator-bot lines stay separate from Them:/Me:
    /// so they are never treated as the user or as the other speaker's own words.
    static func labeledReplyContext(_ context: String) -> String {
        context.split(whereSeparator: { $0.isNewline }).map { raw in
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            for marker in ["translator:", "translation:", "en:", "english:"] where lower.hasPrefix(marker) {
                return "Translator: " + String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            }
            if lower.hasPrefix("me:") || lower.hasPrefix("them:") || lower.hasPrefix("translator:") { return line }
            return "Them: " + line
        }.joined(separator: "\n")
    }

    func llmPhraseIsValid(context: String, phrase: String, prefix: String) -> Bool {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReply = context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty; guard !trimmed.isEmpty, trimmed.count <= (isReply ? 80 : 60) else { return false }
        let low = trimmed.lowercased()
        if Self.llmEchoOrRefusalFragments.contains(where: { low.contains($0) }) { return false }
        let hasNonTimeColon: Bool = {
            let chars = Array(trimmed)
            for i in chars.indices where chars[i] == ":" {
                let prevDigit = i > 0 && chars[i - 1].isASCII && chars[i - 1].isNumber
                let nextDigit = i + 1 < chars.count && chars[i + 1].isASCII && chars[i + 1].isNumber
                if !(prevDigit && nextDigit) { return true }
            }
            return false
        }()
        if hasNonTimeColon || (trimmed.filter({ $0 == "\"" }).count % 2 == 1) { return false }
        let rawTokens = trimmed.split(separator: " ").map(String.init)
        if isReply, Self.isShortAcknowledgement(trimmed) { return true }
        guard rawTokens.count >= 2 && rawTokens.count <= (isReply ? 10 : 6) else { return false }
        for tok in rawTokens {
            guard llmWordOK(tok) else { return false }
        }
        let p = rawTokens.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }.filter { !$0.isEmpty }
        guard p.count >= 2 else { return false }
        // v1.27: reject cut-off LLM continuations ending on a dangling article, preposition, conjunction, or possessive
        // ("meet someone at the", "your patience with").
        if let lastTok = p.last,
           ["a", "an", "the", "of", "with", "from", "at", "into", "for", "by", "without", "after", "about",
            "during", "until", "between", "and", "or", "but", "my", "your", "our", "their", "his", "her"].contains(lastTok) {
            return false
        }
        let first = p[0]
        let lp = prefix.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !lp.isEmpty {
            guard !Self.isRepeatedLetterMash(lp) else { return false }
            guard first.hasPrefix(lp) else { return false }
            if first == lp && !isKnownWord(lp) { return false }
        }
        let c = Self.phraseContextWords(context)
        if let lastCtx = c.last {
            if first == lastCtx { return false }
            if Self.determinerWords.contains(lastCtx), (Self.determinerWords.contains(first) || Self.prepositionWords.contains(first)) { return false }
            if Self.prepositionWords.contains(lastCtx), Self.prepositionWords.contains(first) { return false }
            if Self.llmRestartOpeners.contains(first), !Self.llmClauseIntroducers.contains(lastCtx) {
                return false
            }
            let firstTwo = p[0] + " " + p[1]
            if Self.clauseIdioms.contains(firstTwo) {
                if Self.negationWords.contains(lastCtx) { return false }
                if firstTwo == "of course", !Self.looseLinkers.contains(lastCtx) { return false }
                if !(wordFollowsContext(c, p[0]) && wordFollowsContext(c + [p[0]], p[1])) { return false }
            }
        } else {
            if p == ["the", "same"] { return false }
        }
        return grammarJunctionOK(context: context, phrase: trimmed)
    }

    /// Removes near-duplicate phrase chips that share the same first 2 words or where one is a
    /// prefix of an earlier kept phrase ("knock on the door." + "knock on the door, please.").
    static func completionPhrase(_ phrase: String, context: String) -> String? {
        let phraseWords = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        let currentLine = context.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let contextWords = currentLine.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !phraseWords.isEmpty, !contextWords.isEmpty else { return phrase }
        func key(_ word: String) -> String {
            word.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
        }
        let maxMatch = min(contextWords.count, phraseWords.count)
        guard maxMatch > 0 else { return phrase }
        for count in stride(from: maxMatch, through: 1, by: -1) {
            let contextSuffix = contextWords.suffix(count).map(key)
            let phrasePrefix = phraseWords.prefix(count).map(key)
            if contextSuffix == phrasePrefix {
                if count == phraseWords.count { return nil }
                let completion = phraseWords.dropFirst(count).joined(separator: " ")
                return completion.isEmpty ? nil : completion
            }
        }
        return phrase
    }

    static func dedupeNearDuplicatePhrases(_ phrases: [String], limit: Int = 3) -> [String] {
        guard limit > 0 else { return [] }
        func tokens(_ phrase: String) -> [String] {
            phrase.lowercased().split(whereSeparator: \.isWhitespace).map {
                String($0).trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
            }.filter { !$0.isEmpty }
        }
        func containsSequence(_ haystack: [String], _ needle: [String]) -> Bool {
            guard !needle.isEmpty, needle.count <= haystack.count else { return false }
            return (0...(haystack.count - needle.count)).contains {
                Array(haystack[$0..<($0 + needle.count)]) == needle
            }
        }

        var out: [String] = []
        var kept: [[String]] = []
        for phrase in phrases {
            let candidate = tokens(phrase)
            guard !candidate.isEmpty else { continue }
            if kept.contains(where: { existing in
                if existing == candidate || containsSequence(existing, candidate) { return true }
                let common = zip(existing, candidate).prefix { $0.0 == $0.1 }.count
                let shorter = min(existing.count, candidate.count)
                return shorter >= 2 && common == shorter
            }) {
                continue
            }
            let containedIndices = kept.indices.filter { containsSequence(candidate, kept[$0]) }
            for index in containedIndices.reversed() {
                kept.remove(at: index)
                out.remove(at: index)
            }
            kept.append(candidate)
            out.append(phrase)
        }
        return Array(out.prefix(limit))
    }

    /// If the model returned a single completed word mid-word (e.g. "See" for "As you can s"),
    /// try extending it with contextPhrase into a 2-3 word continuation.
    func expandSingleWordLLM(_ line: String, context: String, prefix: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let toks = trimmed.split(separator: " ").map(String.init)
        guard toks.count == 1, !prefix.isEmpty else { return nil }
        let w = toks[0].trimmingCharacters(in: .punctuationCharacters)
        let lw = w.lowercased()
        let lp = prefix.lowercased()
        guard lw.hasPrefix(lp), lw.count > lp.count, llmWordOK(w) else { return nil }
        if let ext = contextPhrase(context: context, lead: w, maxWords: 3),
           llmPhraseIsValid(context: context, phrase: ext, prefix: prefix) {
            return ext
        }
        return nil
    }

    // MARK: - Round 9: phrases built from the word pills ("quickly" -> "quickly as possible")
    private static let phraseTailStop: Set<String> = ["the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "but", "or", "by", "as", "if", "so", "my", "your", "i"]

    private func ngramNext(after prev: String) -> [String] {
        queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT word FROM ngrams WHERE prev_word = ? AND word != '' ORDER BY count DESC LIMIT 4;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, prev, -1, SQLITE_TRANSIENT)
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { if let c = sqlite3_column_text(stmt, 0) { out.append(String(cString: c)) } }
            return out
        }
    }

    /// The words that followed "word" in one of his remembered sentences (up to maxExtra, ending at punctuation).
    private func ownContinuation(after word: String, maxExtra: Int) -> [String] {
        let lw = word.lowercased()
        let sentences: [String] = queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', ?) > 0 ORDER BY count DESC, last_used DESC LIMIT 6;", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, " " + lw + " ", -1, SQLITE_TRANSIENT)
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { if let c = sqlite3_column_text(stmt, 0) { out.append(String(cString: c)) } }
            return out
        }
        let enders = CharacterSet(charactersIn: ".,!?;:")
        for s in sentences {
            let toks = s.split(separator: " ").map(String.init)
            guard let i = toks.firstIndex(where: { $0.lowercased() == lw }), i < toks.count - 1 else { continue }
            var out: [String] = []
            for t in toks[(i + 1)...] {
                out.append(t)
                if t.rangeOfCharacter(from: enders, options: .backwards)?.upperBound == t.endIndex || out.count >= maxExtra { break }
            }
            guard let last = out.last?.trimmingCharacters(in: enders), !last.isEmpty else { continue }
            out[out.count - 1] = last
            return out
        }
        return []
    }

    /// Likely next words after a word: his own pairs, n-grams, curated continuations, then word-shape guesses.
    func nextWordsAfter(_ word: String) -> [String] {
        let w = word.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
        guard !w.isEmpty else { return [] }
        var all: [String] = userWordPicks(prefix: "", previousWord: w, limit: 3)
        all += ngramNext(after: w)
        all += Self.contextualNextWords(for: w)
        all += Self.commonNextWordBigrams[w] ?? []
        all += contentWordFallback(previousWord: w) ?? []
        var seen = Set<String>()
        return all.map { $0.lowercased() == "i" ? "I" : $0 }
            .filter { $0.lowercased() != w && !$0.contains(where: { $0.isNumber }) && seen.insert($0.lowercased()).inserted && isShowablePill($0, typedPrefix: "") }
    }

    private func buildPhrase(from lead: String, variant: Int, maxWords: Int) -> String? {
        let lw = lead.lowercased()
        var tokens = [lead]
        let commonLead = Self.commonEnglishWordSet.contains(lw) || (TypoCorrector.shared.rank(of: lw) ?? Int.max) < 1500
        if variant == 0, !commonLead {
            let own = ownContinuation(after: lw, maxExtra: maxWords - 1)
            if !own.isEmpty, own.allSatisfy({ isShowablePill($0, typedPrefix: "") && !$0.contains(where: { $0.isNumber }) }) { tokens += own }
        }
        if tokens.count == 1 {
            var cur = lw
            var used: Set<String> = [lw]
            while tokens.count < 3 {
                let cands = nextWordsAfter(cur).filter { !used.contains($0.lowercased()) }
                guard let c = (tokens.count == 1 ? (cands.count > variant ? cands[variant] : cands.first) : cands.first) else { break }
                tokens.append(c); used.insert(c.lowercased()); cur = c.lowercased()
            }
        }
        while tokens.count > 2, let l = tokens.last, Self.phraseTailStop.contains(l.lowercased()) { tokens.removeLast() }
        return tokens.count >= 2 ? tokens.joined(separator: " ") : nil
    }

    /// 1.5: the phrase row is built from the words currently suggested.
    /// - every phrase starts with one of the shown word pills (whole-sentence recall excepted);
    /// - each of the first three word pills gets a phrase that extends it, using the words before it;
    /// - a word that leads one of his own phrases is shown as a word pill too ("the" + "the Play store").
    /// Lower-cased recent-topic phrases (cached per call site is not needed: small query).
    /// 1.5: a word worth keeping ahead of a nearby-key correction: a common English word or one he typed.
    func isStrongWord(_ w: String) -> Bool {
        let lw = w.lowercased()
        return Self.commonEnglishWordSet.contains(lw) || userWordCount(lw) >= 1 || TypoCorrector.shared.isCommonWord(lw, maxRank: 5000)
    }

    /// 1.5: a 3+ word phrase that is part of one of his last 200 sentences ("the internal test").
    func ownRecentFragment(_ p: String) -> Bool {
        let f = p.trimmingCharacters(in: .whitespaces)
        guard f.split(separator: " ").count >= 3 else { return false }
        return queue.sync {
            guard let db else { return false }
            var stmt: OpaquePointer?
            let q = "SELECT 1 FROM (SELECT sentence FROM style_sentences ORDER BY rowid DESC LIMIT 200) WHERE instr(lower(sentence), lower(?)) > 0 LIMIT 1;"
            guard sqlite3_prepare_v2(db, q, -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, f, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    func recentTopicPhraseKeys() -> Set<String> {
        let a = recentTopic(prefix: "", previousWord: "to").phrases + recentTopic(prefix: "", previousWord: "the").phrases
        return Set(a.map { $0.lowercased() })
    }

    static let alignDangling: Set<String> = ["and", "or", "but", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "by", "from", "as", "if", "that", "is", "are", "was", "my", "your", "will", "can", "i"]

    func alignPhrases(words: [String], phrases: [String], prefix: String, context: String, recalled: [String]) -> (words: [String], phrases: [String]) {
        func key(_ x: String) -> String { x.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces)) }
        func first(_ p: String) -> String { key(String(p.split(separator: " ").first ?? "")) }
        var ws = words
        var shown = ws.filter { !$0.contains(" ") && !$0.hasPrefix("ⓘ") }
        var shownKeys = shown.prefix(6).map { key($0) }
        let lp = prefix.lowercased()
        if !lp.isEmpty && Self.isRepeatedLetterMash(lp) { return (words, []) }
        var ctxBase = context
        if !prefix.isEmpty, ctxBase.lowercased().hasSuffix(lp) { ctxBase = String(ctxBase.dropLast(prefix.count)) }
        let completionPhrases = phrases.compactMap { Self.completionPhrase($0, context: ctxBase) }
        let recSet = Set(recalled.compactMap { Self.completionPhrase($0, context: ctxBase) }.map(key))
        // Hard cap: phrase suggestions <= 6 words (filter, never truncate); recalled own sentences exempt.
        let phrases = completionPhrases.filter { p in recSet.contains(key(p)) || p.split(separator: " ").count <= 6 }
        let junctionCtx = (ctxBase.isEmpty || ctxBase.hasSuffix(" ")) ? ctxBase : ctxBase + " "
        let junctionCtx0 = junctionCtx
        var extraWords: [String] = []
        for p in phrases where !recSet.contains(key(p)) && lp.isEmpty && !ctxBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {   // not on an empty field: starters stay first
            let f = first(p)
            guard !f.isEmpty, !shownKeys.contains(f), lp.isEmpty || (f.hasPrefix(lp) && f != lp) else { continue }
            // A little lead word ("the") only where the context takes it: "send the app to" + "the Play store".
            if Self.phraseFunctionWords.contains(f) {
                let pv = Self.ctxTokens(junctionCtx).last?.lowercased() ?? ""
                guard ["to", "into", "from", "on", "at", "in"].contains(pv) || junctionNatural(context: junctionCtx, phrase: p) else { continue }
            }
            if let w = p.split(separator: " ").first.map(String.init) { extraWords.append(w.trimmingCharacters(in: .punctuationCharacters)); shownKeys.append(f) }
        }
        if !extraWords.isEmpty {
            let at = min(1, ws.count)
            var seenW = Set<String>()
            ws = (Array(ws.prefix(at)) + extraWords + Array(ws.dropFirst(at))).filter { seenW.insert(key($0)).inserted }
        }
        shown = ws.filter { !$0.contains(" ") && !$0.hasPrefix("ⓘ") }
        let top = Array(shown.prefix(3))
        let topKeys = top.map { key($0) }
        let shown6 = shown.prefix(6).map { key($0) }
        var out: [String] = []
        var seenP = Set<String>()
        for p in phrases {
            let k = key(p)
            guard seenP.insert(k).inserted else { continue }
            if recSet.contains(k) || shown6.contains(first(p)) {
                // v1.13: a remembered phrase has to continue the words already typed. Sharing the
                // first word with a pill ("good" → "good morning", "my" → "my other girlfriend") is not enough.
                if !recSet.contains(k), !phraseContinuesContext(context: junctionCtx0, phrase: p, trustLead: true) { continue }
                out.append(p)
            }
        }
        for lead in top {
            let lk = key(lead)
            if out.contains(where: { !recSet.contains(key($0)) && first($0) == lk }) { continue }
            var cands: [String] = []
            if let c = contextPhrase(context: ctxBase, lead: lead, maxWords: 4) { cands.append(c) }
            for v in 0...1 { if let b = buildPhrase(from: lead, variant: v, maxWords: 4) { cands.append(b) } }
            // Odd chains built on a little word ("and the thai BahT", "of the keyboard remains"): only his own sentences,
            // his recent topic phrases or a curated collocation may start with a function word.
            let genericLead = Self.phraseFunctionWords.contains(lk) || Self.alignDangling.contains(lk)
            for c in cands {
                guard let n = naturalPrefix(c), n.split(separator: " ").count >= 2, first(n) == lk else { continue }
                if genericLead, !junctionNatural(context: junctionCtx, phrase: n) {
                    let nt = Self.ctxTokens(n).map { $0.lowercased() }
                    let tri = nt.prefix(3).joined(separator: " ")
                    guard ownSentenceExists(n) || recentTopicPhraseKeys().contains(key(n)) || Self.extraTrigrams.contains(tri)
                            || (nt.count == 2 && isStrongBigram(nt[0], nt[1])) else { continue }
                }
                // The lead is a word pill. The rest of the phrase still has to follow the words before it.
                guard phraseContinuesContext(context: junctionCtx, phrase: n, trustLead: true) else { continue }
                if let last = n.split(separator: " ").last.map({ String($0).lowercased() }), Self.alignDangling.contains(last), n.last?.isLetter == true { continue }
                let nk = key(n)
                if out.contains(where: { key($0).hasPrefix(nk + " ") || nk.hasPrefix(key($0) + " ") }) { continue }
                if seenP.insert(nk).inserted { out.append(n); break }
            }
        }
        // 1.5: mid-word, a shown word with no phrase yet is extended with the words HE most often writes after it
        // ("send the app t" -> the | "the APK", "the Play store"), never generic "and / is / of" fillers.
        if !lp.isEmpty {
            for lead in top {
                let lk = key(lead)
                if out.contains(where: { !recSet.contains(key($0)) && first($0) == lk }) { continue }
                let own = userWordPicks(prefix: "", previousWord: lk, limit: 4)
                for n1 in own {
                    let k1 = n1.lowercased()
                    guard k1 != lk, !["and", "is", "of"].contains(k1), isShowablePill(n1, typedPrefix: "") else { continue }
                    var cands = [lead + " " + n1]
                    let own2 = userWordPicks(prefix: "", previousWord: k1, limit: 3)
                    for n2 in own2 where n2.lowercased() != k1 && isShowablePill(n2, typedPrefix: "") { cands.insert(lead + " " + n1 + " " + n2, at: 0) }
                    var added = false
                    for c in cands {
                        guard let n = naturalPrefix(c), n.split(separator: " ").count >= 2, first(n) == lk else { continue }
                        guard phraseContinuesContext(context: junctionCtx, phrase: n, trustLead: true) else { continue }
                        if let last = n.split(separator: " ").last.map({ String($0).lowercased() }), Self.alignDangling.contains(last), n.last?.isLetter == true { continue }
                        let pvT = junctionCtx.split(separator: " ").last?.lowercased() ?? ""
                        if n.split(separator: " ").dropFirst().first.map({ String($0).lowercased() }) == pvT, !pvT.isEmpty { continue }
                        let nk = key(n)
                        if out.contains(where: { key($0).hasPrefix(nk + " ") || nk.hasPrefix(key($0) + " ") }) { continue }
                        if seenP.insert(nk).inserted { out.append(n); added = true; break }
                    }
                    if added { break }
                }
            }
        }
        let rec = out.filter { recSet.contains(key($0)) }
        let rest = out.filter { !recSet.contains(key($0)) }
        let topicKeys = recentTopicPhraseKeys()
        func pri(_ p: String) -> Int { (topicKeys.contains(p.lowercased()) || ownRecentFragment(p)) ? -1 : (topKeys.firstIndex(of: first(p)) ?? 9) }
        var ordered = rest.enumerated().sorted { a, b in
            let ia = pri(a.element), ib = pri(b.element)
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map { $0.element }
        // No pill could be extended from the words already typed. Offer the grammatical
        // continuation of those words ("aren't good" → "enough now") instead of a remembered idiom.
        if ordered.isEmpty, !junctionCtx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cw = Self.phraseContextWords(junctionCtx)
            if cw.count >= 2, let comps = Self.grammaticalComplements(cw[cw.count - 2], cw[cw.count - 1]) {
                for comp in comps {
                    if let p = contextPhrase(context: junctionCtx, lead: comp, maxWords: 3),
                       phraseContinuesContext(context: junctionCtx, phrase: p, trustLead: false),
                       seenP.insert(key(p)).inserted {
                        ordered.append(p)
                        break
                    }
                }
            }
        }
        return (ws, Self.dedupeNearDuplicatePhrases(rec + ordered, limit: 5))
    }

    /// 2-4 word phrases that extend the top word pills (all complete real or learned words), his own
    /// sentences first, then n-grams, then common continuations. Never repeats a word pill or an excluded phrase.
    func extendWordsToPhrases(words: [String], prefix: String, exclude: [String], limit: Int = 5, maxWords: Int = 4, context: String = "") -> [String] {
        if !prefix.isEmpty && Self.isRepeatedLetterMash(prefix) { return [] }
        var seen = Set<String>()
        for e in exclude + words { seen.insert(e.lowercased().trimmingCharacters(in: .whitespaces)) }
        let leads = words.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains(" ") && !$0.hasPrefix("ⓘ") && isShowablePill($0, typedPrefix: prefix) }
            .prefix(3)
        var out: [String] = []
        // Context before the word being typed (drop the partial word).
        var ctxBase = context
        if !prefix.isEmpty, ctxBase.lowercased().hasSuffix(prefix.lowercased()) { ctxBase = String(ctxBase.dropLast(prefix.count)) }
        let junctionCtx = (ctxBase.isEmpty || ctxBase.hasSuffix(" ")) ? ctxBase : ctxBase + " "
        for variant in 0...1 {
            for lead in leads {
                if out.count >= limit { return out }
                let built = variant == 0 ? (contextPhrase(context: ctxBase, lead: lead, maxWords: maxWords) ?? buildPhrase(from: lead, variant: 0, maxWords: maxWords))
                                         : buildPhrase(from: lead, variant: variant, maxWords: maxWords)
                if let b = built, let p = naturalPrefix(b), phraseContinuesContext(context: junctionCtx, phrase: p, trustLead: true), seen.insert(p.lowercased()).inserted { out.append(p) }
            }
        }
        // A request ("can you send me the ...") with nothing better: finish the noun politely ("details please").
        if out.isEmpty {
            let lc = " " + ctxBase.lowercased() + " "
            if [" can you ", " could you ", " would you ", " please ", " send me ", " share the ", " give me "].contains(where: { lc.contains($0) }) {
                for lead in leads.prefix(3) where !Self.phraseFunctionWords.contains(lead.lowercased()) && !["same", "other", "first", "next", "last", "latest", "new", "old", "best", "whole", "rest", "only", "most", "more", "many", "much", "few", "right", "wrong"].contains(lead.lowercased()) {
                    let p = lead + " please"
                    if seen.insert(p.lowercased()).inserted { out.append(p) }
                }
            }
        }
        return out
    }

    func guessWords(prefix: String, previousWord: String, atStart: Bool, have: [String], count: Int = 3) -> [String] {
        // v1.66 basic regression: copula + di/dif/diff must surface the
        // adjectives difficult/different, not did/die/dinner; next-word
        // after you/are must be tense/agreement plausible.
        let prevL = previousWord.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let prefL = prefix.lowercased()
        func merged(_ head: [String], drop: Set<String>) -> [String] {
            var seenM = Set<String>()
            return Array((head + have).filter { !drop.contains($0.lowercased()) && $0.count > 1 && seenM.insert($0.lowercased()).inserted }.prefix(max(count, 6)))
        }
        if ["my", "your", "his", "her", "our", "their", "its"].contains(prevL) {
            // v1.74: after a possessive only nouns follow ("My WhatsApp/name/number"),
            // never question words ("My whatever/whatso" is nonsense).
            let nouns = ["WhatsApp", "name", "number", "phone", "email", "address", "wife", "husband", "friend", "family", "home", "work", "office", "car", "brother", "sister", "mother", "father"]
            let head = nouns.filter { prefL.isEmpty || $0.lowercased().hasPrefix(prefL) }
            return merged(head, drop: ["what", "whatever", "whatsoever", "whatso", "when", "where", "why", "who", "which", "while", "is", "are", "was", "were", "the", "a", "an"])
        }
        if prefix.isEmpty && prevL == "you" {
            return merged(["are", "can", "want", "need", "will", "should"], drop: ["were", "was", "is", "am"])
        }
        if prefix.isEmpty && prevL == "are" {
            return merged(["going", "welcome", "ready", "still", "not", "free"], drop: ["need", "want", "go", "do", "have", "you", "we", "they"])
        }
        if ["are", "is", "was", "were", "be", "been", "being"].contains(prevL),
           ["di", "dif", "diff", "diffi", "diffic", "difficu", "difficul", "diffe", "differ", "differe", "differen"].contains(prefL) {
            let head = prefL.hasPrefix("diff") && !prefL.hasPrefix("diffi") ? ["different", "difficult"] : ["difficult", "different"]
            return merged(head, drop: ["did", "die", "dinner", "died", "dies"])
        }
        let typoCompletions = typoPrefixFallback(prefix: prefix, existing: have)
        if !typoCompletions.isEmpty { return Array(typoCompletions.prefix(max(count, have.count))) }
        // After a comma / semicolon a new clause starts: suggest clause openers, not words that follow the word before the comma.
        if prefix.isEmpty, let lastCh = previousWord.last, ",;:".contains(lastCh) {
            let lpw = previousWord.lowercased().trimmingCharacters(in: .punctuationCharacters)
            let keepCurated: Set<String> = ["thanks", "thank", "sorry", "ok", "okay", "yes", "no", "hi", "hello", "hey", "sure", "please", "well", "also", "anyway", "then", "however", "meanwhile"]
            if !keepCurated.contains(lpw) {
                let st = ["I", "so", "and", "we", "but", "you", "let", "it"]
                var seenS = Set<String>()
                let own = have.filter { st.contains($0) }
                return Array((own + st).filter { seenS.insert($0.lowercased()).inserted }.prefix(max(count, 6)))
            }
        }
        if prefix.isEmpty, !atStart, let cf = contentWordFallback(previousWord: previousWord) {
            var seenC = Set<String>()
            // Words he has typed after this word come before generic guesses ("zorbex" -> "cat").
            let own = userWordPicks(prefix: "", previousWord: previousWord, limit: 3)
            // 1.4: his real candidates go before the generic guess, but not the stale "same / best" that belong to an earlier "the".
            let haveStrong = have.filter { !Self.genericNextWords.contains($0.lowercased()) }
            let merged = (own + haveStrong + cf + have).filter { seenC.insert($0.lowercased()).inserted }
            return Array(merged.prefix(max(count, have.count)))
        }
        var out: [String] = []
        var seen = Set<String>()
        func add(_ w: String) {
            let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, seen.insert(t.lowercased()).inserted else { return }
            out.append(t)
        }
        // Mid-word: drop misspelled words and words that don't fit the typed letters, unless it's the
        // typed text itself (unknown prefix) or the correction of a typo.
        let lp0 = prefix.lowercased()
        let fix0 = prefix.isEmpty ? nil : (typoCorrection(for: lp0) ?? typoCorrection(for: lp0, isPartial: true))?.lowercased()
        have.filter { w in
            guard !prefix.isEmpty else { return true }
            let lw = w.lowercased()
            if lw == lp0 { return true }
            if let f = fix0, lw == f { return true }
            return lw.hasPrefix(lp0) && isPresentableWord(lw)
        }.forEach(add)
        if let f = fix0, f != lp0, out.count < count { add(f) }
        if !prefix.isEmpty {
            var slot = min(1, out.count)
            for w in userWordPicks(prefix: prefix, previousWord: previousWord, limit: 3) where slot < 3 {
                if let index = out.firstIndex(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) {
                    if index >= 3 { let item = out.remove(at: index); out.insert(item, at: slot) }
                } else if seen.insert(w.lowercased()).inserted {
                    out.insert(w, at: slot)
                }
                slot += 1
            }
        }
        if out.count >= count && (prefix.isEmpty || isKnownWord(prefix) || out.contains(where: { $0.lowercased().hasPrefix(prefix.lowercased()) && $0.count > prefix.count })) { return out }
        let prev = previousWord.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if prefix.isEmpty {
            if atStart || prev.isEmpty { Self.starterWords.forEach(add) }
            if !prev.isEmpty {
                Self.contextualNextWords(for: prev).forEach(add)
                (Self.commonNextWordBigrams[prev] ?? []).forEach(add)
                prefixMatches(prefix: "", previousWord: prev, limit: 6, includeUncensoredFallback: false).forEach(add)
            }
            // No personal top-words here: a frequent place/name ("Vietnam")
            // otherwise appears in every empty-field row regardless of context.
            Self.fillerWords.forEach(add)
        } else {
            TypoCorrector.shared.topCompletions(prefix, limit: 6).forEach(add)
            Self.commonEnglishWords.filter { $0.lowercased().hasPrefix(prefix.lowercased()) && $0.lowercased() != prefix.lowercased() }.prefix(6).forEach(add)
            if out.count < count { fuzzyWordMatches(for: prefix, limit: 6).filter { $0.lowercased().hasPrefix(lp0) }.forEach(add) }
            // Only complete real words (or ones he learned) are ever shown: no typed fragment or misspelling.
            out.removeAll { w in
                let lw = w.lowercased()
                if lw == prefix.lowercased() { return !(isPresentableWord(lw) && shouldEchoTypedWord(lw)) }
                return false
            }
        }
        return Array(out.prefix(max(count, have.count)))
    }

    func typoPrefixFallback(prefix: String, existing: [String]) -> [String] {
        let p = prefix.lowercased()
        guard p.count >= 4, !isKnownWord(p), !isOverrideCorrection(p),
              !existing.contains(where: { $0.lowercased().hasPrefix(p) && $0.count > p.count }),
              TypoCorrector.shared.topCompletions(p, limit: 1).isEmpty else { return [] }
        if let fix = typoCorrection(for: p, isPartial: true),
           (TypoCorrector.shared.rank(of: fix) ?? Int.max) < 3000 { return [] }
        return TypoCorrector.shared.typoPrefixCompletions(p, limit: 8)
    }

    /// True when a pill is made only of complete real words (dictionary or learned): never a typed
    /// fragment ("qui", "th") or a misspelling ("quicly"). Digits and contractions are fine.
    func isShowablePill(_ item: String, typedPrefix: String) -> Bool {
        let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let typed = typedPrefix.lowercased()
        let tokens = t.split(separator: " ").map(String.init)
        if tokens.count == 1 {
            let lw = (Self.cleanToken(t) ?? t).lowercased()
            // Held-key mash ("smmmmmm") is never a suggestion, not even as the literal typed slot.
            if Self.isRepeatedLetterMash(lw) { return false }
            // 1.8: the literal typed text is always showable in its own first slot (even a fragment like "Yest").
            if !typed.isEmpty && lw == typed { return true }
            // v1.11: outside the literal slot, never show a partial of what he is typing ("sugges" while
            // typing "suggesti") or a learned fragment/misspelling, even if it slipped into his history.
            // v1.24: unless it is the correction of an extra-letter typo ("untill" -> "until", "usefull" -> "useful").
            if !typed.isEmpty && lw.count < typed.count && typed.hasPrefix(lw),
               lw != (typoCorrection(for: typed, isPartial: true) ?? typoCorrection(for: typed))?.lowercased() { return false }
            if lw.contains(",") || lw.contains(";") { return false }
            if isLearnedFragmentOrTypo(lw) { return false }
            if userVocabHas(lw) { return true }
            if lw.contains(where: { $0.isNumber }) { return false }
            if lw.contains("'") || lw.contains("’") { return true }
            return isPresentableWord(lw)
        }
        for tok in tokens {
            let lw = tok.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            if lw.isEmpty || lw.contains(where: { $0.isNumber }) || lw.contains("'") || lw.contains("’") || lw.contains("@") { continue }
            if lw.count == 1 { if lw == "a" || lw == "i" { continue } else { return false } }
            // v1.12: a learned misspelling ("stil") inside a phrase is still junk.
            if isLearnedFragmentOrTypo(lw) { return false }
            if userVocabHas(lw) { continue }
            if !isPresentableWord(lw) { return false }
        }
        return true
    }

    /// v1.11: a stored word that is not a real word: a typo the corrector fixes, or a half-typed
    /// fragment that only starts a common word ("sugges", "becau"). Names and his real words are kept.
    func isLearnedFragmentOrTypo(_ word: String) -> Bool {
        let lw = word.lowercased()
        guard lw.count >= 3, lw.allSatisfy({ $0.isLetter }) else { return false }
        // v1.12: the frequency list itself contains missing-apostrophe spellings ("havent"), so check first.
        let missingApos0: Set<String> = ["havent", "dont", "cant", "wont", "didnt", "isnt", "arent", "wasnt", "doesnt", "couldnt", "shouldnt", "wouldnt", "hasnt", "hadnt", "aint", "thats", "whats", "youre", "theyre", "lets"]
        if missingApos0.contains(lw) { return true }
        // A known word with one stray letter stuck on the end ("Yesm"), unless it is itself a real word
        // or a dictionary-verified regular plural / past inflection ("emails", "projects", "saved").
        if lw.count >= 4, !Self.commonEnglishWordSet.contains(lw), !Self.protectedWords.contains(lw), (TypoCorrector.shared.rank(of: lw) ?? 99999) > 5000 {
            let isDictInflection = TypoCorrector.shared.contains(lw) && (lw.hasSuffix("s") || lw.hasSuffix("d"))
            if !isDictInflection {
                let stem = String(lw.dropLast())
                if Self.commonEnglishWordSet.contains(stem) || (TypoCorrector.shared.rank(of: stem) ?? 99999) < 500 { return true }
            }
        }
        if Self.commonEnglishWordSet.contains(lw) || Self.protectedWords.contains(lw) { return false }
        // A rare list entry that is one slip away from a very common word ("stil" -> "still").
        if let rk = TypoCorrector.shared.rank(of: lw), rk > 20000,
           let b = TypoCorrector.shared.bestCorrection(for: lw), b.confident, b.rank < 1000, b.distance <= 1.0 { return true }
        if TypoCorrector.shared.contains(lw) { return false }
        if Self.brandCasing[lw] != nil { return false }
        if typoCorrection(for: lw) != nil { return true }
        if let longer = TypoCorrector.shared.bestCompletionRank(lw), longer < 5000 { return true }
        // v1.12: learned junk the checks above miss: a missing apostrophe, a held key, or no vowel at all.
        let chars = Array(lw)
        let missingApos: Set<String> = ["havent", "dont", "cant", "wont", "didnt", "isnt", "arent", "wasnt", "doesnt", "couldnt", "shouldnt", "wouldnt", "hasnt", "hadnt", "aint", "thats", "whats", "youre", "theyre", "im", "ive", "lets"]
        if missingApos.contains(lw) { return true }
        for i in 1..<chars.count {
            let joined = String(chars[..<i]) + String(Character(UnicodeScalar(39))) + String(chars[i...])
            if Self.commonEnglishWordSet.contains(joined) || TypoCorrector.shared.contains(joined) { return true }
        }
        var run = 1
        for i in 1..<chars.count {
            run = chars[i] == chars[i - 1] ? run + 1 : 1
            if run >= 3 { return true }
        }
        if !lw.contains(where: { "aeiouy".contains($0) }) { return true }
        // v1.32: a learned non-word that is a clear corruption (edit distance 2-3) of a dictionary word,
        // sharing its first two letters and last letter, and not a normal inflection or compound
        // ("iterebary" -> "itinerary"). Names he capitalised, brands, and words he uses often are kept.
        if looksLikeLearnedCorruption(lw) { return true }
        return false
    }

    /// v1.32: see isLearnedFragmentOrTypo. Conservative: only longer words (>= 7 letters), never a word in the
    /// dictionary, never a capitalised name, never a word he typed 3+ times, never an inflection
    /// ("completions", "marketer") or compound ("backspace") of dictionary words.
    func looksLikeLearnedCorruption(_ lw: String) -> Bool {
        guard lw.count >= 7, lw.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        if TypoCorrector.shared.contains(lw) || Self.commonEnglishWordSet.contains(lw) || Self.protectedWords.contains(lw) { return false }
        if Self.brandCasing[lw] != nil { return false }
        if let d = userDisplay(lw), let f = d.first, f.isUppercase { return false }
        if userWordCount(lw) >= 3 { return false }
        guard TypoCorrector.shared.isCorruptionOfDictionaryWord(lw) else { return false }
        // A real but uncommon English word the system spell checker accepts ("inimitable") is kept.
        if Self.systemDictionaryAccepts(lw) { return false }
        return true
    }

    private static let spellLock = NSLock()
    nonisolated(unsafe) private static var spellCache: [String: Bool] = [:]
    static func systemDictionaryAccepts(_ lw: String) -> Bool {
        spellLock.lock(); defer { spellLock.unlock() }
        if let c = spellCache[lw] { return c }
        var ok = false
        #if canImport(UIKit) && !os(watchOS)
        ok = UITextChecker().rangeOfMisspelledWord(in: lw, range: NSRange(location: 0, length: lw.utf16.count), startingAt: 0, wrap: false, language: "en_US").location == NSNotFound
        #elseif canImport(AppKit)
        ok = NSSpellChecker.shared.checkSpelling(of: lw, startingAt: 0).location == NSNotFound
        #endif
        if spellCache.count > 2000 { spellCache.removeAll() }
        spellCache[lw] = ok
        return ok
    }

    /// v1.12: a real completed word (dictionary, brand, or a word he typed as a full word), not a fragment.
    func isRealCompletedWord(_ w: String) -> Bool {
        let lw = w.lowercased()
        guard !lw.isEmpty else { return false }
        if pillHasJunk(w, typedPrefix: "") { return false }
        if lw.count <= 2 { return Self.validTwoLetterWords.contains(lw) }
        // The big list also holds fragments ("ye", "tha", "bac"): only reasonably common entries count.
        if Self.commonEnglishWordSet.contains(lw) || Self.protectedWords.contains(lw) { return true }
        if let r = TypoCorrector.shared.rank(of: lw), r < 3000 { return true }
        if Self.brandCasing[lw] != nil { return true }
        if userVocabHas(lw) && !isLearnedFragmentOrTypo(lw) { return true }
        // Longer dictionary words outside the small common list ("backend").
        return typoCorrection(for: lw) == nil && isKnownWord(lw) && !isLearnedFragmentOrTypo(lw)
    }

    /// v1.12: a pill (word or phrase) that carries junk: stray punctuation inside a word, a learned
    /// misspelling/fragment, or a long non-word. The literal typed slot is exempt.
    func pillHasJunk(_ item: String, typedPrefix: String) -> Bool {
        let typed = typedPrefix.lowercased()
        for tok in item.split(separator: " ") {
            let raw = String(tok).lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            if raw.isEmpty { continue }
            if !typed.isEmpty && raw == typed {
                #if os(macOS)
                // Mac has no literal slot: a typed fragment inside a recalled phrase ("th going") is still junk.
                if item.contains(" ") && !isRealCompletedWord(raw) { return true }
                #endif
                continue
            }
            if raw.contains(",") || raw.contains(";") || raw.contains("/") { return true }
            let letters = raw.filter { $0.isLetter }
        // A short fragment standing alone inside a phrase ("th going").
        if raw.count <= 2 && raw.count == letters.count && !raw.contains(" ") && !["a","i","am","an","as","at","be","by","do","go","he","hi","if","in","is","it","me","my","no","of","oh","ok","on","or","so","to","up","us","we","ya","pm","am"].contains(raw) { return true }
            if letters.count >= 3 && !raw.contains("\u{27}") && !raw.contains("’") && isLearnedFragmentOrTypo(String(letters)) { return true }  // "that's" is not "thats"
        }
        return false
    }

    /// A word fit to be shown or built on: not a typo the corrector would fix.
    func isPresentableWord(_ word: String) -> Bool {
        let lw = word.lowercased()
        guard !lw.isEmpty else { return false }
        if userVocabHas(lw) { return true }
        if TypoCorrector.vulgarWords.contains(lw) { return false }   // 1.6: only when he typed it himself
        return typoCorrection(for: lw) == nil && (isKnownWord(lw) || lw.count <= 2)
    }

    /// One low-confidence phrase so the phrase row is never empty: the best candidate that is at least
    /// clean and insertable, else a phrase built from the top word and its likeliest next word, else a starter.
    func guessPhrase(candidates: [String], sentence: String, hasTrailingSpace: Bool, prefix: String,
                     previousWord: String, topWords: [String], maxWords: Int = 6) -> String? {
        let atStart = sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let typed = prefix.lowercased()
        if !typed.isEmpty && Self.isRepeatedLetterMash(typed) { return nil }
        let prev = previousWord.lowercased()
        for raw in candidates {
            let phrase = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = phrase.split(separator: " ").map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
            guard let first = tokens.first, tokens.count <= maxWords else { continue }
            if !atStart && tokens.count < 2 { continue }
            if !typed.isEmpty && !first.hasPrefix(typed) { continue }
            if !prev.isEmpty && typed.isEmpty && tokens.contains(prev) { continue }
            let clean = tokens.allSatisfy { t in
                let letters = t.filter { $0.isLetter }
                return letters.isEmpty || typoCorrection(for: letters) == nil
            }
            let phraseCtx: String = {
                if atStart { return "" }
                if !typed.isEmpty, sentence.lowercased().hasSuffix(typed) { return String(sentence.dropLast(typed.count)) }
                return sentence
            }()
            if clean, phraseContinuesContext(context: phraseCtx, phrase: phrase, trustLead: false) { return phrase }
        }
        if atStart {
            if let lead = topWords.first(where: { Self.phraseOpeners.contains($0.lowercased()) }),
               let p = contextPhrase(context: "", lead: lead, maxWords: 3) { return p }
            return "I am"
        }
        // Never build a phrase on a misspelled partial word ("quicly the"): only use a top word that is
        // correct and completes the typed letters, else the correction of what was typed.
        var lead = topWords.first { w in
            let lw = w.lowercased()
            guard isPresentableWord(lw) else { return false }
            return typed.isEmpty || lw.hasPrefix(typed)
        }
        if lead == nil, !typed.isEmpty, let fix = typoCorrection(for: typed) ?? typoCorrection(for: typed, isPartial: true), fix.lowercased() != typed {
            lead = fix
        }
        if lead == nil, !typed.isEmpty, typoCorrection(for: typed) == nil, isKnownWord(typed) { lead = prefix }
        guard var lead else { return nil }
        lead = lead.trimmingCharacters(in: .whitespaces)
        let phraseCtx: String = {
            if !typed.isEmpty, sentence.lowercased().hasSuffix(typed) { return String(sentence.dropLast(typed.count)) }
            return sentence
        }()
        if let p = contextPhrase(context: phraseCtx, lead: lead, maxWords: 3) { return p }
        let l = lead.lowercased()
        if let next = phraseNextWords(Self.phraseContextWords(phraseCtx) + [l]).first, next.lowercased() != l {
            let built = lead + " " + next
            if phraseContinuesContext(context: phraseCtx, phrase: built, trustLead: true) { return built }
        }
        return nil
    }

    /// "see you", "thank you": a curated collocation, or Jordan used this word after the previous one twice+.
    func isStrongBigram(_ prev: String, _ word: String) -> Bool {
        guard !prev.isEmpty else { return false }
        if Self.commonNextWordBigrams[prev]?.contains(where: { $0.lowercased() == word }) == true { return true }
        if Self.contextualNextWords(for: prev).contains(where: { $0.lowercased() == word }) { return true }
        return queue.sync {
            guard let db else { return false }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE prev_word = ? AND lower(word) = ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, prev, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, word, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) >= 2
        }
    }

    /// Whether to offer the typed letters themselves as the first suggestion. Only for a real word
    /// the user is likely finishing ("be", "quite"), never for fragments that happen to be in the
    /// frequency list ("th", "wh", "hel", "pro", "bec") when a longer word is more common.
    func shouldEchoTypedWord(_ word: String) -> Bool {
        let lower = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, isKnownWord(lower) else { return false }
        let inCommonSet = Self.commonEnglishWordSet.contains(lower)
        if lower.count <= 3 && !inCommonSet && !Self.validTwoLetterWords.contains(lower) { return false }
        let own = TypoCorrector.shared.rank(of: lower) ?? Int.max
        if inCommonSet || (lower.count >= 4 && own < 1500) { return true }  // "than" even though "thanks" is common
        if let longer = TypoCorrector.shared.bestCompletionRank(lower), longer < own { return false }
        return true
    }

    func isKnownWord(_ word: String) -> Bool {
        let lower = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if userVocabHas(lower) { return true }
        if Self.commonTypoCorrections[lower] != nil { return false }
        if Self.commonEnglishWordSet.contains(lower) { return true }
        // Real dictionary words ("quite") are known even if never typed; typos the history learned
        // by mistake ("adn") are not.
        if TypoCorrector.shared.isCommonWord(lower) || Self.protectedWords.contains(lower) { return true }
        if typoCorrection(for: lower) != nil { return false }
        return queue.sync {
            guard let db else { return false }
            let sql = "SELECT 1 FROM ngrams WHERE lower(word) = ? LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, lower, -1, SQLITE_TRANSIENT)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }


    private static let qwertyCoords: [Character: (x: Double, y: Double)] = [
        "q": (0, 0), "w": (1, 0), "e": (2, 0), "r": (3, 0), "t": (4, 0), "y": (5, 0), "u": (6, 0), "i": (7, 0), "o": (8, 0), "p": (9, 0),
        "a": (0.4, 1), "s": (1.4, 1), "d": (2.4, 1), "f": (3.4, 1), "g": (4.4, 1), "h": (5.4, 1), "j": (6.4, 1), "k": (7.4, 1), "l": (8.4, 1),
        "z": (1.0, 2), "x": (2.0, 2), "c": (3.0, 2), "v": (4.0, 2), "b": (5.0, 2), "n": (6.0, 2), "m": (7.0, 2)
    ]

    /// 1.5: nearby-key slips ("gjr" -> "the", "cakk" -> "call"). Candidates are real words (dictionary or his own);
    /// the typed letters are matched against the start of each word with QWERTY-neighbour substitutions cheap,
    /// weighted by how common the word is, how often he uses it, and what he writes after the previous word.
    func neighborTypoMatches(typed: String, previousWord: String?, limit: Int = 3) -> [String] {
        let t = Array(typed.lowercased())
        guard t.count >= 2, t.count <= 14, t.allSatisfy({ $0.isLetter && $0.isASCII }) else { return [] }
        let joined = String(t)
        if Self.isRepeatedLetterMash(joined) { return [] }
        var shortKnown = false
        // A real word is left alone, except a 2-letter slip of a very common word ("os" -> "is", "rhe" -> "the").
        if Self.commonEnglishWordSet.contains(joined) || TypoCorrector.shared.rank(of: joined) != nil {
            if t.count != 2 { return [] }
            shortKnown = true
        }
        func sub(_ a: Character, _ b: Character) -> Double {
            if a == b { return 0 }
            guard let c1 = Self.qwertyCoords[a], let c2 = Self.qwertyCoords[b] else { return 1.2 }
            return hypot(c1.x - c2.x, c1.y - c2.y) <= 1.5 ? 0.4 : 1.2
        }
        // Cost of turning the typed letters into the first letters of the candidate (substitutions, one missing/extra letter).
        func cost(_ w: [Character]) -> Double {
            let n = t.count
            var best = Double.infinity
            for len in [n, n - 1, n + 1] where len >= 1 && len <= w.count {
                let c = Array(w.prefix(len))
                var dp = Array(repeating: Array(repeating: 9.0, count: len + 1), count: n + 1)
                dp[0][0] = 0
                for i in 0...n { for j in 0...len {
                    let cur = dp[i][j]; if cur >= 9 { continue }
                    if i < n && j < len { dp[i + 1][j + 1] = min(dp[i + 1][j + 1], cur + sub(t[i], c[j])) }
                    if i < n { dp[i + 1][j] = min(dp[i + 1][j], cur + 1.0) }
                    if j < len { dp[i][j + 1] = min(dp[i][j + 1], cur + 1.0) }
                } }
                best = min(best, dp[n][len] + (len == n ? 0 : 0.3))
            }
            return best
        }
        let budget = t.count <= 3 ? 1.45 : 0.45 * Double(t.count) * 0.75 + 0.3
        var pool: [String: (rank: Int, own: Int)] = [:]
        for (i, w) in Self.commonEnglishWords.enumerated() { pool[w.lowercased()] = (i, 0) }
        let own: [(String, Int)] = queue.sync {
            guard let db else { return [] }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT lower, count FROM user_vocab ORDER BY count DESC LIMIT 3000;", -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            var o: [(String, Int)] = []
            while sqlite3_step(st) == SQLITE_ROW { if let c = sqlite3_column_text(st, 0) { o.append((String(cString: c), Int(sqlite3_column_int(st, 1)))) } }
            return o
        }
        for (w, n) in own {
            if Self.isRepeatedLetterMash(w) { continue }
            if let e = pool[w] { pool[w] = (e.rank, n) } else if n >= 2 || TypoCorrector.shared.rank(of: w) != nil { pool[w] = (4000, n) }
        }
        let prev = (previousWord ?? "").lowercased().trimmingCharacters(in: .punctuationCharacters)
        let ctxNext = Set(prev.isEmpty ? [] : contextNextWordsScored(prev + " ").prefix(8).map { $0.word.lowercased() })
        var scored: [(String, Double)] = []
        for (w, info) in pool {
            guard w.count >= t.count - 1, w.allSatisfy({ $0.isLetter }) else { continue }
            if w.hasPrefix(joined) { continue }   // exact-prefix completions are offered by the normal path
            guard let f = w.first, sub(t[0], f) <= 0.4 else { continue }
            let c = cost(Array(w))
            guard c <= budget, c > 0 else { continue }
            var s = c
            s += 0.12 * log(1 + Double(info.rank))          // common words first
            s -= min(0.5, 0.12 * Double(info.own))          // his own words
            if ctxNext.contains(w) { s -= 0.6 }              // fits the previous word
            if w.count == t.count { s -= 0.15 }
            scored.append((w, s))
        }
        var res = scored.sorted { $0.1 < $1.1 }
        if shortKnown {
            // Only a very common word that differs by neighbour keys alone.
            res = res.filter { r in r.0.count == 2 && (TypoCorrector.shared.rank(of: r.0) ?? Int.max) < 150 && zip(t, Array(r.0)).allSatisfy { sub($0, $1) <= 0.4 } && r.0 != joined }
        }
        return res.prefix(limit).map { $0.0 }
    }

    func fuzzyWordMatches(for input: String, limit: Int = 3) -> [String] {
        let target = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return [] }

        let userPool: [String] = queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT word
            FROM ngrams
            GROUP BY lower(word)
            ORDER BY SUM(count) DESC, MAX(last_used) DESC
            LIMIT 250;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var words: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    words.append(String(cString: cStr))
                }
            }
            return words
        }

        var seen = Set<String>()
        var rankedPool: [String] = []
        for w in Self.commonEnglishWords + userPool {
            if seen.insert(w.lowercased()).inserted {
                rankedPool.append(w)
            }
        }

        let targetChars = Array(target)
        let scored: [(word: String, score: Double)] = rankedPool.enumerated().compactMap { idx, candidate in
            let lower = candidate.lowercased()
            guard lower != target else { return nil }
            let dist = Self.qwertyEditDistance(targetChars, Array(lower))
            let prefixBonus = lower.hasPrefix(target) ? -0.9 : (lower.first == target.first ? -0.2 : 0.0)
            let subseqBonus = Self.isSubsequence(targetChars, Array(lower)) ? -0.25 : 0.0
            let freqPenalty = Double(idx) * 0.0025
            return (candidate, dist + prefixBonus + subseqBonus + freqPenalty)
        }
        return scored
            .sorted { $0.score < $1.score }
            .prefix(limit)
            .map(\.word)
    }

    private static func isSubsequence(_ sub: [Character], _ full: [Character]) -> Bool {
        guard sub.count <= full.count else { return false }
        var i = 0
        for ch in full {
            if i < sub.count && sub[i] == ch { i += 1 }
        }
        return i == sub.count
    }

    private static func qwertyEditDistance(_ a: [Character], _ b: [Character]) -> Double {
        if a.isEmpty { return Double(b.count) }
        if b.isEmpty { return Double(a.count) }
        var dp = Array(repeating: Array(repeating: 0.0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { dp[i][0] = Double(i) }
        for j in 0...b.count { dp[0][j] = Double(j) }
        for i in 1...a.count {
            for j in 1...b.count {
                if a[i - 1] == b[j - 1] {
                    dp[i][j] = dp[i - 1][j - 1]
                } else {
                    let subCost: Double
                    if let c1 = qwertyCoords[a[i - 1]], let c2 = qwertyCoords[b[j - 1]] {
                        let d = hypot(c1.x - c2.x, c1.y - c2.y)
                        subCost = d <= 1.5 ? 0.45 : 1.0
                    } else {
                        subCost = 1.0
                    }
                    let delCost = (i >= 2 && a[i - 1] == a[i - 2]) ? 0.35 : 1.0
                    let insCost = (j >= 2 && b[j - 1] == b[j - 2]) ? 0.35 : 1.0
                    var best = min(dp[i - 1][j - 1] + subCost, dp[i - 1][j] + delCost, dp[i][j - 1] + insCost)
                    if i >= 2 && j >= 2 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                        best = min(best, dp[i - 2][j - 2] + 0.55)
                    }
                    dp[i][j] = best
                }
            }
        }
        return dp[a.count][b.count]
    }

    func swipeMatches(keys: String, limit: Int = 8) -> [String] {
        let trace = Array(keys.lowercased().filter { $0.isLetter })
        guard trace.count >= 2, let firstKey = trace.first, let lastKey = trace.last else { return [] }

        let userPool: [String] = queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT word
            FROM ngrams
            GROUP BY lower(word)
            ORDER BY SUM(count) DESC, MAX(last_used) DESC
            LIMIT 250;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var words: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    words.append(String(cString: cStr))
                }
            }
            return words
        }

        var seen = Set<String>()
        var pool: [String] = []
        for w in Self.commonEnglishWords + userPool {
            if w.count >= 2 && seen.insert(w.lowercased()).inserted {
                pool.append(w)
            }
        }

        func keyDistance(_ a: Character, _ b: Character) -> Double {
            if a == b { return 0 }
            guard let c1 = Self.qwertyCoords[a], let c2 = Self.qwertyCoords[b] else { return 9.0 }
            return hypot(c1.x - c2.x, c1.y - c2.y)
        }

        for (startChar, bucket) in Self.uncensoredByFirstChar where keyDistance(firstKey, startChar) <= 1.5 {
            for w in bucket where seen.insert(w).inserted {
                pool.append(w)
            }
        }

        var scored: [(word: String, score: Double)] = []
        for (idx, candidate) in pool.enumerated() {
            let chars = Array(candidate.lowercased().filter { $0.isLetter })
            guard chars.count >= 2, let cFirst = chars.first, let cLast = chars.last else { continue }

            let dFirst = keyDistance(firstKey, cFirst)
            let dLast = keyDistance(lastKey, cLast)
            guard dFirst <= 1.5 && dLast <= 1.5 else { continue }

            // Deduplicate consecutive identical letters in candidate (e.g. "hello" -> "helo")
            var compact: [Character] = []
            for ch in chars {
                if compact.last != ch { compact.append(ch) }
            }

            // Subsequence match through the swiped trace
            var tIdx = 0
            var totalStepCost = 0.0
            var matchedAll = true
            for ch in compact {
                var found = false
                while tIdx < trace.count {
                    let d = keyDistance(trace[tIdx], ch)
                    tIdx += 1
                    if d <= 1.35 {
                        totalStepCost += d
                        found = true
                        break
                    }
                }
                if !found {
                    matchedAll = false
                    break
                }
            }
            guard matchedAll else { continue }

            let lengthPenalty = abs(Double(compact.count) - Double(trace.count)) * 0.25
            let freqPenalty = Double(idx) * 0.004
            let score = dFirst * 1.4 + dLast * 1.4 + totalStepCost + lengthPenalty + freqPenalty
            scored.append((candidate, score))
        }

        return scored
            .sorted { $0.score < $1.score }
            .prefix(limit)
            .map(\.word)
    }

    private static let uncensoredDictionary: [String] = {
        let candidateBundles = [Bundle.main, Bundle(for: PersonalHistoryStore.self)]
        for bundle in candidateBundles {
            #if os(macOS) || os(iOS)
            if let url = bundle.url(forResource: "uncensored_words", withExtension: "zlib"),
               let compressed = try? Data(contentsOf: url),
               let decompressed = try? (compressed as NSData).decompressed(using: .zlib) as Data {
                let text = String(decoding: decompressed, as: UTF8.self)
                let words = text.split(separator: "\n").map(String.init)
                if !words.isEmpty { return words }
            }
            #endif
        }
        #if os(macOS)
        if let raw = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) {
            let extra = [
                "fuck", "fucking", "fucked", "fucker", "shit", "shitting", "bullshit", "asshole",
                "blowjob", "handjob", "masturbate", "masturbating", "masturbated", "masturbates",
                "masturbation", "masturbator", "orgasm", "orgasms", "cum", "cumming", "cumshot",
                "horny", "porn", "porno", "boobs", "tits", "titties", "bdsm", "viagra", "cialis",
                "milf", "nsfw", "wtf", "lmao", "stfu", "vibrator", "buttplug"
            ]
            let dictSet = Set(
                raw.split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { $0.count >= 3 && $0.count <= 16 && $0.allSatisfy(\.isLetter) }
            ).union(extra)
            return dictSet.sorted()
        }
        #endif
        return []
    }()

    private static let uncensoredByFirstChar: [Character: [String]] = {
        var map: [Character: [String]] = [:]
        for w in uncensoredDictionary {
            if let first = w.first {
                map[first, default: []].append(w)
            }
        }
        return map
    }()

    static func uncensoredPrefixMatches(prefix: String, limit: Int) -> [String] {
        let lower = prefix.lowercased()
        let dict = uncensoredDictionary
        guard !lower.isEmpty, !dict.isEmpty else { return [] }

        var lo = 0
        var hi = dict.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if dict[mid] < lower {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        var matches: [String] = []
        var idx = lo
        while idx < dict.count && dict[idx].hasPrefix(lower) {
            if dict[idx] != lower {
                matches.append(dict[idx])
                if matches.count >= limit { break }
            }
            idx += 1
        }
        return matches
    }
}


// MARK: - General typo correction

/// Frequency-ranked English dictionary (Resources/en_words_freq.txt, most common word first,
/// ~44k words) searched with a weighted Damerau-Levenshtein distance. Used for autocorrect on
/// commit and for typo-aware predictions. The hand-written typo map stays as an override.
final class TypoCorrector: @unchecked Sendable {
    /// 1.6: vulgar or offensive words are never offered or corrected to unless he typed them himself.
    static let vulgarWords: Set<String> = ["bitch", "bitches", "bitchy", "bitching", "fuck", "fucks", "fucking", "fucked", "fucker", "fuckers", "motherfucker", "shit", "shits", "shitty", "bullshit", "cunt", "cunts", "dick", "dicks", "dickhead", "cock", "cocks", "pussy", "pussies", "asshole", "assholes", "arse", "arsehole", "bastard", "bastards", "slut", "sluts", "slutty", "whore", "whores", "nigger", "niggers", "nigga", "niggas", "fag", "fags", "faggot", "faggots", "retard", "retarded", "retards", "twat", "wanker", "wank", "bollocks", "tits", "titties", "boobs", "porn", "porno", "horny", "dildo", "jizz", "cum", "blowjob", "handjob", "skank", "douche", "douchebag", "prick", "piss", "pissed", "crap", "damn", "goddamn", "spic", "chink", "kike", "tranny", "hoe", "hoes"]
    static let shared = TypoCorrector()

    struct Candidate {
        let word: String
        let distance: Double
        let rank: Int
        let score: Double
    }

    private let wordStrings: [String]
    private let wordBytes: [[UInt8]]
    private let masks: [UInt32]
    private let rankByWord: [String: Int]
    private let indicesByLength: [[Int]]
    private let sortedWords: [String]
    /// Capitalised entries in the list are names (Danny, London): valid words, never correction targets.
    private let targetable: [Bool]

    init(wordList: [String]? = nil) {
        let list = wordList ?? TypoCorrector.loadWordList()
        var strings: [String] = []
        var ranks: [String: Int] = [:]
        var canTarget: [Bool] = []
        strings.reserveCapacity(list.count)
        for raw in list {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let w = trimmed.lowercased()
            guard !w.isEmpty, w.utf8.count < 32, ranks[w] == nil,
                  w.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) else { continue }
            ranks[w] = strings.count
            strings.append(w)
            canTarget.append(trimmed.first?.isUppercase != true && !TypoCorrector.vulgarWords.contains(w))
        }
        targetable = canTarget
        wordStrings = strings
        rankByWord = ranks
        wordBytes = strings.map { Array($0.utf8) }
        masks = wordBytes.map { TypoCorrector.letterMask($0) }
        var byLength = Array(repeating: [Int](), count: 33)
        for (i, b) in wordBytes.enumerated() { byLength[b.count].append(i) }
        indicesByLength = byLength
        sortedWords = strings.sorted()
    }

    var isLoaded: Bool { !wordStrings.isEmpty }
    var wordCount: Int { wordStrings.count }

    static func loadWordList() -> [String] {
        var urls: [URL] = []
        for bundle in [Bundle.main, Bundle(for: TypoCorrector.self)] {
            if let url = bundle.url(forResource: "en_words_freq", withExtension: "txt") { urls.append(url) }
        }
        if let dir = ProcessInfo.processInfo.environment["AIKEYBOARD_RESOURCES_DIR"] {
            urls.append(URL(fileURLWithPath: dir).appendingPathComponent("en_words_freq.txt"))
        }
        for url in urls {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let list = text.split(whereSeparator: \.isNewline).map(String.init)
                if !list.isEmpty { return list }
            }
        }
        return []
    }

    func rank(of word: String) -> Int? { rankByWord[word.lowercased()] }
    func contains(_ word: String) -> Bool { rankByWord[word.lowercased()] != nil }
    /// A lowercase (non-name) dictionary word among the maxRank most frequent ones.
    func isCommonWord(_ word: String, maxRank: Int = 20000) -> Bool {
        guard let r = rankByWord[word.lowercased()] else { return false }
        return r < maxRank && targetable[r]
    }

    /// Most frequent dictionary words that start with prefix (the guess when nothing else fits).
    func topCompletions(_ prefix: String, limit: Int = 6) -> [String] {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return [] }
        var lo = 0
        var hi = sortedWords.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedWords[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        var found: [(Int, String)] = []
        var idx = lo
        while idx < sortedWords.count && sortedWords[idx].hasPrefix(p) {
            let w = sortedWords[idx]
            if w != p, let r = rankByWord[w], r < targetable.count, targetable[r] { found.append((r, w)) }
            idx += 1
        }
        return found.sorted { $0.0 < $1.0 }.prefix(limit).map { $0.1 }
    }

    /// Completions whose beginning is one edit away from an unfinished word.
    func typoPrefixCompletions(_ prefix: String, limit: Int = 6) -> [String] {
        let bytes = Array(prefix.lowercased().utf8)
        guard bytes.count >= 4, bytes.count < 30, limit > 0,
              bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) else { return [] }
        var variants = Set<String>()
        func add(_ candidate: [UInt8]) {
            variants.insert(String(decoding: candidate, as: UTF8.self))
        }
        for i in bytes.indices {
            var deleted = bytes
            deleted.remove(at: i)
            add(deleted)
            for letter in UInt8(97)...UInt8(122) where bytes[i] != letter {
                var changed = bytes
                changed[i] = letter
                add(changed)
            }
            if i + 1 < bytes.count, bytes[i] != bytes[i + 1] {
                var swapped = bytes
                swapped.swapAt(i, i + 1)
                add(swapped)
            }
        }
        for i in 0...bytes.count {
            for letter in UInt8(97)...UInt8(122) {
                var inserted = bytes
                inserted.insert(letter, at: i)
                add(inserted)
            }
        }
        var found = Set<String>()
        for variant in variants {
            if variant.utf8.count > bytes.count, let rank = rankByWord[variant],
               rank < 20000, targetable[rank] { found.insert(variant) }
            for word in topCompletions(variant, limit: limit) where word.utf8.count > bytes.count {
                if let rank = rankByWord[word], rank < 20000 { found.insert(word) }
            }
        }
        return Array(found.sorted { rankByWord[$0]! < rankByWord[$1]! }.prefix(limit))
    }

    /// Best (lowest) frequency rank among longer words that start with prefix, or nil if none.
    func bestCompletionRank(_ prefix: String) -> Int? {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return nil }
        var lo = 0
        var hi = sortedWords.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedWords[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        var best: Int?
        var idx = lo
        while idx < sortedWords.count, sortedWords[idx].hasPrefix(p) {
            if sortedWords[idx] != p, let r = rankByWord[sortedWords[idx]] { best = min(best ?? r, r) }
            idx += 1
        }
        return best
    }

    /// True when some longer dictionary word starts with prefix (so it may still be typed out).
    func isPrefixOfLongerWord(_ prefix: String) -> Bool {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return false }
        var lo = 0
        var hi = sortedWords.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedWords[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        var idx = lo
        while idx < sortedWords.count, sortedWords[idx].hasPrefix(p) {
            if sortedWords[idx] != p { return true }
            idx += 1
        }
        return false
    }

    func candidates(for raw: String, limit: Int = 5) -> [Candidate] {
        let a = Array(raw.lowercased().utf8)
        guard a.count >= 2, a.count < 30, a.allSatisfy({ $0 >= 97 && $0 <= 122 }) else { return [] }
        let maxCost: Double = a.count <= 4 ? 1.0 : 2.0
        let maxBits = a.count <= 4 ? 2 : 4
        let aMask = Self.letterMask(a)
        var found: [Candidate] = []
        let lo = max(1, a.count - 2)
        let hi = min(32, a.count + 2)
        for length in lo...hi {
            for idx in indicesByLength[length] {
                if !targetable[idx] || (aMask ^ masks[idx]).nonzeroBitCount > maxBits { continue }
                let b = wordBytes[idx]
                if b == a { continue }
                let d = Self.weightedDistance(a, b)
                guard d <= maxCost else { continue }
                found.append(Candidate(word: wordStrings[idx], distance: d, rank: idx,
                                       score: d + 0.12 * log(Double(idx) + 1)))
            }
        }
        found.sort { $0.score < $1.score }
        return Array(found.prefix(limit))
    }

    /// Best correction and whether it is safe to apply automatically (clear winner, close match).
    func bestCorrection(for raw: String) -> (word: String, confident: Bool, distance: Double, rank: Int, margin: Double)? {
        let found = candidates(for: raw, limit: 3)
        guard let best = found.first else { return nil }
        let length = raw.count
        let margin = found.count > 1 ? found[1].score - best.score : 1.0
        var confident = margin >= 0.2
        if length <= 3 {
            confident = confident && best.distance <= 0.6 && best.rank < 3000
        }
        if best.rank > 20000 && best.distance > 0.6 { confident = false }
        return (best.word, confident, best.distance, best.rank, margin)
    }

    // MARK: - v1.32: learned corruptions of dictionary words

    private static func editDistance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// Ratio like difflib: 2 * matching characters / total length, using the longest common subsequence.
    private static func similarity(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        var prev = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            var cur = Array(repeating: 0, count: b.count + 1)
            for j in 1...b.count {
                cur[j] = a[i - 1] == b[j - 1] ? prev[j - 1] + 1 : max(prev[j], cur[j - 1])
            }
            prev = cur
        }
        return 2.0 * Double(prev[b.count]) / Double(a.count + b.count)
    }

    private func stemInDictionary(_ stem: [UInt8]) -> Bool {
        guard stem.count >= 3 else { return false }
        var cands = [stem, stem + [101]]
        if stem.count > 2, stem[stem.count - 1] == stem[stem.count - 2] { cands.append(Array(stem.dropLast())) }
        if stem.last == 105 { cands.append(Array(stem.dropLast()) + [121]) }
        return cands.contains { c in
            guard let r = rankByWord[String(decoding: c, as: UTF8.self)] else { return false }
            return r < 30000
        }
    }

    /// A normal inflection ("completions", "marketer", "headings") or a compound of two common words ("backspace").
    func isInflectionOrCompound(_ word: String) -> Bool {
        let w = Array(word.lowercased().utf8)
        let suffixes = ["s", "es", "d", "ed", "ing", "er", "ers", "ly", "ion", "ions", "al", "able", "ings", "ment", "y", "ies", "est", "ness", "ful", "less", "or", "ist", "ive"]
        for suf in suffixes {
            let sb = Array(suf.utf8)
            if w.count - sb.count >= 3, w.count > sb.count, Array(w.suffix(sb.count)) == sb, stemInDictionary(Array(w.dropLast(sb.count))) { return true }
        }
        if w.count >= 6 {
            for k in 3...(w.count - 3) {
                let a = String(decoding: w[..<k], as: UTF8.self), b = String(decoding: w[k...], as: UTF8.self)
                if let ra = rankByWord[a], let rb = rankByWord[b], ra < 20000, rb < 20000 { return true }
            }
        }
        return false
    }

    /// v1.32: true when a non-dictionary word looks like a corruption (edit distance 2-3) of a dictionary word:
    /// same first two letters and last letter, similar overall (ratio >= 0.75), target among the 25,000 most
    /// frequent lowercase entries. Inflections and compounds are not corruptions.
    func isCorruptionOfDictionaryWord(_ raw: String) -> Bool {
        let w = Array(raw.lowercased().utf8)
        guard w.count >= 7, w.count < 30 else { return false }
        if isInflectionOrCompound(raw) { return false }
        let mask = Self.letterMask(w)
        for length in max(1, w.count - 2)...min(32, w.count + 2) {
            for idx in indicesByLength[length] where idx < 25000 && targetable[idx] {
                let b = wordBytes[idx]
                guard b.count >= 3, b[0] == w[0], b[1] == w[1], b[b.count - 1] == w[w.count - 1] else { continue }
                if (mask ^ masks[idx]).nonzeroBitCount > 6 { continue }
                let d = Self.editDistance(w, b)
                guard d >= 2, d <= 3 else { continue }
                if Self.similarity(w, b) >= 0.75 { return true }
            }
        }
        return false
    }

    private static func letterMask(_ bytes: [UInt8]) -> UInt32 {
        var m: UInt32 = 0
        for c in bytes where c >= 97 && c <= 122 { m |= 1 << UInt32(c - 97) }
        return m
    }

    private static let keyCoords: [UInt8: (Double, Double)] = {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let offsets: [Double] = [0, 0.4, 1.0]
        var map: [UInt8: (Double, Double)] = [:]
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.utf8.enumerated() { map[ch] = (Double(i) + offsets[r], Double(r)) }
        }
        return map
    }()

    private static func substitutionCost(_ x: UInt8, _ y: UInt8) -> Double {
        if let c1 = keyCoords[x], let c2 = keyCoords[y], hypot(c1.0 - c2.0, c1.1 - c2.1) <= 1.25 { return 0.7 }
        return 1.0
    }

    /// Weighted optimal-string-alignment distance. Cheap edits: swapped neighbours (0.6), a letter
    /// moved two places (0.9), doubled-letter slips (0.5), neighbouring-key substitutions (0.7).
    /// Changing the first letter costs an extra 0.3 because people rarely mistype it.
    static func weightedDistance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let n = a.count
        let m = b.count
        if n == 0 { return Double(m) }
        if m == 0 { return Double(n) }
        let w = m + 1
        var dp = [Double](repeating: 0, count: (n + 1) * w)
        for i in 0...n { dp[i * w] = Double(i) }
        for j in 0...m { dp[j] = Double(j) }
        for i in 1...n {
            for j in 1...m {
                var best = dp[(i - 1) * w + j - 1] + (a[i - 1] == b[j - 1] ? 0 : substitutionCost(a[i - 1], b[j - 1]))
                let del = (i >= 2 && a[i - 1] == a[i - 2]) ? 0.5 : 1.0
                let ins = (j >= 2 && b[j - 1] == b[j - 2]) ? 0.5 : 1.0
                best = min(best, dp[(i - 1) * w + j] + del, dp[i * w + j - 1] + ins)
                if i >= 2, j >= 2, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1], a[i - 1] != a[i - 2] {
                    best = min(best, dp[(i - 2) * w + j - 2] + 0.6)
                }
                if i >= 3, j >= 3 {
                    let x = a[i - 3], y = a[i - 2], z = a[i - 1]
                    let movedRight = b[j - 3] == y && b[j - 2] == z && b[j - 1] == x
                    let movedLeft = b[j - 3] == z && b[j - 2] == x && b[j - 1] == y
                    if (movedRight || movedLeft) && !(x == y && y == z) {
                        best = min(best, dp[(i - 3) * w + j - 3] + 0.9)
                    }
                }
                dp[i * w + j] = best
            }
        }
        var result = dp[n * w + m]
        if a[0] != b[0] && !(n >= 2 && m >= 2 && a[0] == b[1] && a[1] == b[0]) {
            result += 0.3
        }
        return result
    }
}

// MARK: - App and search-box suggestions (1.2)
// Spotlight / Raycast / Alfred / Launchpad on the Mac, and search fields on iPhone: suggest app names (and, on iPhone,
// search words he typed before) ranked by use, instead of English words. Learned separately from normal text.
#if os(macOS)
import CoreServices
#endif

final class AppSuggester: @unchecked Sendable {
    static let shared = AppSuggester()
    static let starterApps = ["Grab", "Grok", "WhatsApp", "LINE", "Gmail", "Outlook", "Binance", "Airbnb", "Agoda", "Maps", "Settings", "Camera", "Photos", "Messages", "TrueMoney", "Wise", "ChatGPT", "Gemini"]
    static let searchBundles: Set<String> = ["com.apple.Spotlight", "com.raycast.macos", "com.runningwithcrayons.Alfred", "com.apple.dock"]
    static func isSearchBundle(_ id: String?) -> Bool { id.map { searchBundles.contains($0) } ?? false }

    struct Installed { let name: String; let score: Double }
    private let lock = NSLock()
    private var installed: [Installed] = []
    private var lastScan = Date.distantPast
    #if os(macOS)
    var useStarter = false
    #else
    var useStarter = true
    #endif

    private var picksKey: String {
        let flag = NSHomeDirectory() + "/Library/Application Support/TemkarKeys/e2e_sandbox.on"
        return FileManager.default.fileExists(atPath: flag) ? "TemkarKeyAppPicks.e2e" : "TemkarKeyAppPicks"
    }
    private func loadPicks() -> [String: Int] { (UserDefaults.standard.dictionary(forKey: picksKey) as? [String: Int]) ?? [:] }
    private func savePicks(_ p: [String: Int]) {
        var p = p
        if p.count > 300 { for (k, _) in p.sorted(by: { $0.value < $1.value }).prefix(p.count - 300) { p.removeValue(forKey: k) } }
        UserDefaults.standard.set(p, forKey: picksKey)
    }

    /// He picked this suggestion: rank it higher next time.
    func recordPick(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n.count <= 60 else { return }
        var p = loadPicks()
        let key = p.keys.first(where: { $0.lowercased() == n.lowercased() }) ?? n
        p[key, default: 0] += 1
        savePicks(p)
    }

    /// He submitted this text in a search box: remember it (short queries only, never emails, numbers or links).
    func recordTyped(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 40, t.split(separator: " ").count <= 4, !t.contains("@"), !t.contains("://"), !t.contains("."),
              t.unicodeScalars.filter({ CharacterSet.decimalDigits.contains($0) }).count <= 2 else { return }
        let lower = t.lowercased()
        let known = (Self.starterApps + lock.withLock { installed.map { $0.name } }).first(where: { $0.lowercased() == lower })
        recordPick(known ?? t)
    }

    /// Suggestions for what is typed so far in a search box (empty query: the top ones). Empty result: nothing matches.
    func suggest(query: String, limit: Int = 6) -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var best: [String: (name: String, score: Double)] = [:]
        func add(_ name: String, _ s: Double) {
            let k = name.lowercased()
            if let e = best[k] { best[k] = (e.name, e.score + s) } else { best[k] = (name, s) }
        }
        if useStarter { for (i, a) in Self.starterApps.enumerated() { add(a, 20 - Double(i) * 0.5) } }
        for a in lock.withLock({ installed }) { add(a.name, 1 + a.score) }
        for (n, c) in loadPicks() { add(n, Double(c) * 100) }
        var rows: [(name: String, tier: Int, score: Double)] = []
        for (k, v) in best {
            if q.isEmpty { rows.append((v.name, 0, v.score)); continue }
            if k.hasPrefix(q) { rows.append((v.name, 0, v.score)); continue }
            let words = k.split(whereSeparator: { " -._".contains($0) })
            if words.dropFirst().contains(where: { $0.hasPrefix(q) }) { rows.append((v.name, 1, v.score)) }
        }
        rows.sort { $0.tier != $1.tier ? $0.tier < $1.tier : ($0.score != $1.score ? $0.score > $1.score : $0.name < $1.name) }
        return rows.prefix(limit).map { $0.name }
    }

    #if os(macOS)
    /// Lists the apps in /Applications, ~/Applications and /System/Applications with Spotlight's use count and last-used date.
    func refreshInstalledApps(force: Bool = false) {
        let due = lock.withLock { () -> Bool in
            if !force, Date().timeIntervalSince(lastScan) < 600 { return false }
            lastScan = Date(); return true
        }
        guard due else { return }
        DispatchQueue.global(qos: .utility).async { [self] in
            let fm = FileManager.default
            let home = NSHomeDirectory()
            let roots = ["/Applications", "/System/Applications", home + "/Applications", "/Applications/Utilities", "/System/Applications/Utilities"]
            var out: [Installed] = []
            var seen = Set<String>()
            for root in roots {
                guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for it in items where it.hasSuffix(".app") {
                    let path = root + "/" + it
                    var name = fm.displayName(atPath: path)
                    if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
                    guard seen.insert(name.lowercased()).inserted else { continue }
                    var score = 0.0
                    if let item = MDItemCreateWithURL(nil, URL(fileURLWithPath: path) as CFURL) {
                        if let n = MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? Int { score += Double(n) }
                        if let d = MDItemCopyAttribute(item, "kMDItemLastUsedDate" as CFString) as? Date {
                            let days = -d.timeIntervalSinceNow / 86400
                            if days < 60 { score += (60 - days) * 0.5 }
                        }
                    }
                    out.append(Installed(name: name, score: score))
                }
            }
            lock.withLock { installed = out }
        }
    }
    #endif
}

// MARK: - What he typed recently (1.2): topic words and word pairs from the last 3 days, any app, weighted by recency
extension PersonalHistoryStore {
    static func greetingStarters(hour: Int, hasContext: Bool, secure: Bool) -> [String] {
        guard !hasContext, !secure else { return [] }
        let greeting = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return [greeting, "Hello", "Hi", "How are you?", "Hey"]
    }

    func recentTopic(prefix: String, previousWord: String?) -> (words: [String], phrases: [String]) {
        let now = Date().timeIntervalSince1970
        let rows: [(String, Double)] = queue.sync {
            guard let db else { return [] }
            var st: OpaquePointer?
            var out: [(String, Double)] = []
            guard sqlite3_prepare_v2(db, "SELECT sentence, last_used FROM style_sentences WHERE last_used > ? ORDER BY last_used DESC LIMIT 400;", -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_double(st, 1, now - 3 * 86400)
            while sqlite3_step(st) == SQLITE_ROW {
                guard let c = sqlite3_column_text(st, 0) else { continue }
                out.append((String(cString: c), sqlite3_column_double(st, 1)))
            }
            return out
        }
        guard !rows.isEmpty else { return ([], []) }
        var single: [String: (disp: String, w: Double)] = [:]
        var pair: [String: (disp: String, w: Double)] = [:]
        let stop = Self.functionWords
        func content(_ t: String) -> Bool {
            let l = t.lowercased()
            return l.count >= 3 && !stop.contains(l) && l.allSatisfy { $0.isLetter || $0 == "'" }
        }
        func uncommon(_ l: String) -> Bool { !Self.commonEnglishWordSet.contains(l) && (TypoCorrector.shared.rank(of: l) ?? Int.max) >= 1500 }
        for (s, t) in rows {
            let hours = max(0, (now - t) / 3600)
            let w = 1 + 6 * pow(0.5, hours / 12)
            var prev: String? = nil
            for (tok, brk) in Self.ctxTokensMarked(s) {
                if content(tok) {
                    let l = tok.lowercased()
                    if uncommon(l) { let e = single[l]; single[l] = (e?.disp ?? tok, (e?.w ?? 0) + w) }
                    if let p = prev {
                        let key = p.lowercased() + " " + l
                        let known = Self.commonNextWordBigrams[p.lowercased()]?.contains(where: { $0.lowercased() == l }) ?? false
                        if !known { let e = pair[key]; pair[key] = (e?.disp ?? (p + " " + tok), (e?.w ?? 0) + w) }
                    }
                    prev = tok
                } else { prev = nil }
                if brk { prev = nil }
            }
        }
        let lp = prefix.lowercased()
        let prev = (previousWord ?? "").lowercased().trimmingCharacters(in: .punctuationCharacters)
        if !lp.isEmpty {
            let words = single.filter { lp.count >= 2 && $0.value.w >= 5 && $0.key.hasPrefix(lp) && $0.key != lp }.sorted { $0.value.w > $1.value.w }.prefix(2).map { $0.value.disp }
            let phr = pair.filter { $0.key.hasPrefix(lp) && $0.value.w >= 5 }.sorted { $0.value.w > $1.value.w }.prefix(1).map { $0.value.disp }
            return (words, phr)
        }
        let best = pair.filter { $0.value.w >= 5 }.sorted { $0.value.w > $1.value.w }.prefix(2).map { $0.value.disp }
        guard !best.isEmpty else { return ([], []) }
        // 1.3: only "send it to the Play store" style; no topic phrase after a bare "the" ("pay the Play store").
        if ["to", "into", "from", "on"].contains(prev) { return ([], best.prefix(1).map { "the " + $0 }) }
        return ([], [])
    }
}

// MARK: - 1.7: replies that answer the other person's latest message

extension PersonalHistoryStore {
    private static let replyChrome: Set<String> = ["message", "imessage", "send", "search", "type a message", "write a message",
        "text message", "reply", "today", "yesterday", "delivered", "read", "seen", "online", "typing", "typing…", "typing...",
        "chat", "chats", "calls", "status", "new message", "edited", "sent", "back", "done", "cancel", "more", "info"]

    /// 1.7: the other person's latest message in the visible conversation ("Visible: a | b", "Sender: text" lines,
    /// a copied message). His own sent lines ("Me: ...", or text equal to what he sent) are skipped.
    static func latestIncomingMessage(context: String, ownRecent: [String] = [], typed: String = "") -> String? {
        var cands: [String] = []
        for rawLine in context.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") && line.hasSuffix("]") { line = String(line.dropFirst().dropLast()) }
            if line.isEmpty { continue }
            if let r = line.range(of: "Visible: ") {
                cands += line[r.upperBound...].components(separatedBy: " | ")
                continue
            }
            let segments = line.components(separatedBy: " | ")
            for segment in segments {
                let part = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                let head = part.split(separator: ":", maxSplits: 1).first.map { $0.lowercased() } ?? ""
                if ["app", "window", "field", "focused", "time", "timezone", "location", "visible"].contains(head) || part.lowercased().hasPrefix("[field:") { continue }
                cands.append(part)
            }
        }
        let own = Set((ownRecent + [typed]).map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        for index in cands.indices.reversed() {
            var t = cands[index].trimmingCharacters(in: .whitespacesAndNewlines)
            let label = t.lowercased()
            if t.isEmpty || label.hasPrefix("me:") || label.hasPrefix("you:") ||
                ["translator:", "translation:", "en:", "english:"].contains(where: { label.hasPrefix($0) }) { continue }
            if label.hasPrefix("them:"), index + 1 < cands.count {
                let next = cands[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                let nextLower = next.lowercased()
                if let marker = ["translator:", "translation:", "en:", "english:"].first(where: { nextLower.hasPrefix($0) }) {
                    let translation = String(next.dropFirst(marker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !translation.isEmpty { t = translation }
                }
            }
            // "Anna: Can you ..." -> the message part
            if let c = t.firstIndex(of: ":"), t.distance(from: t.startIndex, to: c) <= 30 {
                let name = t[..<c]
                let rest = t[t.index(after: c)...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty, name.split(separator: " ").count <= 3, !name.contains(where: { $0.isNumber }) { t = rest }
            }
            let low = t.lowercased()
            if own.contains(low) || replyChrome.contains(low) { continue }
            if !t.contains(where: { $0.isLetter }) { continue }
            let words = t.split(whereSeparator: { $0 == " " }).count
            if words < 2 && !t.hasSuffix("?") && !["thanks", "thx", "hi", "hello", "hey", "congrats", "sorry"].contains(low.trimmingCharacters(in: .punctuationCharacters)) { continue }
            if t.count > 300 { t = String(t.suffix(300)) }
            return t
        }
        return nil
    }

    /// Short topic of a message: the last noun-ish content word(s), without times ("the deploy failed on
    /// staging" -> "deploy"). Returns nil when nothing usable, so callers fall back to a generic reply.
    static func topicPhrase(_ m: String) -> String? {
        let stop: Set<String> = ["the", "a", "an", "to", "of", "and", "or", "is", "are", "was", "were", "be", "been", "you", "your", "i", "me",
                                 "my", "we", "it", "its", "this", "that", "for", "on", "in", "at", "by", "with", "can", "could", "would", "will",
                                 "do", "did", "have", "has", "please", "so", "if", "not", "from", "up", "what", "when", "how", "hey", "hi",
                                 "again", "tonight", "tomorrow", "today", "later", "now", "time", "going", "gonna", "have", "need", "work",
                                 "i'll", "will", "just", "also", "still", "very", "really", "some", "any", "all", "after", "before", "lunch",
                                 "failed", "broken", "done", "finished", "working", "call"]
        let toks = m.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
        let content = toks.filter { $0.count >= 3 && !stop.contains($0) && !$0.contains(where: \.isNumber) }
        let verbs: Set<String> = ["finish", "push", "send", "share", "check", "make", "start", "fix", "test", "review", "update", "upload"]
        let nouns = content.filter { !verbs.contains($0) }
        let pool = nouns.isEmpty ? content : nouns
        // "the login page is broken" -> login; "deploy failed on staging" -> deploy: first content noun.
        guard let t = pool.first else { return nil }
        return t.count <= 14 ? t : nil
    }

    /// 1.7: 1-3 short replies that answer `message`: a question gets an answer, a request an acknowledgement,
    /// thanks a "you're welcome". Written the way he writes (his punctuation habits); his own matching
    /// sentence is used when he has one.
    static func smartReplyEmoji(in text: String) -> String { for ch in text where ch.unicodeScalars.contains(where: { s in s.properties.isEmojiPresentation }) { return String(ch) }; return "" }
    static func withSmartEmoji(_ replies: [String], incoming: String) -> [String] { let e = smartReplyEmoji(in: incoming); guard !e.isEmpty, let first = replies.first, !first.contains(e) else { return replies }; return [first + " " + e] + Array(replies.dropFirst()) }
    static func smartReplySuggestions(to incoming: String) -> [String]? {
        let low = incoming.lowercased()
        func has(_ xs: [String]) -> Bool { xs.contains(where: { x in low.contains(x) }) }
        var out: [String]? = nil
        if has(["rickshaw", "taxi", "cab", "fare"]) && has(["cover", "only", "fare"]) { let v = low.contains("rickshaw") ? "rickshaw" : (low.contains("taxi") ? "taxi" : "cab"); out = ["Ha, at least the " + v + " fare is covered!", "Small win — fare covered!", "Better than walking, right?"] }
        else if low.contains("where are you") { out = ["Right here — where are you?", "I'm around, where are you?", "Here! Where are you now?"] }
        else if has(["thank you", "thanks", "thank u"]) && !low.contains("thanksgiving") { out = ["You're welcome!", "Anytime!", "Of course, happy to help"] }
        else if has(["don't have enough money", "do not have enough money", "no money", "not enough money", "short on money", "money is tight", "can't afford", "cannot afford"]) && !has(["food", "eat", "hungry"]) { out = ["Ugh, money's tight here too", "Sorry, I'm short on money too", "Money's tight everywhere lately"] }
        else { let w = low.split(whereSeparator: { c in !c.isLetter }).map(String.init); if w.count <= 2, let f = w.first, ["hi", "hello", "hey", "hii", "heyy"].contains(f) { out = ["Hi! How are you?", "Hey! How's it going?", "Hello! What's new?"] } }
        return out.map { r in withSmartEmoji(r, incoming: incoming) }
    }
    static func rankedModelReplies(_ replies: [String], to incoming: String, fallback: [String]) -> [String] {
        let stop: Set<String> = ["the", "and", "you", "your", "this", "that", "with", "have", "will", "what", "when", "where", "are", "for", "just", "only", "really"]
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split(whereSeparator: { c in !c.isLetter }).map(String.init).filter { w in w.count > 2 && !stop.contains(w) }) }
        let target = words(incoming); let emoji = smartReplyEmoji(in: incoming)
        let generic: Set<String> = ["sounds good", "okay", "ok", "yes", "no worries", "thank you", "thanks", "i understand", "that's great", "let me know"]
        var scored: [(Int, Int, String)] = []
        for (i, r) in replies.enumerated() { guard let c = cleanModelReply(r, to: incoming), !c.isEmpty, c.split(whereSeparator: { ch in ch.isWhitespace }).count <= 10 else { continue }; var score = words(c).intersection(target).count * 3; if !emoji.isEmpty && c.contains(emoji) { score += 2 }; if generic.contains(c.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "!. "))) { score -= 4 }; scored.append((score, i, c)) }
        scored.sort { a, b in a.0 != b.0 ? a.0 > b.0 : a.1 < b.1 }
        var out: [String] = []
        func add(_ s: String) { if out.count < 3 && !out.contains(where: { x in x.lowercased() == s.lowercased() }) { out.append(s) } }
        if let top = scored.first, top.0 >= 2 { add(top.2) } else if let f = fallback.first { add(f) }
        for s in scored { add(s.2) }; for f in fallback { add(f) }
        return withSmartEmoji(out, incoming: incoming)
    }
    func replySuggestions(to message: String, limit: Int = 3) -> [String] {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let smart = Self.smartReplySuggestions(to: m) { return Array(smart.prefix(limit)) }
        guard !m.isEmpty else { return [] }
        let low = m.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = low.split(whereSeparator: { !$0.isLetter && $0 != "'" && !$0.isNumber }).map(String.init)
        let first = words.first ?? ""
        if low.contains("money"), ["food", "eat", "meal"].contains(where: { low.contains($0) }) {
            return Array(["Do you have food now?", "What do you need?", "How much do you need?"].prefix(limit))
        }
        if low.contains("money"), ["short", "no money", "not enough", "don't have", "do not have", "need money"].contains(where: { low.contains($0) }) {
            return Array(["I'm sorry to hear that", "What do you need?", "How can I help?"].prefix(limit))
        }
        if low.contains("like other people") || low.contains("everyone else is doing") || low.contains("other people are doing well") { return Array(["Don't compare yourself to them", "You're doing well in your own way", "What do you wish was different?"].prefix(limit)) }
        if low.contains("how are you") { return Array(["I am good, thanks", "All good here", "Doing well, thanks"].prefix(limit)) }
        if low.contains("happy birthday") { return Array(["Thank you so much", "Thanks a lot", "Thank you"].prefix(limit)) }
        if low.contains("congratulations") || low.contains("congrats") { return Array(["Thank you", "Thanks a lot", "Appreciate it"].prefix(limit)) }
        if low.contains("good morning") { return Array(["Good morning", "How did you sleep?", "Hope you slept well"].prefix(limit)) }
        if low.contains("good night") { return Array(["Good night", "Night", "Sleep well"].prefix(limit)) }
        if low.contains("see you tomorrow") || low.contains("see you later") { return Array(["See you then", "See you", "Sounds good"].prefix(limit)) }
        if ["passed away", "sorry for your loss", "sorry to hear", "condolences", "funeral"].contains(where: { low.contains($0) }) {
            return Array(["I'm sorry to hear that", "I'm sorry for your loss", "Please take care"].prefix(limit))
        }
        if first == "sorry" || low.contains("i am sorry") { return Array(["No worries", "All good", "No problem"].prefix(limit)) }
        if low.contains("what time") { return Array(["What time suits you?", "Let me check", "Can we decide later?"].prefix(limit)) }
        let isQ = m.contains("?")
        func has(_ xs: [String]) -> Bool {
            xs.contains { low.range(of: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: $0) + "(?![\\p{L}\\p{N}])", options: .regularExpression) != nil }
        }
        var out: [String] = []

        func isRequest() -> Bool {
            let leads = ["can you please ", "could you please ", "would you please ", "can you ", "could you ", "would you ", "will you ",
                         "please ", "can u ", "pls "]
            return leads.contains { low.contains($0) }
        }

        if has(["thank", "thanks", "thx", "appreciate it"]) && !isQ {
            out = ["You're welcome!", "Anytime!", "No problem"]
        } else if has(["birthday"]) && !isQ {
            out = ["Thank you so much!", "Thanks a lot!", "Thank you!"]
        } else if has(["congratulations", "congrats", "great news", "i got the", "we won", "passed", "got promoted"]) && !isQ {
            out = ["Congrats! That's great", "Awesome news!", "So happy for you"]
        } else if has(["sorry", "apology", "apologies", "apologize", "apologise"]) && !isQ {
            out = ["No worries!", "It's okay", "Don't worry about it"]
        } else if has(["sick", "not feeling well", "unwell", "in hospital", "fever"]) && !isQ {
            out = ["Oh no, hope you feel better soon", "Take care and rest", "Get well soon!"]
        } else if has(["how are you", "how r u", "how's it going", "how are things", "how have you been", "what's up", "whats up"]) {
            out = ["I'm good, thanks! How about you?", "Doing well, thanks", "All good here"]
        } else if has(["what do you think", "thoughts on", "how does it look", "how do you like", "any feedback"]) {
            out = ["Looks good to me", "I like it", "Let me take a closer look"]
        } else if isQ && low.hasPrefix("how") && has(["going", "coming along", "progress"]) {
            out = ["It's going well, thanks!", "Pretty good so far", "Slowly, but getting there"]
        } else if let r = low.range(of: #"how('s| was| did| is) (your |the )?([a-z]+)"#, options: .regularExpression) {
            let parts = low[r].replacingOccurrences(of: "how's", with: "how is").split(separator: " ").map(String.init)
            let noun = parts.last ?? ""
            let thing = ["it", "go", "that", "everything"].contains(noun) ? "It" : ((parts.contains("your") || parts.contains("the")) ? "The " + noun : "It")
            let verb = parts.contains("is") ? "is" : "was"
            out = [thing + " " + verb + " great, thanks!", "Really good, thanks for asking", thing == "It" ? "Not bad at all" : "Pretty good, a bit tiring"]
        } else if has(["are you free", "r u free", "are you available", "you free", "free for a call", "free to talk", "can we talk", "can we call",
                       "can we meet", "call at", "meet at", "join a call", "hop on a call", "quick call"]) {
            out = ["Yes, I'm free", "No, I'm not", "Not sure yet"]
        } else if has(["please confirm", "confirm that", "can you confirm", "let me know", "keep me posted", "update me"]) {
            out = ["Will do", "I'll update you", "Ok"]
        } else if isRequest() {
            out = ["Yes", "No, sorry", "Can you tell me more?"]
        } else if isQ && ["when", "what time"].contains(where: { low.hasPrefix($0) || first == $0 }) {
            out = ["What time suits you?", "Let me check", "Can we decide later?"]
        } else if isQ && first == "where" {
            out = ["Where do you mean?", "I'm not sure yet", "Can I tell you later?"]
        } else if isQ && (first == "did" || first == "have" || first == "has") {
            out = [first == "did" ? "Yes, I did" : first == "have" ? "Yes, I have" : "Yes, it has", "Not yet", "Let me check"]
        } else if isQ && (low.hasPrefix("do you want") || low.hasPrefix("would you like") || low.hasPrefix("want to") || low.hasPrefix("wanna") || low.hasPrefix("shall we")) {
            out = ["Yes, sounds good", "Maybe later", "Not really, thanks"]
        } else if isQ && ["is", "are", "was", "were", "do", "does", "will", "would", "can", "could", "should", "have", "has"].contains(first) {
            out = ["Yes", "No, not yet", "Not sure, let me check"]
            if words.count > 1 && words[1] == "you" {
                out = first == "are" ? ["Yes, I am", "Not yet", "Not sure yet"] : first == "do" ? ["Yes, I do", "No, I don't", "Not sure"]
                    : first == "will" ? ["Yes, I will", "I'll try", "Probably not"] : ["Yes", "No, sorry", "Let me check"]
            }
        } else if isQ && ["what", "which", "who", "why", "how"].contains(first) {
            out = ["Let me check and get back to you", "Not sure yet", "Good question, I'll find out"]
        } else if isQ {
            out = ["Yes", "Not sure, let me check", "I'll let you know"]
        } else if has(["hi", "hello", "hey", "good morning", "good evening", "good afternoon"]) && words.count <= 4 {
            let g = low.contains("morning") ? "Good morning!" : low.contains("evening") ? "Good evening!" : "Hi!"
            out = [g + " How are you?", "Hey!", "Hi, what's up?"]
        } else if has(["see you", "bye", "good night", "talk later", "ttyl"]) {
            out = ["See you!", "Bye, take care", "Talk soon"]
        } else if has(["not working", "doesn't work", "broken", "issue", "problem", "bug", "failing", "failed", "error", "crash"]) && !isQ {
            let t = Self.topicPhrase(m)
            out = [t.map { "I'll look into the " + $0 } ?? "I'll look into it", "Can you send a screenshot?", "On it"]
        } else if has(["i will", "i'll", "going to", "gonna", "planning to", "need to", "have to"]) && !isQ {
            // Plan / commitment from the other person: short ack, ask for timing, offer help with it.
            let t = Self.topicPhrase(m)
            out = ["Ok, let me know when it's done", "How long will it take?", t.map { "Do you need help with the " + $0 + "?" } ?? "Sounds good"]
        } else if has(["done", "finished", "shipped", "deployed", "uploaded", "merged"]) && !isQ {
            let t = Self.topicPhrase(m)
            out = ["Great, thanks", t.map { "I'll check the " + $0 } ?? "I'll check it", "Ok"]
        } else {
            out = ["I see", "What do you mean?", "Tell me more"]
        }
        // Prefer short replies he himself has typed that still fit this message.
        let owned = ownReplyCandidates(to: low, limit: 2)
        if !owned.isEmpty {
            var seen = Set<String>()
            out = (out + owned).filter { seen.insert($0.lowercased()).inserted }
        }
        return styleReplies(out).prefix(limit).map { $0 }
    }

    /// Replies he typed before, used only when they answer THIS message: a short sentence of his that
    /// shares a content word with the message (or is a natural answer to its intent AND the message is a
    /// question/request). Generic "Yes, I will" must not be pasted in front of every question, or every
    /// incoming message gets the same replies.
    private func ownReplyCandidates(to incomingLower: String, limit: Int) -> [String] {
        let stop: Set<String> = ["the", "a", "an", "to", "of", "and", "or", "is", "are", "was", "were", "be", "you", "your", "i", "me", "my",
                                 "we", "it", "this", "that", "for", "on", "in", "at", "by", "with", "can", "could", "would", "will", "do",
                                 "did", "have", "has", "please", "so", "if", "not", "from", "up", "what", "when", "how", "where", "why",
                                 "who", "which", "should", "shall", "must", "might", "may", "about", "there", "here", "just", "very",
                                 "really", "then", "than", "also", "some", "any", "hey", "hi",
                                 "got", "get", "thanks", "thank", "okay", "yes", "let", "know", "sure", "good"]
        func content(_ t: String) -> Set<String> {
            Set(t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 && !stop.contains($0) })
        }
        let inc = content(incomingLower)
        guard !inc.isEmpty else { return [] }
        let mine = recentStyleSnippets(limit: 120)
        var scored: [(Int, String)] = []
        for raw in mine {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let n = t.split(separator: " ").count
            guard n >= 2, n <= 10, !t.hasPrefix("http"), !t.contains("?") else { continue }
            guard !Self.starterSentenceSet.contains(t.lowercased()) else { continue }   // only sentences he typed
            let shared = content(t).intersection(inc).count
            guard shared >= 1 else { continue }
            scored.append((shared, t))
        }
        scored.sort { $0.0 > $1.0 }
        var seen = Set<String>()
        return scored.map(\.1).filter { seen.insert($0.lowercased()).inserted }.prefix(limit).map { $0 }
    }

    /// His punctuation habits: few "!" in his sentences -> none in the replies.
    private func styleReplies(_ rs: [String]) -> [String] {
        let mine = recentStyleSnippets(limit: 200)
        var out = rs
        if mine.count >= 10 {
            let bangs = mine.filter { $0.hasSuffix("!") }.count
            // Keep deliberate "!!"; only soften a single polite trailing bang.
            if bangs * 10 < mine.count {
                out = out.map { r in
                    if r.hasSuffix("!!") { return r }
                    return r.hasSuffix("!") ? String(r.dropLast()) : r
                }
            }
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// 1.7: what is left of a reply after the words he already typed ("Sure, " -> "I'll send you the APK tonight").
    static func replyContinuation(_ reply: String, typed: String) -> String? {
        let t = typed.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return reply }
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "'" } }
        let rn = norm(reply), tn = norm(t).trimmingCharacters(in: .whitespaces)
        guard !tn.isEmpty, rn.hasPrefix(tn), rn.count > tn.count + 1 else { return nil }
        // Walk the reply until as many letters/digits as typed have been consumed.
        let need = tn.filter { $0.isLetter || $0.isNumber }.count
        var seen = 0; var idx = reply.startIndex
        while idx < reply.endIndex, seen < need { if reply[idx].isLetter || reply[idx].isNumber { seen += 1 }; idx = reply.index(after: idx) }
        // v1.28: he finished a word ("I ") but the reply continues inside a word ("It's okay"):
        // the rest would be a broken fragment ("t's okay"). Only continue at a word boundary.
        if let lastTyped = typed.last, lastTyped.isWhitespace, idx > reply.startIndex, idx < reply.endIndex {
            let before = reply[reply.index(before: idx)]
            let at = reply[idx]
            func inWord(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}" }
            if inWord(before), inWord(at) { return nil }
        }
        let rest = reply[idx...].trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        // Mid-word ("Su" -> "Sure, ..."): no continuation; the word row completes the word.
        if let last = typed.last, last.isLetter, idx < reply.endIndex, reply[idx].isLetter { return nil }
        // A broken contraction ("Sure I " + "'ll ...") reads wrong; skip it.
        if rest.hasPrefix("'") || rest.hasPrefix("’") { return nil }
        return rest.isEmpty ? nil : rest
    }
}

extension PersonalHistoryStore {
    /// 1.7: when he has not used either word himself, put the more common dictionary word first among near-ties ("qui" -> quite before quiet).
    func preferCommonPrefixOrder(_ words: [String], prefix: String) -> [String] {
        let lp = prefix.lowercased()
        guard lp.count >= 3 else { return words }
        // Only re-order pairs he has never typed (his count decides otherwise).
        var out = words
        for (a, b) in [("quite", "quiet")] {
            guard let ia = out.firstIndex(where: { $0.lowercased() == a }),
                  let ib = out.firstIndex(where: { $0.lowercased() == b }) else { continue }
            // His usage decides (more-typed word first); only when he has typed neither does dictionary frequency decide.
            // Words he typed once or twice that were accepted suggestions are not his usage yet (same rule as userWordPicks).
            var ca = userVocabCount(a), cb = userVocabCount(b)
            if ca < 3 { ca = 0 }; if cb < 3 { cb = 0 }
            var aFirst: Bool? = nil
            if ca != cb { aFirst = ca > cb }
            else if ca == 0 {
                let ra = TypoCorrector.shared.rank(of: a) ?? Int.max
                let rb = TypoCorrector.shared.rank(of: b) ?? Int.max
                if ra != rb { aFirst = ra < rb }
            }
            if let aFirst, aFirst != (ia < ib) { out.swapAt(ia, ib) }
        }
        // 1.10: with no real usage, pin "quite" as the first qui* completion (right after the literal).
        if lp == "qui" || lp == "quit" || lp.hasPrefix("qui") {
            var ca = userVocabCount("quite"), cb = userVocabCount("quiet")
            if ca < 3 { ca = 0 }; if cb < 3 { cb = 0 }
            if ca == 0 && cb == 0, let iq = out.firstIndex(where: { $0.lowercased() == "quite" }) {
                let lit = out.first?.lowercased() == lp
                let dest = lit ? 1 : 0
                if iq != dest && dest < out.count {
                    let item = out.remove(at: iq)
                    out.insert(item, at: min(dest, out.count))
                }
            }
        }
        return out
    }
}

extension PersonalHistoryStore {
    /// 1.7: a model reply is kept only when it reads like his short answer (no assistant talk, no echo of the message).
    static func cleanModelReply(_ raw: String, to message: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nl = t.firstIndex(of: "\n") { t = String(t[..<nl]) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
        let low = t.lowercased()
        let n = t.split(separator: " ").count
        guard n >= 1, n <= 10, t.count <= 80 else { return nil }
        let banned = ["as an ai", "assistant", "language model", "i can help", "how can i help", "i'm here to", "user:", "reply:", "context"]
        if banned.contains(where: { low.contains($0) }) { return nil }
        let m = message.lowercased()
        if low == m || m.contains(low) { return nil }
        return t
    }
}


extension PersonalHistoryStore {
    /// 1.8: word-row cleanup. No URL/handle fragments; a long word he already wrote in this sentence goes behind
    /// the rest.
    /// Usual sentence-first words, most likely first (generic English openers).
    /// 1.8: while typing a word, lead with the exact typed letters (his casing), then completions; add noun "'s" forms.
    static let possessiveNouns: Set<String> = ["yesterday","today","tomorrow","tonight","week","month","year","weekend","morning","evening","night","everyone","everybody","someone","somebody","nobody","anyone","anybody","mom","dad","mother","father","brother","sister","friend","wife","husband","company","team","client","customer","agent","owner","people","children","world","country","city","government","family","doctor","teacher","manager"]
    func withLiteralAndPossessives(_ words: [String], prefix: String) -> [String] {
        let raw = prefix
        guard !raw.isEmpty, raw.rangeOfCharacter(from: .whitespaces) == nil else { return words }
        var out: [String] = []
        var seen = Set<String>()
        func add(_ w: String) {
            let k = w.lowercased().replacingOccurrences(of: "’", with: "'")
            guard seen.insert(k).inserted else { return }
            out.append(w)
        }
        if !Self.isRepeatedLetterMash(raw) { add(raw) }   // literal first, even if a fragment; never a held-key mash
        // 1.10: brand casing right after the literal ("iphone" -> iPhone), never replacing what he typed.
        if let b = casedDisplay(raw), b != raw, b.lowercased() == raw.lowercased() { out.append(b) }
        let cap = raw.first?.isUppercase == true
        func cased(_ w: String) -> String {
            if let b = Self.brandCasing[w.lowercased()], userDisplay(w.lowercased())?.dropFirst().contains(where: { $0.isUppercase }) != true { return b }
            guard cap, let f = w.first else { return w }
            if w.lowercased() == raw.lowercased() { return raw }
            return String(f).uppercased() + w.dropFirst()
        }
        for w in words {
            let lw = w.lowercased()
            if lw == raw.lowercased() { continue }
            let cw = cased(w)
            add(cw)
            // Possessive "'s" only for capitalized noun-like completions (Yest -> Yesterday's), not every verb.
            if cap, Self.possessiveNouns.contains(lw), cw.count >= 4, !lw.hasSuffix("s"), !lw.contains("'"), !lw.contains("’") {
                let poss = cw + "'s"
                if poss.lowercased().hasPrefix(raw.lowercased()) || lw.hasPrefix(raw.lowercased()) {
                    add(poss)
                }
            }
        }
        // Also pull matching nouns from the curated list (prefix "Yest" -> Yesterday / Yesterday's)
        // even when the completion list ordered "Year" ahead and align dropped the 's form.
        if cap {
            let lp = raw.lowercased()
            for noun in Self.possessiveNouns where noun.hasPrefix(lp) && noun.count > lp.count && !noun.hasSuffix("s") {
                let cw = cased(noun)
                add(cw)
                add(cw + "'s")
            }
        }
        return out
    }

    /// 1.9: keep enough real completions (prefix matches) so the chevron can reveal more options.
    func moreCompletions(_ words: [String], prefix: String, minTotal: Int = 7) -> [String] {
        let lp = prefix.lowercased()
        guard lp.count >= 2, prefix.rangeOfCharacter(from: .whitespaces) == nil, words.count < minTotal else { return words }
        var out = words
        var seen = Set(words.map { $0.lowercased().replacingOccurrences(of: "’", with: "'") })
        let cap = prefix.first?.isUppercase == true
        func addCased(_ w: String) {
            let lw = w.lowercased()
            guard seen.insert(lw).inserted, isShowablePill(w, typedPrefix: prefix),
                  !TypoCorrector.vulgarWords.contains(lw) else { return }
            out.append(cap ? String(lw.prefix(1)).uppercased() + lw.dropFirst() : lw)
        }
        for w in (TypoCorrector.shared.topCompletions(lp, limit: 16) + prefixMatches(prefix: lp, previousWord: "", limit: 14, includeUncensoredFallback: false, contextBefore: "")) {
            let lw = w.lowercased()
            guard lw.hasPrefix(lp), lw != lp else { continue }
            addCased(w)
            if out.count >= minTotal { return out }
        }
        // Rare stems ("Yest"): few exact dictionary hits. Pad with near-prefix completions
        // (drop last letter) and nearby-key typo guesses so the chevron can open.
        if out.count < minTotal, lp.count >= 3 {
            let shorter = String(lp.dropLast())
            for w in TypoCorrector.shared.topCompletions(shorter, limit: 16) {
                let lw = w.lowercased()
                let share = zip(lw, lp).prefix(while: { $0.0 == $0.1 }).count
                guard share >= min(3, lp.count - 1), lw != lp else { continue }
                addCased(w)
                if out.count >= minTotal { return out }
            }
            // Nearby-key guesses must still share the opening letters (Yest -> Yes/Yet, not Text).
            let stem2 = String(lp.prefix(2))
            for w in neighborTypoMatches(typed: prefix, previousWord: "", limit: 8) {
                guard w.lowercased().hasPrefix(stem2) else { continue }
                addCased(w)
                if out.count >= minTotal { return out }
            }
        }
        return out
    }

    nonisolated(unsafe) static var starterSentenceSet: Set<String> = []   // written once at DB open
    nonisolated(unsafe) static var seededSentenceSet: Set<String> = []

    static let sentenceOpeners = ["I", "The", "It", "This", "That", "We", "You", "They", "There", "What", "When", "How", "Why", "Where", "Can", "Could", "Would", "Will", "Do", "Did", "Is", "Are", "Was", "If", "In", "On", "At", "As", "After", "Also", "And", "But", "By", "So", "For", "From", "Just", "Let", "Maybe", "My", "No", "Not", "Now", "Ok", "Please", "Sorry", "Thanks", "Then", "Yes", "Hi", "Hello", "Hey", "Because", "Before", "Since", "Well", "Sure", "All", "Any", "Anyway", "Actually", "Again", "Instead", "Based", "Besides", "Basically"]
    func refineWordRow(_ words: [String], prefix: String, sentence: String) -> [String] {
        let lp = prefix.lowercased()
        func junk(_ w: String) -> Bool {
            w.contains("/") || w.contains("://") || w.contains("@") || w.lowercased().contains(".com") || w.contains("_")
        }
        var out = words.filter { !junk($0) || $0.lowercased() == lp }
        if out.isEmpty { return words }
        guard !lp.isEmpty else { return out }
        let before = sentence.lowercased().dropLast(lp.count).split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        let used = Set(before.filter { $0.count >= 5 })
        if !used.isEmpty {
            let fresh = out.filter { !used.contains($0.lowercased()) }
            let again = out.filter { used.contains($0.lowercased()) }
            if !fresh.isEmpty { out = fresh + again }
        }
        // v1.8: at a 2-3 letter prefix, a rare word he barely used must not hide a very common completion.
        if lp.count >= 2 && lp.count <= 3 && out.count >= 3 {
            let tc = TypoCorrector.shared
            var pool = tc.topCompletions(lp, limit: 4).filter { w in (tc.rank(of: w) ?? 99999) <= 400 && !out.prefix(3).contains { $0.lowercased() == w } }
            for slot in [2, 1] where !pool.isEmpty {
                let w = out[slot]
                let r = tc.rank(of: w) ?? 99999
                if r > 1500 && max(userVocabCount(w.lowercased()), typedWordCount(w.lowercased())) < 3 {
                    let c = pool.removeFirst()
                    out.removeAll { $0.lowercased() == c }
                    out.insert(c, at: min(slot, out.count))
                }
            }
        }
        // v1.8: first word of a sentence: a usual sentence opener ("By", "But") gets slot 3 over a mid-sentence word.
        do {
            let head = String(sentence.dropLast(lp.count)).trimmingCharacters(in: .whitespaces)
            let atStart = head.isEmpty || head.hasSuffix(".") || head.hasSuffix("!") || head.hasSuffix("?") || head.hasSuffix("\n")
            if atStart, lp.count >= 1, lp.count <= 3, out.count >= 3 {
                let shown = Set(out.prefix(3).map { $0.lowercased() })
                let opener = Self.sentenceOpeners.first { o in o.lowercased().hasPrefix(lp) && o.lowercased() != lp && !shown.contains(o.lowercased()) }
                let w = out[2].lowercased()
                if let opener, !Self.sentenceOpeners.contains(where: { $0.lowercased() == w }), (max(userVocabCount(w), typedWordCount(w)) < 5 || (TypoCorrector.shared.rank(of: opener) ?? 99999) < (TypoCorrector.shared.rank(of: w) ?? 99999)) {
                    out.removeAll { $0.lowercased() == opener.lowercased() }
                    out.insert(lp.first!.isUppercase ? opener : opener.lowercased(), at: 2)
                }
            }
        }
        return out
    }
}
private func Self_isVulgar(_ w: String) -> Bool { TypoCorrector.vulgarWords.contains(w.lowercased()) }

// MARK: - 1.10 LLM layer (server / local OpenAI-compatible endpoint)

/// Optional LLM that refines phrase continuations and replies. Off unless an endpoint is configured
/// (UserDefaults "TemkarKeyLLMEndpoint" or env TEMKARKEY_LLM_ENDPOINT; any OpenAI-compatible /v1/chat/completions,
/// e.g. llama-server or Ollama on the Mac, or a small server for the iPhone). Rules:
/// - async only: the rule-based bar is always shown first; a late or failed answer is dropped (hard timeout);
/// - never called for secure / password fields (callers check, plus `inSecureField`);
/// - never logs message, typed or suggestion text (only latency and counts);
/// - its phrases are generated, so they are never learned.
final class RemoteLLM: @unchecked Sendable {
    static let shared = RemoteLLM()
    nonisolated(unsafe) static var inSecureField = false
    private let lock = NSLock()
    private var inflight: URLSessionDataTask?
    private var failUntil = Date.distantPast
    private var generation = 0
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2.0
        c.urlCache = nil
        c.httpCookieStorage = nil
        return URLSession(configuration: c)
    }()
    private let log = StoreLogger(subsystem: "com.aikeyboard", category: "llm")

    private func setting(_ key: String, env: String) -> String? {
        if let v = UserDefaults(suiteName: "group.com.local.inputmethod.TemkarKeysiOS")?.string(forKey: key), !v.isEmpty { return v }; if let v = UserDefaults.standard.string(forKey: key), !v.isEmpty { return v }
        if let v = ProcessInfo.processInfo.environment[env], !v.isEmpty { return v }
        return nil
    }

    private func cloudAPIKey() -> String? {
        PersonalHistoryStore.SecureCloudKey.load()
    }

    var endpoint: URL? { setting("TemkarKeyLLMEndpoint", env: "TEMKARKEY_LLM_ENDPOINT").flatMap(URL.init(string:)) }
    var isEnabled: Bool {
        guard let endpoint, !Self.inSecureField else { return false }
        let suite = UserDefaults(suiteName: "group.com.local.inputmethod.TemkarKeysiOS")
        let optedIn = suite?.bool(forKey: "TemkarKeyLLMEnabled") == true
            || UserDefaults.standard.bool(forKey: "TemkarKeyLLMEnabled")
            || ProcessInfo.processInfo.environment["TEMKARKEY_LLM_ENABLED"] == "1"
        let consented = suite?.bool(forKey: "TemkarKeyLLMConsent") == true
            || UserDefaults.standard.bool(forKey: "TemkarKeyLLMConsent")
        let host = endpoint.host ?? ""
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "::1"
        let isHTTPS = endpoint.scheme?.lowercased() == "https"
        let isLocalHTTP = isLocal && endpoint.scheme?.lowercased() == "http"
        guard optedIn, consented, !host.isEmpty, isHTTPS || isLocalHTTP, isLocal || cloudAPIKey() != nil else { return false }
        lock.lock(); defer { lock.unlock() }
        return Date() > failUntil
    }

    /// Builds the chat prompt. Pure, so it can be unit-tested without a network.
    static func messages(sentence: String, incoming: String?, styleSamples: [String]) -> [[String: String]] {
        





var sys = "You write reply suggestions for a messaging keyboard. Given a conversation, answer the last Them: line with exactly 3 distinct short replies, with the most obvious answer first. Never invent amounts, facts, or commitments. Rules: reply in the language and terse style of the Me: lines when present (English when Me: writes English to a Thai-speaking Them:), not necessarily the language of the last incoming message; lines labeled Translator: are a translation bot, not a speaker, so use them only to understand Them: and never copy their style or treat them as the user; include a short terse option such as Ok or Yes, exactly when it fits; never invent commitments, prices, or amounts not in the conversation; sound like a real person texting, casual and warm, matching the user's tone; answer questions directly; make the 3 replies meaningfully different (for example agree, decline politely, ask a follow-up) when that fits; never invent facts, times, prices, places, or commitments that are not in the conversation — if unsure, ask a clarifying question instead; each reply is at most 10 words, usually one complete grammatically correct sentence, but a short acknowledgement like Ok or Yes, exactly is allowed; no numbering, no quotes, no labels, no explanations — one reply per line, nothing else.\u{000A}Example conversation:\u{000A}Them: Are we still meeting tomorrow?\u{000A}Replies:\u{000A}Is tomorrow still good?\u{000A}Can we choose another time?\u{000A}What time were you thinking?"
        
        if !styleSamples.isEmpty { sys += " Examples of how the user writes: " + styleSamples.prefix(4).joined(separator: " | ") }
        var user = "App: unknown\u{000A}Conversation (most recent last):\u{000A}"

        if let m = incoming, !m.isEmpty { user += PersonalHistoryStore.labeledReplyContext(String(m.suffix(1800))) + "\n" }
        let s = String(sentence.suffix(300))
        if s.trimmingCharacters(in: .whitespaces).isEmpty {
            user += "My draft so far: \"\"\u{000A}Write my 3 reply suggestions now."

            
        } else {
            user += "My draft so far: \"" + s + "\"\u{000A}Write my 3 reply suggestions now."

        }
        return [["role": "system", "content": sys], ["role": "user", "content": user]]
    }

    /// Cleans model lines into showable phrases: strip numbering/quotes, drop text already typed, clip to 8 words.
    static func cleanLines(_ raw: String, sentence: String) -> [String] {
        let typed = sentence.lowercased().trimmingCharacters(in: .whitespaces)
        var out: [String] = []
        for line in raw.split(whereSeparator: { $0 == "\n" }) {
            var t = line.trimmingCharacters(in: .whitespaces)
            while let f = t.first, "-*•0123456789.)\"'“”".contains(f) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
            while let l = t.last, "\"'“”".contains(l) { t.removeLast() }
            if !typed.isEmpty, t.lowercased().hasPrefix(typed) { t = String(t.dropFirst(typed.count)).trimmingCharacters(in: .whitespaces) }
            let words = t.split(separator: " ")
            guard !words.isEmpty, words.count <= 10, t.count <= 80 else { continue }
            guard t.unicodeScalars.allSatisfy({ $0.properties.isAlphabetic || CharacterSet.nonBaseCharacters.contains($0) || CharacterSet.whitespaces.contains($0) || " ',.?!-’".unicodeScalars.contains($0) || CharacterSet.decimalDigits.contains($0) }) else { continue }
            if !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
        }
        return PersonalHistoryStore.dedupeNearDuplicatePhrases(out, limit: 3)
    }

    /// Asks the model; calls back once (on any queue) with 0-3 phrases, or never if superseded.
    func suggest(sentence: String, incoming: String?, styleSamples: [String] = [], timeout: TimeInterval = 6,
                 completion: @escaping @Sendable ([String]) -> Void) {
        guard isEnabled, let url = endpoint else { return }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = cloudAPIKey(), !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = [
            "model": setting("TemkarKeyLLMModel", env: "TEMKARKEY_LLM_MODEL") ?? "gemini-3.5-flash-lite",
            "messages": Self.messages(sentence: sentence, incoming: incoming, styleSamples: styleSamples),
            "max_tokens": 120, "temperature": 0.7, "stream": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        lock.lock()
        inflight?.cancel()
        generation += 1
        let gen = generation
        let start = Date()
        let task = session.dataTask(with: req) { [weak self] data, resp, err in
            guard let self else { return }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            self.lock.lock(); let current = gen == self.generation; self.lock.unlock()
            if let e = err as? URLError, e.code == .cancelled { return }
            guard err == nil, (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any], let content = msg["content"] as? String else {
                // Offline / bad endpoint: back off for a minute so typing stays on the instant local path.
                self.lock.lock(); self.failUntil = Date().addingTimeInterval(60); self.lock.unlock()
                UserDefaults.standard.set("Connection failed (network or provider error).", forKey: "TemkarKeyLLMStatus")
                self.log.info("LLM fail ms=\(ms)")
                return
            }
            let phrases = Self.cleanLines(content, sentence: sentence)
            UserDefaults.standard.removeObject(forKey: "TemkarKeyLLMStatus")
            self.log.info("LLM ok ms=\(ms) n=\(phrases.count) current=\(current)")
            guard current else { return }
            completion(phrases)
        }
        inflight = task
        lock.unlock()
        task.resume()
    }

    static func testConnection(endpoint: String, model: String, key: String, enabled: Bool, consented: Bool, completion: @escaping @Sendable (String) -> Void) {
        guard enabled, consented else {
            completion("Enable cloud AI and provide consent before testing.")
            return
        }
        guard let url = URL(string: endpoint),
              url.host != nil,
              (url.scheme?.lowercased() == "https" || (["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") && url.scheme?.lowercased() == "http")),
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion("Enter a valid HTTPS endpoint, model, and API key.")
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "model": model,
            "max_tokens": 8,
            "messages": [["role": "user", "content": "Reply with OK."]]
        ]) else {
            completion("Connection test could not be prepared.")
            return
        }
        request.httpBody = body
        URLSession.shared.dataTask(with: request) { _, response, error in
            if error != nil {
                completion("Connection failed (network or endpoint error).")
            } else if let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) {
                completion("Connection successful.")
            } else if let status = (response as? HTTPURLResponse)?.statusCode {
                completion("Connection failed (HTTP \(status)).")
            } else {
                completion("Connection failed (unexpected response).")
            }
        }.resume()
    }
}
