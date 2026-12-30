import Foundation

/// What accepting a candidate (Tab, click or number key) does to the text field. Pure, so it is unit-tested
/// without a GUI: replace the typed word/typo, insert the rest, and add exactly one trailing space.
enum CandidateAcceptance {
    static func punctuationReplacement(_ typed: String, hasAutoSpace: Bool, before: String, after: String) -> String? {
        guard hasAutoSpace, before.hasSuffix(" "), typed.count == 1, "?.,!;:%)]".contains(typed) else { return nil }
        let nextIsSeparator = after.first.map { $0.isWhitespace || "?.,!;:%)]".contains($0) } ?? false
        let trailing = ".!?".contains(typed) && !nextIsSeparator ? " " : ""
        return typed + trailing
    }

    static func nextIsSeparator(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isWhitespace || ".,!?;:)]}".contains(character)
    }

    struct Plan: Equatable {
        /// UTF-16 units before the caret to replace (the misspelled word being corrected); 0 = pure insert.
        var replaceUTF16: Int
        var insert: String
    }

    static func plan(selected: String, sentence: String, wordPrefix: String, nextIsSpace: Bool) -> Plan {
        let tail = SentenceGate.trailingSpace(after: selected, nextIsSpace: nextIsSpace)
        if PersonalHistoryStore.isVerbFrameRepair(typed: sentence, selected: selected) { let lastTwo = sentence.split(separator: " ").suffix(2); let replace = lastTwo.map { $0.utf16.count }.reduce(0, +) + (wordPrefix.isEmpty ? 2 : 1); return Plan(replaceUTF16: replace, insert: selected + tail) }
        // Anchored case-insensitive range match: lowercasing can change Character count (Unicode case expansion), so dropping sentence.count from the original could cut the wrong number of characters.
        if !sentence.isEmpty, let range = selected.range(of: sentence, options: [.caseInsensitive, .anchored]) {
            return Plan(replaceUTF16: 0, insert: loweredShouted(String(selected[range.upperBound...])) + tail)
        }
        if !wordPrefix.isEmpty, let range = selected.range(of: wordPrefix, options: [.caseInsensitive, .anchored]) {
            return Plan(replaceUTF16: 0, insert: loweredShouted(String(selected[range.upperBound...])) + tail)
        }
        if !wordPrefix.isEmpty {
            return Plan(replaceUTF16: wordPrefix.utf16.count, insert: selected + tail)
        }
        return Plan(replaceUTF16: 0, insert: selected + tail)
    }

    static func phrasePlan(selected: String, sentence: String, nextIsSpace: Bool) -> Plan {
        let tail = SentenceGate.trailingSpace(after: selected, nextIsSpace: nextIsSpace)
        if !sentence.isEmpty, let range = selected.range(of: sentence, options: [.caseInsensitive, .anchored]) {
            let suffix = String(selected[range.upperBound...])
            return Plan(replaceUTF16: 0, insert: suffix.isEmpty ? "" : suffix + tail)
        }
        let separator = !sentence.isEmpty && sentence.last?.isWhitespace != true ? " " : ""
        return Plan(replaceUTF16: 0, insert: separator + selected + tail)
    }
}


extension CandidateAcceptance {
    /// "TS" after typed "statemen" inserts "ts", never "TS". Mixed-case
    /// brand suffixes (WhatsApp) are kept as offered.
    static func loweredShouted(_ suffix: String) -> String {
        let letters = suffix.filter { $0.isLetter }
        if !letters.isEmpty, letters.allSatisfy({ $0.isUppercase }) { return suffix.lowercased() }
        return suffix
    }
}
