# claude-vpn-guard

Stops Claude from talking to the internet when your VPN is off (macOS).

- **Blocks prompts** in Claude Code when the VPN is down.
- **Stops running turns** if the VPN drops mid-turn (before/after each tool call).
- **Watchdog** checks every 2s and interrupts busy Claude Code sessions, even while Claude is only writing text.
- **Kill mode (optional):** kills Claude Desktop and *all* Claude processes when the VPN drops.
- **Strict mode (optional):** when the VPN connects (and every 10 min), checks your VPN IP's trust score. Below 75, or if it can't be checked: you get an alert and Claude is blocked just like with no VPN.

The VPN counts as connected if macOS reports a VPN service as Connected, or the default route goes through a tunnel (`utun`, `wg`, `ppp`, `ipsec`, `tun`, `tap`).

## Install

```sh
brew install jq   # if missing
git clone https://github.com/hamidreza4dev/claude-vpn-guard.git
cd claude-vpn-guard && ./install.sh                 # add --strict-mode and/or --kill-mode to enable them
```

Then restart your Claude Code sessions. If the installer says it added `~/.local/bin` to your PATH, open a new terminal first.

## Use

```sh
vpn-guard status          # VPN state, mode, watchdog, Claude processes
vpn-guard kill-mode on    # also kill Claude Desktop + all Claude processes on VPN drop
vpn-guard kill-mode off   # default: only interrupt busy Claude Code sessions
vpn-guard strict-mode on  # require VPN IP trust score >= 75 (or: vpn-guard --strict-mode)
vpn-guard check           # check the trust score now
vpn-guard log             # recent actions
```

`vpn-guard: command not found`? Open a new terminal, or run it directly: `~/.claude/hooks/vpn-guard`.

Strict mode looks up your IP with `https://claude.ai/cdn-cgi/trace`, then its score with `https://ip.net.coffee/api/iprisk/<ip>`. Change the minimum with `TRUST_MIN=80` in `~/.claude/vpn-guard/config`.

## Uninstall

```sh
./uninstall.sh
```
