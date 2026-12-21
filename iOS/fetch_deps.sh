#!/bin/bash
# Fetch the binary dependencies needed to build the iOS app.
#
# Expected layout (repo root, NOT iOS/Deps -- iOS/project.yml references
# ../Deps/... and build.sh uses $ROOT/Deps):
#
#   Deps/
#     llama.xcframework/          # llama.cpp, built for Apple platforms
#     smollm2-135m-q4_k_m.gguf     # SmolLM2-135M Q4_K_M model weights
#
# Deps/ is gitignored; never commit these binaries.
#
# Usage:
#   bash iOS/fetch_deps.sh           # fetch anything missing, then verify
#   bash iOS/fetch_deps.sh --check   # verify only, download nothing
#   FORCE=1 bash iOS/fetch_deps.sh   # re-fetch even if present
#
# Sources:
#   Model: HuggingFaceTB/SmolLM2-135M-Instruct-GGUF on Hugging Face
#          (override with MODEL_URL if a different quant/repo is pinned).
#   llama.xcframework: built from ggml-org/llama.cpp with its
#          build-xcframework.sh (override the checkout with LLAMA_CPP_REF,
#          or point LLAMA_XCFRAMEWORK_URL at a prebuilt .zip).
#
# NOTE: pin LLAMA_CPP_REF and MODEL_URL to the exact versions the shipped
# build was tested with, and record checksums here, once confirmed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
DEPS_DIR="${DEPS_DIR:-$ROOT/Deps}"
MODEL_FILE="$DEPS_DIR/smollm2-135m-q4_k_m.gguf"
XCFRAMEWORK="$DEPS_DIR/llama.xcframework"
MODEL_URL="${MODEL_URL:-https://huggingface.co/HuggingFaceTB/SmolLM2-135M-Instruct-GGUF/resolve/main/smollm2-135m-instruct-q4_k_m.gguf}"
LLAMA_CPP_REF="${LLAMA_CPP_REF:-master}"
CHECK_ONLY=0
[ "${1:-}" = "--check" ] && CHECK_ONLY=1

verify() {
  local ok=1
  if [ -f "$MODEL_FILE" ]; then
    local size
    size=$(stat -f%z "$MODEL_FILE" 2>/dev/null || stat -c%s "$MODEL_FILE")
    echo "model: $MODEL_FILE ($size bytes)"
    # Q4_K_M 135M weights are roughly 100 MB; anything tiny is a stub/error page.
    if [ "$size" -lt 50000000 ]; then echo "  ERROR: model file suspiciously small"; ok=0; fi
  else
    echo "model: MISSING $MODEL_FILE"; ok=0
  fi
  if [ -f "$XCFRAMEWORK/Info.plist" ]; then
    echo "llama.xcframework: $XCFRAMEWORK"
    ls "$XCFRAMEWORK"
    if [ ! -d "$XCFRAMEWORK/ios-arm64" ]; then
      echo "  ERROR: no ios-arm64 slice (needed for device builds)"; ok=0
    fi
  else
    echo "llama.xcframework: MISSING $XCFRAMEWORK"; ok=0
  fi
  [ "$ok" = 1 ] && echo "Deps OK" || { echo "Deps incomplete"; return 1; }
}

if [ "$CHECK_ONLY" = 1 ]; then verify; exit $?; fi

mkdir -p "$DEPS_DIR"

if [ ! -f "$MODEL_FILE" ] || [ "${FORCE:-0}" = 1 ]; then
  echo "Downloading model from $MODEL_URL"
  curl -L --fail -o "$MODEL_FILE.part" "$MODEL_URL"
  mv "$MODEL_FILE.part" "$MODEL_FILE"
fi

if [ ! -f "$XCFRAMEWORK/Info.plist" ] || [ "${FORCE:-0}" = 1 ]; then
  if [ -n "${LLAMA_XCFRAMEWORK_URL:-}" ]; then
    echo "Downloading llama.xcframework.zip from $LLAMA_XCFRAMEWORK_URL"
    curl -L --fail -o "$DEPS_DIR/llama.xcframework.zip" "$LLAMA_XCFRAMEWORK_URL"
    rm -rf "$XCFRAMEWORK"
    unzip -q "$DEPS_DIR/llama.xcframework.zip" -d "$DEPS_DIR"
    rm -f "$DEPS_DIR/llama.xcframework.zip"
  else
    echo "Building llama.xcframework from ggml-org/llama.cpp@$LLAMA_CPP_REF"
    TMP=$(mktemp -d)
    git clone --depth 1 --branch "$LLAMA_CPP_REF" https://github.com/ggml-org/llama.cpp "$TMP/llama.cpp"
    (cd "$TMP/llama.cpp" && ./build-xcframework.sh)
    rm -rf "$XCFRAMEWORK"
    cp -R "$TMP/llama.cpp/build-apple/llama.xcframework" "$XCFRAMEWORK"
    rm -rf "$TMP"
  fi
fi

verify
