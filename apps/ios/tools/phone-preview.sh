#!/usr/bin/env bash
# Installs each new preview build of the iOS app on the iPhone plugged into this Linux PC, as soon as CI finishes it.
#
#   apps/ios/tools/phone-preview.sh            watch the current branch (checks every 30 s)
#   apps/ios/tools/phone-preview.sh ios-app    watch another branch
#   apps/ios/tools/phone-preview.sh --once     install the newest build and stop
#
# Needs: gh (signed in), usbmuxd running, pymobiledevice3 (uv tool install pymobiledevice3), the phone paired
# (pymobiledevice3 lockdown pair) and registered (register-device.mjs), and the App Store Connect secrets in the repo
# so CI makes the MessageHub-preview-ipa artifact.
set -euo pipefail

once=0
branch=""
for a in "$@"; do
  case "$a" in
    --once) once=1 ;;
    *) branch="$a" ;;
  esac
done
cd "$(dirname "$0")"
[ -n "$branch" ] || branch=$(git rev-parse --abbrev-ref HEAD)
pmd=$(command -v pymobiledevice3 || echo "$HOME/.local/bin/pymobiledevice3")
state="${XDG_STATE_HOME:-$HOME/.local/state}/message-hub-preview"
mkdir -p "$state"
last_file="$state/installed-$branch"

say() { echo "[$(date +%H:%M:%S)] $*"; command -v notify-send >/dev/null && notify-send -a "Message Hub" "iPhone preview" "$*" || true; }

install_run() {
  local run="$1" dir
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' RETURN
  if ! gh run download "$run" -n MessageHub-preview-ipa -D "$dir" >/dev/null 2>&1; then
    echo "[$(date +%H:%M:%S)] Run $run has no preview build (are the App Store Connect secrets set?)."
    echo "$run" > "$last_file"
    return 0
  fi
  if ! "$pmd" usbmux list 2>/dev/null | grep -q '"Identifier"'; then
    echo "[$(date +%H:%M:%S)] Build $run is ready, but no iPhone is connected. Plug it in and unlock it."
    return 1
  fi
  if "$pmd" apps install "$dir/MessageHub-preview.ipa" >/dev/null 2>"$dir/err"; then
    echo "$run" > "$last_file"
    say "Installed the build from run $run ($(gh run view "$run" --json displayTitle -q .displayTitle))."
  else
    say "Installing build $run failed: $(tail -1 "$dir/err")"
    return 1
  fi
}

echo "Watching branch '$branch' for new iOS preview builds. Ctrl+C stops."
while true; do
  run=$(gh run list --workflow ios.yml --branch "$branch" --status success --limit 1 --json databaseId -q '.[0].databaseId' 2>/dev/null || true)
  if [ -n "$run" ] && [ "$run" != "$(cat "$last_file" 2>/dev/null || true)" ]; then
    install_run "$run" || true
  fi
  [ "$once" = 1 ] && break
  sleep 30
done
