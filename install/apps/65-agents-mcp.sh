#!/usr/bin/env bash
set -euo pipefail

# chrome-devtools nos outros agentes, além do Claude (que o 42 já cobre).
#
# A regra global de navegador (~/.config/agents/AGENTS.md, ~/.claude/browser-cdp.md)
# manda todo agente usar o Chrome do dia a dia pelo CDP, nunca Playwright. Sem o
# MCP registrado o agente não tem como obedecer: ou para e avisa, ou cai no
# Playwright mesmo. Então o servidor entra em cada CLI que tem MCP, com o mesmo
# comando do 42 (--autoConnect liga no Chrome já aberto e logado).
#
# Cada CLI guarda o registro num lugar e num formato próprios, e todas têm um
# `mcp add` que escreve no lugar certo. Aqui só conferimos antes se já existe,
# para o módulo poder rodar de novo sem duplicar nada. CLI ausente é pulada, com
# aviso. Um `mcp add` que falha não interrompe os outros: o módulo segue pela
# lista e só sai com erro no fim, dizendo quais falharam.
#
# Fora daqui, por falta de comando de MCP: Muse. O Kimi Code também não tem
# `mcp add`, mas lê $KIMI_CODE_HOME/mcp.json, que é editado direto no fim.

# Os CLIs (grok, opencode, codex, pi, copilot) vêm do mise; num terminal
# aberto antes do .zshrc os shims podem não estar no PATH.
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$HOME/.npm-global/bin:$PATH"

say() { echo "[ezomar][agents-mcp] $*"; }

NAME=chrome-devtools
SERVER=(npx -y chrome-devtools-mcp@latest --autoConnect)

if ! command -v npx >/dev/null 2>&1; then
  say "npx ausente; o servidor não roda sem ele. Pulando."
  exit 0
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
    if grep -q "^\[mcp_servers\.$NAME\]" "$home/config.toml"; then
      say "codex ($name): já registrado."
    else
      register "codex ($name)" env CODEX_HOME="$home" codex mcp add "$NAME" -- "${SERVER[@]}"
    fi
  done
  [ "$codex_homes" -gt 0 ] || say "codex: nenhuma conta em ~/.codex-profiles com config.toml; pulando."
fi

# Gemini: escopo de usuário; o padrão do `add` é o projeto.
if have gemini; then
  if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/settings.json" >/dev/null 2>&1; then
    say "gemini: já registrado."
  else
    register gemini gemini mcp add -s user "$NAME" "${SERVER[@]}"
  fi
fi

# Antigravity (agy): grava em ~/.gemini/config/mcp_config.json; -- garante que
# -y e --autoConnect cheguem ao npx em vez de serem lidos como flags do `add`.
if have agy; then
  if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.gemini/config/mcp_config.json" >/dev/null 2>&1; then
    say "antigravity: já registrado."
  else
    register antigravity agy mcp add "$NAME" -- "${SERVER[@]}"
  fi
fi

# Grok: o `add` também atualiza, mas o -- é obrigatório para o -y chegar ao npx.
if have grok; then
  if grok mcp list 2>/dev/null | grep -q "$NAME"; then
    say "grok: já registrado."
  else
    register grok grok mcp add "$NAME" -- "${SERVER[@]}"
  fi
fi

if have pi; then
  if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.pi/agent/mcp.json" >/dev/null 2>&1; then
    say "pi: já registrado."
  else
    register pi pi mcp add "$NAME" -- "${SERVER[@]}"
  fi
fi

if have copilot; then
  if jq -e --arg n "$NAME" '.mcpServers[$n]' "$HOME/.copilot/mcp-config.json" >/dev/null 2>&1; then
    say "copilot: já registrado."
  else
    register copilot copilot mcp add "$NAME" -- "${SERVER[@]}"
  fi
fi

# opencode: --global, senão grava no projeto do diretório atual.
in_home() { (cd "$HOME" && "$@"); }
if have opencode; then
  if grep -qs "\"$NAME\"" "$HOME"/.config/opencode/opencode.json "$HOME"/.config/opencode/opencode.jsonc; then
    say "opencode: já registrado."
  else
    register opencode in_home opencode mcp add --global "$NAME" -- "${SERVER[@]}"
  fi
fi

# Kimi Code: sem `mcp add`; lê $KIMI_CODE_HOME/mcp.json, e cada conta em
# ~/.kimi-code-profiles é um KIMI_CODE_HOME próprio. Acrescenta só a entrada
# que falta e preserva o resto do arquivo.
kimi_homes=0
for home in "$HOME/.kimi-code" "$HOME"/.kimi-code-profiles/*/; do
  home="${home%/}"
  [ -d "$home" ] || continue
  kimi_homes=$((kimi_homes + 1))
  label="kimi ($(basename "$home"))"
  file="$home/mcp.json"
  if jq -e --arg n "$NAME" '.mcpServers[$n]' "$file" >/dev/null 2>&1; then
    say "$label: já registrado."
    continue
  fi
  [ -s "$file" ] || echo '{}' >"$file"
  tmp="$(mktemp "$file.XXXXXX")"
  # Os argumentos vão como array JSON: passados soltos, o -y do npx seria lido
  # como opção do jq.
  args_json="$(printf '%s\n' "${SERVER[@]:1}" | jq -R . | jq -s .)"
  if jq --arg n "$NAME" --arg cmd "${SERVER[0]}" --argjson args "$args_json" \
      '.mcpServers[$n] = {command: $cmd, args: $args}' "$file" >"$tmp"; then
    chmod 600 "$tmp" && mv -f -- "$tmp" "$file"
    say "$label: registrado."
  else
    rm -f -- "$tmp"
    say "$label: mcp.json inválido; corrija à mão." >&2
    FAILED+=("$label")
  fi
done
[ "$kimi_homes" -gt 0 ] || say "kimi: nem ~/.kimi-code nem ~/.kimi-code-profiles existem ainda; pulando."

if [ "${#FAILED[@]}" -gt 0 ]; then
  say "Falharam: ${FAILED[*]}. As demais CLIs foram configuradas." >&2
  exit 1
fi
