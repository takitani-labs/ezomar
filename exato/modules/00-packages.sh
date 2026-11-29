#!/usr/bin/env bash
set -euo pipefail
# EXATO_PACKAGES=false: pula dependências; útil somente se já foram preparadas.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_off EXATO_PACKAGES && exit 0
if [ "$EXATO_FLAVOR" = omarchy ]; then
  packages=(ufw cryptsetup sudo python p11-kit ca-certificates-utils)
  if pacman -Q "${packages[@]}" >/dev/null 2>&1; then
    say 'Dependências já instaladas; nenhuma mudança.'; exit 0
  fi
  pacman -S --needed --noconfirm "${packages[@]}"
else
  packages=(hyprland hyprlock hypridle xdg-desktop-portal-hyprland waybar foot
    wofi dbus-user-session gdm3 ufw cryptsetup mokutil unattended-upgrades python3 sudo)
  missing=false
  for package in "${packages[@]}"; do
    if [ "$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)" != 'install ok installed' ]; then missing=true; fi
  done
  if [ "$missing" = false ]; then say 'Dependências já instaladas; nenhuma mudança.'; exit 0; fi
  # O Ubuntu 26.04 entrega Hyprland no universe; GDM continua sendo o seletor.
  apt-get update
  apt-get install -y software-properties-common
  add-apt-repository -y universe
  apt-get update
  apt-get install -y "${packages[@]}"
fi
say 'Dependências preparadas para o perfil corporativo.'
