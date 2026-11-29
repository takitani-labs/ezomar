#!/usr/bin/env bash
set -euo pipefail
# EXATO_VERIFY=false: pula conferência; não use na entrega da estação.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_VERIFY && exit 0
failed=0
ok() { say "✓ $*"; }
bad() { say "✗ $*"; failed=1; }
skip() { say "✓ $* (dispensado explicitamente ou não aplicável)"; }
if [ "${EXATO_FIREWALL:-true}" = false ]; then skip 'UFW'; else
  status="$(ufw status verbose)"
  if grep -q '^Status: active' <<<"$status" && grep -q 'Default: deny (incoming), allow (outgoing)' <<<"$status"; then
    ok 'UFW ativo, entrada negada e saída permitida; regras existentes preservadas.'
  else bad 'UFW fora da política.'; fi
fi
if [ "${EXATO_SSH:-false}" = true ]; then skip 'SSH preservado para ensaio'; else
  if [ "$EXATO_FLAVOR" = omarchy ]; then units=(sshd.service); else units=(ssh.service ssh.socket); fi
  for unit in "${units[@]}"; do
    if systemctl is-active --quiet "$unit" || systemctl is-enabled --quiet "$unit"; then bad "$unit ainda ativo/habilitado"; else ok "$unit inativo/desabilitado"; fi
  done
fi
if [ "${EXATO_LOCK:-true}" = false ]; then skip 'Bloqueio'; elif [ "$EXATO_FLAVOR" = omarchy ]; then
  if python3 - "$EXATO_USER_HOME/.config/omarchy/shell.json" <<'PY'
import json, sys
try:
    assert json.load(open(sys.argv[1]))['idle']['lock'] == 300
except (OSError, ValueError, KeyError, AssertionError):
    sys.exit(1)
PY
  then ok 'Bloqueio Omarchy configurado para 300s'; else bad 'Timeout de bloqueio Omarchy'; fi
  if pgrep -u "$(id -u "$EXATO_USER")" -x Hyprland >/dev/null; then
    if exato_user_command omarchy-shell lock status >/dev/null && \
        exato_user_command omarchy-shell idle status | grep -Eq '"enabled"[[:space:]]*:[[:space:]]*true'; then
      ok 'Shell: bloqueio disponível e idle habilitado'
    else bad 'Shell: confira lock status e idle status na sessão gráfica'; fi
  else
    say '✓ Configuração offline; confirme lock status e idle status após login gráfico.'
  fi
else
  if cmp -s "$EXATO_DIR/templates/hypridle.conf" "$EXATO_USER_HOME/.config/hypr/hypridle.conf" && \
      cmp -s "$EXATO_DIR/templates/hyprlock.conf" "$EXATO_USER_HOME/.config/hypr/hyprlock.conf" && \
      cmp -s "$EXATO_DIR/templates/exato.conf" "$EXATO_USER_HOME/.config/hypr/exato.conf" && \
      grep -Fxq 'source = ~/.config/hypr/exato.conf' "$EXATO_USER_HOME/.config/hypr/hyprland.conf" && \
      command -v hypridle >/dev/null && command -v hyprlock >/dev/null; then
    ok 'Hypridle/hyprlock: bloqueio aos 300s e início na sessão configurados'
  else bad 'Configuração hypridle/hyprlock incompleta'; fi
fi
if [ "${EXATO_LUKS_TRIM:-true}" = false ]; then skip 'TRIM'; elif exato_trim_probe; then
  if [ "$EXATO_FLAVOR" = omarchy ]; then
    if grep -q "cryptdevice=[^ ]*:${EXATO_LUKS_NAME}:[^ ]*allow-discards" /etc/default/limine; then ok 'TRIM no boot Limine'; else bad 'TRIM ausente no boot'; fi
  else
    if awk -v name="$EXATO_LUKS_NAME" '$1==name && ("," $4 ",") ~ /,discard,/ {ok=1} END {exit !ok}' /etc/crypttab; then ok 'TRIM no crypttab'; else bad 'TRIM ausente no crypttab'; fi
  fi
  if systemctl is-enabled --quiet fstrim.timer && systemctl is-active --quiet fstrim.timer; then ok 'fstrim.timer'; else bad 'fstrim.timer'; fi
  if [ "$(lsblk -dno DISC-MAX "$EXATO_LUKS_SOURCE" | tr -d ' ')" = 0B ]; then
    say '✓ Boot configurado; TRIM ao vivo pendente de reboot ou refresh com TTY.'
  else ok 'TRIM já atravessa o mapper'; fi
else skip 'Root sem LUKS ou disco sem TRIM'; fi
if [ "${EXATO_SECURE_BOOT:-true}" = false ]; then skip 'Secure Boot'; else
  if [ "$EXATO_FLAVOR" = ubuntu ]; then
    if mokutil --sb-state; then ok 'Estado Secure Boot consultado'; else bad 'Não foi possível consultar Secure Boot'; fi
  elif command -v sbctl >/dev/null; then
    if sbctl status; then ok 'Estado Secure Boot consultado'; else bad 'Não foi possível consultar Secure Boot'; fi
  else
    if bootctl status --no-pager; then ok 'Estado Secure Boot consultado'; else bad 'Não foi possível consultar Secure Boot'; fi
  fi
fi
if [ "${EXATO_TERAMIND:-true}" = false ] || [ -z "${EXATO_TERAMIND_DEB:-}" ]; then
  skip 'Teramind sem .deb ou desligado; instalação corporativa ainda depende do agente'
else
  tmagent_dir="${EXATO_ROOT:-}/etc/tmagent"
  cert="${EXATO_ROOT:-}/var/lib/tmagent/certs/quick-web-proxy.cer"
  if [ "$(stat -c '%a:%u' "$tmagent_dir" 2>/dev/null)" = 700:0 ] && \
      [ "$(stat -c '%a:%u' "$tmagent_dir/install.env" 2>/dev/null)" = 600:0 ] && \
      grep -q '^TMINSTANCE=.' "$tmagent_dir/install.env"; then ok 'Ambiente Teramind protegido'; else bad 'Ambiente Teramind incompleto ou permissões incorretas'; fi
  for unit in tmagent.service tmengine.service; do
    if systemctl is-active --quiet "$unit"; then ok "$unit"; else bad "$unit inativo (faça login gráfico e confira)"; fi
  done
  if [ "$EXATO_FLAVOR" = omarchy ]; then
    if pacman -Q tmagent-bin >/dev/null; then ok 'Pacote tmagent-bin'; else bad 'Pacote tmagent-bin'; fi
    if [ -f "$cert" ]; then
      if exato_teramind_ca_ready "$cert"; then
        ok 'CA Teramind presente no trust store'
      else bad 'CA Teramind ausente do trust store'; fi
    else bad 'CA Teramind pendente: quick-web-proxy.cer ainda não gerada; confira após login gráfico.'; fi
  elif dpkg-query -W -f='${Status}' tmagent | grep -qx 'install ok installed'; then ok 'Pacote oficial tmagent'; else bad 'Pacote oficial tmagent'; fi
fi
exit "$failed"
