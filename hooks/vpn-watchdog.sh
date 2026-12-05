#!/bin/bash
# Background watchdog: if the VPN drops while any Claude session is mid-turn, interrupt it.
# Runs as LaunchAgent com.claude.vpn-watchdog. Only checks the VPN while some session is busy.
#   Interactive (has a TTY): SIGINT  -> same as pressing Ctrl-C, the session stays open.
#   Headless (T3/SDK, no TTY): SIGINT, then SIGTERM after 3s if still alive. The session is saved and can be resumed.
# Optional kill mode (KILL_CLAUDE_APPS=1 in ~/.claude/vpn-guard/config, toggle with `vpn-guard kill-mode on|off`):
#   whenever ANY Claude process is running (Desktop or Code, busy or idle), the VPN is checked and,
#   if it is down, Claude Desktop and every Claude process are terminated (SIGTERM, then SIGKILL after 3s).
# Usage: vpn-watchdog.sh            (loop)
#        vpn-watchdog.sh --once     (single pass, for testing; honours VPN_GUARD_TEST_DOWN=1)
source "$HOME/.claude/hooks/vpn-lib.sh"
INTERVAL=${VPN_WATCHDOG_INTERVAL:-2}
LOG="$VPN_GUARD_DIR/watchdog.log"
mkdir -p "$VPN_ACTIVE_DIR"

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

notify() {
  /usr/bin/osascript -e "display notification \"$1\" with title \"Claude VPN guard\" sound name \"Basso\"" >/dev/null 2>&1 &
}

kill_everything() {
  local pids; pids=$(claude_all_pids | tr '\n' ' ')
  [ -z "${pids// }" ] && return 0
  vpn_up && return 0
  log "VPN down + kill mode -> SIGTERM all Claude processes: $pids"
  kill -TERM $pids 2>/dev/null
  rm -f "$VPN_ACTIVE_DIR"/*
  sleep 3
  local left=""; for p in $pids; do kill -0 "$p" 2>/dev/null && left="$left $p"; done
  [ -n "$left" ] && { kill -KILL $left 2>/dev/null; log "SIGKILL survivors:$left"; }
  notify "VPN disconnected — killed Claude Desktop and all Claude processes."
}

pass() {
  load_config
  if [ "$KILL_CLAUDE_APPS" = "1" ]; then kill_everything; return; fi
  local f pid busy=()
  for f in "$VPN_ACTIVE_DIR"/*; do
    [ -e "$f" ] || continue
    pid=${f##*/}
    if kill -0 "$pid" 2>/dev/null; then busy+=("$pid"); else rm -f "$f"; fi   # drop stale marks
  done
  [ ${#busy[@]} -eq 0 ] && return 0
  vpn_up && return 0

  for pid in "${busy[@]}"; do
    local tty; tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
    log "VPN down -> SIGINT claude pid=$pid tty=${tty:-?} session=$(cat "$VPN_ACTIVE_DIR/$pid" 2>/dev/null)"
    kill -INT "$pid" 2>/dev/null
    rm -f "$VPN_ACTIVE_DIR/$pid"
    if [ "$tty" = "??" ] || [ -z "$tty" ]; then
      ( sleep 3; kill -0 "$pid" 2>/dev/null && { kill -TERM "$pid"; echo "$(date '+%F %T') SIGTERM pid=$pid (ignored SIGINT)" >> "$LOG"; } ) &
    fi
  done
  notify "VPN disconnected — interrupted ${#busy[@]} Claude session(s)."
}

if [ "$1" = "--once" ]; then pass; wait; exit 0; fi
log "watchdog started (pid $$)"
while :; do pass; sleep "$INTERVAL"; done
