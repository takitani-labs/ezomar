#!/usr/bin/env bash
set -euo pipefail

# Espelha os skills compartilhados do Claude Code (~/.claude/skills) para todos
# os outros agentes instalados na máquina (Codex em todos os perfis, Gemini e
# Antigravity, Kimi Code em todas as contas, pi e ~/.agents/skills).
#
# Roda depois dos módulos 64-codex-profiles.sh e 64-kimi-profiles.sh para já
# encontrar todas as pastas de perfis prontas. Os perfis do Claude Code já
# compartilham ~/.claude/skills por symlink e não entram na cópia.
#
# A lista de skills em ~/.config/ezomar/agents-skills.list é feita para editar:
# seguimos o mesmo padrão .orig/.new do módulo 71-tropa.sh, atualizando o
# arquivo só quando não há edição local.
#
#   ezomar-sync-skills              reaplica o espelhamento
#   ezomar-sync-skills --dry-run    mostra o que mudaria sem tocar no disco
#
# O ezomar-unused-skills faz o contrário: tira os skills de sistema (Omarchy,
# superwhisper) que ninguém usa, agora e depois de cada update do Omarchy.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/agents-skills"
BIN_DIR="$HOME/.local/bin"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ezomar"

say() { echo "[ezomar][agents-skills] $*"; }

for file in ezomar-sync-skills ezomar-unused-skills agents-skills.list; do
  if [ ! -f "$TPL/$file" ]; then
    say "Template ausente: $TPL/$file" >&2
    exit 1
  fi
done

install -D -m 0755 "$TPL/ezomar-sync-skills" "$BIN_DIR/ezomar-sync-skills"
mkdir -p -- "$CONF_DIR"

install_config() {
  local name="$1"
  local src="$TPL/$name" dst="$CONF_DIR/$name" orig="$CONF_DIR/.$name.orig"
  if [ ! -e "$dst" ]; then
    install -m 0644 "$src" "$dst"
    install -m 0644 "$src" "$orig"
    say "$name instalado."
  elif cmp -s "$src" "$dst"; then
    install -m 0644 "$src" "$orig"
    rm -f -- "$dst.new"
    say "$name já está atualizado."
  elif [ -e "$orig" ] && cmp -s "$dst" "$orig"; then
    install -m 0644 "$src" "$dst"
    install -m 0644 "$src" "$orig"
    say "$name atualizado (não tinha edição local)."
  elif [ -e "$orig" ] && cmp -s "$src" "$orig"; then
    say "$name tem edição local e o template não mudou; mantido."
  else
    install -m 0644 "$src" "$dst.new"
    say "$name tem edição local; a versão nova ficou em $dst.new para comparar."
  fi
}

install_config agents-skills.list
"$BIN_DIR/ezomar-sync-skills"

"$TPL/ezomar-unused-skills"
if [ -d "$HOME/.config/omarchy/hooks" ]; then
  install -D -m 0755 "$TPL/ezomar-unused-skills" \
    "$HOME/.config/omarchy/hooks/post-update.d/21-ezomar-unused-skills"
fi
