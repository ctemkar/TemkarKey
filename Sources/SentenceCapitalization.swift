// SentenceCapitalization.swift — extracted from PredictorEngine.swift in v1.69.
// Pure helpers only: no llama / FoundationModels dependencies, so this file
// is safe in the iOS keyboard extension (which must never link llama).
import Foundation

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
