#!/usr/bin/env bash
set -euo pipefail

# Reutiliza o transporte de vm-test.sh, mas só envia o perfil corporativo e libs.
# SSH precisa sobreviver ao ensaio para permitir repetir e inspecionar o resultado.
# EXATO_SSH=false testa o desligamento, encerrando o transporte; use o console.
# VM_HOST/PORT/USER/DEST e VM_SSH_OPTS selecionam o guest descartável.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
VM_HOST="${VM_HOST:-127.0.0.1}"
VM_PORT="${VM_PORT:-2223}"
VM_USER="${VM_USER:-$(id -un)}"
VM_DEST="${VM_DEST:-ezomar-exato}"
[[ "$VM_DEST" =~ ^[a-zA-Z0-9_./-]+$ ]] && [[ "$VM_DEST" != /* ]] && [[ "$VM_DEST" != *..* ]] || {
  echo '[exato][vm-test] VM_DEST deve ser relativo ao home, sem espaços nem ..' >&2; exit 1;
}
ssh_opts=(-p "$VM_PORT" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
if [ -n "${VM_SSH_OPTS:-}" ]; then
  read -r -a extra <<<"$VM_SSH_OPTS"
  ssh_opts+=("${extra[@]}")
fi
transport="ssh"
for opt in "${ssh_opts[@]}"; do transport+=" $(printf '%q' "$opt")"; done
# VM_DEST foi validado antes de expandir no cliente.
# shellcheck disable=SC2029
ssh "${ssh_opts[@]}" "$VM_USER@$VM_HOST" "mkdir -p $VM_DEST/exato $VM_DEST/install/lib"
rsync -azs --delete --exclude='*.deb' --exclude='*.pkg.tar.*' --exclude=src --exclude=pkg \
  -e "$transport" "$ROOT/exato/" "$VM_USER@$VM_HOST:$VM_DEST/exato/"
rsync -azs -e "$transport" "$ROOT/install/lib/exato.sh" "$ROOT/install/lib/luks-trim.sh" \
  "$VM_USER@$VM_HOST:$VM_DEST/install/lib/"
# Lista explícita: nunca transmite tenant, router ou .deb do host por acidente.
remote_env=(EXATO_DROP_SUDO=false "EXATO_SSH=${EXATO_SSH:-true}")
for name in EXATO_INSTALL_ONLY EXATO_INSTALL_SKIP EXATO_TERAMIND EXATO_LOCK EXATO_LUKS_TRIM EXATO_FIREWALL EXATO_SECURE_BOOT EXATO_PACKAGES EXATO_ACCOUNTS EXATO_UPDATES EXATO_VERIFY; do
  if [ -v "$name" ]; then remote_env+=("$name=${!name}"); fi
done
remote="cd $VM_DEST && sudo -n env"
for value in "${remote_env[@]}"; do remote+=" $(printf '%q' "$value")"; done
remote+=' bash exato/install-omarchy.sh'
echo '[exato][vm-test] Executando no guest sem TTY; passwd será pulado e sudo preservado.'
echo '[exato][vm-test] É necessário sudo sem prompt NA VM. Nenhum sudo é executado no host.'
ssh -T "${ssh_opts[@]}" "$VM_USER@$VM_HOST" "$remote" </dev/null
