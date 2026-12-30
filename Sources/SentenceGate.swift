import Foundation

/// v1.80 whole-sentence gate: a suggestion is shown only if the sentence
/// the user is actually typing stays grammatical with it inserted.
/// Otherwise show nothing. Deterministic and dependency-free so the exact
/// reported case is unit-testable: typed "Yes, do it ma" must never offer
/// prices/problem/price/properties/prudential or unrelated phrases.
enum SentenceGate {
    /// No auto trailing space after . ! ? , ; : ) -- only the user typing
    /// space adds one. Words get exactly one trailing space.
    static func trailingSpace(after selected: String, nextIsSpace: Bool = false) -> String {
        if nextIsSpace || selected.hasSuffix(" ") { return "" }
        if let last = selected.last, ".!?,;:)".contains(last) { return "" }
        return " "
    }
    static func tokens(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init).filter { !$0.isEmpty }
    }
    private static let objectPronouns: Set<String> = ["it","this","that","him","her","them","me","us"]
    private static let afterObjectOK: Set<String> = ["now","today","tomorrow","tonight","please","again","later","soon","first","then","when","if","because","with","for","by","on","in","at","to","and","but","so","once","twice","myself","yourself","manually","carefully","quickly","properly","right","away","here","there","as","before","after","until","while"]
    private static let determiners: Set<String> = ["the","a","an","this","that","these","those","my","your","his","her","its","our","their","some","any","no","every","each"]
    private static let auxiliaries: Set<String> = ["is","are","was","were","am","be","been","being","will","would","can","could","shall","should","may","might","must","do","does","did","have","has","had"]
    private static let pronouns: Set<String> = ["i","you","he","she","it","we","they","me","him","her","us","them"]

    /// typed = full sentence typed so far including the partial last word
    /// (prefix). candidate = one word proposed to replace/complete prefix,
    /// or the next word when prefix is empty.
    static func wordOK(typed: String, prefix: String, candidate: String) -> Bool {
        let cand = candidate.lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard !cand.isEmpty, cand.allSatisfy({ $0.isLetter || $0 == "'" }) else { return false }
        let p = prefix.lowercased()
        if !p.isEmpty {
            // Completion must actually complete what was typed. A typo fix
            // may differ by one letter but must share the first letter.
            guard cand.hasPrefix(p) || (cand.first == p.first && cand.count >= p.count && zip(cand, p).filter { $0 != $1 }.count <= 1) else { return false }
        }
        var before = tokens(typed)
        if !p.isEmpty, let last = before.last, last == p { before.removeLast() }
        guard let prev = before.last else { return true }
        let prev2 = before.count >= 2 ? before[before.count - 2] : ""
        // verb + object pronoun + X: X must be adverb/preposition/conjunction
        // or -ly/-ing, never a bare noun/adjective ("do it prices").
        if objectPronouns.contains(prev), auxiliaries.contains(prev2) || ["send","make","take","give","get","put","keep","leave","bring","fix","check","finish","start"].contains(prev2) {
            return afterObjectOK.contains(cand) || cand.hasSuffix("ly") || cand.hasSuffix("ing")
        }
        // determiner + auxiliary/pronoun is broken ("the is", "a you")
        if determiners.contains(prev), auxiliaries.contains(cand) || pronouns.contains(cand) { return false }
        // auxiliary + determiner-less plural noun fragment is suspect only
        // when candidate is a known non-verb ending; keep permissive else.
        if prev == "to", cand.hasSuffix("ing") || cand.hasSuffix("ed") { return false }
        if auxiliaries.contains(prev), ["will","would","can","could","shall","should","may","might","must"].contains(prev),
           cand.hasSuffix("s"), !cand.hasSuffix("ss"), !["this","yes","please","always"].contains(cand) { return false }
        return true
    }

    /// Phrase must continue the typed sentence, not replace it with an
    /// unrelated sentence. Empty typed text = reply phrases are allowed.
    static func phraseOK(typed: String, prefix: String, phrase: String) -> Bool {
        let typedTokens = tokens(typed)
        let phraseTokens = tokens(phrase)
        guard let first = phraseTokens.first else { return false }
        if typedTokens.count < 2 { return true }
        // Full-continuation form: phrase repeats the typed sentence.
        let p = prefix.lowercased()
        var stem = typedTokens
        if !p.isEmpty, stem.last == p { stem.removeLast() }
        if phraseTokens.count > stem.count, Array(phraseTokens.prefix(stem.count)) == stem {
            let next = phraseTokens[stem.count]
            return wordOK(typed: typed, prefix: prefix, candidate: next)
        }
        // Continuation form: first phrase word completes the prefix / is
        // the next word, and the junction is grammatical.
        return wordOK(typed: typed, prefix: prefix, candidate: first)
    }
}
