# Shared helpers for the VPN guard (sourced by require-vpn.sh, vpn-watchdog.sh, vpn-guard).
VPN_GUARD_DIR="$HOME/.claude/vpn-guard"
VPN_ACTIVE_DIR="$VPN_GUARD_DIR/active"   # one file per claude PID that is mid-turn
VPN_GUARD_CONFIG="$VPN_GUARD_DIR/config"
TRUST_STATE="$VPN_GUARD_DIR/trust"       # last strict-mode trust check result

# Config (in $VPN_GUARD_CONFIG):
#   KILL_CLAUDE_APPS=1  kill Claude Desktop + all Claude processes when not allowed
#   STRICT_MODE=1       also require the VPN's IP trust score to be >= TRUST_MIN
#   TRUST_MIN=75        minimum trust score;  TRUST_RECHECK=600  seconds between re-checks
load_config() {
  KILL_CLAUDE_APPS=0; STRICT_MODE=0; TRUST_MIN=75; TRUST_RECHECK=600
  [ -f "$VPN_GUARD_CONFIG" ] && source "$VPN_GUARD_CONFIG"
}
set_config() {   # set_config KEY VALUE
  mkdir -p "$VPN_GUARD_DIR"; touch "$VPN_GUARD_CONFIG"
  grep -v "^$1=" "$VPN_GUARD_CONFIG" > "$VPN_GUARD_CONFIG.tmp"; echo "$1=$2" >> "$VPN_GUARD_CONFIG.tmp"
  mv "$VPN_GUARD_CONFIG.tmp" "$VPN_GUARD_CONFIG"
}

# Connected when a macOS VPN service reports Connected, or the default route uses a tunnel iface.
# Also sets VPN_FP, a fingerprint of the current VPN (connected service IDs + default iface).
vpn_up() {
  VPN_FP=""
  [ -n "$VPN_GUARD_TEST_DOWN" ] && return 1
  local services iface
  services=$(/usr/sbin/scutil --nc list 2>/dev/null | grep '(Connected)' | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | sort | tr '\n' ,)
  iface=$(/sbin/route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
  VPN_FP="$services|$iface"
  [ -n "$VPN_GUARD_TEST_FP" ] && VPN_FP="$VPN_GUARD_TEST_FP"
  [ -n "$services" ] && return 0
  case "$iface" in
    utun*|ppp*|ipsec*|tun*|tap*|wg*) return 0 ;;
  esac
  return 1
}

# Strict mode: look up the public IP via Claude's trace endpoint, then its trust score.
# Writes $TRUST_STATE (status=ok|low|error, score, ip, fp, at). Echoes the status.
trust_check() {
  local trace ip json score status
  trace=$(curl -sS --max-time 8 --url "${VPN_GUARD_TRACE_URL:-https://claude.ai/cdn-cgi/trace}" 2>/dev/null)
  ip=$(printf '%s\n' "$trace" | awk -F= '$1=="ip"{print $2}')
  if [ -n "$ip" ]; then
    json=$(curl -sS --max-time 8 --url "${VPN_GUARD_IPRISK_URL:-https://ip.net.coffee/api/iprisk}/$ip" 2>/dev/null)
    score=$(printf '%s' "$json" | /usr/bin/jq -r '.trust_score // empty' 2>/dev/null)
  fi
  if ! [[ "$score" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then status=error; score=""
  elif awk -v s="$score" -v m="$TRUST_MIN" 'BEGIN{exit !(s < m)}'; then status=low
  else status=ok; fi
  mkdir -p "$VPN_GUARD_DIR"
  printf 'T_STATUS=%s\nT_SCORE=%s\nT_IP=%s\nT_FP=%q\nT_AT=%s\n' "$status" "$score" "$ip" "$VPN_FP" "$(date +%s)" > "$TRUST_STATE.tmp"
  mv "$TRUST_STATE.tmp" "$TRUST_STATE"
  echo "$status"
}
load_trust() { T_STATUS=""; T_SCORE=""; T_IP=""; T_FP=""; T_AT=0; [ -f "$TRUST_STATE" ] && source "$TRUST_STATE"; }

# Is Claude allowed to run right now? Sets GUARD_REASON when not. Call load_config first.
guard_ok() {
  GUARD_REASON=""
  if ! vpn_up; then GUARD_REASON="Not connected to a VPN"; return 1; fi
  [ "$STRICT_MODE" = "1" ] || return 0
  load_trust
  if [ "$T_FP" != "$VPN_FP" ]; then GUARD_REASON="Strict mode: still verifying this VPN's trust score"; return 1; fi
  case "$T_STATUS" in
    ok)  return 0 ;;
    low) GUARD_REASON="Strict mode: VPN IP $T_IP trust score $T_SCORE is below $TRUST_MIN" ;;
    *)   GUARD_REASON="Strict mode: could not verify the VPN's trust score" ;;
  esac
  return 1
}

# Walk up from the hook's parent to the owning `claude` process; print its PID.
find_claude_pid() {
  local p=$PPID cmd i
  for i in 1 2 3 4 5 6 7 8; do
    [ -z "$p" ] || [ "$p" -le 1 ] && return 1
    cmd=$(ps -o command= -p "$p" 2>/dev/null) || return 1
    case "${cmd%% *}" in
      claude|*/claude) echo "$p"; return 0 ;;
    esac
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
  done
  return 1
}

# PIDs of everything Claude: Claude Desktop (+ helpers, incl. its bundled Claude Code),
# the Proxified launcher, the Claude Code URL handler, and every `claude` CLI process.
# Matches the executable (argv[0]), not arguments. VPN_GUARD_TEST_ROOT (tests only) restricts matches.
claude_all_pids() {
  ps -axo pid=,comm= | while read -r pid cmd; do
    [ "$pid" = "$$" ] && continue
    if [ -n "$VPN_GUARD_TEST_ROOT" ]; then
      case "$cmd" in "$VPN_GUARD_TEST_ROOT"/*) ;; *) continue ;; esac
    fi
    case "$cmd" in
      */Claude.app/Contents/*|*"/Claude Proxified.app/Contents/"*|*"/Claude Code URL Handler.app/Contents/"*)
        echo "$pid"; continue ;;
    esac
    case "$cmd" in
      claude|*/claude) echo "$pid" ;;
    esac
  done
}
