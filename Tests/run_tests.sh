#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0

pass() { echo "  [PASS] $1"; PASS=$((PASS + 1)); }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

echo "=== 1. Shared Swift Engine Tests (macOS + iOS) ==="
TMP_BIN="$(mktemp /tmp/aikeyboard_test.XXXXXX)"
TMP_SWIFT="$TMP_BIN.swift"

cat > "$TMP_SWIFT" <<'SWIFT'
import Foundation
import Cocoa
import NaturalLanguage

func runPredict(sentence: String, prefix: String, prevWord: String?) -> [String] {
    var results: [String] = []
    var done = false
    PredictorEngine.shared.predictSentences(
        sentence: sentence,
        previousContext: "",
        prefix: prefix,
        previousWord: prevWord
    ) { res in
        results = res
        done = true
    }
    let deadline = Date().addingTimeInterval(2.0)
    while !done && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return results
}

func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "PASS" : "FAIL")|\(name)|\(detail)")
}

@main
struct TestRunner {
    static func main() {
        let r1 = runPredict(sentence: "clear", prefix: "clear", prevWord: nil)
        check("Exact word priority (clear)", r1.first?.lowercased() == "clear", "got: \(r1.prefix(4))")

        let r2 = runPredict(sentence: "you haven't re", prefix: "re", prevWord: "haven't")
        let topWord = r2.first?.lowercased() ?? ""
        let singleWords = r2.filter { !$0.contains(" ") }.map { $0.lowercased() }
        let grammarOk = (topWord.hasSuffix("ed") || topWord == "read") && !singleWords.prefix(3).contains("reply")
        check("Grammar ranking (you haven't re -> past participle)", grammarOk, "got: \(r2.prefix(5))")

        let r3 = runPredict(sentence: "speling", prefix: "speling", prevWord: nil)
        check("Typo correction (speling -> spelling)", r3.contains { $0.lowercased() == "spelling" }, "got: \(r3.prefix(5))")

        let rOf = runPredict(sentence: "of ", prefix: "", prevWord: "of")
        check("Next-word guess (of  -> course)", rOf.contains { $0.lowercased() == "course" || $0.lowercased() == "of course" }, "got: \(rOf.prefix(5))")

        let rGm = PersonalHistoryStore.shared.sentenceMatches(startingWith: "", conversationContext: "Visible: Good morning!", limit: 4)
        check("Reciprocal greeting (Good morning)", rGm.first == "Good morning!", "got: \(rGm.prefix(3))")

        let rWhat = PersonalHistoryStore.shared.sentenceMatches(startingWith: "what", conversationContext: "", limit: 6)
        check("Starter phrase (what -> what is this?)", rWhat.contains { $0.lowercased().contains("what is this") || $0.lowercased().contains("is this?") }, "got: \(rWhat.prefix(5))")

        let rWhereDid = PersonalHistoryStore.shared.sentenceMatches(startingWith: "Where did you ", conversationContext: "", limit: 6)
        check("Simple question (Where did you -> go?)", rWhereDid.first == "go?" && rWhereDid.contains("disappear?"), "got: \(rWhereDid.prefix(5))")

        let rWhereStart = PersonalHistoryStore.shared.sentenceMatches(startingWith: "where", conversationContext: "", limit: 6)
        check("Where starter (where -> did you go?)", rWhereStart.contains { $0.lowercased().contains("did you go?") } && rWhereStart.contains { $0.lowercased().contains("did you disappear?") }, "got: \(rWhereStart.prefix(5))")

        let rWhereWord = runPredict(sentence: "Where did you ", prefix: "", prevWord: "you")
        check("Next word (Where did you -> go)", rWhereWord.contains { $0.lowercased() == "go" }, "got: \(rWhereWord.prefix(5))")

        let r4 = PersonalHistoryStore.shared.sentenceMatches(startingWith: "", conversationContext: "", limit: 4)
        check("Empty-field sentence memory", !r4.isEmpty, "got: \(r4.prefix(3))")

        // --- Autocorrect on commit (item 2) and general typo correction (item 3), on a throwaway DB ---
        let tmpDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aik_test_\(UUID().uuidString).sqlite")
        let t = PersonalHistoryStore(databaseURL: tmpDB)
        defer {
            try? FileManager.default.removeItem(at: tmpDB)
            if let domain = Bundle.main.bundleIdentifier ?? Optional(ProcessInfo.processInfo.processName) {
                UserDefaults.standard.removePersistentDomain(forName: domain)
            }
        }
        check("Autocorrect on commit (becasue -> because)", t.autocorrection(for: "becasue") == "because", "got: \(t.autocorrection(for: "becasue") ?? "nil")")
        check("Autocorrect leaves valid word (hello)", t.autocorrection(for: "hello") == nil, "got: \(t.autocorrection(for: "hello") ?? "nil")")
        let typos: [String: String] = [
            "acheive": "achieve", "calender": "calendar", "wierd": "weird", "neccessary": "necessary",
            "goverment": "government", "enviroment": "environment", "tounge": "tongue", "truely": "truly",
            "finaly": "finally", "adn": "and", "waht": "what", "jsut": "just", "knwo": "know",
            "becasue": "because", "thier": "their", "accomodate": "accommodate", "occassion": "occasion"
        ]
        let wrong = typos.filter { t.autocorrection(for: $0.key) != $0.value }.map { "\($0.key)->\(t.autocorrection(for: $0.key) ?? "nil")" }
        check("General typo correction (\(typos.count - wrong.count)/\(typos.count))", wrong.isEmpty, wrong.isEmpty ? "all corrected" : "wrong: \(wrong)")
        let valid = ["the", "hello", "keyboard", "lol", "kya", "realise", "colour", "danny", "danang", "quite", "quiet", "than", "then", "gradle", "is", "me"]
        let changed = valid.filter { t.autocorrection(for: $0) != nil }
        check("Valid words untouched", changed.isEmpty, changed.isEmpty ? "\(valid.count) words" : "changed: \(changed)")
        let partial = ["hel", "pro", "tom", "beau", "comf"].filter { t.typoCorrection(for: $0, isPartial: true) != nil }
        check("Half-typed words not corrected", partial.isEmpty, "changed: \(partial)")
        check("Undo makes word stick (tounge kept after reject)", { t.rejectAutocorrection(original: "tounge"); return t.autocorrection(for: "tounge") == nil }(), "got: \(t.autocorrection(for: "tounge") ?? "nil")")

        // --- Personal-history leaks (item 5) ---
        for _ in 0..<4 { t.recordWord("vietnam", previousWord: "in") }
        t.recordSentence("come visit me in Vietnam")
        t.recordWord("th at", previousWord: "")
        t.recordWord("th", previousWord: "")
        let live = t.prefixMatches(prefix: "", previousWord: "in", limit: 6, contextBefore: "I live in ").map { $0.lowercased() }
        let there = t.prefixMatches(prefix: "", previousWord: "in", limit: 6, contextBefore: "I'll be there in ").map { $0.lowercased() }
        check("No personal leak (I live in / I'll be there in)", !live.contains("vietnam") && !there.contains("vietnam"), "live: \(live.prefix(4)) there: \(there.prefix(4))")
        let thFrag = t.prefixMatches(prefix: "th", previousWord: nil, limit: 8).map { $0.lowercased() }
        check("No junk fragments (th, th at)", !thFrag.contains("th") && !thFrag.contains { $0.contains(" ") }, "got: \(thFrag)")
        let sharedLive = runPredict(sentence: "I live in ", prefix: "", prevWord: "in").filter { !$0.contains(" ") }.map { $0.lowercased() }
        check("No word-row leak from real history (I live in)", !sharedLive.contains { $0.contains("vietnam") }, "got: \(sharedLive.prefix(5))")
        let seeYou = PersonalHistoryStore.shared.sentenceMatches(startingWith: "see you ", conversationContext: "", limit: 6).map { $0.lowercased() }
        check("Phrase relevance (see you -> no 'are free')", !seeYou.contains { $0.hasPrefix("are free") }, "got: \(seeYou.prefix(4))")
    }
}
SWIFT

SDK_PATH="$(xcrun --show-sdk-path)"
LLAMA_FLAGS=()
MACOS_SLICE="$(find "$ROOT/Deps/llama.xcframework" -maxdepth 2 -type d -name "macos*" 2>/dev/null | head -n 1 || true)"
if [[ -n "$MACOS_SLICE" && -d "$MACOS_SLICE/llama.framework" ]]; then
  LLAMA_FLAGS=(-F "$MACOS_SLICE" -framework llama -framework Metal -framework Accelerate -lc++ -Xlinker -rpath -Xlinker "$MACOS_SLICE")
fi

if swiftc -sdk "$SDK_PATH" -target arm64-apple-macos13.0 \
  -framework Cocoa -framework NaturalLanguage -lsqlite3 \
  ${LLAMA_FLAGS[@]+"${LLAMA_FLAGS[@]}"} \
  "$ROOT/Sources/PersonalHistoryStore.swift" \
  "$ROOT/Sources/WindowContextReader.swift" \
  "$ROOT/Sources/PredictorEngine.swift" "$ROOT/Sources/SentenceCapitalization.swift" \
  "$TMP_SWIFT" -o "$TMP_BIN"; then
  export AIKEYBOARD_RESOURCES_DIR="$ROOT/Sources/Resources"
  while IFS='|' read -r status name detail; do
    if [[ "$status" == "PASS" ]]; then
      pass "$name ($detail)"
    else
      fail "$name ($detail)"
    fi
  done < <("$TMP_BIN")
else
  fail "Swift test harness failed to compile"
fi
defaults delete "$(basename "$TMP_BIN")" >/dev/null 2>&1 || true
rm -f "$TMP_BIN" "$TMP_SWIFT"

echo ""
echo "=== 2. macOS Input Method Bundle Check ==="
APP_PATH="$HOME/Library/Input Methods/TemkarKeys.app"
if [[ -d "$APP_PATH" ]] && codesign --verify --deep --strict "$APP_PATH" 2>/dev/null; then
  pass "TemkarKeys.app installed and codesigned at $APP_PATH"
else
  fail "TemkarKeys.app missing or invalid signature at $APP_PATH"
fi

echo ""
echo "=== 3. iOS Check ==="
if xcodebuild -version >/dev/null 2>&1; then
  if xcodebuild -project "$ROOT/iOS/AIKeyboardiOS.xcodeproj" -scheme AIKeyboardiOS -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO >/dev/null 2>&1; then
    pass "iOS Xcode build succeeded"
  else
    fail "iOS Xcode build failed"
  fi
else
  echo "  [SKIP] Xcode not installed (shared Swift engine tested above)"
fi

echo ""
echo "=== 4. Android Check ==="
if [[ -x "$ROOT/Android/gradlew" ]]; then
  if (cd "$ROOT/Android" && ./gradlew testDebugUnitTest assembleDebug --quiet); then
    pass "Android unit tests + debug APK build succeeded"
  else
    fail "Android Gradle build/tests failed"
  fi
  if command -v adb >/dev/null 2>&1 && adb get-state >/dev/null 2>&1; then
    adb install -r "$ROOT/Android/app/build/outputs/apk/debug/app-debug.apk" >/dev/null && pass "Installed APK to connected Android phone" || fail "adb install failed"
  else
    echo "  [SKIP] No Android phone connected over adb"
  fi
else
  echo "  [SKIP] Android gradlew not found"
fi

echo ""
echo "=== 5. Windows Check ==="
DOTNET_BIN="$(command -v dotnet || true)"
if [[ -z "$DOTNET_BIN" && -x "/usr/local/share/dotnet/dotnet" ]]; then
  DOTNET_BIN="/usr/local/share/dotnet/dotnet"
fi
if [[ -n "$DOTNET_BIN" ]]; then
  if "$DOTNET_BIN" build "$ROOT/Windows/AIKeyboard.sln" -c Release -p:EnableWindowsTargeting=true --nologo -v quiet >/dev/null 2>&1; then
    pass "Windows .NET build succeeded"
  else
    fail "Windows .NET build failed"
  fi
else
  echo "  [SKIP] dotnet SDK not installed"
fi

echo ""
echo "=== 6. Mac IME autocorrect safety (mock client) + caret geometry build ==="
if command -v swiftc >/dev/null 2>&1; then
  MOCK_BIN="$(mktemp -d)/mocktest"
  if swiftc -O -parse-as-library -framework Cocoa -framework InputMethodKit -lsqlite3 \
      "$ROOT/Sources/PersonalHistoryStore.swift" "$ROOT/Sources/WindowContextReader.swift" \
      "$ROOT/Sources/PredictorEngine.swift" "$ROOT/Sources/SentenceCapitalization.swift" "$ROOT/Sources/CandidateAcceptance.swift" "$ROOT/Sources/CloudAISettings.swift" "$ROOT/Sources/CaretGeometry.swift" \
      "$ROOT/Sources/CandidatePanel.swift" "$ROOT/Sources/AIKeyboardController.swift" \
      "$ROOT/Tests/MacAutocorrectMock.swift" -o "$MOCK_BIN" >/dev/null 2>&1; then
    MOCK_OUT="$("$MOCK_BIN" 2>&1)"
    while IFS= read -r line; do
      case "$line" in
        PASS*) pass "${line#PASS }" ;;
        FAIL*) fail "${line#FAIL }" ;;
      esac
    done <<< "$MOCK_OUT"
  else
    fail "Mac mock autocorrect test failed to compile"
  fi
else
  echo "  [SKIP] swiftc not available"
fi

echo ""
echo "=== 7. Windows Core behaviour (console harness) ==="
if [[ -n "$DOTNET_BIN" ]]; then
  WIN_OUT="$(cd "$ROOT/Tests/WindowsHarness" && DOTNET_ROLL_FORWARD=Major "$DOTNET_BIN" run -c Release 2>&1)"
  while IFS= read -r line; do
    case "$line" in
      PASS\|*) pass "Windows: $(echo "$line" | cut -d'|' -f2)" ;;
      FAIL\|*) fail "Windows: $(echo "$line" | cut -d'|' -f2-)" ;;
    esac
  done <<< "$WIN_OUT"
else
  echo "  [SKIP] dotnet SDK not installed"
fi

echo ""
echo "Summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
