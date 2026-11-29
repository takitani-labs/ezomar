#!/usr/bin/env bash
set -euo pipefail
# EXATO_SSH=true: conserva SSH no ensaio remoto; padrão false desliga o servidor.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
if [ "${EXATO_SSH:-false}" = true ]; then say 'SSH preservado por EXATO_SSH=true.'; exit 0; fi
if [ "$EXATO_FLAVOR" = omarchy ]; then
  exato_service_off sshd.service
else
  exato_service_off ssh.socket
  exato_service_off ssh.service
fi
