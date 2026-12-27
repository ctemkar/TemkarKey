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
#   bash iOS/fetch_deps.sh --ios-only # build only iOS device + simulator slices
#   bash iOS/fetch_deps.sh --check   # verify only, download nothing
#   FORCE=1 bash iOS/fetch_deps.sh   # re-fetch even if present
#
# Sources:
#   Model: bartowski/SmolLM2-135M-Instruct-GGUF on Hugging Face, pinned
#          (revision 09816acd5d99df7be770d85ea30822623dab342c; override
#     MODEL_URL and MODEL_SHA256 together. Previous HuggingFaceTB GGUF
#     repo returned 404 on 2026-12-22, hence the bartowski quant).
#   llama.xcframework: built from ggml-org/llama.cpp with its
#          build-xcframework.sh (override the checkout with LLAMA_CPP_REF,
#          or point LLAMA_XCFRAMEWORK_URL at a prebuilt .zip).
#
# Pinned 2026-12-22: llama.cpp b13595 commit 3f463db4e79139350ce5ab235de63bcc4bb5efdd;
# model SHA-256 2e8040ceae7815abe0dcb3540b9995eaa1fa0d2ca9e797d0a635ae4433c68c2d.
# Downloads are verified (commit/SHA-256) and fail on mismatch. LLAMA_CPP_REF
# overrides must be full commit SHAs; prebuilt zips need LLAMA_XCFRAMEWORK_SHA256.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
DEPS_DIR="${DEPS_DIR:-$ROOT/Deps}"
MODEL_FILE="$DEPS_DIR/smollm2-135m-q4_k_m.gguf"
XCFRAMEWORK="$DEPS_DIR/llama.xcframework"
MODEL_URL="${MODEL_URL:-https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/09816acd5d99df7be770d85ea30822623dab342c/SmolLM2-135M-Instruct-Q4_K_M.gguf}"
MODEL_SHA256="${MODEL_SHA256:-2e8040ceae7815abe0dcb3540b9995eaa1fa0d2ca9e797d0a635ae4433c68c2d}"
LLAMA_XCFRAMEWORK_SHA256="${LLAMA_XCFRAMEWORK_SHA256:-}"
LLAMA_CPP_REF="${LLAMA_CPP_REF:-3f463db4e79139350ce5ab235de63bcc4bb5efdd}"
CHECK_ONLY=0
IOS_ONLY=0
[ "${1:-}" = "--check" ] && CHECK_ONLY=1
[ "${1:-}" = "--ios-only" ] && IOS_ONLY=1

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

verify_sha256() {
  local file="$1" expected="$2" label="$3" actual
  actual="$(sha256_of "$file")"
  if [ "$actual" != "$expected" ]; then
    echo "ERROR: $label SHA-256 mismatch" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    return 1
  fi
  echo "$label SHA-256 OK"
}

verify() {
  local ok=1
  if [ -f "$MODEL_FILE" ]; then
    local size
    size=$(stat -f%z "$MODEL_FILE" 2>/dev/null || stat -c%s "$MODEL_FILE")
    echo "model: $MODEL_FILE ($size bytes)"
    verify_sha256 "$MODEL_FILE" "$MODEL_SHA256" "model" || ok=0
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
  verify_sha256 "$MODEL_FILE.part" "$MODEL_SHA256" "model" || { rm -f "$MODEL_FILE.part"; exit 1; }
  mv "$MODEL_FILE.part" "$MODEL_FILE"
fi

if [ ! -f "$XCFRAMEWORK/Info.plist" ] || [ "${FORCE:-0}" = 1 ]; then
  if [ -n "${LLAMA_XCFRAMEWORK_URL:-}" ]; then
    echo "Downloading llama.xcframework.zip from $LLAMA_XCFRAMEWORK_URL"
    if [ -z "$LLAMA_XCFRAMEWORK_SHA256" ]; then echo "ERROR: set LLAMA_XCFRAMEWORK_SHA256 for the prebuilt zip" >&2; exit 1; fi
    curl -L --fail -o "$DEPS_DIR/llama.xcframework.zip" "$LLAMA_XCFRAMEWORK_URL"
    verify_sha256 "$DEPS_DIR/llama.xcframework.zip" "$LLAMA_XCFRAMEWORK_SHA256" "llama.xcframework zip" || exit 1
    rm -rf "$XCFRAMEWORK"
    unzip -q "$DEPS_DIR/llama.xcframework.zip" -d "$DEPS_DIR"
    rm -f "$DEPS_DIR/llama.xcframework.zip"
  else
    echo "Building llama.xcframework from ggml-org/llama.cpp@$LLAMA_CPP_REF"
    TMP=$(mktemp -d)
    git clone --depth 1 https://github.com/ggml-org/llama.cpp "$TMP/llama.cpp"
    git -C "$TMP/llama.cpp" fetch --depth 1 origin "$LLAMA_CPP_REF"
    git -C "$TMP/llama.cpp" checkout -q FETCH_HEAD
    if [ "$(git -C "$TMP/llama.cpp" rev-parse HEAD)" != "$LLAMA_CPP_REF" ]; then
      echo "ERROR: llama.cpp checkout is not the pinned commit $LLAMA_CPP_REF" >&2
      exit 1
    fi
    echo "llama.cpp commit OK: $LLAMA_CPP_REF"
    if [ "$IOS_ONLY" = 1 ]; then
      (cd "$TMP/llama.cpp" && ./build-xcframework.sh ios-sim ios-device)
    else
      (cd "$TMP/llama.cpp" && ./build-xcframework.sh)
    fi
    rm -rf "$XCFRAMEWORK"
    cp -R "$TMP/llama.cpp/build-apple/llama.xcframework" "$XCFRAMEWORK"
    rm -rf "$TMP"
  fi
fi

verify
