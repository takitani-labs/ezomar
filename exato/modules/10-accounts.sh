#!/usr/bin/env bash
set -euo pipefail
# EXATO_ACCOUNTS=false: pula criação; 99 ainda exige admin válido para tirar sudo.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_ACCOUNTS && exit 0
if getent passwd "$EXATO_ADMIN" >/dev/null; then
  say 'Conta administrativa já existe.'
else
  useradd -m -s /bin/bash "$EXATO_ADMIN"
  say 'Conta administrativa criada para separar manutenção do trabalho diário.'
fi
if [[ " $(id -nG "$EXATO_ADMIN") " == *" $EXATO_ADMIN_GROUP "* ]]; then
  say 'Admin já pertence ao grupo administrativo.'
else
  usermod -aG "$EXATO_ADMIN_GROUP" "$EXATO_ADMIN"
fi
# Garante que o grupo realmente concede sudo, inclusive no Arch recém-instalado.
exato_write /etc/sudoers.d/90-exato-admin 440 <<EOF_RULE
%$EXATO_ADMIN_GROUP ALL=(ALL:ALL) ALL
EOF_RULE
visudo -cf /etc/sudoers.d/90-exato-admin
if passwd -S "$EXATO_ADMIN" | awk '$2=="P" || $2=="PS" {ok=1} END {exit !ok}'; then
  say 'Admin já tem senha; não a redefine.'
elif [ -t 0 ]; then
  say 'Defina a senha do admin; ela será lida apenas pelo passwd.'
  passwd "$EXATO_ADMIN"
else
  say 'Sem TTY: etapa passwd pulada. Defina a senha localmente antes de retirar sudo.'
fi
