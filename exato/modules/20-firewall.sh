#!/usr/bin/env bash
set -euo pipefail
# EXATO_FIREWALL=false: mantém o firewall atual durante um ensaio isolado.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_FIREWALL && exit 0
status="$(LC_ALL=C ufw status verbose)"
if grep -q 'Default: deny (incoming), allow (outgoing)' <<<"$status" && grep -q '^Status: active' <<<"$status"; then
  say 'UFW já ativo com entrada negada e saída permitida.'
else
  # Não faz reset: as regras existentes, inclusive DNS do Docker, sobrevivem.
  ufw default deny incoming
  ufw default allow outgoing
  ufw --force enable
fi
ufw status verbose
