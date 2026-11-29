#!/usr/bin/env bash
set -euo pipefail
# EXATO_DROP_SUDO=false: piloto mantém sudo. Nunca remover antes da conferência.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_DROP_SUDO && exit 0
if [ "${EXATO_RUN_FAILED:-true}" != false ]; then
  say 'Houve falha ou execução fora do runner; preservando sudo.'; exit 0
fi
exato_drop_sudo
