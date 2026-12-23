#!/usr/bin/env bash
set -euo pipefail

# Instala as extensões do GitHub CLI listadas em EZOMAR_GH_EXTENSIONS
# (dono/repo separados por espaço; vazio pula o módulo).
#
# O gh-gei é o GitHub Enterprise Importer, a ferramenta oficial do GitHub que
# copia repositórios de uma org para outra com issues, PRs e reviews.
#
# Vem depois do 59 porque o gh sai do mise. O gh recusa `extension install` sem
# login, e numa máquina recém-formatada o login só volta no restore-ai. Por isso
# aqui, como no 72, sem login o módulo se adia e o format-day o roda de novo.

EXTENSIONS="${EZOMAR_GH_EXTENSIONS-github/gh-gei}"

if [ -z "$EXTENSIONS" ]; then
  echo "[ezomar][gh-ext] EZOMAR_GH_EXTENSIONS vazio; nada a instalar."
  exit 0
fi

export PATH="$PATH:$HOME/.local/share/mise/shims"
command -v gh >/dev/null 2>&1 || {
  echo "[ezomar][gh-ext] gh não encontrado; ele vem do 59-mise-tools.sh." >&2
  exit 1
}

if ! gh auth token >/dev/null 2>&1; then
  echo "[ezomar][gh-ext] gh sem login; extensões adiadas."
  echo "[ezomar][gh-ext] Depois do login: EZOMAR_INSTALL_ONLY=60-gh-extensions.sh bash install.sh"
  exit 0
fi

RC=0
INSTALLED="$(gh extension list 2>/dev/null | cut -f2 || true)"
for ext in $EXTENSIONS; do
  if grep -qxF "$ext" <<<"$INSTALLED"; then
    echo "[ezomar][gh-ext] $ext já instalada."
  elif gh extension install "$ext"; then
    echo "[ezomar][gh-ext] $ext instalada."
  else
    echo "[ezomar][gh-ext] $ext FALHOU." >&2
    RC=1
  fi
done
exit "$RC"
