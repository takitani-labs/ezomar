#!/usr/bin/env bash
# MCP oficial da Mozilla (github.com/mozilla/firefox-mcp), definido num lugar só
# para o 42 (perfis do Claude) e o 65 (os outros agentes) registrarem igual.
#
# O Firefox não deixa ligar num que já está aberto, então o servidor abre um
# próprio, no primeiro uso de uma ferramenta, e o fecha com a sessão. Ele usa um
# perfil separado, só dos agentes, onde os logins ficam guardados. Duas sessões
# não abrem o mesmo perfil ao mesmo tempo: a segunda recebe erro até a primeira
# chamar close_firefox_session ou terminar.

# Dentro de ~/.mozilla/firefox para entrar no backup junto com os outros perfis,
# com o cache de fora.
FIREFOX_MCP_PROFILE="$HOME/.mozilla/firefox/firefox-mcp"

# developer inclui console e rede, que o chrome-devtools também tem. O --name dá
# à janela a classe firefox-mcp, para uma regra do Hyprland separar o Firefox do
# agente do Firefox do dia a dia.
# shellcheck disable=SC2034  # usado por quem faz source
FIREFOX_MCP_SERVER=(npx -y @mozilla/firefox-mcp@latest --tool-preset developer
  --profile-path "$FIREFOX_MCP_PROFILE" --firefox-arg=--name --firefox-arg=firefox-mcp)

# Falha (1) sem npx ou sem firefox. O marcador .firefox-mcp faz o servidor usar a
# pasta direto, em vez de criar um firefox_mcp_profile dentro dela.
firefox_mcp_prepare() {
  command -v npx >/dev/null 2>&1 && command -v firefox >/dev/null 2>&1 || return 1
  mkdir -p "$FIREFOX_MCP_PROFILE"
  chmod 700 "$FIREFOX_MCP_PROFILE"
  [ -e "$FIREFOX_MCP_PROFILE/.firefox-mcp" ] || : >"$FIREFOX_MCP_PROFILE/.firefox-mcp"
}
