import Foundation
var fails = 0
func apply(_ doc: String, selected: String, sentence: String, word: String, after: String = "") -> String {
  let p = CandidateAcceptance.plan(selected: selected, sentence: sentence, wordPrefix: word, nextIsSpace: after.first?.isWhitespace == true)
  var d = doc
  if p.replaceUTF16 > 0 { d = String(d.dropLast(p.replaceUTF16)) }
  return d + p.insert + after
}
func check(_ n: String, _ got: String, _ want: String) { let ok = got == want; if !ok { fails += 1 }; print((ok ? "PASS " : "FAIL ") + n + " :: [" + got + "]") }
if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "stdin" {
  while let l = readLine() { let f = l.components(separatedBy: "\t"); if f.count == 3 { print(apply(f[0], selected: f[2], sentence: f[0], word: f[1])) } }
  exit(0)
}
check("tab word", apply("to do it qui", selected: "quickly", sentence: "to do it qui", word: "qui"), "to do it quickly ")
check("tab typo", apply("quicly", selected: "quickly", sentence: "quicly", word: "quicly"), "quickly ")
check("after space", apply("I live in ", selected: "the", sentence: "I live in ", word: ""), "I live in the ")
check("phrase mid-word", apply("to do it qui", selected: "quickly the", sentence: "to do it qui", word: "qui"), "to do it quickly the ")
check("recall", apply("my WhatsApp", selected: "my WhatsApp number is +84 900 000 000", sentence: "my WhatsApp", word: "WhatsApp"), "my WhatsApp number is +84 900 000 000 ")
check("selected ends with space", apply("to do it qui", selected: "quickly ", sentence: "to do it qui", word: "qui"), "to do it quickly ")
check("next char is space", apply("to do it qui", selected: "quickly", sentence: "to do it qui", word: "qui", after: " now"), "to do it quickly  now".replacingOccurrences(of: "  ", with: " "))
check("empty doc", apply("", selected: "I", sentence: "", word: ""), "I ")
check("exact typed word", apply("the", selected: "the", sentence: "the", word: "the"), "the ")
print("ACCEPT-SUMMARY fails=\(fails)")
exit(fails == 0 ? 0 : 1)

