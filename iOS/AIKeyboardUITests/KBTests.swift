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
    // 1.9: turn on "Allow Full Access" for TemkarKey in the SIMULATOR's Settings (the clipboard reply path needs it,
    // same as on his iPhone). Only touches the simulator under test.
    do {
      let st = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
      st.launch(); sleep(2)
      func tapCell(_ label: String) -> Bool {
        let c = st.staticTexts[label].firstMatch
        if !c.waitForExistence(timeout: 4) { st.swipeUp(); usleep(500_000) }
        if c.exists { c.tap(); sleep(1); return true }
        return false
      }
      var path = [String]()
      for l in ["General", "Keyboard", "Keyboards"] { if tapCell(l) { path.append(l) } }
      sleep(1)
      let labels = st.staticTexts.allElementsBoundByIndex.prefix(40).map { $0.label }.filter { !$0.isEmpty }
      let cells = st.cells.allElementsBoundByIndex.prefix(30).map { $0.label }.filter { !$0.isEmpty }
      log("INFO sim-keyboards-page staticTexts=\(labels) cells=\(cells)")
      var kb = st.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'TemkarKey' OR label CONTAINS[c] 'AIKeyboard'")).firstMatch
      if !kb.waitForExistence(timeout: 3) { st.swipeUp(); usleep(500_000) }
      if kb.exists { kb.tap(); sleep(1); path.append(kb.label) }
      else {
        let c = st.cells.matching(NSPredicate(format: "label CONTAINS[c] 'TemkarKey' OR label CONTAINS[c] 'AIKeyboard'")).firstMatch
        if c.exists { c.tap(); sleep(1); path.append("cell:" + c.label) }
      }
      let sw = st.switches.matching(NSPredicate(format: "label CONTAINS[c] 'Full Access'")).firstMatch
      var state = "no-switch"
      if sw.waitForExistence(timeout: 3) {
        state = "\(sw.value ?? "")"
        if state == "0" {
          sw.tap(); sleep(1)
          let allow = st.alerts.buttons["Allow"].firstMatch
          if allow.waitForExistence(timeout: 3) { allow.tap(); sleep(1) }
          state = "\(sw.value ?? "") (toggled)"
        }
      }
      log("INFO sim-full-access path=\(path) switch=\(state)")
      st.terminate()
    }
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
        let re = try! NSRegularExpression(pattern: "Button, .*?\\{\\{" + num + ", " + num + "\\}, \\{" + num + ", " + num + "\\}\\}.*?label: '(.*?)'(?:, |$)")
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
          // Keys are lowercase ids. For an uppercase char: turn shift ON only when it is off.
          // Tapping ⇧ while auto-cap is already on would turn it OFF and type a lowercase letter (broke Yest).
          var k: XCUIElement
          if ch.isUppercase {
            // Auto-cap at field start / after .?! — tapping ⇧ would turn it OFF (Yest bug).
            let t = fieldText()
            let autoOn = t.isEmpty || t.hasSuffix(". ") || t.hasSuffix("! ") || t.hasSuffix("? ") || t.hasSuffix("\n") || t.hasSuffix(".\n")
            let sh = btn("⇧")
            if !autoOn, sh.exists, !sh.isSelected { sh.tap() }
            k = key(String(ch).lowercased())
          } else {
            k = key(id)
            if !k.exists { k = key(id.lowercased()) }
          }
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
      check("empty-starters-after-learning", ["I", "Hi", "The"].contains(r.words.first ?? "") && !r.words.prefix(3).contains { $0.lowercased().hasPrefix("jordan") }, "words=\(r.words) phrases=\(r.phrases)")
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
      pills("persist_Map"); typeStr("Map"); pills("persist_typed_Map")
      clear(); typeStr("Jordan's "); pills("persist_Jordans_")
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
        let typedL = typed.lowercased()
        let dupes = ws.count != Set(ws).count
        // 1.9 literal-first: typed fragment may be slot 0 only; must not repeat in completions
        let frag = ws.dropFirst().contains(typedL) && !["the","a","to","it","i"].contains(typedL)
        let rest = r.words.enumerated().compactMap { $0.offset == 0 && $0.element.lowercased() == typedL ? nil : $0.element }
        let bad = (rest + r.phrases).contains { $0.lowercased().contains("quicly") || ($0.lowercased().split(separator: " ").contains("qui") && typedL == "qui") }
        return (!dupes && !frag && !bad && !ws.isEmpty, "dupes=\(dupes) fragmentEchoed=\(frag) misspelled=\(bad)")
      }
      let stamp = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
      check("container-app-version", appVerLabel.hasPrefix("TemkarKey v1."), appVerLabel)
      clear(); usleep(2_500_000)
      var r = rows()
      check("empty-never-empty", !r.words.isEmpty, "words=\(r.words) phrases=\(r.phrases)")
      let rEmpty = r
      // 1.8: clean history (before anything is learned): "qui" leads with quite, like Mac and Android.
      clear(); typeStr("to do it qui"); usleep(2_500_000); r = rows()
      let quiTop = r.words.first(where: { ["quite", "quiet"].contains($0.lowercased()) })?.lowercased() ?? ""
      check("v18-qui-default-clean", quiTop == "quite", "words=\(r.words)")
      check("keyboard-version-pill", (rEmpty.words + rEmpty.phrases).contains { $0.hasPrefix("ⓘ TemkarKey v1.") }, "phrases=\(rEmpty.phrases)")
      if !fast {

      // 1.8: literal typed text first + Yesterday / Yesterday's + chevron (screenshot parity).
      clear(); usleep(1_200_000)   // let auto-cap re-enable after deletes
      typeStr("Yest"); usleep(2_500_000); r = rows()
      let y0 = r.words.first ?? ""
      check("v18-yest-literal", y0 == "Yest", "words=\(r.words) field=[\(fieldText())]")
      check("v18-yest-yesterday", r.words.contains(where: { $0 == "Yesterday" }), "words=\(r.words)")
      let hasPoss = r.words.contains(where: { $0.contains("Yesterday'") || $0.contains("Yesterday’") })
        || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Yesterday'")).count > 0
        || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Yesterday’")).count > 0
      check("v18-yest-possessive", hasPoss, "words=\(r.words)")
      let chev = app.buttons["word-chevron"]
      if chev.exists {
        chev.tap(); usleep(800_000); r = rows()
        check("v18-yest-chevron", r.words.count > 4, "after expand words=\(r.words)")
      } else {
        // 1.9: more completions exist (Yeah ...), so the chevron must be shown, as in his screenshot.
        check("v18-yest-chevron", false, "no chevron; words=\(r.words)")
      }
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
      clear(); typeStr("Jordan's Maple condo"); check("typed-learn-sentence", fieldText().lowercased() == "jordan's maple condo", "field=[\(fieldText())]"); submit()
      clear(); typeStr("Map"); usleep(2_500_000); r = rows()
      check("learn-Map", r.words.prefix(4).contains("Maple"), "words=\(r.words)")
      clear(); typeStr("Jordan's "); usleep(2_500_000); r = rows()
      check("learn-Jordans-space", r.words.contains("Maple") || r.phrases.contains { $0.hasPrefix("Maple") }, "words=\(r.words) phrases=\(r.phrases)")
      clear(); typeStr("my WhatsApp number is +84 900 000 000"); check("typed-recall-sentence", fieldText().lowercased() == "my whatsapp number is +84 900 000 000", "field=[\(fieldText())]"); submit()
      clear(); typeStr("my WhatsApp"); usleep(2_500_000); r = rows()
      check("recall-pill-shown", r.phrases.contains { $0.lowercased().hasPrefix("my whatsapp number is +84 900 000 000") } || r.words.contains { $0.lowercased().hasPrefix("my whatsapp number") }, "words=\(r.words) phrases=\(r.phrases)")
      let pb = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "my WhatsApp number")).firstMatch
      log("PRE-TAP field=[\(fieldText())] pillExists=\(pb.exists)")
      if pb.exists { pb.tap(); usleep(900_000) }
      let ins = fieldText()
      check("recall-inserted", ins.lowercased().trimmingCharacters(in: .whitespaces) == "my whatsapp number is +84 900 000 000" && ins.hasSuffix(" ") && !ins.hasSuffix("  "), "field=[\(ins)]")
      // R9: phrases built from the word pills; check the visible pills and the inserted text
      for (t, frag) in [("quic", "quic"), ("tha", "tha"), ("beca", "beca"), ("Map", "Map"), ("my Whats", "Whats")] {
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
      // 1.9 auto-capitalization matrix (all typed lowercase; the keyboard must capitalize).
      do {
        func ac(_ name: String, _ ok: Bool) { check("v19-autocap-" + name, ok, "field=[\(fieldText())]") }
        clear(); usleep(800_000); typeStr("hello"); usleep(500_000); ac("field-start", fieldText() == "Hello")
        clear(); usleep(800_000); typeStr("ok. yes"); usleep(500_000); ac("after-period", fieldText() == "Ok. Yes")
        clear(); usleep(800_000); typeStr("ok! yes"); usleep(500_000); ac("after-bang", fieldText() == "Ok! Yes")
        clear(); usleep(800_000); typeStr("ok? yes"); usleep(500_000); ac("after-question", fieldText() == "Ok? Yes")
        // Deletes back to a sentence start: "Ok. Th" -> delete "Th" -> next letter capital again.
        clear(); usleep(800_000); typeStr("ok. th"); usleep(400_000)
        for _ in 0..<2 { btn("⌫").tap(); usleep(300_000) }
        usleep(500_000); typeStr("so"); usleep(500_000); ac("after-delete-to-sentence-start", fieldText() == "Ok. So")
        // Delete everything back to an empty field.
        clear(); usleep(800_000); typeStr("ab"); for _ in 0..<2 { btn("⌫").tap(); usleep(300_000) }
        usleep(500_000); typeStr("yes"); usleep(500_000); ac("after-delete-to-empty", fieldText() == "Yes")
        // Accepting a word suggestion at a sentence start is capitalized; after it, a sentence end + next word capital.
        clear(); usleep(800_000); typeStr("ok. qui"); usleep(2_500_000)
        let quite = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "quite")).firstMatch
        if quite.exists { quite.tap(); usleep(800_000) }
        ac("accept-at-sentence-start", fieldText() == "Ok. Quite ")
        typeStr(". no"); usleep(500_000)
        ac("after-accepted-word-sentence-end", fieldText().hasSuffix("Quite. No"))
      }
      // Host field reporting autocapitalizationType = none (Notes/Messages-like UITextView): still capitalize,
      // including after a newline.
      do {
        let nc = app.textViews["noCapField"]
        if !nc.exists { app.swipeUp(); usleep(500_000) }
        if nc.exists {
          nc.tap(); sleep(1)
          let hasKB = btn("q").exists
          func ncText() -> String { (nc.value as? String) ?? "" }
          if hasKB {
            typeStr("hello. ok"); usleep(500_000)
            check("v19-autocap-none-field", ncText() == "Hello. Ok", "noCap=[\(ncText())]")
            let r = btn("return"); if r.exists { r.tap(); usleep(600_000) }
            typeStr("yes"); usleep(500_000)
            check("v19-autocap-newline", ncText() == "Hello. Ok\nYes", "noCap=[\(ncText().replacingOccurrences(of: "\n", with: "\\n"))]")
            for _ in 0..<20 { let d = btn("⌫"); if d.exists { d.tap() } }
          } else { check("v19-autocap-none-field", false, "no keyboard in noCapField") }
        }
        // Return to the main test field: relaunching the container app is reliable (a swipe left the
        // field off-screen in 2351 and aborted the rest of the suite).
        app.terminate(); app.launch(); sleep(2); app.swipeUp()
        if !tf.waitForExistence(timeout: 8) { app.swipeUp(); usleep(500_000) }
        if tf.exists { tf.tap(); sleep(2) }
        for _ in 0..<4 { if btn("q").exists { break }; let g = app.buttons["Next keyboard"]; if g.exists { g.tap(); sleep(2) } else { break } }
        log("INFO after noCapField back on main field=\(tf.exists) keyboard=\(btn("q").exists)")
      }
      clear(); usleep(800_000); typeStr("qui"); usleep(2_500_000); r = rows()
      let wordPills = r.words.filter { !$0.hasPrefix("expand") && !$0.hasPrefix("collapse") }
      check("r11-pills-capitalized-at-start", !wordPills.isEmpty && wordPills.allSatisfy { $0.first?.isUppercase == true }, "words=\(r.words) phrases=\(r.phrases)")
      // R8: plausible next word after an unknown word, never empty
      for (t, ok) in [("it was quiet ", ["and", "enough", "for", "the", "to", "now"]), ("the colour ", ["and", "is", "of", "was", "for"])] {
        clear(); typeStr(t); usleep(2_500_000); r = rows()
        check("nextword-\(t)", !r.words.isEmpty && ok.contains(r.words.first!.lowercased()), "words=\(r.words) phrases=\(r.phrases)")
      }
      // R8: an accepted generated phrase must not come back as his own sentence
      clear(); typeStr("so it was qui"); usleep(2_500_000); r = rows()
      var gp = r.phrases.first(where: { $0.contains(" ") && !$0.hasPrefix("ⓘ") })
      // 1.10: if mid-word produced no phrase pill, finish the word and try after a space (still tests learn-nothing-from-accepted).
      if gp == nil {
        if let w = r.words.first(where: { $0.lowercased().hasPrefix("qui") && $0.lowercased() != "qui" }) {
          app.buttons.matching(NSPredicate(format: "label == %@", w)).firstMatch.tap(); usleep(900_000)
        } else { typeStr("te"); usleep(900_000) }
        typeStr(" "); usleep(2_500_000); r = rows()
        gp = r.phrases.first(where: { $0.contains(" ") && !$0.hasPrefix("ⓘ") })
      }
      if let gp {
        app.buttons.matching(NSPredicate(format: "label == %@", gp)).firstMatch.tap(); usleep(900_000)
        let accepted = fieldText().trimmingCharacters(in: .whitespaces)
        submit()
        clear(); typeStr("so it was"); usleep(2_500_000); r = rows()
        let back = r.phrases.contains { $0.lowercased().hasPrefix(accepted.lowercased()) } || r.words.contains { $0.lowercased() == accepted.lowercased() }
        check("generated-not-learned", !back, "accepted=[\(accepted)] words=\(r.words) phrases=\(r.phrases)")
      } else { check("generated-not-learned", false, "no phrase pill after qui/quite fallback words=\(r.words) phrases=\(r.phrases)") }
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
      check("empty-starters-after-learning", ["I", "Hi", "The"].contains(r.words.first ?? "") && !r.words.prefix(3).contains { $0.lowercased().hasPrefix("jordan") }, "words=\(r.words) phrases=\(r.phrases)")
      // 1.8: iPhone reply context = text he copied (Full Access). Copy the other person's message, reopen the
      // keyboard (viewDidAppear reads a changed clipboard) or tap the paste button, then the phrases must answer it.
      do {
        UIPasteboard.general.string = "Can you send me the APK tonight?"
        usleep(500_000)
        // Prefer stable id; SF Symbol name is not the accessibility label on image-only buttons.
        var paste = app.buttons["paste-context"]
        if !paste.exists { paste = app.buttons["paste"] }
        if !paste.exists {
          paste = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@", "clipboard", "clipboard")).firstMatch
        }
        log("INFO reply-clipboard pasteButton exists=\(paste.exists)")
        if paste.exists { paste.tap(); usleep(1_500_000); let mid = rows(); log("INFO reply-clipboard after paste tap phrases=\(mid.phrases)") }
        let afterTap = rows().phrases.map { $0.lowercased() }
        clear(); usleep(2_500_000); r = rows()
        let ph = r.phrases.map { $0.lowercased() }
        if afterTap.contains(where: { $0.contains("full access") }) || ph.contains(where: { $0.contains("full access") }) {
          check("reply-clipboard-apk", false, "SIM LIMITATION: keyboard has no Full Access after Settings toggle; clipboard not readable; phrases=\(r.phrases)")
        } else {
          check("reply-clipboard-apk", ph.contains(where: { $0.contains("apk") && $0.contains("send") }), "phrases=\(r.phrases)")
        }
        UIPasteboard.general.string = ""
      }
      clear()

      // ---- 1.10: brand casing + confirmation continuations ----
      clear(); typeStr("iph"); usleep(2_500_000); r = rows()
      let iphWords = r.words.map { $0.lowercased() }
      check("v110-brand-iph-suggests-iphone", iphWords.contains("iphone") || r.words.contains("iPhone"), "words=\(r.words)")
      clear(); typeStr("iphone"); usleep(2_500_000); r = rows()
      check("v110-brand-iphone-cased", r.words.contains("iPhone") || r.words.contains(where: { $0 == "iPhone" }), "words=\(r.words)")
      clear(); typeStr("my iphone"); usleep(900_000); typeStr(" "); usleep(1_500_000)
      check("v110-brand-ac-iphone", fieldText().lowercased().contains("iphone") && fieldText().contains("iPhone"), "field=[\(fieldText())]")
      clear(); typeStr("Yes, correct,"); usleep(2_500_000); r = rows()
      let confPh = r.phrases.map { $0.lowercased() }
      check("v110-confirm-correct", confPh.contains(where: { $0.contains("meant") || $0.contains("that's what") }), "phrases=\(r.phrases)")
      clear(); typeStr("Yes, exactly,"); usleep(2_500_000); r = rows()
      check("v110-confirm-exactly", r.phrases.map { $0.lowercased() }.contains(where: { $0.contains("meant") || $0.contains("that's") }), "phrases=\(r.phrases)")
      clear(); typeStr("That's what "); usleep(2_500_000); r = rows()
      check("v110-confirm-thats-what", r.phrases.map { $0.lowercased() }.contains(where: { $0.contains("meant") }) || r.words.map { $0.lowercased() }.contains("meant"), "words=\(r.words) phrases=\(r.phrases)")
      clear(); typeStr("Turn right "); usleep(2_500_000); r = rows()
      check("v110-confirm-neg-turn-right", !r.phrases.map { $0.lowercased() }.contains(where: { $0.contains("meant") }), "phrases=\(r.phrases)")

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
    // 3. learn once: Jordan's Maple condo
    clear(); typeStr("Jordan's Maple condo"); log("typed=[\(fieldText())]"); submit()
    clear(); typeStr("Map"); pills("learn_Map")
    clear(); typeStr("Jordan's "); pills("learn_Jordans_")
    clear(); typeStr("Jordan's M"); pills("learn_Jordans_M")
    // 4. full sentence recall
    clear(); typeStr("my WhatsApp number is +84 900 000 000"); log("typed=[\(fieldText())]"); submit()
    clear(); typeStr("my WhatsApp"); pills("recall_my_WhatsApp")
    tapPhrase("my WhatsApp number")
    log("INSERTED=[\(fieldText())]")
    shot("d_recall_inserted")
    clear(); typeStr("Whats"); pills("word_Whats")
    clear(); typeStr("whatsapp "); pills("word_whatsapp_space")
    clear(); typeStr("Jordan's Maple "); pills("word_after_Maple")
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
