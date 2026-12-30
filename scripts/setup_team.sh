#!/bin/bash
# One-time: create iOS/Config/Local.xcconfig (gitignored) with your team.
# Re-running never overwrites an existing team. Usage: setup_team.sh [TEAMID]
set -euo pipefail; cd "$(dirname "$0")/.."
F=iOS/Config/Local.xcconfig; mkdir -p iOS/Config
if [ -f "$F" ] && grep -q 'DEVELOPMENT_TEAM = [A-Z0-9]' "$F"; then echo "Team already set in $F (kept)."; exit 0; fi
TEAM="${1:-${TEMKAR_TEAM_ID:-}}"
# Recover a team Xcode previously wrote into the pbxproj (local diff only).
[ -z "$TEAM" ] && TEAM=$(git diff -- iOS/AIKeyboardiOS.xcodeproj/project.pbxproj 2>/dev/null | sed -n 's/.*DEVELOPMENT_TEAM = \([A-Z0-9]\{10\}\);.*/\1/p' | head -1 || true)
# Or from a local Apple Development identity OU.
[ -z "$TEAM" ] && TEAM=$(security find-certificate -a -c 'Apple Development' -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1 || true)
if [ -z "$TEAM" ]; then echo "Enter your 10-character Apple Team ID (Xcode > Settings > Accounts):"; read -r TEAM; fi
case "$TEAM" in *[!A-Z0-9]*|'') echo "Invalid team ID." >&2; exit 1;; esac
printf '// Local only. Gitignored. Never commit.\nDEVELOPMENT_TEAM = %s\n' "$TEAM" > "$F"
echo "Wrote $F. It survives git pull and XcodeGen regeneration."
