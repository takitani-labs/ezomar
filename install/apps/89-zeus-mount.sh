#!/usr/bin/env bash
set -euo pipefail

# Shares do NAS (ZEUS) como montagens CIFS do kernel, com automount.
#
# Até 20/11/2026 eles eram montados pelo gvfs no login. O gvfs larga a montagem
# sem aviso quando o QNAP derruba a sessão ociosa e não tenta de novo: os cinco
# shares sumiam juntos (três vezes em três semanas, sem nada no log), enquanto o
# /mnt/zeus-backup, CIFS de kernel com automount desde o começo, nunca caiu.
# Agora os cinco seguem o mesmo molde dele: uma linha no /etc/fstab com
# x-systemd.automount, que monta no primeiro acesso, solta após 10 min parado e
# monta de novo no acesso seguinte, sem depender de sessão nem de chaveiro.
#
# A credencial é a conta admin do NAS, a mesma que o gvfs usava, porque três dos
# cinco shares pedem login. A senha sai do chaveiro do usuário e vai por stdin
# para um arquivo só de root (/etc/samba/credentials/zeus-shares, modo 600);
# não passa por argv nem fica no repositório. Grave-a uma vez com:
#   secret-tool store --label='ZEUS SMB' \
#     server 192.168.1.3 protocol smb user admin service zeus-mount
#
# Os links em ~/mnt/zeus continuam no mesmo lugar e passam a apontar para
# /mnt/zeus/<share>. Rodar de novo é seguro: o bloco do fstab fica entre
# marcadores e é trocado inteiro.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/zeus-mount"
BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"
SERVER="${ZEUS_HOST:-192.168.1.3}"
USER_NAME="${ZEUS_USER:-admin}"
MNT_DIR=/mnt/zeus
CRED=/etc/samba/credentials/zeus-shares
SHARES=(Multimedia Exato ExatoDigital Takitani Public)
BEGIN='# >>> ezomar: shares do ZEUS >>>'
END='# <<< ezomar: shares do ZEUS <<<'

say() { echo "[ezomar][zeus] $*"; }

[ -f "$TPL/zeus-mount" ] || { say "Template ausente: $TPL/zeus-mount" >&2; exit 1; }
install -D -m 0755 "$TPL/zeus-mount" "$BIN_DIR/zeus-mount"

command -v mount.cifs >/dev/null 2>&1 || {
  say "cifs-utils ausente; rode: sudo pacman -S --needed cifs-utils" >&2
  exit 1
}

# O serviço de login do gvfs não tem mais o que montar.
if [ -f "$UNIT_DIR/ezomar-zeus-mount.service" ]; then
  systemctl --user disable --now ezomar-zeus-mount.service >/dev/null 2>&1 || true
  rm -f "$UNIT_DIR/ezomar-zeus-mount.service"
  systemctl --user daemon-reload
fi
for s in "${SHARES[@]}"; do
  gio mount -u "smb://$SERVER/$s" >/dev/null 2>&1 || true
done

if ! sudo test -s "$CRED"; then
  pass="$(secret-tool lookup server "$SERVER" protocol smb user "$USER_NAME" service zeus-mount 2>/dev/null || true)"
  if [ -z "$pass" ]; then
    # No disco recém-formatado o chaveiro só volta no restore-ai, que roda
    # depois do install.sh. Sem a senha não há o que escrever no fstab, mas isso
    # é etapa adiada, não falha: o format-day roda este módulo de novo depois do
    # restore-ai, e fora dele basta rodar o comando abaixo.
    say "Senha do NAS ainda não está no chaveiro; shares do ZEUS adiados." >&2
    say "Se ela não voltar com o restore-ai, grave com:" >&2
    say "  secret-tool store --label='ZEUS SMB' server $SERVER protocol smb user $USER_NAME service zeus-mount" >&2
    say "Depois rode de novo:" >&2
    say "  bash $SCRIPT_DIR/89-zeus-mount.sh" >&2
    exit 0
  fi
  printf 'username=%s\npassword=%s\n' "$USER_NAME" "$pass" \
    | sudo install -D -m 600 -o root -g root /dev/stdin "$CRED"
  unset pass
  say "Credencial gravada em $CRED (root, 600)."
fi

block="$BEGIN"$'\n'
for s in "${SHARES[@]}"; do
  name="$(echo "$s" | tr '[:upper:]' '[:lower:]')"
  sudo mkdir -p "$MNT_DIR/$name"
  block+="//$SERVER/$s $MNT_DIR/$name cifs credentials=$CRED,uid=$(id -u),gid=$(id -g),file_mode=0644,dir_mode=0755,vers=3.0,iocharset=utf8,nofail,_netdev,x-systemd.automount,x-systemd.idle-timeout=600,x-systemd.mount-timeout=20 0 0"$'\n'
done
block+="$END"

tmp="$(mktemp)"
awk -v b="$BEGIN" -v e="$END" '$0==b{skip=1; next} $0==e{skip=0; next} !skip' /etc/fstab >"$tmp"
printf '%s\n' "$block" >>"$tmp"
if ! cmp -s "$tmp" /etc/fstab; then
  sudo cp /etc/fstab /etc/fstab.bak-ezomar-zeus
  sudo install -m 644 -o root -g root "$tmp" /etc/fstab
  say "fstab atualizado (backup em /etc/fstab.bak-ezomar-zeus)."
fi
rm -f "$tmp"

sudo systemctl daemon-reload
for s in "${SHARES[@]}"; do
  name="$(echo "$s" | tr '[:upper:]' '[:lower:]')"
  sudo systemctl start "$(systemd-escape -p --suffix=automount "$MNT_DIR/$name")"
done

# Com o gvfs os shares apareciam sozinhos na lateral do gerenciador de arquivos.
# Montagens de kernel com automount ficam desmontadas quando paradas e não
# aparecem lá; um favorito do GTK por share devolve os atalhos (o Nautilus lê
# esse arquivo). Entrar no favorito dispara o automount.
BOOKMARKS="$HOME/.config/gtk-3.0/bookmarks"
mkdir -p "$(dirname -- "$BOOKMARKS")"
for s in "${SHARES[@]}"; do
  name="$(echo "$s" | tr '[:upper:]' '[:lower:]')"
  if ! grep -qs "^file://$HOME/mnt/zeus/$name\( \|$\)" "$BOOKMARKS"; then
    printf 'file://%s/mnt/zeus/%s ZEUS %s\n' "$HOME" "$name" "$s" >>"$BOOKMARKS"
    say "Favorito ZEUS $s adicionado ao gerenciador de arquivos."
  fi
done

# Um share fora do ar (NAS desligado, rede caída) não desfaz nada do que foi
# configurado acima; o automount tenta de novo no próximo acesso.
if ! "$BIN_DIR/zeus-mount"; then
  say "Aviso: nem todos os shares responderam agora. Confira depois com: zeus-mount status" >&2
fi
