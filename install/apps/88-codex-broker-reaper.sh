#!/usr/bin/env bash
set -euo pipefail

# Stops the Codex plugin brokers that nobody shuts down, every 30 minutes.
#
# The Codex plugin for Claude Code starts one detached broker per working
# directory and stops it only from SessionEnd, only for the session's own
# directory. Companion calls inside worktrees (triad, tropa) and sessions that
# die without SessionEnd leave the broker running forever, with a `codex
# app-server` and all its MCP servers under it. On 2026-12-08 that was 176
# brokers and 550 chrome-devtools-mcp servers attached to Chrome.
#
#   ezomar-codex-broker-reaper --dry-run           what it would stop
#   journalctl --user -u ezomar-codex-broker-reaper  what each run did

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/codex-broker-reaper"
BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"

say() { echo "[ezomar][codex-broker-reaper] $*"; }

for f in ezomar-codex-broker-reaper ezomar-codex-broker-reaper.service ezomar-codex-broker-reaper.timer; do
  [ -f "$TPL/$f" ] || { say "Template ausente: $TPL/$f" >&2; exit 1; }
done

install -D -m 0755 "$TPL/ezomar-codex-broker-reaper" "$BIN_DIR/ezomar-codex-broker-reaper"
install -D -m 0644 "$TPL/ezomar-codex-broker-reaper.service" "$UNIT_DIR/ezomar-codex-broker-reaper.service"
install -D -m 0644 "$TPL/ezomar-codex-broker-reaper.timer" "$UNIT_DIR/ezomar-codex-broker-reaper.timer"
systemctl --user daemon-reload
# A timer that fails to enable used to be swallowed here, and the summary
# reported success with nothing scheduled. Fail the module instead.
if ! systemctl --user enable --now ezomar-codex-broker-reaper.timer >/dev/null 2>&1; then
  say "Could not enable ezomar-codex-broker-reaper.timer; see: systemctl --user status ezomar-codex-broker-reaper.timer" >&2
  exit 1
fi
say "Timer: $(systemctl --user is-active ezomar-codex-broker-reaper.timer 2>/dev/null || echo inativo). Prévia: ezomar-codex-broker-reaper --dry-run"
