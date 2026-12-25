#!/usr/bin/env bash
set -euo pipefail

# Servidores MCP nos outros agentes, além do Claude (que o 42 já cobre):
#
# - chrome-devtools (stdio, --autoConnect): exigido pela regra global de
#   navegador (~/.config/agents/AGENTS.md) para dirigir o Chrome
#   do dia a dia pelo CDP, nunca Playwright.
# - firefox (stdio): o MCP oficial da Mozilla, num Firefox com perfil só dos
#   agentes.
# - exato (https://mcp.exato.digital/public, Streamable HTTP): MCP público
#   oficial da Exato Digital (docs, OpenAPI, catálogo e FlashCheck CNPJ), sem
#   login e sem processo local.
#
# Os dois primeiros rodam pelo binário instalado, sem npx; o motivo e os comandos
# estão em ../lib/browser-mcp.sh, que o 42 também usa.
#
# Cada CLI guarda o registro num lugar e num formato próprios, e quase todas têm
# um `mcp add` que escreve no lugar certo. Aqui só conferimos antes se já existe,
# para o módulo poder rodar de novo sem duplicar nada. CLI ausente é pulada, com
# aviso. Um `mcp add` que falha não interrompe os outros: o módulo segue pela
# lista e só sai com erro no fim, dizendo quais falharam.
#
# Kimi Code não tem `mcp add` nesta build, mas lê $KIMI_CODE_HOME/mcp.json, que
# é editado direto no fim. Muse não recebe o chrome-devtools, para não empilhar
# processos extras do chrome-devtools-mcp acoplados ao Chrome; o firefox não tem
# esse problema, porque não liga no navegador antes de uma ferramenta ser usada.

# Os CLIs (grok, opencode, codex, pi, copilot, muse) vêm do mise ou ~/.local/bin;
# num terminal aberto antes do .zshrc os shims podem não estar no PATH.
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$HOME/.npm-global/bin:$PATH"

say() { echo "[ezomar][agents-mcp] $*"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/browser-mcp.sh
. "$SCRIPT_DIR/../lib/browser-mcp.sh"

EXATO_NAME=exato
EXATO_URL="https://mcp.exato.digital/public"

# Os servidores que sobem processo local. Cada CLI percorre a lista; o exato, que
# é HTTP, vem separado porque o `add` dele tem outra forma.
LOCAL_SERVERS=()
if browser_mcp_install; then
  LOCAL_SERVERS+=(chrome-devtools)
  if firefox_mcp_prepare; then
    LOCAL_SERVERS+=(firefox)
  else
    say "firefox ausente (módulo 00); pulando o MCP dele."
  fi
else
  say "npm ausente ou instalação falhou; pulando chrome-devtools e firefox ($EXATO_NAME HTTP segue normalmente)." >&2
fi

# Põe em SERVER o comando do servidor $1.
load_server() {
  case "$1" in
    chrome-devtools) SERVER=("${CHROME_MCP_SERVER[@]}") ;;
    firefox) SERVER=("${FIREFOX_MCP_SERVER[@]}") ;;
  esac
}

FAILED=()

# Registros feitos antes do binário instalado ainda chamam o npx.
for NAME in "${LOCAL_SERVERS[@]}"; do
  load_server "$NAME"
  python3 "$SCRIPT_DIR/../lib/migrate-npx-mcp.py" "$NAME" "${SERVER[@]}" -- \
    "$HOME"/.codex-profiles/*/config.toml "$HOME/.grok/config.toml" \
    "$HOME/.gemini/settings.json" "$HOME/.gemini/config/mcp_config.json" \
    "$HOME/.pi/agent/mcp.json" "$HOME/.copilot/mcp-config.json" \
    "$HOME/.kimi-code/mcp.json" "$HOME"/.kimi-code-profiles/*/mcp.json \
    "$HOME/.config/opencode/opencode.json" "$HOME/.config/muse/settings.json" \
    || FAILED+=("migração do npx [$NAME]")
done

# O número 65 é de propósito: o gemini (58), as contas do kimi (59, 64) e o
# config.toml dos perfis do codex (64) precisam existir antes. CLI ausente
# continua sendo pulo deliberado, não falha, mas aparece na saída para dizer
# que este módulo precisa rodar de novo.
have() {
  command -v "$1" >/dev/null 2>&1 && return 0
  say "$1: não instalado; pulando."
  return 1
}

# Roda o `mcp add` e anota a falha em vez de deixar o set -e abortar as CLIs que
# ainda faltam.
register() {
  local label="$1"
  shift
  if "$@" >/dev/null; then
    say "$label: registrado."
  else
    say "$label: FALHA ao registrar." >&2
    FAILED+=("$label")
  fi
}

# Codex: uma vez por conta, cada uma com seu CODEX_HOME.
if have codex; then
  codex_homes=0
  for home in "$HOME"/.codex-profiles/*/; do
    home="${home%/}"
    [ -d "$home" ] || continue
    name="$(basename "$home")"
    if [ ! -f "$home/config.toml" ]; then
      say "codex ($name): sem config.toml ainda; pulando."
      continue
    fi
    codex_homes=$((codex_homes + 1))
    for NAME in "${LOCAL_SERVERS[@]}"; do
      load_server "$NAME"
      if grep -q "^\[mcp_servers\.$NAME\]" "$home/config.toml"; then
        say "codex ($name) [$NAME]: já registrado."
      else
        register "codex ($name) [$NAME]" env CODEX_HOME="$home" codex mcp add "$NAME" -- "${SERVER[@]}"
      fi
    done
    if grep -q "^\[mcp_servers\.$EXATO_NAME\]" "$home/config.toml"; then
      say "codex ($name) [$EXATO_NAME]: já registrado."
    else
      register "codex ($name) [$EXATO_NAME]" env CODEX_HOME="$home" codex mcp add "$EXATO_NAME" --url "$EXATO_URL"
    fi
  done
  [ "$codex_homes" -gt 0 ] || say "codex: nenhuma conta em ~/.codex-profiles com config.toml; pulando."
fi

# Gemini: escopo de usuário; o padrão do `add` é o projeto.
if have gemini; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/settings.json" >/dev/null 2>&1; then
      say "gemini [$NAME]: já registrado."
    else
      register "gemini [$NAME]" gemini mcp add -s user "$NAME" "${SERVER[@]}"
    fi
  done
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.gemini/settings.json" >/dev/null 2>&1; then
    say "gemini [$EXATO_NAME]: já registrado."
  else
    register "gemini [$EXATO_NAME]" gemini mcp add -s user --transport http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# Antigravity (agy): grava em ~/.gemini/config/mcp_config.json; -- garante que as
# flags cheguem ao servidor em vez de serem lidas como flags do `add`.
if have agy; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/config/mcp_config.json" >/dev/null 2>&1; then
      say "antigravity [$NAME]: já registrado."
    else
      register "antigravity [$NAME]" agy mcp add "$NAME" -- "${SERVER[@]}"
    fi
  done
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.gemini/config/mcp_config.json" >/dev/null 2>&1; then
    say "antigravity [$EXATO_NAME]: já registrado."
  else
    register "antigravity [$EXATO_NAME]" agy mcp add --type http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# Grok: o `add` também atualiza, mas o -- é obrigatório para as flags chegarem ao
# servidor.
if have grok; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if grok mcp list 2>/dev/null | grep -Eq "(^|[[:space:]])$NAME:"; then
      say "grok [$NAME]: já registrado."
    else
      register "grok [$NAME]" grok mcp add "$NAME" -- "${SERVER[@]}"
    fi
  done
  if grok mcp list 2>/dev/null | grep -Eq "(^|[[:space:]])$EXATO_NAME:"; then
    say "grok [$EXATO_NAME]: já registrado."
  else
    register "grok [$EXATO_NAME]" grok mcp add -s user -t http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

if have pi; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.pi/agent/mcp.json" >/dev/null 2>&1; then
      say "pi [$NAME]: já registrado."
    else
      register "pi [$NAME]" pi mcp add "$NAME" -- "${SERVER[@]}"
    fi
  done
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.pi/agent/mcp.json" >/dev/null 2>&1; then
    say "pi [$EXATO_NAME]: já registrado."
  else
    register "pi [$EXATO_NAME]" pi mcp add "$EXATO_NAME" --url "$EXATO_URL"
  fi
fi

if have copilot; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.copilot/mcp-config.json" >/dev/null 2>&1; then
      say "copilot [$NAME]: já registrado."
    else
      register "copilot [$NAME]" copilot mcp add "$NAME" -- "${SERVER[@]}"
    fi
  done
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.copilot/mcp-config.json" >/dev/null 2>&1; then
    say "copilot [$EXATO_NAME]: já registrado."
  else
    register "copilot [$EXATO_NAME]" copilot mcp add --transport http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# opencode: --global, senão grava no projeto do diretório atual.
in_home() { (cd "$HOME" && "$@"); }
if have opencode; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if grep -qs "\"$NAME\"" "$HOME"/.config/opencode/opencode.json "$HOME"/.config/opencode/opencode.jsonc; then
      say "opencode [$NAME]: já registrado."
    else
      register "opencode [$NAME]" in_home opencode mcp add --global "$NAME" -- "${SERVER[@]}"
    fi
  done
  if jq -e --arg n "$EXATO_NAME" '.mcp.servers[$n] // .mcp[$n]' "$HOME/.config/opencode/opencode.json" >/dev/null 2>&1; then
    say "opencode [$EXATO_NAME]: já registrado."
  else
    register "opencode [$EXATO_NAME]" in_home opencode mcp add --global --url "$EXATO_URL" "$EXATO_NAME"
  fi
fi

# Muse: o firefox e o MCP HTTP da Exato; o chrome-devtools fica de fora (ver o
# topo). O `add` recusa nome que já existe.
if have muse; then
  for NAME in "${LOCAL_SERVERS[@]}"; do
    [ "$NAME" != chrome-devtools ] || continue
    load_server "$NAME"
    if in_home muse mcp get "$NAME" >/dev/null 2>&1; then
      say "muse [$NAME]: já registrado."
    else
      register "muse [$NAME]" in_home muse mcp add "$NAME" --user -- "${SERVER[@]}"
    fi
  done
  if in_home muse mcp get "$EXATO_NAME" >/dev/null 2>&1; then
    say "muse [$EXATO_NAME]: já registrado."
  else
    register "muse [$EXATO_NAME]" muse mcp add "$EXATO_NAME" --url "$EXATO_URL" --user
  fi
fi

# Kimi Code: sem `mcp add`; lê $KIMI_CODE_HOME/mcp.json, e cada conta em
# ~/.kimi-code-profiles é um KIMI_CODE_HOME próprio. Acrescenta só as entradas
# que faltam e preserva o resto do arquivo.
kimi_homes=0
for home in "$HOME/.kimi-code" "$HOME"/.kimi-code-profiles/*/; do
  home="${home%/}"
  [ -d "$home" ] || continue
  kimi_homes=$((kimi_homes + 1))
  label="kimi ($(basename "$home"))"
  file="$home/mcp.json"
  for NAME in "${LOCAL_SERVERS[@]}"; do
    load_server "$NAME"
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$file" >/dev/null 2>&1; then
      say "$label [$NAME]: já registrado."
    else
      [ -s "$file" ] || echo '{}' >"$file"
      tmp="$(mktemp "$file.XXXXXX")"
      # Os argumentos vão como array JSON: passados soltos, o --autoConnect seria
      # lido como opção do jq.
      args_json="$(printf '%s\n' "${SERVER[@]:1}" | jq -R . | jq -s .)"
      if jq --arg n "$NAME" --arg cmd "${SERVER[0]}" --argjson args "$args_json" \
          '.mcpServers[$n] = {command: $cmd, args: $args}' "$file" >"$tmp"; then
        chmod 600 "$tmp" && mv -f -- "$tmp" "$file"
        say "$label [$NAME]: registrado."
      else
        rm -f -- "$tmp"
        say "$label [$NAME]: mcp.json inválido; corrija à mão." >&2
        FAILED+=("$label [$NAME]")
      fi
    fi
  done

  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$file" >/dev/null 2>&1; then
    say "$label [$EXATO_NAME]: já registrado."
  else
    [ -s "$file" ] || echo '{}' >"$file"
    tmp="$(mktemp "$file.XXXXXX")"
    if jq --arg n "$EXATO_NAME" --arg url "$EXATO_URL" \
        '.mcpServers[$n] = {url: $url}' "$file" >"$tmp"; then
      chmod 600 "$tmp" && mv -f -- "$tmp" "$file"
      say "$label [$EXATO_NAME]: registrado."
    else
      rm -f -- "$tmp"
      say "$label [$EXATO_NAME]: mcp.json inválido; corrija à mão." >&2
      FAILED+=("$label [$EXATO_NAME]")
    fi
  fi
done
[ "$kimi_homes" -gt 0 ] || say "kimi: nem ~/.kimi-code nem ~/.kimi-code-profiles existem ainda; pulando."

if [ "${#FAILED[@]}" -gt 0 ]; then
  say "Falharam: ${FAILED[*]}. As demais CLIs foram configuradas." >&2
  exit 1
fi
