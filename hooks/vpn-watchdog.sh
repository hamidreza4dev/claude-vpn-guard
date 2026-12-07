#!/bin/bash
# Background watchdog (LaunchAgent com.claude.vpn-watchdog). Every 2s:
#   - Strict mode: when the VPN connects or changes (and every TRUST_RECHECK s), check the public IP's
#     trust score; alert if it is below TRUST_MIN or cannot be verified.
#   - If Claude is not allowed to run (VPN down, or strict check not passed):
#       default:   interrupt Claude Code sessions that are mid-turn
#                  (TTY: SIGINT like Ctrl-C; headless/T3: SIGINT, then SIGTERM after 3s).
#       kill mode: kill Claude Desktop and every Claude process (SIGTERM, then SIGKILL after 3s).
# Usage: vpn-watchdog.sh            (loop)
#        vpn-watchdog.sh --once     (single pass, for testing; honours VPN_GUARD_TEST_DOWN=1)
source "$HOME/.claude/hooks/vpn-lib.sh"
INTERVAL=${VPN_WATCHDOG_INTERVAL:-2}
LOG="$VPN_GUARD_DIR/watchdog.log"
mkdir -p "$VPN_ACTIVE_DIR"

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

notify() {
  local m=${1//\"/\'}
  /usr/bin/osascript -e "display notification \"$m\" with title \"Claude VPN guard\" sound name \"Basso\"" >/dev/null 2>&1 &
}

# Strict mode: re-check the trust score when the VPN changed, periodically, or after an error (30s).
strict_refresh() {
  [ "$STRICT_MODE" = "1" ] || return 0
  vpn_up || return 0
  load_trust
  local now age; now=$(date +%s); age=$(( now - ${T_AT:-0} ))
  if [ "$T_FP" = "$VPN_FP" ]; then
    [ "$T_STATUS" = "error" ] && [ $age -lt 30 ] && return 0
    [ "$T_STATUS" != "error" ] && [ $age -lt "$TRUST_RECHECK" ] && return 0
  fi
  local prev="$T_STATUS|$T_FP" status; status=$(trust_check); load_trust
  log "strict check: status=$T_STATUS score=${T_SCORE:-?} ip=${T_IP:-?} min=$TRUST_MIN"
  [ "$prev" = "$T_STATUS|$T_FP" ] && return 0     # same VPN, same verdict: no repeat alert
  case "$status" in
    low)   notify "⚠️ VPN trust score $T_SCORE (< $TRUST_MIN) for $T_IP — Claude is blocked." ;;
    error) notify "⚠️ Could not verify VPN trust score — Claude is blocked until it can." ;;
  esac
}

kill_everything() {
  local pids; pids=$(claude_all_pids | tr '\n' ' ')
  [ -z "${pids// }" ] && return 0
  log "$GUARD_REASON + kill mode -> SIGTERM all Claude processes: $pids"
  kill -TERM $pids 2>/dev/null
  rm -f "${VPN_ACTIVE_DIR:?}"/*
  sleep 3
  local left=""; for p in $pids; do kill -0 "$p" 2>/dev/null && left="$left $p"; done
  [ -n "$left" ] && { kill -KILL $left 2>/dev/null; log "SIGKILL survivors:$left"; }
  notify "$GUARD_REASON — killed Claude Desktop and all Claude processes."
}

interrupt_busy() {
  local pid tty
  for pid in "$@"; do
    tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
    log "$GUARD_REASON -> SIGINT claude pid=$pid tty=${tty:-?} session=$(cat "$VPN_ACTIVE_DIR/$pid" 2>/dev/null)"
    kill -INT "$pid" 2>/dev/null
    rm -f "${VPN_ACTIVE_DIR:?}/$pid"
    if [ "$tty" = "??" ] || [ -z "$tty" ]; then
      ( sleep 3; kill -0 "$pid" 2>/dev/null && { kill -TERM "$pid"; echo "$(date '+%F %T') SIGTERM pid=$pid (ignored SIGINT)" >> "$LOG"; } ) &
    fi
  done
  notify "$GUARD_REASON — interrupted $# Claude session(s)."
}

busy_pids() {
  local f pid
  for f in "$VPN_ACTIVE_DIR"/*; do
    [ -e "$f" ] || continue
    pid=${f##*/}
    if kill -0 "$pid" 2>/dev/null; then echo "$pid"; else rm -f "${VPN_ACTIVE_DIR:?}/$pid"; fi   # drop stale marks
  done
}

pass() {
  load_config
  strict_refresh
  if [ "$KILL_CLAUDE_APPS" = "1" ]; then
    [ -z "$(claude_all_pids)" ] && return 0
    guard_ok || kill_everything
    return
  fi
  local busy; busy=$(busy_pids)
  [ -z "$busy" ] && return 0
  guard_ok || interrupt_busy $busy
}

if [ "$1" = "--once" ]; then pass; wait; exit 0; fi
log "watchdog started (pid $$)"
while :; do pass; sleep "$INTERVAL"; done
