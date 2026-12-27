#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$ROOT_DIR/Sources"
DEPS_DIR="$ROOT_DIR/Deps"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/TemkarKeys.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SDK_PATH="$(xcrun --show-sdk-path)"
LLAMA_FLAGS=()

# Auto-detect Stage 2 llama.xcframework (macOS slice)
MACOS_SLICE="$(find "$DEPS_DIR/llama.xcframework" -maxdepth 2 -type d -name "macos*" 2>/dev/null | head -n 1 || true)"
if [[ -n "$MACOS_SLICE" && -d "$MACOS_SLICE/llama.framework" ]]; then
  echo "Detected llama.xcframework macOS slice ($MACOS_SLICE) — building Stage 2 (SQLite + llama.cpp Metal)..."
  mkdir -p "$FRAMEWORKS_DIR"
  cp -R "$MACOS_SLICE/llama.framework" "$FRAMEWORKS_DIR/"
  LLAMA_FLAGS=(
    -F "$MACOS_SLICE"
    -framework llama
    -framework Metal
    -framework Accelerate
    -lc++
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
  )
else
  echo "No llama.xcframework found in Deps/ — building Stage 1 (SQLite-only)..."
fi

swiftc \
  -O \
  -parse-as-library \
  -sdk "$SDK_PATH" \
  -target arm64-apple-macos13.0 \
  -framework Cocoa \
  -framework InputMethodKit \
  -lsqlite3 \
  ${LLAMA_FLAGS[@]+"${LLAMA_FLAGS[@]}"} \
  "$SRC_DIR/AppDelegate.swift" \
  "$SRC_DIR/PermissionOnboarding.swift" \
  "$SRC_DIR/PermissionStep.swift" \
  "$SRC_DIR/CloudAISettings.swift" \
  "$SRC_DIR/PersonalHistoryStore.swift" \
  "$SRC_DIR/WindowContextReader.swift" \
  "$SRC_DIR/PredictorEngine.swift" "$SRC_DIR/SentenceCapitalization.swift" \
  "$SRC_DIR/CaretGeometry.swift" \
  "$SRC_DIR/CandidatePanel.swift" \
  "$SRC_DIR/CandidateAcceptance.swift" \
  "$SRC_DIR/AIKeyboardController.swift" \
  -o "$MACOS_DIR/AIKeyboard"

cp "$SRC_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
BUILD_STAMP="${BUILD_STAMP:-$(date +%Y%m%d%H%M)}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_STAMP" "$CONTENTS_DIR/Info.plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $BUILD_STAMP" "$CONTENTS_DIR/Info.plist"
APP_VERSION="${APP_VERSION:-$(cat "$ROOT_DIR/VERSION" 2>/dev/null || echo 1.0)}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$CONTENTS_DIR/Info.plist"
echo "Build stamp: $BUILD_STAMP  version: $APP_VERSION"
plutil -lint "$CONTENTS_DIR/Info.plist"

if [[ -d "$SRC_DIR/Resources" ]]; then
  cp -R "$SRC_DIR/Resources/." "$RESOURCES_DIR/"
fi

if [[ -f "$DEPS_DIR/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf" ]]; then
  echo "Bundling Qwen2.5-1.5B-Instruct-Q4_K_M.gguf into Resources/..."
  cp "$DEPS_DIR/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf" "$RESOURCES_DIR/"
elif [[ -f "$DEPS_DIR/smollm2-135m-q4_k_m.gguf" ]]; then
  echo "Bundling smollm2-135m-q4_k_m.gguf into Resources/..."
  cp "$DEPS_DIR/smollm2-135m-q4_k_m.gguf" "$RESOURCES_DIR/"
fi

# Ad-hoc code sign so macOS allows loading the Input Method
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Built successfully: $APP_DIR"
