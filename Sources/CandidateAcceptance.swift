import Foundation

/// What accepting a candidate (Tab, click or number key) does to the text field. Pure, so it is unit-tested
/// without a GUI: replace the typed word/typo, insert the rest, and add exactly one trailing space.
enum CandidateAcceptance {
    struct Plan: Equatable {
        /// UTF-16 units before the caret to replace (the misspelled word being corrected); 0 = pure insert.
        var replaceUTF16: Int
        var insert: String
    }

    static func plan(selected: String, sentence: String, wordPrefix: String, nextIsSpace: Bool) -> Plan {
        let tail = (!selected.hasSuffix(" ") && !nextIsSpace) ? " " : ""
        if !sentence.isEmpty, selected.lowercased().hasPrefix(sentence.lowercased()) {
            return Plan(replaceUTF16: 0, insert: String(selected.dropFirst(sentence.count)) + tail)
        }
        if !wordPrefix.isEmpty, selected.lowercased().hasPrefix(wordPrefix.lowercased()) {
            return Plan(replaceUTF16: 0, insert: String(selected.dropFirst(wordPrefix.count)) + tail)
        }
        if !wordPrefix.isEmpty {
            return Plan(replaceUTF16: wordPrefix.utf16.count, insert: selected + tail)
        }
        return Plan(replaceUTF16: 0, insert: selected + tail)
    }
}

