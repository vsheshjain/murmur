#!/bin/bash
# Installs Murmur and everything it needs. Safe to run again, for example after `git pull`.
#   ./install.sh              asks before turning on Claude
#   ./install.sh --yes        says yes to that
#   ./install.sh --no-claude  leaves Claude out; everything stays on this Mac
set -euo pipefail
cd "$(dirname "$0")"
claude=ask
for a in "$@"; do
  case $a in
    --yes) claude=yes ;;
    --no-claude) claude=no ;;
    *) sed -n '2,5p' "$0"; exit 1 ;;
  esac
done
step() { echo; echo "== $1"; }

step "Checking this Mac"
[ "$(uname -s)" = Darwin ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || { echo "Murmur needs a Mac with Apple silicon."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "Murmur needs macOS 14 or newer."; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installing Apple's command line tools. Click Install in the window that opens; I'll wait."
  xcode-select --install >/dev/null 2>&1 || true
  until xcode-select -p >/dev/null 2>&1; do sleep 5; done
fi
export PATH="$HOME/.cargo/bin:$PATH"
if ! command -v cargo >/dev/null; then
  echo "Installing Rust from rustup.rs…"
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --no-modify-path
fi
echo "Ready to build."

step "Building Murmur (the first time takes a minute or two)"
if [ -z "${SIGN_ID:-}" ] && security find-identity -v -p codesigning | grep -q '"Apple Development'; then
  export SIGN_ID="Apple Development"
  echo "Signing with your Apple Development key, so permissions last. If macOS asks, click Always Allow."
fi
./build.sh

step "Installing"
apps=/Applications; [ -w "$apps" ] || { apps="$HOME/Applications"; mkdir -p "$apps"; }
pkill -x Murmur 2>/dev/null && sleep 1 || true
rm -rf "$apps/Murmur.app"
ditto dist/Murmur.app "$apps/Murmur.app"
"$apps/Murmur.app/Contents/MacOS/Murmur" --test | tail -1
words="$HOME/Library/Application Support/Murmur/words.txt"
if [ ! -e "$words" ]; then
  mkdir -p "$(dirname "$words")"
  printf '# Names and words Murmur should listen for, one on each line.\nClaude Code\nClaude\nMurmur\n' > "$words"
fi
echo "Installed $apps/Murmur.app"

step "Claude (optional)"
if [ $claude = ask ]; then
  echo "Haiku can fix names, corrections and lists. It is online: it gets the words you said, the app and window"
  echo "name, and up to 400 characters before your cursor. Never audio, and never anything from a password field."
  if [ -t 0 ]; then read -r -p "Turn it on? [Y/n] " answer; else answer=n; echo "Skipped: nobody here to ask. Use --yes."; fi
  case $answer in [Nn]*) claude=no ;; *) claude=yes ;; esac
fi
if [ $claude = yes ]; then ./setup-claude.command --from-installer || true
else defaults write local.murmur.dictation tidy -bool false; echo "Off. Turn it on later from Murmur's menu."; fi

step "Starting"
env -i HOME="$HOME" USER="$USER" PATH=/usr/bin:/bin open "$apps/Murmur.app"
cat <<'T'
Murmur is in your menu bar. macOS makes you allow these yourself, in System Settings, Privacy & Security:
  1. Microphone         to hear you
  2. Accessibility      to type into other apps
  3. Input Monitoring   to notice the Fn key (choose Quit & Reopen if asked)
T
[ "$(defaults read com.apple.HIToolbox AppleFnUsageType 2>/dev/null || echo unset)" = 0 ] \
  || echo "Also: System Settings, Keyboard, set \"Press Globe key to\" to \"Do Nothing\"."
echo "Then hold Fn, talk, and let go."
