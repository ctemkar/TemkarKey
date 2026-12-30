#!/bin/bash
# One line, Mac + iPhone:  ./install_all.sh
# Builds/installs the Mac input method, then builds and installs iOS on a
# connected iPhone. Safe to re-run; team setup happens once (gitignored).
set -euo pipefail; cd "$(dirname "$0")"
# Xcode "author" alert: Xcode Source Control blocks pull/commit when git
# author identity is unset. Set repo-local identity from GitHub login if
# missing, without touching global config.
if ! git config user.email >/dev/null; then
  LOGIN=$(gh api user -q .login 2>/dev/null || echo "")
  [ -n "$LOGIN" ] && git config user.name "$LOGIN" && git config user.email "$LOGIN@users.noreply.github.com" && echo "Set repo-local git author for Xcode."
fi
./scripts/setup_team.sh
./build.sh && ./install.sh
bash iOS/fetch_deps.sh --check >/dev/null 2>&1 || bash iOS/fetch_deps.sh
command -v xcodegen >/dev/null && (cd iOS && xcodegen generate) || echo "xcodegen not found; using committed project."
DEV=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /available|connected/ {print $NF; exit}')
[ -n "${DEV:-}" ] || { echo "No connected iPhone found. Connect/unlock/trust it, then re-run ./install_all.sh" >&2; exit 1; }
TEAM=$(sed -n "s/DEVELOPMENT_TEAM = //p" iOS/Config/Local.xcconfig | tr -d "[:space:]")
xcodebuild DEVELOPMENT_TEAM="$TEAM" -project iOS/AIKeyboardiOS.xcodeproj -scheme AIKeyboardiOS -destination "id=$DEV" -allowProvisioningUpdates -derivedDataPath /tmp/TemkarKeysDD build
APP=$(find /tmp/TemkarKeysDD/Build/Products -maxdepth 2 -name 'AIKeyboardiOS.app' | head -1)
xcrun devicectl device install app --device "$DEV" "$APP"
echo "Done: Mac + iPhone installed. iPhone: Settings > General > Keyboard > Keyboards > Add TemkarKeys, Allow Full Access."
