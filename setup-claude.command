#!/bin/bash
# Installs Claude Code if it is missing, signs you in, and checks that Haiku answers. Safe to run again.
set -uo pipefail
# Murmur is opened by macOS, so it never sees settings from your terminal. Sign in and test the same way.
unset CLAUDE_CONFIG_DIR ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL CLAUDE_CODE_OAUTH_TOKEN CLAUDECODE

find_claude() {   # the same places, in the same order, as Sources/Tidy.swift
  for p in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
    [ -x "$p" ] && { echo "$p"; return 0; }
  done
  return 1
}
signed_in() { "$CLAUDE" auth status 2>/dev/null | grep -q '"loggedIn": *true'; }
fail() { echo; echo "$1"; echo "Murmur still works without Claude. Try again from its menu: Set up Claude."; exit 1; }

if ! CLAUDE=$(find_claude); then
  echo "Installing Claude Code from claude.ai…"
  curl -fsSL https://claude.ai/install.sh | bash || fail "Claude Code did not install."
  CLAUDE=$(find_claude) || fail "Claude Code was installed somewhere Murmur doesn't look."
fi
echo "Claude Code: $("$CLAUDE" --version)"

if ! signed_in; then
  echo
  echo "Claude Code needs an account: a paid Claude plan or a Console account. The free plan doesn't include it."
  echo "No account yet? Make one at https://claude.ai/upgrade, or on the sign-in page that opens now."
  "$CLAUDE" auth login || fail "Sign in didn't finish."
  signed_in || fail "Claude Code still says you are signed out."
fi
echo "Signed in. Asking Haiku for a test reply…"
reply=$(cd "${TMPDIR:-/tmp}" && "$CLAUDE" -p --model haiku --tools "" --setting-sources "" --strict-mcp-config --no-session-persistence "Reply with the word ready." </dev/null 2>&1) \
  || fail "Haiku didn't answer: $(echo "$reply" | head -3)"
defaults write local.murmur.dictation tidy -bool true
echo "Claude is ready."
if [ "${1:-}" != "--from-installer" ]; then echo "Quit Murmur and open it again to use it."; fi
