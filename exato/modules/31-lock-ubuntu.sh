#!/usr/bin/env bash
set -euo pipefail
# EXATO_LOCK=false: não muda bloqueio nem a configuração da sessão Ubuntu.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
[ "$EXATO_FLAVOR" = ubuntu ] || exit 0
exato_off EXATO_LOCK && exit 0
# Defaults no home do funcionário: o Hyprland os carrega diretamente e não
# depende de um template da distro; a conta administrativa conserva sua sessão.
config="$EXATO_USER_HOME/.config/hypr"
created=()
parent="$config"
while [ ! -d "$parent" ]; do
  created+=("$parent")
  parent="$(dirname -- "$parent")"
done
mkdir -p "$config"
# mkdir -p pode criar até o home; todos esses diretórios precisam ser graváveis
# pelo funcionário, sem mudar donos de diretórios que já existiam.
if [ "${#created[@]}" -gt 0 ]; then
  chown "$EXATO_USER:$(id -gn "$EXATO_USER")" "${created[@]}"
fi
for name in hypridle.conf hyprlock.conf exato.conf; do
  exato_write "$config/$name" 644 <"$EXATO_DIR/templates/$name"
done
file="$config/hyprland.conf"
if [ ! -f "$file" ]; then
  exato_write "$file" 644 <<'CONF'
# Sessão mínima para conseguir trabalhar e abrir o menu pelo teclado.
monitor = , preferred, auto, 1
source = ~/.config/hypr/exato.conf
CONF
elif ! grep -Fxq 'source = ~/.config/hypr/exato.conf' "$file"; then
  printf '\nsource = ~/.config/hypr/exato.conf\n' >>"$file"
else
  say 'Sessão já carrega os defaults Exato.'
fi
chown -R "$EXATO_USER:$(id -gn "$EXATO_USER")" "$config"
say 'Hypridle e Waybar iniciam ao entrar em Hyprland pelo GDM; entre novamente para aplicar.'
