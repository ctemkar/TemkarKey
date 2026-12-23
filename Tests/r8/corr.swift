import Foundation
@main struct CorrTest { static func main() {
  let path = "/tmp/corr_test.sqlite"; for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) }
  let store = PersonalHistoryStore(databaseURL: URL(fileURLWithPath: path))
  let eng = PredictorEngine(store: store)
  var fails = 0
  func check(_ n: String, _ ok: Bool, _ d: String) { if !ok { fails += 1 }; print((ok ? "PASS " : "FAIL ") + n + " :: " + d) }
  func pills(_ s: String) -> [String] {
    let ts = s.hasSuffix(" "); let w = s.split(separator: " ").map(String.init)
    let p = ts ? "" : (w.last ?? ""); let pw: String? = ts ? w.last : (w.count >= 2 ? w[w.count-2] : nil)
    var got: [String]? = nil
    DispatchQueue.main.async { eng.predictSentences(sentence: s, previousContext: "", prefix: p, previousWord: pw) { r in if got == nil { got = r } } }
    let end = Date().addingTimeInterval(3); while got == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return got ?? []
  }
  check("pair-teh", PersonalHistoryStore.correctionPair(old: "zorbix cat sat", new: "zorbex cat sat").map { $0.wrong + ">" + $0.corrected } == "zorbix>zorbex", "")
  check("pair-backspace-retype", PersonalHistoryStore.correctionPair(old: "my zorbix cat", new: "my zorbex").map { $0.wrong + ">" + $0.corrected } == "zorbix>zorbex", "")
  check("no-pair-unrelated", PersonalHistoryStore.correctionPair(old: "then we go", new: "teh") == nil && PersonalHistoryStore.correctionPair(old: "hello there", new: "hello there friend") == nil, "")
  // typed "zorbix cat sat" (learned), then went back and fixed it
  var prev = ""; for w in ["zorbix", "cat", "sat"] { store.recordWord(w, previousWord: prev); prev = w }
  store.recordSentence("zorbix cat sat on the mat")
  Thread.sleep(forTimeInterval: 0.3)
  check("learned-before", store.userVocabHas("zorbix") && pills("zor").contains("zorbix"), "pills=\(pills("zor"))")
  store.observeFieldText("zorbix cat sat on the mat")
  let r = store.observeFieldText("zorbex cat sat on the mat")
  store.recordWord("zorbex", previousWord: ""); store.recordWord("cat", previousWord: "zorbex")
  Thread.sleep(forTimeInterval: 0.3)
  check("unlearned", r?.wrong == "zorbix" && !store.userVocabHas("zorbix"), "r=\(String(describing: r))")
  let pz = pills("zor"); check("never-suggested", !pz.map { $0.lowercased() }.contains { $0.split(separator: " ").contains("zorbix") } && pz.contains("zorbex"), "pills=\(pz)")
  let ps = pills("zorbex "); check("fix-learned-pair", ps.contains("cat") || ps.contains { $0.hasPrefix("cat") }, "pills=\(ps)")
  let rec = store.recalledSentence(startingWith: "zorbex cat")
  check("sentence-fixed", rec?.lowercased().hasPrefix("zorbex cat sat") == true && store.recalledSentence(startingWith: "zorbix cat") == nil, "recall=\(rec ?? "nil")")
  // established word typed many times is never unlearned
  for _ in 0..<5 { store.recordWord("Maple", previousWord: "") }
  store.observeFieldText("at Maple now"); let r2 = store.observeFieldText("at Maples now")
  check("established-kept", r2 == nil && store.userVocabHas("maple"), "")
  // deleted without replacement: nothing unlearned
  store.recordWord("blorp", previousWord: ""); store.observeFieldText("a blorp here"); let r3 = store.observeFieldText("a here")
  check("delete-only-kept", r3 == nil && store.userVocabHas("blorp"), "")
  // R11: a capital at the start of a sentence is the keyboard's auto-capital, not his casing
  store.recordWord("zorfle", previousWord: "x"); store.recordWord("Zorfle", previousWord: "")      // typed lowercase mid-sentence, capital at sentence start
  store.recordWord("WhatsApp", previousWord: ""); store.recordWord("iPhone", previousWord: "my")  // his own casing stays
  Thread.sleep(forTimeInterval: 0.3)
  check("cap-not-learned-as-casing", store.userDisplay("zorfle") == "zorfle", "display=\(store.userDisplay("zorfle") ?? "nil")")
  check("own-casing-kept", store.userDisplay("whatsapp") == "WhatsApp" && store.userDisplay("iphone") == "iPhone", "\(store.userDisplay("whatsapp") ?? "nil") \(store.userDisplay("iphone") ?? "nil")")
  store.recordWord("Zorfle", previousWord: "my"); Thread.sleep(forTimeInterval: 0.3)
  check("mid-sentence-capital-learned", store.userDisplay("zorfle") == "Zorfle", "display=\(store.userDisplay("zorfle") ?? "nil")")
  print("CORR-SUMMARY fails=\(fails)")
}}

