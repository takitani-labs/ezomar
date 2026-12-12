#!/usr/bin/env bash
set -euo pipefail

# Registra a térmica do processador, que nada aqui registrava.
#
# A pergunta que motivou isto foi "estou torrando o processador?", e ela não
# tinha como ser respondida: sem sysstat, sem log de sensores, sem nada. Só dava
# para olhar o instante e opinar. Uma semana de amostras troca opinião por dado.
#
# Um minuto entre amostras, ~1440 linhas por dia, algo como 100 KB por mês.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/thermal-log"
BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"

say() { echo "[ezomar][thermal] $*"; }

if ! command -v sensors >/dev/null 2>&1; then
  say "lm_sensors não instalado; sem ele não há o que amostrar." >&2
  exit 0
fi

# O chip de sensores da placa-mãe (Nuvoton nas ASUS daqui) não carrega sozinho:
# sem o módulo, o `sensors` só enxerga o processador e o NVMe, e as ventoinhas e
# a VRM somem do log. O módulo vem de ~/.config/ezomar/config.sh, porque depende
# da placa, e vai para /etc/modules-load.d, que um format apaga:
#
#   EZOMAR_SENSOR_MODULES="nct6775"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"
# O arquivo só é escrito depois que o modprobe deu certo: um módulo errado para a
# placa viraria uma falha do systemd-modules-load em todo boot.
for mod in ${EZOMAR_SENSOR_MODULES:-}; do
  conf="/etc/modules-load.d/$mod.conf"
  if [ ! -d "/sys/module/$mod" ] && ! sudo modprobe "$mod"; then
    say "modprobe $mod falhou; confira a placa. Nada gravado em $conf." >&2
    continue
  fi
  if [ ! -f "$conf" ]; then
    echo "$mod" | sudo tee "$conf" >/dev/null
    say "$mod passa a carregar no boot ($conf)."
  fi
done

install -D -m 0755 "$TPL/ezomar-thermal-log" "$BIN_DIR/ezomar-thermal-log"
install -D -m 0644 "$TPL/ezomar-thermal-log.service" "$UNIT_DIR/ezomar-thermal-log.service"
install -D -m 0644 "$TPL/ezomar-thermal-log.timer" "$UNIT_DIR/ezomar-thermal-log.timer"

systemctl --user daemon-reload
# Timer que não liga é falha: escondida atrás de `|| true`, o resumo do apps.sh
# dizia que deu certo e nada ficava agendado.
if ! systemctl --user enable --now ezomar-thermal-log.timer >/dev/null 2>&1; then
  say "Não consegui ligar o ezomar-thermal-log.timer; veja: systemctl --user status ezomar-thermal-log.timer" >&2
  exit 1
fi

say "Amostrando a cada minuto. Resumo: ezomar-thermal-log report"
