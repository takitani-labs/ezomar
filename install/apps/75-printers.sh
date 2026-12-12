#!/usr/bin/env bash
set -euo pipefail

# Recria as impressoras do CUPS.
#
# A fila do CUPS mora em /etc/cups, fora do $HOME, e volta vazia num format.
# Impressora de rede moderna fala IPP Everywhere, então basta o endereço: o
# driver é o `everywhere`, sem PPD de fabricante. A lista mora em
# ~/.config/ezomar/config.sh, uma por item, no formato nome|uri:
#
#   EZOMAR_PRINTERS="Brother-HL-L3240CDW-series|ipp://192.168.1.55/ipp/print"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

say() { echo "[ezomar][printers] $*"; }

if [ -z "${EZOMAR_PRINTERS:-}" ]; then
  say "Sem EZOMAR_PRINTERS em $EZOMAR_CONFIG_FILE; nada a fazer."
  exit 0
fi

if ! command -v lpadmin >/dev/null 2>&1; then
  say "CUPS não instalado (o Omarchy traz; aqui falta lpadmin)." >&2
  exit 1
fi

systemctl is-active --quiet cups.service || sudo systemctl enable --now cups.service

# set -f: um '?' ou '[...]' numa URI seria expandido como glob contra o diretório
# atual. Uma impressora desligada no dia do format não pode impedir as outras:
# cada falha é contada e o módulo só falha no fim.
set -f
failed=0
for item in $EZOMAR_PRINTERS; do
  name="${item%%|*}"
  uri="${item#*|}"
  if [ -z "$name" ] || [ "$name" = "$item" ] || [ -z "$uri" ]; then
    say "Item inválido '$item'; o formato é nome|uri." >&2
    failed=1
    continue
  fi
  if lpstat -v "$name" 2>/dev/null | grep -qF "$uri"; then
    say "$name já existe."
    continue
  fi
  if sudo lpadmin -p "$name" -E -v "$uri" -m everywhere; then
    say "$name criada em $uri."
  else
    say "$name falhou (impressora desligada ou fora da rede?); rode de novo depois." >&2
    failed=1
  fi
done
set +f
exit "$failed"
