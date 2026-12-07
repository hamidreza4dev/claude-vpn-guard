#!/bin/bash
# Remove claude-vpn-guard (keeps ~/.claude/vpn-guard logs/config).
set -euo pipefail
H="$HOME/.claude/hooks"; S="$HOME/.claude/settings.json"; LABEL=com.claude.vpn-watchdog
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
for d in "$HOME/.local/bin" "$HOME/bin" /opt/homebrew/bin /usr/local/bin; do
  [ -L "$d/vpn-guard" ] && rm -f "$d/vpn-guard"
done
rm -f "$H"/{require-vpn.sh,vpn-lib.sh,vpn-watchdog.sh,vpn-guard}
if [ -f "$S" ]; then
  jq '.hooks |= (with_entries(.value |= map(select(tostring | test("require-vpn.sh") | not))) | with_entries(select(.value | length > 0)))' \
    "$S" > "$S.tmp" && mv "$S.tmp" "$S"
fi
echo "Uninstalled."
