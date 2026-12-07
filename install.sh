#!/bin/bash
# Install claude-vpn-guard: hooks into ~/.claude, watchdog as a LaunchAgent, `vpn-guard` CLI.
set -euo pipefail
cd "$(dirname "$0")"
STRICT=0; KILL=0
for a in "$@"; do
  case "$a" in
    --strict-mode) STRICT=1 ;;
    --kill-mode)   KILL=1 ;;
    *) echo "usage: ./install.sh [--strict-mode] [--kill-mode]"; exit 1 ;;
  esac
done
command -v jq >/dev/null || { echo "jq is required: brew install jq"; exit 1; }

H="$HOME/.claude/hooks"; S="$HOME/.claude/settings.json"
LABEL=com.claude.vpn-watchdog; PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$H" "$HOME/.claude/vpn-guard/active"
install -m 755 hooks/* "$H/"

# Put `vpn-guard` in a writable directory that is already on PATH; otherwise use ~/.local/bin and add it to PATH.
BIN=""
for d in "$HOME/.local/bin" "$HOME/bin" /opt/homebrew/bin /usr/local/bin; do
  case ":$PATH:" in *":$d:"*) [ -d "$d" ] && [ -w "$d" ] && { BIN="$d"; break; } ;; esac
done
if [ -z "$BIN" ]; then
  BIN="$HOME/.local/bin"; mkdir -p "$BIN"
  line='export PATH="$HOME/.local/bin:$PATH"'
  for rc in "$HOME/.zshrc" "$HOME/.bash_profile"; do
    [ "$rc" = "$HOME/.bash_profile" ] && [ ! -f "$rc" ] && continue
    grep -qsF "$line" "$rc" || printf '\n# claude-vpn-guard\n%s\n' "$line" >> "$rc"
  done
  PATH_NOTE="Added ~/.local/bin to your PATH — open a new terminal (or run: source ~/.zshrc) before using vpn-guard."
fi
ln -sf "$H/vpn-guard" "$BIN/vpn-guard"
[ $STRICT = 1 ] && "$H/vpn-guard" strict-mode on >/dev/null
[ $KILL = 1 ]   && "$H/vpn-guard" kill-mode on >/dev/null

# Register the hook on each event (skipped if already present).
[ -f "$S" ] || echo '{}' > "$S"
cp "$S" "$S.bak-vpn-guard"
entry='{"matcher":"","hooks":[{"type":"command","command":"~/.claude/hooks/require-vpn.sh","timeout":5}]}'
jq --argjson e "$entry" '
  reduce ("UserPromptSubmit","PreToolUse","PostToolUse","Stop","SessionEnd") as $ev (.;
    if ((.hooks[$ev] // []) | tostring | test("require-vpn.sh")) then .
    else .hooks[$ev] = [$e] + (.hooks[$ev] // []) end)' "$S" > "$S.tmp" && mv "$S.tmp" "$S"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$H/vpn-watchdog.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$HOME/.claude/vpn-guard/watchdog.err</string>
</dict></plist>
EOF
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed. \`vpn-guard\` is in $BIN. Restart Claude Code sessions to load the hooks."
[ -n "${PATH_NOTE:-}" ] && echo "$PATH_NOTE"
"$H/vpn-guard" status
