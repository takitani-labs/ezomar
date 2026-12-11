#!/usr/bin/env bash
set -euo pipefail

# Contorna o bug do text-input-v3 no Hyprland que derruba o Chrome/Chromium em
# silêncio (sem coredump, sem dump do Crashpad, só exit_type: "Crashed").
#
# Causa raiz verificada no takidesk em 2026-12-09 (hyprwm/Hyprland #16645):
#
#   1. A partir do Chrome/Chromium 157/158, a feature WaylandTextInputV3 vem
#      ligada por padrão.
#   2. Quando uma superfície/aba/popup fecha ou perde foco com text-input-v3
#      ativo, CTextInputV3::leave no Hyprland chama
#      m_resource->sendLeave(surf->getResource()->resource()) sem testar se o
#      wl_resource* já virou NULL.
#   3. O libwayland-server loga:
#        error marshalling arguments for leave (signature o): null value passed for arg 0
#      marca client->error = 1 e chama wl_client_destroy(), fechando o socket
#      Wayland do navegador.
#   4. O Chrome recebe EPIPE/ECONNRESET (não EPROTO), pula o int3/Crashpad e
#      encerra na hora deixando exit_type = "Crashed".
#
# Por que text-input-v1 em vez de --disable-features=WaylandTextInputV3:
#   - No protocolo v1, zwp_text_input_v1.leave não recebe argumento objeto
#     (CZwpTextInputV1::sendLeave()), então é impossível disparar o bug.
#   - Mantém o fcitx5 acoplado ao navegador, preservando ~/.XCompose
#     (' + c -> ç no layout us-intl), que o Chromium nativo em Wayland ignora
#     quando o IME está desligado.
#
# Conferência de versão (para não aplicar quando não precisar, e remover o
# bloco automaticamente depois que o Hyprland corrigir o bug):
#   - Em 2026-12-11, o bug segue sem correção em hyprland 0.56.2 (instalado no
#     Omarchy), 0.57.2 (última release upstream) e main. Quando sair release
#     com a correção em CTextInputV3::leave, ajuste HYPRLAND_FIXED_FROM abaixo.
#   - Só aplica quando hyprland < HYPRLAND_FIXED_FROM e o navegador instalado
#     está em >= CHROMIUM_MIN_AFFECTED. Se o bloco gerenciado existir e a
#     máquina sair da faixa afetada, o módulo remove o bloco sozinho.
#
# Botões (úteis para override manual e testes):
#   EZOMAR_HYPRLAND_TI3_FIXED_VERSION   primeira versão do Hyprland sem o bug (padrão 0.58.0)
#   EZOMAR_CHROME_TI3_MIN_VERSION       primeira versão afetada do Chrome/Chromium (padrão 157.0.0.0)
#   EZOMAR_HYPRLAND_VERSION             sobrescreve a versão detectada do Hyprland (vazio = ausente)
#   EZOMAR_CHROME_VERSION               sobrescreve a versão detectada do google-chrome (vazio = ausente)
#   EZOMAR_CHROMIUM_VERSION             sobrescreve a versão detectada do chromium (vazio = ausente)

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
HYPRLAND_FIXED_FROM="${EZOMAR_HYPRLAND_TI3_FIXED_VERSION:-0.58.0}"
CHROMIUM_MIN_AFFECTED="${EZOMAR_CHROME_TI3_MIN_VERSION:-157.0.0.0}"

BEGIN='# >>> ezomar: chrome wayland text-input-v1 (hyprland #16645) >>>'
END='# <<< ezomar: chrome wayland text-input-v1 (hyprland #16645) <<<'

say() { echo "[ezomar][chrome-ime] $*"; }

ver_lt() { [ "$(vercmp "$1" "$2")" -lt 0 ]; }
ver_ge() { [ "$(vercmp "$1" "$2")" -ge 0 ]; }

pkg_version() {
  local pkg="$1" v=""
  if command -v pacman >/dev/null 2>&1; then
    v="$(pacman -Q "$pkg" 2>/dev/null | awk '{print $2}' | sed 's/-[^-]*$//' || true)"
  fi
  printf '%s' "$v"
}

detect_hyprland_version() {
  if [ "${EZOMAR_HYPRLAND_VERSION+x}" = x ]; then
    printf '%s' "$EZOMAR_HYPRLAND_VERSION"
    return 0
  fi
  local v=""
  for pkg in hyprland hyprland-git; do
    v="$(pkg_version "$pkg")"
    [ -n "$v" ] && { printf '%s' "$v"; return 0; }
  done
  if command -v Hyprland >/dev/null 2>&1; then
    Hyprland --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
  fi
}

detect_browser_version() {
  local pkg="$1" override_var="$2"
  if [ "${!override_var+x}" = x ]; then
    printf '%s' "${!override_var}"
    return 0
  fi
  pkg_version "$pkg"
}

strip_managed_block() {
  local file="$1"
  awk -v b="$BEGIN" -v e="$END" '
    $0 == b { skip = 1; next }
    $0 == e { skip = 0; next }
    !skip { print }
  ' "$file"
}

remove_workaround() {
  local file="$1" label="$2" reason="$3"
  if [ ! -f "$file" ] || ! grep -Fqx "$BEGIN" "$file"; then
    say "$label: contorno não necessário ($reason)."
    return 0
  fi
  local tmp
  tmp="$(mktemp)"
  strip_managed_block "$file" >"$tmp"
  if [ -s "$tmp" ]; then
    install -m 0644 "$tmp" "$file"
  else
    rm -f "$file"
  fi
  rm -f "$tmp"
  say "$label: contorno removido de $file ($reason). Reinicie o navegador."
}

apply_workaround() {
  local file="$1" label="$2" reason="$3"
  local tmp stripped
  tmp="$(mktemp)"
  stripped="$(mktemp)"

  if [ -f "$file" ]; then
    strip_managed_block "$file" >"$stripped"
  else
    : >"$stripped"
  fi

  # Se o usuário já configurou explicitamente X11 ou outro controle de IME/text-input
  # fora do nosso bloco, respeita a escolha manual e não empilha flags conflitantes.
  if grep -Eq '^--ozone-platform=x11($|[[:space:]])' "$stripped"; then
    rm -f "$tmp" "$stripped"
    remove_workaround "$file" "$label" "usando --ozone-platform=x11"
    return 0
  fi
  if grep -Eq '^(--disable-wayland-ime($|[[:space:]])|--wayland-text-input-version=[^1]|--disable-features=.*WaylandTextInputV3)' "$stripped"; then
    rm -f "$tmp" "$stripped"
    remove_workaround "$file" "$label" "configuração manual de IME/text-input detectada"
    return 0
  fi

  # Migra flags soltas idênticas para dentro do bloco marcado, evitando duplicata.
  awk '
    $0 == "--enable-wayland-ime" { next }
    $0 == "--wayland-text-input-version=1" { next }
    { print }
  ' "$stripped" >"$tmp"

  {
    printf '%s\n' "$BEGIN"
    printf '%s\n' '--enable-wayland-ime'
    printf '%s\n' '--wayland-text-input-version=1'
    printf '%s\n' "$END"
  } >>"$tmp"

  mkdir -p "$(dirname "$file")"
  if [ -f "$file" ] && cmp -s "$tmp" "$file"; then
    say "$label: já configurado em $file ($reason)."
  else
    install -m 0644 "$tmp" "$file"
    say "$label: contorno aplicado em $file ($reason). Reinicie o navegador se estiver aberto."
  fi
  rm -f "$tmp" "$stripped"
}

if ! command -v vercmp >/dev/null 2>&1; then
  say "vercmp ausente (pacote pacman); não dá para comparar versões." >&2
  exit 1
fi

HYPR_VER="$(detect_hyprland_version)"

handle_browser() {
  local pkg="$1" override_var="$2" file="$3" label="$4"
  local bver
  bver="$(detect_browser_version "$pkg" "$override_var")"

  if [ -z "$HYPR_VER" ]; then
    remove_workaround "$file" "$label" "Hyprland não instalado"
    return 0
  fi

  if ! ver_lt "$HYPR_VER" "$HYPRLAND_FIXED_FROM"; then
    remove_workaround "$file" "$label" "Hyprland $HYPR_VER >= $HYPRLAND_FIXED_FROM"
    return 0
  fi

  if [ -z "$bver" ]; then
    remove_workaround "$file" "$label" "$pkg não instalado"
    return 0
  fi

  if ! ver_ge "$bver" "$CHROMIUM_MIN_AFFECTED"; then
    remove_workaround "$file" "$label" "$pkg $bver < $CHROMIUM_MIN_AFFECTED"
    return 0
  fi

  apply_workaround "$file" "$label" "Hyprland $HYPR_VER < $HYPRLAND_FIXED_FROM e $pkg $bver >= $CHROMIUM_MIN_AFFECTED"
}

handle_browser google-chrome EZOMAR_CHROME_VERSION "$CONFIG_DIR/chrome-flags.conf" "Chrome"
handle_browser chromium EZOMAR_CHROMIUM_VERSION "$CONFIG_DIR/chromium-flags.conf" "Chromium"
