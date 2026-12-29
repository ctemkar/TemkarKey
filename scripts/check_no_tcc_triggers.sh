#!/usr/bin/env bash
# Fails when shipped Mac code or install scripts gain a call that can raise a
# macOS privacy (TCC) prompt. Works with BSD and GNU grep.
# Usage: check_no_tcc_triggers.sh [REPO_ROOT]
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || exit 2
failures=0

fail() { echo "TCC GUARD FAIL: $1" >&2; printf '%s\n' "$2" >&2; failures=1; }

SCRIPTS=()
for f in build.sh install.sh install_bundle.sh cleanup_duplicates.sh; do
  [[ -f "$f" ]] && SCRIPTS+=("$f")
done
[[ -d Sources && ${#SCRIPTS[@]} -gt 0 ]] || { echo "TCC GUARD: nothing to scan in $ROOT" >&2; exit 2; }

# "file:line:text" for every shipped file, with whole-line comments removed.
code="$(
  { find Sources -type f \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' \
      -o -name '*.plist' -o -name '*.entitlements' \)
    [[ -d iOS ]] && find iOS -maxdepth 3 -type f \( -name '*.entitlements' -o -name 'Info.plist' -o -name project.yml \)
    printf '%s\n' "${SCRIPTS[@]}"
  } | while IFS= read -r f; do grep -Hn '' "$f"; done |
  grep -Ev '^[^:]+:[0-9]+:[[:space:]]*(//|#)'
)"
script_code="$(printf '%s\n' "$code" | grep -E '^[^:]+\.sh:')"

forbid() { # description, regex, [lines]
  local hits
  hits="$(printf '%s\n' "${3-$code}" | grep -E -- "$2")"
  [[ -z "$hits" ]] || fail "$1" "$hits"
}

forbid "AppleScript / AppleEvents automation" 'NSAppleScript|NSUserAppleScriptTask|OSAScript|NSAppleEventDescriptor|AEDeterminePermission|osascript'
forbid "CGEvent tap" 'CGEventTapCreate|CGEvent\.tapCreate'
forbid "TCC request API" 'CGRequest(PostEvent|ListenEvent|ScreenCapture)Access|IOHIDRequestAccess'
forbid "Automation / Full Disk settings pane" 'Privacy_Automation|Privacy_AllFiles'
forbid "AppleEvents usage description" 'NSAppleEventsUsageDescription'
forbid "automation / full-disk / sandbox entitlement" 'com\.apple\.security\.(automation|temporary-exception|app-sandbox)|apple-events|full-disk-access'
forbid "protected directory access" 'Library/(Mail|Messages|Safari|Containers|Group Containers)|TCC\.db'
forbid "Spotlight search in scripts" '(^|[^A-Za-z_])mdfind([^A-Za-z_]|$)|MDFIND' "$script_code"
# `find` whose start point is the home folder itself or a protected part of it.
forbid "find over the home folder" '(^|[^A-Za-z_-])find[[:space:]]+(-[HLPx][[:space:]]+)*"?(~|\$HOME|\$\{HOME\})(/?"?([[:space:]]|$)|/(Desktop|Documents|Downloads|Library"?([[:space:]]|$)))' "$script_code"
forbid "home folder as a search root" '(^|[[:space:](])"(\$HOME|\$\{HOME\})/?"([[:space:])]|$).*(\||ROOTS|for )|ROOTS\+?=.*"(\$HOME|\$\{HOME\})/?"|^[^:]+:[0-9]+:[[:space:]]*"(\$HOME|\$\{HOME\})/?"[[:space:]]*$' "$script_code"
forbid "LaunchServices database reset" '(LSREGISTER|lsregister)[^|;]* -kill' "$script_code"
# Printing the manual test command is fine; running tccutil is not.
forbid "tccutil executed by a script" 'tccutil' "$(printf '%s\n' "$script_code" | grep -Ev ':[[:space:]]*echo "[^"`$]*"$')"

# Synthetic keystrokes need an explicit, explained allowlist comment.
forbid "CGEvent post without a 'tcc-allow:' comment" 'CGEventPost|\.post\(tap:' \
  "$(printf '%s\n' "$code" | grep -Ev '// tcc-allow: .+')"

# Exactly one AX prompt call site, reached only from the Give Permission button.
PROMPT_FILE="Sources/WindowContextReader.swift"
UI_FILE="Sources/PermissionOnboarding.swift"
only_once_in() { # description, regex, file
  local hits
  hits="$(printf '%s\n' "$code" | grep -E -- "$2")"
  if [[ "$(printf '%s\n' "$hits" | grep -c .)" != 1 || "$hits" != "$3:"* ]]; then
    fail "$1 (expected exactly one, in $3)" "${hits:-<none found>}"
  fi
}
only_once_in "AXIsProcessTrustedWithOptions call" 'AXIsProcessTrustedWithOptions' "$PROMPT_FILE"
only_once_in "AX prompt option" 'kAXTrustedCheckOptionPrompt|AXTrustedCheckOptionPrompt' "$PROMPT_FILE"
only_once_in "givePermissionClicked() call" '\.givePermissionClicked\(\)' "$UI_FILE"

# AX objects for other apps are created only in the two trust-gated files.
forbid "AXUIElement creation outside the gated files" 'AXUIElementCreate' \
  "$(printf '%s\n' "$code" | grep -Ev '^Sources/(WindowContextReader|CandidatePanel)\.swift:')"
# ...and every creation needs an AXIsProcessTrusted() guard earlier in the same function.
for f in Sources/*.swift; do
  hits="$(awk '
    /^[[:space:]]*\/\// { next }
    /(^|[[:space:]])func[[:space:]]/ { gated = 0 }
    /guard AXIsProcessTrusted\(\) else/ { gated = 1 }
    /AXUIElementCreate/ && !gated { print FILENAME ":" FNR ":" $0 }
  ' "$f")"
  [[ -z "$hits" ]] || fail "AXUIElement creation without 'guard AXIsProcessTrusted()'" "$hits"
done

if [[ "$failures" != 0 ]]; then exit 1; fi
echo "TCC guard OK: no prompt-triggering calls outside the allowlist."
