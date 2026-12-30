import Foundation
// Synthetic v1.80 cases: exact Mac screenshot, punctuation, panel, refresh gate.
var failures = 0
func check(_ name: String, _ cond: Bool) { if !cond { failures += 1; print("FAIL", name) } }
let typed = "Yes, do it ma"
for bad in ["prices","problem","price","properties","prudential","make","market"] {
    check("reject \(bad)", !SentenceGate.wordOK(typed: typed, prefix: "ma", candidate: bad))
}
check("allow manually", SentenceGate.wordOK(typed: typed, prefix: "ma", candidate: "manually"))
check("reject unrelated phrase", !SentenceGate.phraseOK(typed: typed, prefix: "ma", phrase: "I will send it tomorrow"))
check("reject fragment phrase", !SentenceGate.phraseOK(typed: typed, prefix: "ma", phrase: "problem to this"))
check("allow continuation phrase", SentenceGate.phraseOK(typed: typed, prefix: "ma", phrase: "manually please"))
check("empty typed reply phrase", SentenceGate.phraseOK(typed: "", prefix: "", phrase: "I will send it tomorrow"))
// No trailing space after punctuation (CandidateAcceptance)
for p in ["Great!","Really?","Done.","Yes,","Wait;","Note:"] {
    check("no tail after \(p)", SentenceGate.trailingSpace(after: p) == "")
}
check("word gets one space", SentenceGate.trailingSpace(after: "hello") == " ")
if failures > 0 { print("sentence_gate: \(failures) failures"); exit(1) }
print("sentence_gate: PASS")
