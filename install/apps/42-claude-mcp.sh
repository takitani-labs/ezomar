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
#   num Firefox com perfil só dos agentes.
# - exato (https://mcp.exato.digital/public): MCP público oficial da Exato
#   Digital (central de ajuda, docs da API/OpenAPI, catálogo e FlashCheck CNPJ),
#   sem login e remoto via Streamable HTTP (não sobe processo local).
#
# Os dois primeiros rodam pelo binário instalado, sem npx; o motivo e os comandos
# estão em ../lib/browser-mcp.sh, que o 65 também usa.
#
# Diferente do 40-claude-plugins, este entra também nos perfis que falam com
# proxy (kimi, codex, gemini...): o MCP não depende do modelo. O registro mora
# no .claude.json de cada perfil, que é estado e não vai para o chezmoi, então
# é refeito aqui.

say() { echo "[ezomar][claude-mcp] $*"; }

EXATO_URL="https://mcp.exato.digital/public"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/browser-mcp.sh
. "$SCRIPT_DIR/../lib/browser-mcp.sh"

if ! command -v claude >/dev/null 2>&1; then
  say "claude ausente; pulando."
  exit 0
fi

HAVE_BROWSER_MCP=true
if ! browser_mcp_install; then
  HAVE_BROWSER_MCP=false
  say "npm ausente ou instalação falhou; pulando chrome-devtools e firefox (exato HTTP segue normalmente)." >&2
fi

HAVE_FIREFOX=false
if [ "$HAVE_BROWSER_MCP" = true ]; then
  if firefox_mcp_prepare; then
    HAVE_FIREFOX=true
  else
    say "firefox ausente (módulo 00); pulando o MCP dele."
  fi
fi

profiles() {
  local d
  [ -d "$HOME/.claude" ] && printf '%s\n' "$HOME/.claude"
  for d in "$HOME"/.claude-profiles/*/; do
    [ -f "${d%/}/settings.json" ] && printf '%s\n' "${d%/}"
  done
}

# Registros feitos antes do binário instalado ainda chamam o npx.
if [ "$HAVE_BROWSER_MCP" = true ]; then
  CLAUDE_JSON=("$HOME"/.claude/.claude.json "$HOME"/.claude-profiles/*/.claude.json)
  python3 "$SCRIPT_DIR/../lib/migrate-npx-mcp.py" chrome-devtools \
    "${CHROME_MCP_SERVER[@]}" -- "${CLAUDE_JSON[@]}"
  python3 "$SCRIPT_DIR/../lib/migrate-npx-mcp.py" firefox \
    "${FIREFOX_MCP_SERVER[@]}" -- "${CLAUDE_JSON[@]}"
fi

while read -r profile; do
  name="$(basename "$profile")"
  if [ "$HAVE_BROWSER_MCP" = true ]; then
    if CLAUDE_CONFIG_DIR="$profile" claude mcp get chrome-devtools >/dev/null 2>&1; then
      say "$name: chrome-devtools já registrado."
    else
      CLAUDE_CONFIG_DIR="$profile" claude mcp add -s user chrome-devtools -- \
        "${CHROME_MCP_SERVER[@]}" >/dev/null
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
