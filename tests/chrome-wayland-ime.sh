#!/usr/bin/env bash
set -euo pipefail

# Exercita a checagem de versão e a idempotência do contorno de text-input-v1
# (install/apps/86-chrome-wayland-ime.sh): só aplica dentro da faixa afetada
# (Hyprland < versão corrigida e Chrome/Chromium >= 157), migra flags soltas
# sem duplicar, respeita overrides manuais e remove o bloco sozinho quando o
# Hyprland sai da faixa afetada.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MOD="$ROOT/install/apps/86-chrome-wayland-ime.sh"
TMP="$(mktemp -d)"
cleanup() { rm -rf -- "$TMP"; }
trap cleanup EXIT

fail() { echo "FALHOU: $*" >&2; exit 1; }

BEGIN='# >>> ezomar: chrome wayland text-input-v1 (hyprland #16645) >>>'
END='# <<< ezomar: chrome wayland text-input-v1 (hyprland #16645) <<<'

run_mod() {
  local dir="$1"; shift
  XDG_CONFIG_HOME="$dir" env "$@" bash "$MOD" >/dev/null
}

# 1. Versão afetada (Hyprland 0.56.2 + Chrome 158, sem Chromium): aplica só no Chrome.
D1="$TMP/t1"; mkdir -p "$D1"
printf '%s\n' '--ozone-platform=wayland' '--no-default-browser-check' >"$D1/chrome-flags.conf"
run_mod "$D1" EZOMAR_HYPRLAND_VERSION=0.56.2 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=""
grep -Fqx -- "$BEGIN" "$D1/chrome-flags.conf" || fail "1: bloco não aplicado no Chrome"
grep -Fqx -- '--enable-wayland-ime' "$D1/chrome-flags.conf" || fail "1: --enable-wayland-ime ausente"
grep -Fqx -- '--wayland-text-input-version=1' "$D1/chrome-flags.conf" || fail "1: --wayland-text-input-version=1 ausente"
grep -Fqx -- '--ozone-platform=wayland' "$D1/chrome-flags.conf" || fail "1: flag existente perdida"
[ ! -e "$D1/chromium-flags.conf" ] || fail "1: criou chromium-flags.conf sem Chromium instalado"

# 1b. Idempotência: rodar de novo não altera o arquivo nem duplica linhas.
before="$(cat "$D1/chrome-flags.conf")"
run_mod "$D1" EZOMAR_HYPRLAND_VERSION=0.56.2 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=""
after="$(cat "$D1/chrome-flags.conf")"
[ "$before" = "$after" ] || fail "1b: segunda execução alterou chrome-flags.conf"

# 2. Hyprland corrigido (>= 0.58.0): remove o bloco gerenciado e preserva o resto.
run_mod "$D1" EZOMAR_HYPRLAND_VERSION=0.58.0 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=""
! grep -Fqx -- "$BEGIN" "$D1/chrome-flags.conf" || fail "2: bloco não removido após Hyprland 0.58.0"
! grep -Fqx -- '--wayland-text-input-version=1' "$D1/chrome-flags.conf" || fail "2: flag v1 sobrou após remoção"
grep -Fqx -- '--ozone-platform=wayland' "$D1/chrome-flags.conf" || fail "2: flag do usuário removida"
grep -Fqx -- '--no-default-browser-check' "$D1/chrome-flags.conf" || fail "2: segunda flag do usuário removida"

# 3. Máquina nova já no Hyprland 0.58.0: não aplica nem cria arquivo.
D3="$TMP/t3"; mkdir -p "$D3"
run_mod "$D3" EZOMAR_HYPRLAND_VERSION=0.58.0 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=158.0.8127.107
[ ! -e "$D3/chrome-flags.conf" ] || fail "3: criou chrome-flags.conf em Hyprland 0.58.0"
[ ! -e "$D3/chromium-flags.conf" ] || fail "3: criou chromium-flags.conf em Hyprland 0.58.0"

# 4. Sem Hyprland (ex.: GNOME/KDE): não aplica.
D4="$TMP/t4"; mkdir -p "$D4"
run_mod "$D4" EZOMAR_HYPRLAND_VERSION="" EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=""
[ ! -e "$D4/chrome-flags.conf" ] || fail "4: aplicou sem Hyprland"

# 5. Chrome antigo (< 157): não aplica (ainda não liga WaylandTextInputV3 por padrão).
D5="$TMP/t5"; mkdir -p "$D5"
run_mod "$D5" EZOMAR_HYPRLAND_VERSION=0.56.2 EZOMAR_CHROME_VERSION=156.0.7999.10 EZOMAR_CHROMIUM_VERSION=""
[ ! -e "$D5/chrome-flags.conf" ] || fail "5: aplicou em Chrome 156"

# 6. Migração de flags soltas colocadas à mão: move para dentro do bloco sem duplicar.
D6="$TMP/t6"; mkdir -p "$D6"
printf '%s\n' '--ozone-platform=wayland' '--enable-wayland-ime' '--wayland-text-input-version=1' >"$D6/chrome-flags.conf"
run_mod "$D6" EZOMAR_HYPRLAND_VERSION=0.57.2 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=""
[ "$(grep -c '^--enable-wayland-ime$' "$D6/chrome-flags.conf")" -eq 1 ] || fail "6: duplicou --enable-wayland-ime"
[ "$(grep -c '^--wayland-text-input-version=1$' "$D6/chrome-flags.conf")" -eq 1 ] || fail "6: duplicou --wayland-text-input-version=1"
grep -Fqx "$BEGIN" "$D6/chrome-flags.conf" || fail "6: não marcou o bloco migrado"
grep -Fqx "$END" "$D6/chrome-flags.conf" || fail "6: marcador final ausente"

# 7. Respeita escolha manual do usuário (--ozone-platform=x11 ou --disable-features=WaylandTextInputV3).
D7="$TMP/t7"; mkdir -p "$D7"
printf '%s\n' '--ozone-platform=x11' >"$D7/chrome-flags.conf"
printf '%s\n' '--ozone-platform=wayland' '--disable-features=WaylandTextInputV3' >"$D7/chromium-flags.conf"
run_mod "$D7" EZOMAR_HYPRLAND_VERSION=0.56.2 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=158.0.8127.107
! grep -Fqx "$BEGIN" "$D7/chrome-flags.conf" || fail "7: aplicou em Chrome configurado com x11"
! grep -Fqx "$BEGIN" "$D7/chromium-flags.conf" || fail "7: sobrescreveu --disable-features=WaylandTextInputV3"

# 8. Simula leitura real do /usr/bin/google-chrome-stable (grep -v '^#') e /usr/bin/chromium.
D8="$TMP/t8"; mkdir -p "$D8"
printf '%s\n' '--ozone-platform=wayland' >"$D8/chrome-flags.conf"
run_mod "$D8" EZOMAR_HYPRLAND_VERSION=0.56.2 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=158.0.8127.107
parsed_chrome="$(grep -v '^#' "$D8/chrome-flags.conf" | tr '\n' ' ')"
[ "$parsed_chrome" = "--ozone-platform=wayland --enable-wayland-ime --wayland-text-input-version=1 " ] \
  || fail "8: saída para google-chrome-stable inesperada: $parsed_chrome"
# Arquivo criado só com o nosso bloco é apagado inteiro quando Hyprland sai da faixa.
run_mod "$D8" EZOMAR_HYPRLAND_VERSION=0.58.0 EZOMAR_CHROME_VERSION=158.0.8127.107 EZOMAR_CHROMIUM_VERSION=158.0.8127.107
[ ! -e "$D8/chromium-flags.conf" ] || fail "8: deixou chromium-flags.conf vazio para trás"

echo "OK: 86-chrome-wayland-ime.sh"
