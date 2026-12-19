#!/usr/bin/env bash
set -euo pipefail

# Servidores MCP nos outros agentes, além do Claude (que o 42 já cobre):
#
# - chrome-devtools (stdio via npx --autoConnect): exigido pela regra global de
#   navegador (~/.config/agents/AGENTS.md, ~/.claude/browser-cdp.md) para dirigir
#   o Chrome do dia a dia pelo CDP, nunca Playwright.
# - exato (https://mcp.exato.digital/public, Streamable HTTP): MCP público
#   oficial da Exato Digital (docs, OpenAPI, catálogo e FlashCheck CNPJ), sem
#   login e sem processo local.
#
# Cada CLI guarda o registro num lugar e num formato próprios, e quase todas têm
# um `mcp add` que escreve no lugar certo. Aqui só conferimos antes se já existe,
# para o módulo poder rodar de novo sem duplicar nada. CLI ausente é pulada, com
# aviso. Um `mcp add` que falha não interrompe os outros: o módulo segue pela
# lista e só sai com erro no fim, dizendo quais falharam.
#
# Kimi Code não tem `mcp add` nesta build, mas lê $KIMI_CODE_HOME/mcp.json, que
# é editado direto no fim. Muse recebe só o `exato` (HTTP) para não empilhar
# processos extras do chrome-devtools-mcp acoplados ao Chrome.

# Os CLIs (grok, opencode, codex, pi, copilot, muse) vêm do mise ou ~/.local/bin;
# num terminal aberto antes do .zshrc os shims podem não estar no PATH.
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$HOME/.npm-global/bin:$PATH"

say() { echo "[ezomar][agents-mcp] $*"; }

NAME=chrome-devtools
SERVER=(npx -y chrome-devtools-mcp@latest --autoConnect)
EXATO_NAME=exato
EXATO_URL="https://mcp.exato.digital/public"

HAVE_NPX=true
if ! command -v npx >/dev/null 2>&1; then
  HAVE_NPX=false
  say "npx ausente; pulando $NAME ($EXATO_NAME HTTP segue normalmente)."
fi

FAILED=()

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
    if [ "$HAVE_NPX" = true ]; then
      if grep -q "^\[mcp_servers\.$NAME\]" "$home/config.toml"; then
        say "codex ($name) [$NAME]: já registrado."
      else
        register "codex ($name) [$NAME]" env CODEX_HOME="$home" codex mcp add "$NAME" -- "${SERVER[@]}"
      fi
    fi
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
  if [ "$HAVE_NPX" = true ]; then
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/settings.json" >/dev/null 2>&1; then
      say "gemini [$NAME]: já registrado."
    else
      register "gemini [$NAME]" gemini mcp add -s user "$NAME" "${SERVER[@]}"
    fi
  fi
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.gemini/settings.json" >/dev/null 2>&1; then
    say "gemini [$EXATO_NAME]: já registrado."
  else
    register "gemini [$EXATO_NAME]" gemini mcp add -s user --transport http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# Antigravity (agy): grava em ~/.gemini/config/mcp_config.json; -- garante que
# -y e --autoConnect cheguem ao npx em vez de serem lidos como flags do `add`.
if have agy; then
  if [ "$HAVE_NPX" = true ]; then
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/config/mcp_config.json" >/dev/null 2>&1; then
      say "antigravity [$NAME]: já registrado."
    else
      register "antigravity [$NAME]" agy mcp add "$NAME" -- "${SERVER[@]}"
    fi
  fi
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.gemini/config/mcp_config.json" >/dev/null 2>&1; then
    say "antigravity [$EXATO_NAME]: já registrado."
  else
    register "antigravity [$EXATO_NAME]" agy mcp add --type http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# Grok: o `add` também atualiza, mas o -- é obrigatório para o -y chegar ao npx.
if have grok; then
  if [ "$HAVE_NPX" = true ]; then
    if grok mcp list 2>/dev/null | grep -Eq "(^|[[:space:]])$NAME:"; then
      say "grok [$NAME]: já registrado."
    else
      register "grok [$NAME]" grok mcp add "$NAME" -- "${SERVER[@]}"
    fi
  fi
  if grok mcp list 2>/dev/null | grep -Eq "(^|[[:space:]])$EXATO_NAME:"; then
    say "grok [$EXATO_NAME]: já registrado."
  else
    register "grok [$EXATO_NAME]" grok mcp add -s user -t http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

if have pi; then
  if [ "$HAVE_NPX" = true ]; then
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.pi/agent/mcp.json" >/dev/null 2>&1; then
      say "pi [$NAME]: já registrado."
    else
      register "pi [$NAME]" pi mcp add "$NAME" -- "${SERVER[@]}"
    fi
  fi
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.pi/agent/mcp.json" >/dev/null 2>&1; then
    say "pi [$EXATO_NAME]: já registrado."
  else
    register "pi [$EXATO_NAME]" pi mcp add "$EXATO_NAME" --url "$EXATO_URL"
  fi
fi

if have copilot; then
  if [ "$HAVE_NPX" = true ]; then
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.copilot/mcp-config.json" >/dev/null 2>&1; then
      say "copilot [$NAME]: já registrado."
    else
      register "copilot [$NAME]" copilot mcp add "$NAME" -- "${SERVER[@]}"
    fi
  fi
  if jq -e --arg n "$EXATO_NAME" '.mcpServers[$n]' "$HOME/.copilot/mcp-config.json" >/dev/null 2>&1; then
    say "copilot [$EXATO_NAME]: já registrado."
  else
    register "copilot [$EXATO_NAME]" copilot mcp add --transport http "$EXATO_NAME" "$EXATO_URL"
  fi
fi

# opencode: --global, senão grava no projeto do diretório atual.
in_home() { (cd "$HOME" && "$@"); }
if have opencode; then
  if [ "$HAVE_NPX" = true ]; then
    if grep -qs "\"$NAME\"" "$HOME"/.config/opencode/opencode.json "$HOME"/.config/opencode/opencode.jsonc; then
      say "opencode [$NAME]: já registrado."
    else
      register "opencode [$NAME]" in_home opencode mcp add --global "$NAME" -- "${SERVER[@]}"
    fi
  fi
  if jq -e --arg n "$EXATO_NAME" '.mcp.servers[$n] // .mcp[$n]' "$HOME/.config/opencode/opencode.json" >/dev/null 2>&1; then
    say "opencode [$EXATO_NAME]: já registrado."
  else
    register "opencode [$EXATO_NAME]" in_home opencode mcp add --global --url "$EXATO_URL" "$EXATO_NAME"
  fi
fi

# Muse: recebe o MCP HTTP remoto da Exato (sem processo local).
if have muse; then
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
  if [ "$HAVE_NPX" = true ]; then
    if jq -e --arg n "$NAME" '.mcpServers[$n]' "$file" >/dev/null 2>&1; then
      say "$label [$NAME]: já registrado."
    else
      [ -s "$file" ] || echo '{}' >"$file"
      tmp="$(mktemp "$file.XXXXXX")"
      # Os argumentos vão como array JSON: passados soltos, o -y do npx seria lido
      # como opção do jq.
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
  fi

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
