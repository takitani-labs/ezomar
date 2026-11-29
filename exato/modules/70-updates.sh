#!/usr/bin/env bash
set -euo pipefail
# EXATO_UPDATES=false: preserva a política atual de atualizações.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_UPDATES && exit 0
if [ "$EXATO_FLAVOR" = omarchy ]; then
  say 'Atualize com omarchy update pela conta administrativa; não há pacman -Syu automático.'
else
  exato_write /etc/apt/apt.conf.d/20auto-upgrades 644 <<'CONF'
// Correções de segurança automáticas reduzem a janela de exposição.
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
CONF
  if systemctl is-enabled --quiet unattended-upgrades.service && systemctl is-active --quiet unattended-upgrades.service; then
    say 'unattended-upgrades já habilitado e ativo.'
  else
    systemctl enable --now unattended-upgrades.service
  fi
  systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
fi
