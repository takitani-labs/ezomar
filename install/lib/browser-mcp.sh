#!/usr/bin/env bash
# Os dois MCPs de navegador, definidos num lugar só para o 42 (perfis do Claude)
# e o 65 (os outros agentes) registrarem igual.
#
# Cada sessão de agente sobe os seus servidores, use ou não. Por isso o comando é
# o binário instalado em ~/.npm-global, e não `npx -y pacote@latest`: o npx deixa
# um processo npm vivo do lado de cada servidor. Em 24/12/2026 eram 866
# processos de MCP de navegador nesta máquina, segurando 38 GB de swap. Quem
# mantém a versão em dia é o hook de post-update do Omarchy (browser_mcp_install).

BROWSER_MCP_PREFIX="$HOME/.npm-global"
BROWSER_MCP_PACKAGES=(chrome-devtools-mcp @mozilla/firefox-mcp)

# Sem --no-usage-statistics o servidor manda estatística de uso para o Google e
# mantém um processo a mais por sessão só para isso.
# shellcheck disable=SC2034  # usado por quem faz source
CHROME_MCP_SERVER=("$BROWSER_MCP_PREFIX/bin/chrome-devtools-mcp" --autoConnect
  --no-usage-statistics)

# MCP oficial da Mozilla (github.com/mozilla/firefox-mcp). O Firefox não deixa
# ligar num que já está aberto, então o servidor abre um próprio, no primeiro uso
# de uma ferramenta, e o fecha com a sessão. Ele usa um perfil separado, só dos
# agentes, onde os logins ficam guardados. Duas sessões não abrem o mesmo perfil
# ao mesmo tempo: a segunda recebe erro até a primeira chamar
# close_firefox_session ou terminar.
#
# Dentro de ~/.mozilla/firefox para entrar no backup junto com os outros perfis,
# com o cache de fora.
FIREFOX_MCP_PROFILE="$HOME/.mozilla/firefox/firefox-mcp"

# developer inclui console e rede, que o chrome-devtools também tem. O --name dá
# à janela a classe firefox-mcp, para uma regra do Hyprland separar o Firefox do
# agente do Firefox do dia a dia.
# shellcheck disable=SC2034  # usado por quem faz source
FIREFOX_MCP_SERVER=("$BROWSER_MCP_PREFIX/bin/firefox-mcp" --tool-preset developer
  --profile-path "$FIREFOX_MCP_PROFILE" --firefox-arg=--name --firefox-arg=firefox-mcp)

# Instala o que faltar e deixa o hook que atualiza junto com o sistema. Falha (1)
# sem npm.
browser_mcp_install() {
  command -v npm >/dev/null 2>&1 || return 1
  if [ ! -x "${CHROME_MCP_SERVER[0]}" ] || [ ! -x "${FIREFOX_MCP_SERVER[0]}" ]; then
    npm install -g --prefix "$BROWSER_MCP_PREFIX" --no-fund --no-audit \
      "${BROWSER_MCP_PACKAGES[@]/%/@latest}" >/dev/null || return 1
  fi
  local hook="$HOME/.config/omarchy/hooks/post-update.d/20-ezomar-browser-mcp"
  if [ -d "$HOME/.config/omarchy/hooks" ]; then
    mkdir -p "$(dirname "$hook")"
    cat >"$hook" <<HOOK
#!/bin/bash
# Criado pelo ezomar (install/lib/browser-mcp.sh): atualiza os MCPs de navegador.
npm install -g --prefix "\$HOME/.npm-global" --no-fund --no-audit ${BROWSER_MCP_PACKAGES[*]/%/@latest}
HOOK
    chmod +x "$hook"
  fi
}

# Falha (1) sem firefox. O marcador .firefox-mcp faz o servidor usar a pasta
# direto, em vez de criar um firefox_mcp_profile dentro dela.
firefox_mcp_prepare() {
  command -v firefox >/dev/null 2>&1 || return 1
  mkdir -p "$FIREFOX_MCP_PROFILE"
  chmod 700 "$FIREFOX_MCP_PROFILE"
  [ -e "$FIREFOX_MCP_PROFILE/.firefox-mcp" ] || : >"$FIREFOX_MCP_PROFILE/.firefox-mcp"
}
