#!/bin/bash
# VPN guard for Claude Code hooks.
#   UserPromptSubmit       -> block the prompt if not allowed; otherwise mark the session busy.
#   PreToolUse/PostToolUse -> halt the running turn (continue:false) if no longer allowed.
#   Stop/SessionEnd        -> clear the busy mark.
# "Allowed" = VPN connected (and, in strict mode, its IP trust score is verified >= TRUST_MIN).
# The busy marks let ~/.claude/hooks/vpn-watchdog.sh interrupt only sessions that are mid-turn.
source "$HOME/.claude/hooks/vpn-lib.sh"

payload=$(cat)
event=$(printf '%s' "$payload" | /usr/bin/jq -r '.hook_event_name // empty' 2>/dev/null)
cpid=$(find_claude_pid)

mark_busy()  { [ -n "$cpid" ] && mkdir -p "$VPN_ACTIVE_DIR" && printf '%s\n' "$payload" | /usr/bin/jq -r '.session_id // empty' > "$VPN_ACTIVE_DIR/$cpid" 2>/dev/null; }
clear_busy() { [ -n "$cpid" ] && rm -f "${VPN_ACTIVE_DIR:?}/$cpid"; }

case "$event" in
  Stop|SessionEnd) clear_busy; exit 0 ;;
esac

load_config
if guard_ok; then
  mark_busy
  exit 0
fi

msg="🔒 $GUARD_REASON"
case "$event" in
  PreToolUse)
    clear_busy
    /usr/bin/jq -nc --arg m "$msg — Claude was stopped mid-turn." \
      '{continue:false, stopReason:$m, hookSpecificOutput:{hookEventName:"PreToolUse", permissionDecision:"deny", permissionDecisionReason:$m}}' ;;
  PostToolUse)
    clear_busy
    /usr/bin/jq -nc --arg m "$msg — Claude was stopped mid-turn." '{continue:false, stopReason:$m}' ;;
  *)
    /usr/bin/jq -nc --arg m "$msg — prompt was not sent to the model." '{decision:"block", reason:$m}' ;;
esac
exit 0
