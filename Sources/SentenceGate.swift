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


    // Tense/agreement: common irregular verbs base -> (past, participle)
    private static let irregular: [String:(String,String)] = [
        "go":("went","gone"),"come":("came","come"),"see":("saw","seen"),"do":("did","done"),
        "have":("had","had"),"make":("made","made"),"take":("took","taken"),"give":("gave","given"),
        "get":("got","got"),"send":("sent","sent"),"bring":("brought","brought"),"buy":("bought","bought"),
        "think":("thought","thought"),"know":("knew","known"),"say":("said","said"),"tell":("told","told"),
        "meet":("met","met"),"leave":("left","left"),"feel":("felt","felt"),"keep":("kept","kept"),
        "sleep":("slept","slept"),"eat":("ate","eaten"),"drink":("drank","drunk"),"drive":("drove","driven"),
        "write":("wrote","written"),"speak":("spoke","spoken"),"break":("broke","broken"),"choose":("chose","chosen"),
        "forget":("forgot","forgotten"),"begin":("began","begun"),"run":("ran","run"),"sit":("sat","sat"),
        "stand":("stood","stood"),"win":("won","won"),"lose":("lost","lost"),"pay":("paid","paid"),
        "find":("found","found"),"hear":("heard","heard"),"read":("read","read"),"teach":("taught","taught"),
        "catch":("caught","caught"),"sell":("sold","sold"),"build":("built","built"),"grow":("grew","grown"),
        "show":("showed","shown"),"fly":("flew","flown"),"wear":("wore","worn"),"become":("became","become"),
        "understand":("understood","understood"),"spend":("spent","spent"),"rise":("rose","risen"),
        "fall":("fell","fallen"),"cut":("cut","cut"),"put":("put","put"),"set":("set","set"),"hit":("hit","hit"),
        "let":("let","let"),"hold":("held","held"),"draw":("drew","drawn"),"sing":("sang","sung"),
        "swim":("swam","swum"),"throw":("threw","thrown"),"wake":("woke","woken"),"hide":("hid","hidden"),
        "ride":("rode","ridden"),"shake":("shook","shaken"),"steal":("stole","stolen"),"tear":("tore","torn"),
        "bite":("bit","bitten"),"blow":("blew","blown"),"deal":("dealt","dealt"),"fight":("fought","fought"),
        "hang":("hung","hung"),"lead":("led","led"),"lend":("lent","lent"),"lie":("lay","lain"),
        "ring":("rang","rung"),"seek":("sought","sought"),"shine":("shone","shone"),"shoot":("shot","shot"),
        "stick":("stuck","stuck"),"strike":("struck","struck"),"sweep":("swept","swept"),"swing":("swung","swung"),
        "weep":("wept","wept"),"wind":("wound","wound"),"withdraw":("withdrew","withdrawn")
    ]
    private static var pastForms: Set<String> { Set(irregular.values.map { $0.0 }) }
    private static var participleForms: Set<String> { Set(irregular.values.map { $0.1 }) }
    private static func isPast(_ w: String) -> Bool { pastForms.contains(w) || (w.hasSuffix("ed") && w.count > 3) }
    private static func isParticiple(_ w: String) -> Bool { participleForms.contains(w) || (w.hasSuffix("ed") && w.count > 3) }
    private static func isThirdSingular(_ w: String) -> Bool {
        if ["is","has","does","was"].contains(w) { return true }
        if irregular[w] != nil || auxiliaries.contains(w) { return false }
        return w.hasSuffix("s") && !w.hasSuffix("ss") && w.count > 2 && !["this","yes","please","always","news"].contains(w)
    }
    private static func tenseOK(before: [String], cand: String) -> Bool {
        guard let prev = before.last else { return true }
        // Adjective + infinitive frame: "nice to meet you", never
        // "nice meet you". After nice/glad/happy/pleased/great/good a
        // bare base verb is rejected; "to" (then base verb) is required.
        if ["nice","glad","happy","pleased","great","good","ready","sorry","able"].contains(prev),
           irregular[cand] != nil || ["meet","see","hear","know","go","come","send","make","take","do","have","get","say","help","talk","speak","work"].contains(cand) {
            return false
        }
        let modals: Set<String> = ["will","would","can","could","shall","should","may","might","must"]
        // modal / do-support / to + base form only: never went/going/goes
        if modals.contains(prev) || ["do","does","did","to"].contains(prev) {
            if cand == "be" || cand == "have" { return true }
            return !isPast(cand) && !cand.hasSuffix("ing") && !isThirdSingular(cand)
        }
        // be + -ing / participle / adjective, never base verb ("is go", "was send")
        if ["am","is","are","was","were","be","been","being"].contains(prev) {
            if irregular[cand] != nil { return false }
            if ["go","come","send","make","take","do","have","get","see","say","know"].contains(cand) { return false }
        }
        // have/has/had + participle, never base or simple past ("has go", "have went")
        if ["have","has","had"].contains(prev) {
            if irregular[cand] != nil { return false }
            if pastForms.contains(cand) && !participleForms.contains(cand) { return false }
            if cand.hasSuffix("ing") { return false }
        }
        // subject agreement
        if ["he","she","it"].contains(prev) {
            if ["are","were","have","do"].contains(cand) { return false }
            if irregular[cand] != nil { return false } // he go / she send
        }
        if ["i","you","we","they"].contains(prev) {
            if ["is","has","does"].contains(cand) { return false }
            if prev != "i" && cand == "was" { return false }
            if isThirdSingular(cand) && irregular[String(cand.dropLast())] != nil { return false }
        }
        if prev == "i" && ["are","were"].contains(cand) { return false }
        // time adverbs already typed
        if before.contains("yesterday") && ["will","is","are","am"].contains(cand) { return false }
        if before.contains("tomorrow") && (["was","were","did"].contains(cand) || isPast(cand)) { return false }
        return true
    }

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
        if !tenseOK(before: before, cand: cand) { return false }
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
