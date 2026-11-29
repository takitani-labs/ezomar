#!/usr/bin/env bash
set -euo pipefail
# EXATO_SECURE_BOOT=false: pula relatório; nunca matricula nem altera chaves.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_SECURE_BOOT && exit 0
if [ "$EXATO_FLAVOR" = ubuntu ]; then
  mokutil --sb-state
  say 'Ubuntu usa shim-signed por padrão; confira o estado acima. Nenhuma chave foi alterada.'
else
  if command -v sbctl >/dev/null; then sbctl status; else bootctl status --no-pager; fi
  while IFS= read -r line; do say "$line"; done <<'GUIDE'
Guia manual para UEFI/Limine (não executado): tenha a recuperação LUKS antes de começar.
1. sudo pacman -S --needed sbctl (preparação manual); coloque o firmware em Setup Mode; mantenha Secure Boot desligado durante a preparação.
2. sudo sbctl create-keys
3. sudo sbctl enroll-keys -m  (inclui certificados Microsoft; confira compatibilidade do firmware)
4. Em /etc/default/limine: ENABLE_ENROLL_LIMINE_CONFIG=yes e ENABLE_LIMINE_FALLBACK=no.
5. sudo limine-update
6. sudo limine-enroll-config
7. ESP_PATH vem de /etc/default/limine (Omarchy normalmente /boot):
   sudo sbctl sign -s /boot/EFI/limine/limine_x64.efi
   Se usa fallback: sudo limine-install --fallback; sudo sbctl sign -s /boot/EFI/BOOT/BOOTX64.EFI
8. sudo sbctl sign-all; sudo sbctl verify
Confira também os UKIs listados por sbctl verify e registre cada um com sbctl sign -s <caminho>.
Só então ative Secure Boot no firmware, reinicie e confira sbctl status.
Após mudar limine.conf, reexecute limine-enroll-config e assine novamente; confira hooks do limine-entry-tool.
Referência local: /usr/share/doc/limine-entry-tool/README.md e /usr/share/doc/limine/USAGE.md.
GUIDE
fi
