#!/usr/bin/env bash
set -euo pipefail

# Liga o linger do usuário, para as units de usuário subirem no boot.
#
# Quase tudo o que o ezomar instala é unit de usuário: o backup noturno do
# borgmatic, o ollama, o herdr que religa a frota sozinho depois de um corte de
# energia, os timers de limpeza. Sem linger, o systemd só inicia a instância de
# usuário quando alguém faz login, então depois de um reboot sem login (ou de um
# boot que parou na senha do LUKS e só foi destravado por ssh) nada disso roda.
# O takidesk tinha linger ligado à mão e nenhum módulo fazia isso; a varredura
# antes do format de dezembro de 2026 achou o buraco.

say() { echo "[ezomar][linger] $*"; }

if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null || true)" = yes ]; then
  say "Linger já ligado para $USER."
  exit 0
fi

sudo loginctl enable-linger "$USER"
say "Linger ligado para $USER: as units de usuário passam a subir no boot."
