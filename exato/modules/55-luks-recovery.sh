#!/usr/bin/env bash
set -euo pipefail
# EXATO_LUKS_RECOVERY=false: pula orientação; nenhuma senha é gerada ou salva.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_LUKS_RECOVERY && exit 0
say 'Identifique a partição LUKS com lsblk -f e confirme com cryptsetup luksDump <partição>.'
say 'Adicione uma senha de recuperação distinta: sudo cryptsetup luksAddKey <partição-LUKS>.'
say 'O cryptsetup pede as senhas no terminal; não use argumentos, arquivos ou variáveis para elas.'
say "Guarde no cofre Employee do 1Password, item: Exato $(hostname) LUKS recovery."
say 'Teste a senha com sudo cryptsetup open --test-passphrase <partição-LUKS> antes de encerrar o piloto.'
