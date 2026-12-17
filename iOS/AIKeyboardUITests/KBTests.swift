import XCTest
@MainActor final class KBTests: XCTestCase {
  func log(_ s: String) {
    let p = "/tmp/emu_shots_r7d/results.txt"
    let d = (s + "\n").data(using: .utf8)!
    if let h = FileHandle(forWritingAtPath: p) { h.seekToEndOfFile(); h.write(d); h.closeFile() } else { try? d.write(to: URL(fileURLWithPath: p)) }
  }
  func shot(_ n: String) {
    let img = XCUIScreen.main.screenshot().pngRepresentation
    try? img.write(to: URL(fileURLWithPath: "/tmp/emu_shots_r7d/\(n).png"))
  }
  func setupAndRun(mode: String) throws {
    try? FileManager.default.createDirectory(atPath: "/tmp/emu_shots_r7d", withIntermediateDirectories: true)
    let app = XCUIApplication(bundleIdentifier: "com.local.inputmethod.AIKeyboardiOS")
    app.launch()
    let appVer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'TemkarKey v1.'")).firstMatch
    let appVerLabel = appVer.waitForExistence(timeout: 5) ? appVer.label : "not found"
    app.swipeUp(); let tf = app.textFields.firstMatch
    log("textfield exists=\(tf.waitForExistence(timeout: 10))")
    if !tf.exists { shot("nofield"); return }
    tf.tap(); sleep(2)
    var onTK = false
    for _ in 0..<4 {
      if app.buttons["⌫"].exists { onTK = true; break }
      let g = app.buttons["Next keyboard"]
      if g.exists { g.tap(); sleep(2) } else { break }
    }
    log("onTemkarKey=\(onTK)")
    if !onTK { shot("not_on_tk"); return }
    func btn(_ id: String) -> XCUIElement { app.buttons.matching(identifier: id).firstMatch }
    // Suggestion rows sit above the "q" key: words (lower row) and phrase pills (upper row).
    func rows() -> (words: [String], phrases: [String]) {
      ensureKeyboard("rows")
      guard btn("q").exists else { log("NO KEYBOARD for rows"); return ([], []) }
      let qY = btn("q").frame.minY
      let snap = try? app.snapshot()
      var items: [(String, CGFloat, CGFloat)] = []
      func walk(_ e: XCUIElementSnapshot) {
        let f = e.frame
        if f.minY < qY - 4 && f.minY > qY - 140 && f.height > 10 && f.height < 60 && !e.label.isEmpty && e.elementType == .button {
          items.append((e.label, f.minY, f.minX))
        }
        for c in e.children { walk(c) }
      }
      if let snap { walk(snap) }
      if items.isEmpty {
        // Snapshot may not include the keyboard extension's views: query the buttons directly.
        // Parse the accessibility dump: "Button, 0x..., {{x, y}, {w, h}}, identifier: '..', label: 'what'"
        let num = "(-?[0-9.]+)"
        let re = try! NSRegularExpression(pattern: "Button, .*?\\{\\{" + num + ", " + num + "\\}, \\{" + num + ", " + num + "\\}\\}.*?label: '([^']*)'")
        let dump = app.debugDescription
        for line in dump.components(separatedBy: "\n") {
          let ns = line as NSString
          guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
          let x = CGFloat(Double(ns.substring(with: m.range(at: 1))) ?? 0), y = CGFloat(Double(ns.substring(with: m.range(at: 2))) ?? 0)
          let h = CGFloat(Double(ns.substring(with: m.range(at: 4))) ?? 0)
          let label = ns.substring(with: m.range(at: 5))
          if y < qY - 4 && y > qY - 140 && h > 10 && h < 60 && !label.isEmpty { items.append((label, y, x)) }
        }
        if items.isEmpty { log("DUMP-NO-ROWS qY=\(qY) " + String(dump.prefix(3000)).replacingOccurrences(of: "\n", with: " | ")) }
      }
      let ys = Array(Set(items.map { Int($0.1) })).sorted()
      var seen = Set<String>()
      let uniq = items.filter { seen.insert($0.0 + "@" + String(Int($0.1))).inserted }.sorted { $0.2 < $1.2 }
      guard let lowest = ys.last else { return ([], []) }
      let toolbar: Set<String> = ["Auto", "List", "paste", "S", "M", "L", "XL"]
      let words = uniq.filter { Int($0.1) == lowest && !toolbar.contains($0.0) }.map { $0.0 }
      let phrases = uniq.filter { Int($0.1) < lowest - 8 }.map { $0.0 }
      return (words, phrases)
    }
    // Keys sit below the suggestion rows; pills can carry the same label ("a", "to"), so only match real keys.
    var qTopCache: CGFloat = -1
    func key(_ id: String) -> XCUIElement {
      if qTopCache < 0 || btn("q").exists { if btn("q").exists { qTopCache = btn("q").frame.minY } }
      let q = qTopCache < 0 ? 0 : qTopCache
      let els = app.buttons.matching(identifier: id).allElementsBoundByIndex
      return els.first(where: { $0.frame.minY >= q - 2 }) ?? btn(id)
    }
    func typeStr(_ s: String) {
      ensureKeyboard("type")
      for ch in s {
        let id = ch == " " ? "space" : String(ch)
        if ch.isLetter || ch == " " {
          var k = key(id)
          if !k.exists, ch.isUppercase, btn("⇧").exists { btn("⇧").tap(); k = key(id) }
          if !k.exists { k = key(id.lowercased()) }
          if k.exists { k.tap() } else { log("MISSING KEY " + id) }
        } else {
          btn("123").tap(); var b = key(id); if !b.exists, btn("#+=").exists { btn("#+=").tap(); b = key(id) }; if b.exists { b.tap() } else { log("MISSING KEY " + id) }; let a = btn("ABC"); if a.exists { a.tap() }
        }
      }
    }
    func fieldText() -> String { (tf.value as? String) ?? "" }
    // R12: the simulator sometimes drops the keyboard after return (queue timeout / extension torn down).
    // Bring it back by tapping the field; if that fails, relaunch the host app and re-pick TemkarKey.
    func ensureKeyboard(_ why: String) {
      if btn("q").exists { return }
      for _ in 0..<3 { if tf.exists { tf.tap(); sleep(2) }; if btn("q").exists { log("RECOVER(\(why)) keyboard back after tap"); return } }
      log("RECOVER(\(why)) keyboard missing: relaunching host app")
      app.terminate(); sleep(1); app.launch(); sleep(3)
      app.swipeUp()
      if tf.waitForExistence(timeout: 8) { tf.tap(); sleep(2) }
      for _ in 0..<4 {
        if btn("\u{232B}").exists { break }
        let g = app.buttons["Next keyboard"]
        if g.exists { g.tap(); sleep(2) } else { break }
      }
      log("RECOVER(\(why)) after relaunch kbd(q)=\(btn("q").exists)")
    }
    func clear() { ensureKeyboard("clear"); tf.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap(); usleep(400_000); if !btn("q").exists { tf.tap(); sleep(1) }; if !btn("⌫").exists { tf.tap(); sleep(1) }; typeStr("x"); for _ in 0..<45 { let d = btn("⌫"); if d.exists { d.tap() } } }
    func pills(_ label: String) {
      usleep(2_500_000)
      let r = rows()
      log("CASE[\(label)] field=[\(fieldText())] words=\(r.words.prefix(5)) phrases=\(r.phrases.prefix(4))")
      shot("d_" + label.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "'", with: ""))
    }
    func tapPhrase(_ begins: String) {
      let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", begins)).firstMatch
      log("tapPhrase[\(begins)] exists=\(b.exists)")
      if b.exists { b.tap(); usleep(900_000) }
    }
    func submit() { let r = btn("return"); if r.exists { r.tap() } else { log("NO RETURN KEY") }; usleep(800_000); ensureKeyboard("submit") }
    if mode == "search" {
      var fails = 0
      func check(_ name: String, _ ok: Bool, _ detail: String) { if !ok { fails += 1 }; log((ok ? "PASS " : "FAIL ") + name + " :: " + detail) }
      // normal field first: app names must not crowd out ordinary words
      clear(); typeStr("gr"); usleep(2_500_000)
      var r = rows()
      check("normal-field-no-app-names", !(r.words + r.phrases).contains { ["Grab", "Grok"].contains($0) } && !r.words.isEmpty, "words=\(r.words) phrases=\(r.phrases)")
      clear()
      // search field
      let sf = app.textFields["searchField"]
      if !sf.exists { app.swipeUp() }
      check("search-field-exists", sf.waitForExistence(timeout: 8), "")
      sf.tap(); sleep(2)
      func sfText() -> String { (sf.value as? String) ?? "" }
      func sfClear() { for _ in 0..<12 { if btn("\u{232B}").exists { btn("\u{232B}").tap() } }; usleep(500_000) }
      sfClear(); usleep(2_000_000); r = rows()
      check("search-empty-shows-apps", r.words.contains("Grab") && r.words.contains("Grok"), "words=\(r.words) phrases=\(r.phrases)")
      typeStr("gr"); usleep(2_500_000); r = rows()
      check("search-gr-grab-grok", Array(r.words.prefix(2)) == ["Grab", "Grok"], "words=\(r.words)")
      shot("search_gr")
      if let g = app.buttons.matching(NSPredicate(format: "label == %@", "Grok")).allElementsBoundByIndex.first(where: { $0.frame.minY > 0 }) { g.tap(); usleep(900_000) }
      check("search-accept-grok-no-space", sfText() == "Grok", "field=[\(sfText())]")
      sfClear(); typeStr("gr"); usleep(2_500_000); r = rows()
      check("search-learns-pick-grok-first", r.words.first == "Grok", "words=\(r.words)")
      sfClear(); typeStr("w"); usleep(2_500_000); r = rows()
      check("search-w-whatsapp", r.words.contains("WhatsApp") && r.words.contains("Wise"), "words=\(r.words)")
      sfClear(); typeStr("zzq"); usleep(2_000_000); r = rows()
      check("search-nomatch-falls-back", !r.words.isEmpty && !r.words.contains("Grab"), "words=\(r.words)")
      sfClear()
            // his-latest: what he typed a moment ago drives the next suggestions (normal field)
      tf.tap(); sleep(1); clear()
      typeStr("My colleague uploaded the APK to the internal test on the Play store"); submit()
      clear(); typeStr("send the app to "); usleep(2_500_000); r = rows()
      check("his-latest-recent-topic-phrase", (r.phrases + r.words).contains { $0.lowercased().contains("play store") || $0.lowercased().contains("internal test") }, "words=\(r.words) phrases=\(r.phrases)")
      clear(); typeStr("by the "); usleep(2_500_000); r = rows()
      check("his-latest-by-the-way", r.words.prefix(3).contains { $0.lowercased() == "way" }, "words=\(r.words)")
      clear(); typeStr("and it "); usleep(2_500_000); r = rows()
      check("his-latest-and-it-worked", r.words.prefix(3).contains { $0.lowercased() == "worked" }, "words=\(r.words)")
      clear()
      log("E2E-SUMMARY fails=\(fails) stamp=search")
      return
    }
    if mode == "cap" {
      var fails = 0
      func check(_ name: String, _ ok: Bool, _ detail: String) { if !ok { fails += 1 }; log((ok ? "PASS " : "FAIL ") + name + " :: " + detail) }
      clear(); usleep(800_000)
      check("cap-empty-field-shift-on", btn("⇧").exists, "shift key exists; field=[\(fieldText())]")
      typeStr("hello"); usleep(600_000)
      check("cap-first-letter", fieldText() == "Hello", "field=[\(fieldText())]")
      clear(); usleep(800_000)
      typeStr("hello. how are you"); usleep(800_000)
      check("cap-sentence-after-period", fieldText() == "Hello. How are you", "field=[\(fieldText())]")
      clear(); usleep(800_000)
      typeStr("really? yes! ok"); usleep(800_000)
      check("cap-after-question-exclaim", fieldText() == "Really? Yes! Ok", "field=[\(fieldText())]")
      clear(); usleep(800_000)
      typeStr("hi there"); usleep(600_000)
      check("cap-shift-off-after-one-letter", fieldText() == "Hi there", "field=[\(fieldText())]")
      // pills / accepted words at a sentence start are capitalized
      clear(); usleep(800_000)
      typeStr("qui"); usleep(2_500_000)
      let r1 = rows()
      let wordsCap = !r1.words.isEmpty && r1.words.allSatisfy { $0.first?.isUppercase == true }
      check("cap-pills-sentence-start", wordsCap, "words=\(r1.words) phrases=\(r1.phrases)")
      shot("cap_pills")
      if let w = r1.words.first(where: { $0.lowercased() == "quickly" }) {
        app.buttons.matching(NSPredicate(format: "label == %@", w)).firstMatch.tap(); usleep(900_000)
        check("cap-accept-word-capitalized", fieldText() == "Quickly ", "field=[\(fieldText())]")
      } else { check("cap-accept-word-capitalized", false, "no quickly pill: \(r1.words)") }
      // mid-sentence pills stay lowercase
      clear(); usleep(800_000)
      typeStr("so it was qui"); usleep(2_500_000)
      let r2 = rows()
      check("cap-pills-mid-sentence-lowercase", !r2.words.isEmpty && r2.words.allSatisfy { $0.first?.isLowercase == true }, "words=\(r2.words)")
      // phrase at a sentence start is capitalized too
      clear(); usleep(800_000)
      typeStr("Hello. qui"); usleep(2_500_000)
      let r3 = rows()
      check("cap-phrases-after-period", (r3.words + r3.phrases.filter { !$0.hasPrefix("ⓘ") }).allSatisfy { $0.first?.isUppercase == true }, "words=\(r3.words) phrases=\(r3.phrases)")
      clear()
      log("CAP-SUMMARY fails=\(fails)")
      return
    }
    if mode == "tail" {
      var fails = 0
      func check(_ name: String, _ ok: Bool, _ detail: String) { if !ok { fails += 1 }; log((ok ? "PASS " : "FAIL ") + name + " :: " + detail) }
      clear(); typeStr("so it was qui"); usleep(2_500_000); var r = rows()
      log("TAIL pills words=\(r.words) phrases=\(r.phrases)")
      if let gp = r.phrases.first(where: { $0.contains(" ") && !$0.hasPrefix("ⓘ") }) {
        app.buttons.matching(NSPredicate(format: "label == %@", gp)).firstMatch.tap(); usleep(900_000)
        let accepted = fieldText().trimmingCharacters(in: .whitespaces)
        log("TAIL accepted=[\(accepted)] kbd(q)=\(btn("q").exists)")
        submit(); log("TAIL after submit kbd(q)=\(btn("q").exists) field=[\(fieldText())]"); shot("tail_after_submit")
        clear(); log("TAIL after clear kbd(q)=\(btn("q").exists) field=[\(fieldText())]")
        typeStr("so it was"); usleep(2_500_000); r = rows()
        let back = r.phrases.contains { $0.lowercased().hasPrefix(accepted.lowercased()) } || r.words.contains { $0.lowercased() == accepted.lowercased() }
        check("generated-not-learned", !back, "accepted=[\(accepted)] words=\(r.words) phrases=\(r.phrases)")
      } else { log("SKIP generated-not-learned (no phrase pill) words=\(r.words) phrases=\(r.phrases)") }
      clear(); usleep(2_500_000); r = rows()
      check("empty-starters-after-learning", ["I", "Hi", "The"].contains(r.words.first ?? "") && !r.words.prefix(3).contains { $0.lowercased().hasPrefix("chetan") }, "words=\(r.words) phrases=\(r.phrases)")
      clear()
      log("TAIL-SUMMARY fails=\(fails)")
      return
    }
    if mode == "dbg" {
      clear(); log("DBG start field=[\(fieldText())]")
      for ch in ["C","h","e","t","a","n","'","s"," ","N","i","r"] { typeStr(ch); usleep(700_000); log("DBG after \(ch) -> [\(fieldText())]") }
      clear(); return
    }
    if mode == "dbg2" {
      clear(); log("DBG2 start field=[\(fieldText())]")
      typeStr("my WhatsApp"); usleep(2_500_000); log("DBG2 typed field=[\(fieldText())] rows=\(rows())")
      let pb = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "my WhatsApp number")).firstMatch
      log("DBG2 pill exists=\(pb.exists) label=\(pb.exists ? pb.label : "")")
      if pb.exists { pb.tap(); usleep(300_000); log("DBG2 +0.3s field=[\(fieldText())]"); usleep(2_000_000); log("DBG2 +2.3s field=[\(fieldText())]") }
      clear(); return
    }
    if mode == "dbg3" {
      clear(); typeStr("my WhatsApp number is +84 900 000 000"); log("DBG3 typed=[\(fieldText())]")
      submit(); log("DBG3 after submit=[\(fieldText())]")
      clear(); log("DBG3 after clear=[\(fieldText())]")
      typeStr("my"); log("DBG3 my=[\(fieldText())]")
      typeStr(" "); log("DBG3 sp=[\(fieldText())]")
      typeStr("WhatsApp"); log("DBG3 WA=[\(fieldText())]")
      usleep(2_500_000); log("DBG3 settled=[\(fieldText())]")
      clear(); return
    }
    if mode == "persist" {
      pills("persist_Nir"); typeStr("Nir"); pills("persist_typed_Nir")
      clear(); typeStr("Chetan's "); pills("persist_Chetans_")
      clear(); typeStr("my WhatsApp"); pills("persist_my_WhatsApp")
      clear(); typeStr("Whats"); pills("persist_Whats")
      clear(); return
    }
    if mode == "ac" {
      for w in ["thier", "becasue"] { clear(); typeStr(w); usleep(600_000); typeStr(" "); usleep(1_200_000); log("AC[\(w)] -> [\(fieldText())]") }
      return
    }
    if mode == "e2e" || mode == "e2efast" {
      let fast = (mode == "e2efast")
      var fails = 0
      func check(_ name: String, _ ok: Bool, _ detail: String) { if !ok { fails += 1 }; log((ok ? "PASS " : "FAIL ") + name + " :: " + detail) }
      func completeWords(_ r: (words: [String], phrases: [String]), typed: String) -> (Bool, String) {
        let ws = r.words.map { $0.lowercased() }
        let dupes = ws.count != Set(ws).count
        let frag = ws.contains(typed.lowercased()) && !["the","a","to","it","I"].contains(typed)
        let bad = (r.words + r.phrases).contains { $0.lowercased().contains("quicly") || $0.lowercased().split(separator: " ").contains("qui") }
        return (!dupes && !frag && !bad && !ws.isEmpty, "dupes=\(dupes) fragmentEchoed=\(frag) misspelled=\(bad)")
      }
      let stamp = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
      check("container-app-version", appVerLabel.hasPrefix("TemkarKey v1."), appVerLabel)
      clear(); usleep(2_500_000)
      var r = rows()
      check("empty-never-empty", !r.words.isEmpty, "words=\(r.words) phrases=\(r.phrases)")
      check("keyboard-version-pill", (r.words + r.phrases).contains { $0.hasPrefix("ⓘ TemkarKey v1.") }, "phrases=\(r.phrases)")
      if !fast {
      // autocorrect
      for (typo, fix) in [("thier", "their"), ("becasue", "because"), ("adn", "and"), ("acheive", "achieve"), ("quicly", "quickly")] {
        clear(); typeStr(typo); usleep(600_000); typeStr(" "); usleep(1_200_000)
        let f = fieldText()
        check("autocorrect-\(typo)", f.lowercased() == fix + " ", "field=[\(f)]")
      }
      // complete words only + one-space acceptance
      for t in ["to do it qui", "th", "wh", "quicly"] {
        clear(); typeStr(t); usleep(2_500_000)
        r = rows()
        let last = String(t.split(separator: " ").last ?? "")
        let (ok, d) = completeWords(r, typed: last)
        check("pills-\(t)", ok, "words=\(r.words) phrases=\(r.phrases) \(d)")
      }
      clear(); typeStr("to do it qui"); usleep(2_500_000)
      r = rows()
      if let first = r.words.first {
        app.buttons.matching(NSPredicate(format: "label == %@", first)).firstMatch.tap(); usleep(900_000)
        let f = fieldText()
        check("accept-word-one-space", f.lowercased().hasPrefix("to do it " + first.lowercased()) && f.lowercased().hasSuffix(first.lowercased() + " ") && !f.hasSuffix("  "), "field=[\(f)] tapped=\(first)")
      } else { check("accept-word-one-space", false, "no word pill") }
      }
      // learn once + recall
      clear(); typeStr("Chetan's Nirun condo"); check("typed-learn-sentence", fieldText().lowercased() == "chetan's nirun condo", "field=[\(fieldText())]"); submit()
      clear(); typeStr("Nir"); usleep(2_500_000); r = rows()
      check("learn-Nir", r.words.first == "Nirun", "words=\(r.words)")
      clear(); typeStr("Chetan's "); usleep(2_500_000); r = rows()
      check("learn-Chetans-space", r.words.contains("Nirun") || r.phrases.contains { $0.hasPrefix("Nirun") }, "words=\(r.words) phrases=\(r.phrases)")
      clear(); typeStr("my WhatsApp number is +84 900 000 000"); check("typed-recall-sentence", fieldText().lowercased() == "my whatsapp number is +84 900 000 000", "field=[\(fieldText())]"); submit()
      clear(); typeStr("my WhatsApp"); usleep(2_500_000); r = rows()
      check("recall-pill-shown", r.phrases.contains { $0.lowercased().hasPrefix("my whatsapp number is +84 900 000 000") } || r.words.contains { $0.lowercased().hasPrefix("my whatsapp number") }, "words=\(r.words) phrases=\(r.phrases)")
      let pb = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "my WhatsApp number")).firstMatch
      log("PRE-TAP field=[\(fieldText())] pillExists=\(pb.exists)")
      if pb.exists { pb.tap(); usleep(900_000) }
      let ins = fieldText()
      check("recall-inserted", ins.lowercased().trimmingCharacters(in: .whitespaces) == "my whatsapp number is +84 900 000 000" && ins.hasSuffix(" ") && !ins.hasSuffix("  "), "field=[\(ins)]")
      // R9: phrases built from the word pills; check the visible pills and the inserted text
      for (t, frag) in [("quic", "quic"), ("tha", "tha"), ("beca", "beca"), ("Nir", "Nir"), ("my Whats", "Whats")] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        let wl = r.words.map { $0.lowercased() }
        let ext = r.phrases.filter { ph in !ph.hasPrefix("ⓘ") && ph.contains(" ") && wl.contains((ph.split(separator: " ").first.map(String.init) ?? "").lowercased()) }
        let all = (r.words + r.phrases).map { $0.lowercased() }
        let recallOK = t == "my Whats" && r.phrases.contains { $0.lowercased().hasPrefix("my whatsapp number") }
        check("r9-pills-\(t)", (!ext.isEmpty || recallOK) && all.count == Set(all).count, "words=\(r.words) phrases=\(r.phrases)")
        let pick: String? = t == "my Whats" ? r.phrases.first(where: { $0.lowercased().hasPrefix("my whatsapp number") }) : ext.first
        if let pick {
          app.buttons.matching(NSPredicate(format: "label == %@", pick)).firstMatch.tap(); usleep(900_000)
          let f = fieldText()
          let base = String(t.dropLast(frag.count))
          let want = pick.lowercased().hasPrefix(t.lowercased()) ? pick : base + pick
          check("r9-insert-\(t)", f.lowercased() == (want + " ").lowercased() && !f.hasSuffix("  ") && !f.lowercased().contains(frag.lowercased() + frag.lowercased()), "field=[\(f)] tapped=\(pick)")
        } else { check("r9-insert-\(t)", false, "no phrase to tap") }
      }
      // R10: correcting a word unlearns the wrong one ("zorbix cat " -> back up -> "zorbex cat ")
      clear(); typeStr("zorbix cat "); usleep(1_000_000)
      for _ in 0..<11 { let d = btn("⌫"); if d.exists { d.tap() } }
      typeStr("zorbex cat "); usleep(1_000_000)
      let cf = fieldText()
      check("r10-typed-corrected", cf.lowercased() == "zorbex cat ", "field=[\(cf)]")
      clear(); typeStr("zor"); usleep(2_500_000); r = rows()
      check("r10-unlearned-zorbix", !(r.words + r.phrases).contains { $0.lowercased().contains("zorbix") } && r.words.contains { $0.lowercased() == "zorbex" }, "words=\(r.words) phrases=\(r.phrases)")
      clear(); typeStr("zorbex "); usleep(2_500_000); r = rows()
      check("r10-relearned-zorbex-cat", r.words.contains { $0.lowercased() == "cat" }, "words=\(r.words) phrases=\(r.phrases)")
      // R10: guesses from the words already typed (several words + at least one phrase, no odd chains)
      for t in ["I will call you ", "Thank you so much for "] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        let ph = r.phrases.filter { !$0.hasPrefix("ⓘ") }
        let odd = ph.filter { ["that you", "and the", "and i", "i live in a lot", "the delay checking now", "me know if you", "the same time", "same time"].contains($0.lowercased()) }
        let lastW = t.split(separator: " ").last.map { $0.lowercased() } ?? ""
        check("r10-context-\(t)", r.words.count >= 3 && !ph.isEmpty && odd.isEmpty && !r.words.map { $0.lowercased() }.contains(lastW), "words=\(r.words) phrases=\(r.phrases)")
        shot("r10_ctx_" + t.replacingOccurrences(of: " ", with: "_"))
      }
      // R11: auto-capital at the start of a field and after ". "
      clear(); usleep(800_000); typeStr("hello. how are you"); usleep(800_000)
      check("r11-auto-capital", fieldText() == "Hello. How are you", "field=[\(fieldText())]")
      clear(); usleep(800_000); typeStr("qui"); usleep(2_500_000); r = rows()
      check("r11-pills-capitalized-at-start", !r.words.isEmpty && r.words.allSatisfy { $0.first?.isUppercase == true }, "words=\(r.words) phrases=\(r.phrases)")
      // R8: plausible next word after an unknown word, never empty
      for (t, ok) in [("it was quiet ", ["and", "enough", "for", "the", "to", "now"]), ("the colour ", ["and", "is", "of", "was", "for"])] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        check("nextword-\(t)", !r.words.isEmpty && ok.contains(r.words.first!.lowercased()), "words=\(r.words) phrases=\(r.phrases)")
      }
      // R8: an accepted generated phrase must not come back as his own sentence
      clear(); typeStr("so it was qui"); usleep(2_500_000); r = rows()
      if let gp = r.phrases.first(where: { $0.contains(" ") && !$0.hasPrefix("ⓘ") }) {
        app.buttons.matching(NSPredicate(format: "label == %@", gp)).firstMatch.tap(); usleep(900_000)
        let accepted = fieldText().trimmingCharacters(in: .whitespaces)
        submit()
        clear(); typeStr("so it was"); usleep(2_500_000); r = rows()
        let back = r.phrases.contains { $0.lowercased().hasPrefix(accepted.lowercased()) } || r.words.contains { $0.lowercased() == accepted.lowercased() }
        check("generated-not-learned", !back, "accepted=[\(accepted)] words=\(r.words) phrases=\(r.phrases)")
      } else { log("SKIP generated-not-learned (no phrase pill) words=\(r.words) phrases=\(r.phrases)") }
      // 1.5: nearby-key slips ("gjr" -> "the": g/t, j/h, r/e) suggest the real word; exact prefixes are kept
      for (t, want) in [("This could be the gjr", "the"), ("I will cakk", "call"), ("what os", "is")] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        let wl = r.words.map { $0.lowercased() }
        check("nb-typo-\(t)", wl.prefix(3).contains(want), "want \(want) in top3 words=\(r.words) phrases=\(r.phrases)")
      }
      do {
        clear(); typeStr("bi"); usleep(2_500_000); r = rows()
        let wl = r.words.map { $0.lowercased() }
        check("nb-keeps-common-completions-bi", !wl.isEmpty && wl.prefix(3).allSatisfy { $0.hasPrefix("bi") }, "words=\(r.words)")
        // 1.6: no vulgar dictionary words he never typed
        check("no-vulgar-bi", !wl.contains { ["bitch", "bitches", "bitchy"].contains($0) } && !r.phrases.contains { $0.lowercased().contains("bitch") }, "words=\(r.words)")

      }
      clear(); typeStr("to do it cont"); usleep(2_500_000); r = rows()
      check("nb-keeps-exact-prefix-cont", r.words.prefix(3).contains { $0.lowercased().hasPrefix("cont") }, "words=\(r.words)")
      // 1.5: the phrase row extends the words currently suggested (after a space and mid-word)
      for t in ["send the app to ", "I hope you ", "send the app t", "quic", "Instead of "] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        let wl = r.words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        let ph = r.phrases.filter { $0.contains(" ") && !$0.hasPrefix("ⓘ") }
        let top3 = Array(wl.prefix(3))
        let linked = ph.filter { p in top3.contains((p.split(separator: " ").first.map(String.init) ?? "").lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        let recalledWhole = ph.contains { p in p.split(separator: " ").count >= 5 }
        check("v15-phrase-extends-words-[\(t)]", !ph.isEmpty && (!linked.isEmpty || recalledWhole), "words=\(r.words) phrases=\(r.phrases)")
      }
      // R8: empty field after learning shows starters, not a lone learned word
      clear(); usleep(2_500_000); r = rows()
      check("empty-starters-after-learning", ["I", "Hi", "The"].contains(r.words.first ?? "") && !r.words.prefix(3).contains { $0.lowercased().hasPrefix("chetan") }, "words=\(r.words) phrases=\(r.phrases)")
      clear()
      log("E2E-SUMMARY fails=\(fails) stamp=\(stamp)")
      return
    }
    // 1. autocorrect
    for w in (mode == "learn" ? ["thier", "becasue"] : ["thier", "becasue", "adn", "acheive"]) {
      clear(); typeStr(w); usleep(600_000); typeStr(" "); usleep(1_200_000)
      log("AUTOCORRECT[\(w)] -> [\(fieldText())]")
    }
    // 2. never-empty cases
    if mode != "learn" { clear(); pills("empty") }
    for s in (mode == "learn" ? ["I live in ", "let me ", "then ", "colour ", "quiet "] : ["th", "wh", "Can you se", "I live in ", "let me ", "then ", "colour ", "quiet ", "xyzq", "the qu"]) {
      clear(); typeStr(s); pills(s)
    }
    // 3. learn once: Chetan's Nirun condo
    clear(); typeStr("Chetan's Nirun condo"); log("typed=[\(fieldText())]"); submit()
    clear(); typeStr("Nir"); pills("learn_Nir")
    clear(); typeStr("Chetan's "); pills("learn_Chetans_")
    clear(); typeStr("Chetan's N"); pills("learn_Chetans_N")
    // 4. full sentence recall
    clear(); typeStr("my WhatsApp number is +84 900 000 000"); log("typed=[\(fieldText())]"); submit()
    clear(); typeStr("my WhatsApp"); pills("recall_my_WhatsApp")
    tapPhrase("my WhatsApp number")
    log("INSERTED=[\(fieldText())]")
    shot("d_recall_inserted")
    clear(); typeStr("Whats"); pills("word_Whats")
    clear(); typeStr("whatsapp "); pills("word_whatsapp_space")
    clear(); typeStr("Chetan's Nirun "); pills("word_after_Nirun")
    clear()
  }
  func test_ac() throws { try setupAndRun(mode: "ac") }
  func test_r7e() throws { try setupAndRun(mode: "learn") }
  func test_e2e() throws { try setupAndRun(mode: "e2e") }
  func test_e2efast() throws { try setupAndRun(mode: "e2efast") }
  func test_cap() throws { try setupAndRun(mode: "cap") }
  func test_search() throws { try setupAndRun(mode: "search") }
  func test_tail() throws { try setupAndRun(mode: "tail") }
  func test_dbg() throws { try setupAndRun(mode: "dbg") }
  func test_dbg2() throws { try setupAndRun(mode: "dbg2") }
  func test_dbg3() throws { try setupAndRun(mode: "dbg3") }
  func test_r7d() throws { try setupAndRun(mode: "main") }
  func test_r7d_persist() throws { try setupAndRun(mode: "persist") }
}
