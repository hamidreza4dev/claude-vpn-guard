# Shared helpers for the VPN guard (sourced by require-vpn.sh and vpn-watchdog.sh).
VPN_GUARD_DIR="$HOME/.claude/vpn-guard"
VPN_ACTIVE_DIR="$VPN_GUARD_DIR/active"   # one file per claude PID that is mid-turn

# Connected when a macOS VPN service reports Connected, or the default route uses a tunnel iface.
vpn_up() {
  [ -n "$VPN_GUARD_TEST_DOWN" ] && return 1
  /usr/sbin/scutil --nc list 2>/dev/null | grep -q '(Connected)' && return 0
  local iface
  iface=$(/sbin/route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
  case "$iface" in
    utun*|ppp*|ipsec*|tun*|tap*|wg*) return 0 ;;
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

VPN_GUARD_CONFIG="$VPN_GUARD_DIR/config"   # KILL_CLAUDE_APPS=1 -> kill all Claude apps/processes on VPN drop
load_config() { KILL_CLAUDE_APPS=0; [ -f "$VPN_GUARD_CONFIG" ] && source "$VPN_GUARD_CONFIG"; }

# PIDs of everything Claude: Claude Desktop (+ helpers, incl. its bundled Claude Code),
# the Proxified launcher, the Claude Code URL handler, and every `claude` CLI process.
# VPN_GUARD_TEST_ROOT (tests only) restricts matches to executables under that directory.
claude_all_pids() {
  ps -axo pid=,comm= | while read -r pid cmd; do   # comm = executable (argv[0]), not arguments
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
