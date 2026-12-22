#!/usr/bin/env bash
set -euo pipefail

# Encerra as runs do tropa que o Flávio não encerrou, a cada 30 minutos.
#
# Encerrar a run é missão do Flávio, a sessão que orquestra. Só que a sessão
# cai, bate no limite da conta ou fica horas esperando uma resposta, e aí não
# sobra ninguém para fechar as abas: em 2026-12-22 dez runs de 74 tinham levado
# mais de dez horas para fechar depois da última lane, e três estavam abertas
# sem dono. O `tropa sweep` fecha as abas da run com todas as lanes resolvidas há
# uma hora e da que está parada no meio há doze. Não toca em run com agente
# trabalhando, no workspace em foco nem em aba que não é da tropa, e não remove
# worktree: `tropa down` limpa depois, `tropa reopen` retoma.
#
#   tropa sweep --dry-run                       o que ele encerraria agora
#   journalctl --user -u ezomar-tropa-sweep     o que cada rodada fez
#   systemctl --user disable --now ezomar-tropa-sweep.timer   desliga

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/tropa-sweep"
UNIT_DIR="$HOME/.config/systemd/user"

say() { echo "[ezomar][tropa-sweep] $*"; }

for unit in ezomar-tropa-sweep.service ezomar-tropa-sweep.timer; do
  [ -f "$TPL/$unit" ] || { say "Template ausente: $TPL/$unit" >&2; exit 1; }
done
# Um tropa antigo não conhece o comando, e o timer falharia calado a cada rodada.
if ! "$HOME/.local/bin/tropa" help 2>/dev/null | grep -q 'tropa sweep'; then
  say "O tropa em ~/.local/bin não existe ou não tem o sweep; rode antes o módulo 71-tropa.sh." >&2
  exit 1
fi

for unit in ezomar-tropa-sweep.service ezomar-tropa-sweep.timer; do
  install -D -m 0644 "$TPL/$unit" "$UNIT_DIR/$unit"
done
systemctl --user daemon-reload
if ! systemctl --user enable --now ezomar-tropa-sweep.timer >/dev/null 2>&1; then
  say "Não consegui ligar o timer; veja: systemctl --user status ezomar-tropa-sweep.timer" >&2
  exit 1
fi
say "Timer: $(systemctl --user is-active ezomar-tropa-sweep.timer 2>/dev/null || echo inativo). Prévia: tropa sweep --dry-run"
