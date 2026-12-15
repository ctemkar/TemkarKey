import Foundation
// TemkarKey keystroke benchmark: replays sentences keystroke by keystroke through the real PredictorEngine.
// Metrics: word top-1 / top-3 (intended current word among word pills), any top-3 (word or a phrase that matches
// the upcoming words), keystroke savings with a greedy user who accepts the longest matching phrase or the word.
@main struct Bench { static func main() {
  let env = ProcessInfo.processInfo.environment
  let store = PersonalHistoryStore(databaseURL: URL(fileURLWithPath: env["HPDB"]!))
  let eng = PredictorEngine(store: store)
  func pills(_ s: String) -> [String] {
    let ts = s.hasSuffix(" ") || s.isEmpty
    let words = s.split(separator: " ").map(String.init)
    let p = ts ? "" : (words.last ?? "")
    let pw: String? = ts ? words.last : (words.count >= 2 ? words[words.count-2] : nil)
    var got: [String]? = nil
    DispatchQueue.main.async { eng.predictSentences(sentence: s, previousContext: "", prefix: p, previousWord: pw) { r in if got == nil { got = r } } }
    let end = Date().addingTimeInterval(3)
    while got == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
    return got ?? []
  }
  func norm(_ w: String) -> String { w.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))) }
  let lines = (try! String(contentsOfFile: env["CORPUS"]!, encoding: .utf8)).split(separator: "\n").map(String.init)
  var stats: [String: [Double]] = [:]   // category -> [states, w1, w3, any3, typedChars, usedKeys, phraseAccepts, oddPhrases]
  var dump = ""
  for line in lines {
    let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { continue }
    let cat = parts[0]
    let toks = parts[1].split(separator: " ").map { String($0) }.filter { !norm($0).isEmpty }
    let sentence = toks.joined(separator: " ")
    var st = stats[cat] ?? [Double](repeating: 0, count: 8)
    // 1) per-keystroke hit rates (type every char, no accepting)
    var typed = ""
    for (ti, tok) in toks.enumerated() {
      let target = norm(tok)
      let upcoming = toks[ti...].map(norm)
      for ci in 0..<target.count {
        let s = typed + String(tok.prefix(ci))
        let ps = pills(s)
        let ws = ps.filter { !$0.contains(" ") }.map(norm)
        let phs = ps.filter { $0.contains(" ") && !$0.hasPrefix("ⓘ") }
        st[0] += 1
        if ws.first == target { st[1] += 1 }
        let phraseHit = phs.prefix(3).contains { ph in let pt = ph.split(separator: " ").map { norm(String($0)) }; return pt.count >= 2 && pt.count <= upcoming.count && Array(upcoming.prefix(pt.count)) == pt }
        if ws.prefix(3).contains(target) { st[2] += 1 }
        if ws.prefix(3).contains(target) || phraseHit { st[3] += 1 }
        if ci == 0 { dump += cat + "\t" + s + "\t" + target + "\t" + ps.joined(separator: " | ") + "\n" }
      }
      typed += tok + " "
    }
    // 2) keystroke savings: greedy user
    var i = 0; var used = 0
    var cur = ""      // text typed so far (complete words + spaces)
    var partial = ""  // chars of the current token typed
    while i < toks.count {
      let tok = toks[i]; let target = norm(tok)
      let upcoming = toks[i...].map(norm)
      let ps = pills(cur + partial)
      let phs = ps.filter { $0.contains(" ") && !$0.hasPrefix("ⓘ") }.prefix(3)
      var best = 0
      for ph in phs { let pt = ph.split(separator: " ").map { norm(String($0)) }; if pt.count >= 2 && pt.count <= upcoming.count && Array(upcoming.prefix(pt.count)) == pt { best = max(best, pt.count) } }
      // a token with trailing punctuation still needs the punctuation typed after accepting
      if best >= 2 {
        used += 1; st[6] += 1
        for k in i..<(i + best) { let t = toks[k]; if t.count > norm(t).count { used += t.count - norm(t).count } }
        cur += toks[i..<(i + best)].joined(separator: " ") + " "; partial = ""; i += best; continue
      }
      if ps.filter({ !$0.contains(" ") }).prefix(3).map(norm).contains(target), !target.isEmpty {
        used += 1 + (tok.count - target.count)
        cur += tok + " "; partial = ""; i += 1; continue
      }
      if partial.count < tok.count { partial += String(tok[tok.index(tok.startIndex, offsetBy: partial.count)]); used += 1; continue }
      used += 1; cur += tok + " "; partial = ""; i += 1   // the space
    }
    st[4] += Double(sentence.count + 1); st[5] += Double(used)
    stats[cat] = st
  }
  var tot = [Double](repeating: 0, count: 8)
  for (cat, st) in stats.sorted(by: { $0.key < $1.key }) {
    for k in 0..<8 { tot[k] += st[k] }
    print(String(format: "%@: states=%.0f word-top1=%.1f%% word-top3=%.1f%% any-top3=%.1f%% keystrokes-saved=%.1f%% phrase-accepts=%.0f", cat, st[0], 100*st[1]/st[0], 100*st[2]/st[0], 100*st[3]/st[0], 100*(1-st[5]/st[4]), st[6]))
  }
  print(String(format: "ALL: states=%.0f word-top1=%.1f%% word-top3=%.1f%% any-top3=%.1f%% keystrokes-saved=%.1f%% phrase-accepts=%.0f", tot[0], 100*tot[1]/tot[0], 100*tot[2]/tot[0], 100*tot[3]/tot[0], 100*(1-tot[5]/tot[4]), tot[6]))
  if let d = env["DUMP"] { try? dump.write(toFile: d, atomically: true, encoding: .utf8) }
}}

