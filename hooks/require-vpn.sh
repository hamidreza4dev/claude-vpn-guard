#!/bin/bash
# VPN guard for Claude Code hooks.
#   UserPromptSubmit       -> block the prompt if VPN is down; otherwise mark the session busy.
#   PreToolUse/PostToolUse -> halt the running turn (continue:false) if the VPN dropped mid-turn.
#   Stop/SessionEnd        -> clear the busy mark.
# The busy marks let ~/.claude/hooks/vpn-watchdog.sh interrupt only sessions that are mid-turn.
source "$HOME/.claude/hooks/vpn-lib.sh"

payload=$(cat)
event=$(printf '%s' "$payload" | /usr/bin/jq -r '.hook_event_name // empty' 2>/dev/null)
cpid=$(find_claude_pid)

mark_busy()  { [ -n "$cpid" ] && mkdir -p "$VPN_ACTIVE_DIR" && printf '%s\n' "$payload" | /usr/bin/jq -r '.session_id // empty' > "$VPN_ACTIVE_DIR/$cpid" 2>/dev/null; }
clear_busy() { [ -n "$cpid" ] && rm -f "$VPN_ACTIVE_DIR/$cpid"; }

case "$event" in
  Stop|SessionEnd) clear_busy; exit 0 ;;
esac

if vpn_up; then
  mark_busy
  exit 0
fi

case "$event" in
  PreToolUse)
    clear_busy
    cat <<'EOF'
{"continue":false,"stopReason":"🔒 VPN disconnected — Claude was stopped mid-turn. Reconnect your VPN and send a message to continue.","hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"VPN disconnected"}}
EOF
    ;;
  PostToolUse)
    clear_busy
    cat <<'EOF'
{"continue":false,"stopReason":"🔒 VPN disconnected — Claude was stopped mid-turn. Reconnect your VPN and send a message to continue."}
EOF
    ;;
  *)
    cat <<'EOF'
{"decision":"block","reason":"🔒 Not connected to a VPN — prompt was not sent to the model. Connect your VPN and try again."}
EOF
    ;;
esac
exit 0
