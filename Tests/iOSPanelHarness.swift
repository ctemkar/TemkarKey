import Foundation

// 1.67 panel-level harness (iOS SUBSTITUTE, stated plainly): CI has no iOS
// simulator/device test target for the keyboard extension (iOS is compile-only
// in ci.yml), so KeyboardViewController/UIKit cannot run here. This drives the
// exact shared candidate-bar phrase-row code the controller calls
// (PersonalHistoryStore.phrasePromptSentences, same call site arguments) with
// synthetic keystroke sequences, plus a source guard that the controller still
// calls it with current typed text. This is NOT device/simulator tested.
@main
struct iOSPanelHarness {
    static var failures = 0
    static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        print("\(condition ? "PASS" : "FAIL") iOS panel (substitute, no simulator/device): \(name) \(detail)")
        if !condition { failures += 1 }
    }
    static func main() {
        let store = PersonalHistoryStore.shared
        func row(sentence: String, prefix: String) -> [String] {
            store.phrasePromptSentences(sentence: sentence, prefix: prefix, allowPersonal: true)
        }
        let empty = row(sentence: "", prefix: "")
        check("empty field shows top-5 phrase prompts", empty.count == 5, "\(empty)")
        var previous = empty
        for typed in ["T", "Th", "Tha", "Than", "Thank"] {
            let r = row(sentence: typed, prefix: typed)
            check("typing \(typed) filters phrase row", !r.isEmpty && r.allSatisfy { $0.lowercased().hasPrefix(typed.lowercased()) }, "\(r)")
            previous = r
        }
        check("Thank row differs from empty top-5", previous != empty)
        let mid = row(sentence: "Hi Thank", prefix: "Thank")
        check("mid-sentence continuation changes row", !mid.isEmpty && mid.allSatisfy { $0.lowercased().contains("thank") }, "\(mid)")
        let back = row(sentence: "Than", prefix: "Than")
        check("backspace updates row", back.allSatisfy { $0.lowercased().hasPrefix("than") }, "\(back)")
        check("backspace to empty restores top-5", row(sentence: "", prefix: "") == empty)
        let source = (try? String(contentsOfFile: "iOS/AIKeyboardExtension/KeyboardViewController.swift", encoding: .utf8)) ?? ""
        check("KeyboardViewController calls phrasePromptSentences with current typed text", source.contains("phrasePromptSentences(sentence: lastSentenceContext, prefix: lastWordPrefix"))
        let all = store.phrasePromptSentences(sentence: "", prefix: "", allowPersonal: false, limit: .max)
        let compact = store.phrasePromptSentences(sentence: "", prefix: "", allowPersonal: false)
        check("expanded synthetic candidates include the compact row in order", all.count > compact.count && Array(all.prefix(compact.count)) == compact)
        let selected = all[compact.count]
        let plan = CandidateAcceptance.phrasePlan(selected: selected, sentence: "", nextIsSpace: false)
        check("selecting a phrase beyond the row inserts the exact phrase", plan.replaceUTF16 == 0 && plan.insert == selected + " ")
        check("candidate menu and 44pt target are wired", source.contains("isPhraseListMode.toggle()") && source.contains("candidateMenuButton.widthAnchor.constraint(equalToConstant: 44)") && source.contains("phraseListButton.heightAnchor.constraint(equalToConstant: 44)"))
        check("list uses the full ranked candidate API and phrase tap", source.contains("allowPersonal: true, limit: .max)") && source.contains("rankedListSentences[sender.tag]") && source.contains("#selector(phraseTapped(_:))"))
        if failures > 0 { print("FAIL iOS panel harness substitute: \(failures) failure(s)"); exit(1) }
        print("PASS iOS panel harness substitute: all keystroke sequences (no simulator/device)")
    }
}
