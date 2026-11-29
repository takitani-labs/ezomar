#!/usr/bin/env bash
set -euo pipefail
# EXATO_LUKS_TRIM=false: não permite discard (ele revela quais blocos estão livres).
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
# shellcheck source=install/lib/luks-trim.sh
. "$EXATO_DIR/../install/lib/luks-trim.sh"
exato_off EXATO_LUKS_TRIM && exit 0
exato_trim_probe || exit 0
name="$EXATO_LUKS_NAME"
if [ "$EXATO_FLAVOR" = omarchy ]; then
  conf=/etc/default/limine
  editor=luks_limine_edit
else
  conf=/etc/crypttab
  editor=luks_crypttab_edit
fi
before="$(sha256sum "$conf")"
# Um backup único preserva o estado anterior ao piloto.
[ -e "$conf.bak-exato" ] || cp -p "$conf" "$conf.bak-exato"
if ! "$editor" "$conf" "$name"; then say 'Linha do root ausente; confira o boot antes de editar manualmente.'; exit 1; fi
pending=/var/lib/exato/trim-boot.pending
if [ "$before" != "$(sha256sum "$conf")" ]; then
  mkdir -p /var/lib/exato
  touch "$pending"
fi
# Se o gerador falhou na execução anterior, tenta novamente mesmo sem nova edição.
if [ -e "$pending" ]; then
  if [ "$EXATO_FLAVOR" = omarchy ]; then limine-update; else update-initramfs -u; fi
  rm -f "$pending"
  say 'TRIM configurado no boot; reinicie para aplicar.'
else
  say 'Boot já permite TRIM; nenhuma edição necessária.'
fi
if [ "$(lsblk -dno DISC-MAX "$EXATO_LUKS_SOURCE" | tr -d ' ')" = 0B ]; then
  if [ -t 0 ]; then
    say 'Cryptsetup pedirá a senha do disco para permitir TRIM agora.'
    cryptsetup --allow-discards --persistent refresh "$name"
  else
    say 'Sem TTY: refresh ao vivo pulado; vale após reiniciar.'
  fi
else
  say 'TRIM já atravessa o LUKS ao vivo.'
fi
if systemctl is-enabled --quiet fstrim.timer && systemctl is-active --quiet fstrim.timer; then
  say 'fstrim.timer já habilitado e ativo.'
else
  systemctl enable --now fstrim.timer
fi
