#!/bin/bash
# CI-safe subset of Tests/run_tests.sh: sections 1 (core logic) and 6
# (Mac autocorrect mock) only. The full suite also checks the installed
# bundle, iOS, Android, and Windows, which need a local machine/device.
# Keep the swiftc invocations in sync with run_tests.sh sections 1 and 6.
set -euo pipefail
cd "$(dirname "$0")/.."
bash Tests/install_migration.sh
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP" CFFIXED_USER_HOME="$TMP"
swiftc Sources/PermissionStep.swift Tests/permission_steps.swift -o "$TMP/permission_steps"
"$TMP/permission_steps"

echo "=== Core logic (PredictorEngine + PersonalHistoryStore + phrase row) ==="
swiftc -O -target arm64-apple-macosx14.0 \
  Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift \
  Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift Tests/phrase_row.swift \
  -o "$TMP/phrase_row"
cp Sources/Resources/en_words_freq.txt "$TMP/"
cp Sources/Resources/uncensored_words.zlib "$TMP/" 2>/dev/null || true
cp Tests/shared_vectors.json "$TMP/"
(cd "$TMP" && ./phrase_row)
cp Tests/verb_frames.swift "$TMP/main.swift"
swiftc -O -target arm64-apple-macosx14.0 Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift "$TMP/main.swift" -o "$TMP/verb_frames"
(cd "$TMP" && ./verb_frames)
echo "=== BASIC REGRESSION SUITE ==="
swiftc -O -target arm64-apple-macosx14.0 Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift Tests/basic_regression.swift -o "$TMP/basic_regression"
HOME="$TMP" "$TMP/basic_regression"
echo "core logic OK"

echo "=== Mac autocorrect mock ==="
swiftc -O -target arm64-apple-macosx14.0 \
  Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift \
  Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift Sources/CloudAISettings.swift Sources/AIKeyboardController.swift Sources/CandidatePanel.swift Sources/CaretGeometry.swift Tests/MacAutocorrectMock.swift \
  -o "$TMP/mock"
cp Sources/Resources/en_words_freq.txt "$TMP/" 2>/dev/null || true
(cd "$TMP" && HOME="$TMP" CFFIXED_USER_HOME="$TMP" ./mock) | tail -5
echo "autocorrect mock OK"

echo "=== Mac panel harness (actual IMK controller + CandidatePanel) ==="
swiftc -O -target arm64-apple-macosx14.0 \
  Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift \
  Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift Sources/CloudAISettings.swift \
  Sources/CandidatePanel.swift Sources/CaretGeometry.swift Sources/AIKeyboardController.swift Tests/MacPanelHarness.swift \
  -o "$TMP/mac_panel_harness"
(cd "$TMP" && HOME="$TMP" CFFIXED_USER_HOME="$TMP" ./mac_panel_harness)
echo "=== iOS panel harness (SUBSTITUTE: shared candidate-bar logic + source guard; no simulator/device in CI) ==="
swiftc -O -target arm64-apple-macosx14.0 Sources/PersonalHistoryStore.swift Sources/PredictorEngine.swift Sources/SentenceCapitalization.swift Sources/SentenceGate.swift Sources/CandidateAcceptance.swift Sources/WindowContextReader.swift Tests/iOSPanelHarness.swift -o "$TMP/ios_panel_harness"
HOME="$TMP" "$TMP/ios_panel_harness"
echo "=== iOS keyboard height / clipping (AppKit Auto Layout) ==="
cp Tests/ios_layout.swift "$TMP/main.swift" && swiftc -target arm64-apple-macosx14.0 iOS/AIKeyboardExtension/KeyboardLayout.swift "$TMP/main.swift" -o "$TMP/ios_layout"
cp Tests/sentence_gate.swift "$TMP/main.swift" && swiftc -target arm64-apple-macosx14.0 Sources/SentenceGate.swift "$TMP/main.swift" -o "$TMP/sentence_gate"
"$TMP/sentence_gate"
bash Tests/tcc_guard.sh
# Team must be local-only: gitignored, no team ID in committed files.
grep -qx 'iOS/Config/Local.xcconfig' .gitignore
! grep -RInE 'DEVELOPMENT_TEAM = [A-Z0-9]{10}' iOS/project.yml iOS/Config/Shared.xcconfig
bash -n install_all.sh scripts/setup_team.sh cleanup_duplicates.sh
"$TMP/ios_layout"
echo "=== iOS Swift syntax (parse only) ==="
swiftc -parse Sources/AppDelegate.swift Sources/PermissionOnboarding.swift iOS/AIKeyboardExtension/KeyboardViewController.swift iOS/AIKeyboardiOS/AIKeyboardiOSApp.swift iOS/AIKeyboardShareExtension/ShareViewController.swift
echo "iOS syntax OK"
echo "CI MACOS SECTIONS DONE"

# v1.75: duplicate-copy cleanup regression (stub lsregister,
# temp tree only; safe on the self-hosted Mac) + installer syntax.
bash -n install.sh install_bundle.sh cleanup_duplicates.sh Tests/cleanup_duplicates.sh
bash Tests/cleanup_duplicates.sh
echo "cleanup duplicates OK"
grep -q 'cleanup_duplicates.sh' install.sh
grep -q 'parent + .en' install.sh
grep -q 'TISEnableInputSource' install.sh
grep -q 'TISSelectInputSource' install.sh
! grep -q 'expected exactly 1' install.sh
echo "v1.75 installer guards OK"
bash scripts/check_no_tcc_triggers.sh
bash Tests/tcc_guard.sh
