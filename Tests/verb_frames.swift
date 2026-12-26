import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { print("\(ok ? "PASS" : "FAIL") \(name) \(detail)"); if !ok { failures += 1 } }
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("verbframes-\(UUID().uuidString).sqlite")
let store = PersonalHistoryStore(databaseURL: tmp)
for _ in 0..<50 { store.recordSentence("good morning sweetheart") }
for _ in 0..<20 { store.recordSentence("I will send it tomorrow") }
for _ in 0..<10 { store.recordSentence("I am waiting for people to pay me") }
store.flush()
func firstWord(_ prefix: String, _ ctx: String) -> String { store.prefixMatches(prefix: prefix, previousWord: ctx.split(separator: " ").last.map(String.init), limit: 5, contextBefore: ctx).first ?? "" }
check("waiting-people-to", firstWord("", "I am waiting for people") == "to")
check("waiting-people-t-to", firstWord("t", "I am waiting for people") == "to")
check("the-pay-me", firstWord("", "I am waiting for people the pay") == "me")
check("pay-me-s-some", firstWord("s", "I am waiting for people to pay me") == "some")
check("the-pay-me-s-some", firstWord("s", "I am waiting for people the pay me") == "some")
let phrases = store.sentenceMatches(startingWith: "I am waiting for people ", conversationContext: "", limit: 5)
print("top5 waiting: \(phrases)")
check("waiting-phrase-top", phrases.first == "to pay me", "\(phrases)")
check("sweetheart-not-top", phrases.first != "good morning sweetheart")
let iam = store.sentenceMatches(startingWith: "I am ", conversationContext: "", limit: 5)
print("top5 I am: \(iam)")
check("i-am-not-morning", iam.first != "in the morning", "\(iam)")
let repair = store.sentenceMatches(startingWith: "I am waiting for people the pay ", conversationContext: "", limit: 5)
check("repair-phrase", repair.first == "to pay me", "\(repair)")
check("repair-supported", PersonalHistoryStore.isVerbFrameRepair(typed: "I am waiting for people the pay ", selected: "to pay me"))
let someMoney = store.sentenceMatches(startingWith: "I am waiting for people to pay me s", conversationContext: "", limit: 5)
check("some-money-phrase", someMoney.first == "some money", "\(someMoney)")
let hardship = store.sentenceMatches(startingWith: "", conversationContext: "I do not have any money", limit: 5)
print("top5 hardship: \(hardship)")
check("hardship-reply", hardship.contains("I understand") || hardship.contains("Please wait a little"), "\(hardship)")
let common = store.sentenceMatches(startingWith: "I will send it ", conversationContext: "", limit: 5)
check("common-or-personal-tomorrow", common.first == "tomorrow", "\(common)")
let fresh = PersonalHistoryStore(databaseURL: FileManager.default.temporaryDirectory.appendingPathComponent("vf-fresh-\(UUID().uuidString).sqlite"))
let fallback = fresh.sentenceMatches(startingWith: "I will send it ", conversationContext: "", limit: 5)
check("common-fallback", fallback.first == "tomorrow", "\(fallback)")
check("contextual-to", PersonalHistoryStore.contextualNextWords(for: "I am waiting for people").first == "to")
if failures > 0 { print("FAILURES \(failures)"); exit(1) }
print("VERB_FRAMES_OK")
