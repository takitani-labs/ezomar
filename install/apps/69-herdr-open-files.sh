#!/usr/bin/env bash
set -euo pipefail

# Ctrl+clique em link de arquivo local (file://) dentro do herdr. Com o mouse
# capturado, o herdr só abre http(s) e entrega o resto a um plugin; sem ele, o
# link para um HTML ou PDF que o agente gerou não faz nada, ou abre como texto.
# O Codex só manda o endereço do arquivo ao herdr a partir da 0.180.0.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/herdr-open-files"
DEST="$HOME/.local/share/herdr-open-files"
CODEX_MIN="0.180.0"

if ! command -v herdr >/dev/null 2>&1; then
  echo "[ezomar/herdr-open-files] herdr ausente; pulando."
  exit 0
fi

mkdir -p "$DEST"
install -m 0644 "$TPL/herdr-plugin.toml" "$DEST/herdr-plugin.toml"
install -m 0755 "$TPL/open-local-file.sh" "$DEST/open-local-file.sh"
herdr plugin link "$DEST" >/dev/null
echo "[ezomar/herdr-open-files] Plugin ligado: $DEST"

if command -v codex >/dev/null 2>&1; then
  codex_version="$(codex --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  if [ -n "$codex_version" ] \
      && [ "$(printf '%s\n' "$CODEX_MIN" "$codex_version" | sort -V | head -1)" != "$CODEX_MIN" ]; then
    echo "[ezomar/herdr-open-files] Aviso: Codex $codex_version ainda não manda links de arquivo ao herdr."
    echo "[ezomar/herdr-open-files]   Atualize para $CODEX_MIN ou mais novo: npm install -g @openai/codex@latest"
  fi
fi
