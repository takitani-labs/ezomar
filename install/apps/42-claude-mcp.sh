#!/usr/bin/env bash
set -euo pipefail

# Servidores MCP do Claude Code, em todos os perfis.
#
# - chrome-devtools (github.com/ChromeDevTools/chrome-devtools-mcp): deixa o
#   agente dirigir o Chrome do dia a dia, já logado em tudo, pelo modo
#   --autoConnect (Chrome 144+). Do lado do Chrome é preciso ligar uma vez a
#   depuração remota em chrome://inspect/#remote-debugging; isso fica no perfil
#   do Chrome, não aqui.
# - firefox (github.com/mozilla/firefox-mcp): o equivalente oficial da Mozilla,
#   num Firefox com perfil só dos agentes. Os detalhes estão em
#   ../lib/firefox-mcp.sh, que o 65 também usa.
# - exato (https://mcp.exato.digital/public): MCP público oficial da Exato
#   Digital (central de ajuda, docs da API/OpenAPI, catálogo e FlashCheck CNPJ),
#   sem login e remoto via Streamable HTTP (não sobe processo local).
#
# Diferente do 40-claude-plugins, este entra também nos perfis que falam com
# proxy (kimi, codex, gemini...): o MCP não depende do modelo. O registro mora
# no .claude.json de cada perfil, que é estado e não vai para o chezmoi, então
# é refeito aqui.

say() { echo "[ezomar][claude-mcp] $*"; }

EXATO_URL="https://mcp.exato.digital/public"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/firefox-mcp.sh
. "$SCRIPT_DIR/../lib/firefox-mcp.sh"

if ! command -v claude >/dev/null 2>&1; then
  say "claude ausente; pulando."
  exit 0
fi

HAVE_NPX=true
if ! command -v npx >/dev/null 2>&1; then
  HAVE_NPX=false
  say "npx ausente; pulando chrome-devtools e firefox (exato HTTP segue normalmente)."
fi

HAVE_FIREFOX=false
if firefox_mcp_prepare; then
  HAVE_FIREFOX=true
elif [ "$HAVE_NPX" = true ]; then
  say "firefox ausente (módulo 00); pulando o MCP dele."
fi

profiles() {
  local d
  [ -d "$HOME/.claude" ] && printf '%s\n' "$HOME/.claude"
  for d in "$HOME"/.claude-profiles/*/; do
    [ -f "${d%/}/settings.json" ] && printf '%s\n' "${d%/}"
  done
}

while read -r profile; do
  name="$(basename "$profile")"
  if [ "$HAVE_NPX" = true ]; then
    if CLAUDE_CONFIG_DIR="$profile" claude mcp get chrome-devtools >/dev/null 2>&1; then
      say "$name: chrome-devtools já registrado."
    else
      CLAUDE_CONFIG_DIR="$profile" claude mcp add -s user chrome-devtools -- \
        npx -y chrome-devtools-mcp@latest --autoConnect >/dev/null
      say "$name: chrome-devtools registrado."
    fi
  fi

  if [ "$HAVE_FIREFOX" = true ]; then
    if CLAUDE_CONFIG_DIR="$profile" claude mcp get firefox >/dev/null 2>&1; then
      say "$name: firefox já registrado."
    else
      CLAUDE_CONFIG_DIR="$profile" claude mcp add -s user firefox -- \
        "${FIREFOX_MCP_SERVER[@]}" >/dev/null
      say "$name: firefox registrado."
    fi
  fi

  if CLAUDE_CONFIG_DIR="$profile" claude mcp get exato >/dev/null 2>&1; then
    say "$name: exato já registrado."
  else
    CLAUDE_CONFIG_DIR="$profile" claude mcp add -s user --transport http exato \
      "$EXATO_URL" >/dev/null
    say "$name: exato registrado."
  fi
done < <(profiles)

if [ "$HAVE_FIREFOX" = true ]; then
  say "Para logar num site no Firefox dos agentes: firefox --profile $FIREFOX_MCP_PROFILE"
  say "Feche essa janela depois; com ela aberta o agente não consegue usar o perfil."
fi
