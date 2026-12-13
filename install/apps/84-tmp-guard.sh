#!/usr/bin/env bash
set -euo pipefail

# Instala o aviso de /tmp cheio.
#
# Duas vezes o /tmp encheu aqui e o sintoma apareceu longe da causa: um backup
# truncado no meio da compressão, e um terminal que parou de devolver saída.
# Nos dois casos o tempo foi gasto investigando o sintoma.
#
# O mesmo script avisa de worktree git dentro de /tmp: a limpeza automática
# esvazia a pasta, e sete deles foram achados ocos em 12/2026.
#
# Botões. Quem lê é o ezomar-tmp-guard, a cada execução do timer, então valem
# no ambiente do serviço (systemctl --user edit ezomar-tmp-guard.service):
#   EZOMAR_DISK_WARN           porcentagem de disco que dispara o aviso (padrão 85)
#   EZOMAR_TMP_WORKTREE_WARN   "off" desliga o aviso de worktree em /tmp

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/tmp-guard"
BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"

say() { echo "[ezomar][tmp-guard] $*"; }

for f in ezomar-tmp-guard ezomar-tmp-guard.service ezomar-tmp-guard.timer; do
  [ -f "$TPL/$f" ] || { say "Template ausente: $TPL/$f" >&2; exit 1; }
done

install -D -m 0755 "$TPL/ezomar-tmp-guard" "$BIN_DIR/ezomar-tmp-guard"
install -D -m 0644 "$TPL/ezomar-tmp-guard.service" "$UNIT_DIR/ezomar-tmp-guard.service"
install -D -m 0644 "$TPL/ezomar-tmp-guard.timer" "$UNIT_DIR/ezomar-tmp-guard.timer"
systemctl --user daemon-reload
# Timer que não liga é falha: escondida atrás de `|| true`, o resumo do apps.sh
# dizia que deu certo e nada ficava agendado.
if ! systemctl --user enable --now ezomar-tmp-guard.timer >/dev/null 2>&1; then
  say "Não consegui ligar o ezomar-tmp-guard.timer; veja: systemctl --user status ezomar-tmp-guard.timer" >&2
  exit 1
fi
say "Avisa quando o disco passar de ${EZOMAR_DISK_WARN:-85}%, dizendo quem ocupa. Log: ~/.local/state/ezomar/tmp-guard.log"
say "Avisa também de worktree git em /tmp, a tempo de mover com git worktree move (EZOMAR_TMP_WORKTREE_WARN=off desliga)."
