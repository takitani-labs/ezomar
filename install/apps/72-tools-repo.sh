#!/usr/bin/env bash
set -euo pipefail

# Clone (or fast-forward) the owner's private tools repo. Module 76
# installs from it. Optional: with EZOMAR_TOOLS_REPO unset this is a no-op and
# that module skips.
#
# The default clone path is ~/work/repos/<org>/<repo>, derived from the URL. That
# is not cosmetic: the dotfiles' .zshrc and the preflight unit reference tools by
# that path, so keeping it makes them work without edits.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

if [ -z "${EZOMAR_TOOLS_REPO:-}" ]; then
  echo "[ezomar][tools] EZOMAR_TOOLS_REPO não definido; o módulo 76 vai pular."
  echo "[ezomar][tools] Para usar: export EZOMAR_TOOLS_REPO='git@github.com:usuario/tools.git' (ou em $EZOMAR_CONFIG_FILE)"
  exit 0
fi

DIR="$(ezomar_tools_dir)"

if [ -d "$DIR/.git" ]; then
  echo "[ezomar][tools] Clone existe em $DIR; atualizando (ff-only)..."
  git -C "$DIR" pull --ff-only \
    || echo "[ezomar][tools] Aviso: pull não foi fast-forward; deixando como está." >&2
else
  # O repo é privado. Numa máquina recém-formatada o gh só volta logado no
  # restore-ai, depois desta passada, e sem login o git pararia pedindo usuário
  # no terminal. Sem login o clone fica para depois (o format-day roda este
  # módulo de novo depois do restore-repos); com login, falha é falha.
  export GIT_TERMINAL_PROMPT=0
  if ! gh auth status >/dev/null 2>&1 && [[ "$EZOMAR_TOOLS_REPO" == https://* ]]; then
    echo "[ezomar][tools] gh sem login; clone de $EZOMAR_TOOLS_REPO adiado."
    echo "[ezomar][tools] Depois do login: EZOMAR_INSTALL_ONLY='72-tools-repo.sh 76-claude-auth-preflight.sh' bash install.sh"
    exit 0
  fi
  echo "[ezomar][tools] Clonando $EZOMAR_TOOLS_REPO em $DIR..."
  mkdir -p "$(dirname "$DIR")"
  git clone "$EZOMAR_TOOLS_REPO" "$DIR"
fi
echo "[ezomar][tools] Pronto: $DIR"
