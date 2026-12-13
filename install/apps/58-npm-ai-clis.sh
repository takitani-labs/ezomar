#!/usr/bin/env bash
set -euo pipefail

# The AI CLIs that ride on subscriptions, via npm:
#   @openai/codex          codex   (64 splits its accounts by CODEX_HOME)
#   @google/gemini-cli     gemini
#   @xai-official/grok     grok    (Grok Build on SuperGrok; npm instead of the
#                                  vendor install.sh, which sits behind Cloudflare)
#
# Module 40 installs the Codex *plugin* for Claude Code; this is the CLI itself.
# Claude Code is not here: Omarchy ships it through its native installer.
#
# Globals go to ~/.npm-global so no sudo is needed. The dotfiles' .zshrc already
# exports ~/.npm-global/bin; this module never edits rc files, because those are
# chezmoi's and an appended line would just be drift.

# Omarchy ships the pacman nodejs without npm (a separate package on Arch), so
# having node says nothing about npm. 00-packages lists it.
if ! command -v npm >/dev/null 2>&1; then
  echo "[ezomar][ai-cli] npm não encontrado (o Omarchy traz o nodejs, mas não o pacote npm)." >&2
  echo "[ezomar][ai-cli] O 00-packages instala. Rode e repita este módulo:" >&2
  echo "[ezomar][ai-cli]   EZOMAR_INSTALL_ONLY='00-packages.sh 58-npm-ai-clis.sh' bash install.sh" >&2
  exit 1
fi

NPM_PREFIX="$HOME/.npm-global"
if [ "$(npm config get prefix 2>/dev/null || true)" != "$NPM_PREFIX" ]; then
  mkdir -p "$NPM_PREFIX"
  npm config set prefix "$NPM_PREFIX"
  echo "[ezomar][ai-cli] npm prefix: $NPM_PREFIX"
fi
export PATH="$NPM_PREFIX/bin:$PATH"

PKGS=("@openai/codex" "@google/gemini-cli" "@xai-official/grok")
BINS=("codex" "gemini" "grok")

MISSING=()
for i in "${!PKGS[@]}"; do
  command -v "${BINS[$i]}" >/dev/null 2>&1 || MISSING+=("${PKGS[$i]}")
done

if [ ${#MISSING[@]} -eq 0 ]; then
  echo "[ezomar][ai-cli] codex, gemini e grok já instalados. Pulando."
  exit 0
fi

echo "[ezomar][ai-cli] Instalando: ${MISSING[*]}"
# No --allow-scripts, on purpose. npm 12 blocks the install scripts of
# @xai-official/grok, @github/keytar and node-pty and warns about it, and on
# linux-x64 nothing is lost: grok unpacks its binary into ~/.grok/bin on the
# first run, keytar loads from the prebuilds it ships, and gemini uses the
# prebuilt @lydell/node-pty first. Allowing them would run third-party code and
# a node-gyp build for no gain, and the ~/.npmrc the backup restores sets
# ignore-scripts=true, which overrides the flag anyway.
npm install -g "${MISSING[@]}"

echo "[ezomar][ai-cli] Aviso do npm sobre install scripts bloqueados (grok, keytar, node-pty) é esperado."
# The first run is also what makes grok unpack its binary, so a blocked script
# that starts to matter shows up here and not on the day someone needs the CLI.
#
# stdin is /dev/null because timeout runs the command in a background process
# group: with one keystroke of type-ahead gemini reads the tty, gets SIGTTIN
# and stays stopped past the timeout, and the module hangs with no output.
#
# codex and gemini also write state just to answer --version: gemini registers
# the cwd in ~/.gemini/projects.json and codex creates ~/.codex/tmp. This runs
# before any restore, so that file would win over the backup's in a merge
# restore and 64 would find a real ~/.codex. They get a throwaway HOME and cwd,
# and env -i so CODEX_HOME or GEMINI_CLI_HOME cannot point back at the real
# one. grok keeps the real HOME: unpacking into ~/.grok/bin is why it runs.
PROBE_DIR="$(mktemp -d)"
trap 'rm -rf -- "$PROBE_DIR"' EXIT

probe_version() {
  if [ "$1" = grok ]; then
    (cd "$PROBE_DIR" && timeout 120 grok --version </dev/null 2>/dev/null)
  else
    (cd "$PROBE_DIR" && env -i HOME="$PROBE_DIR" PATH="$PATH" \
      timeout 120 "$1" --version </dev/null 2>/dev/null)
  fi
}

for i in "${!PKGS[@]}"; do
  bin="${BINS[$i]}"
  if ver="$(probe_version "$bin")" && [ -n "$ver" ]; then
    printf '[ezomar][ai-cli]   %-7s %s\n' "$bin" "${ver%%$'\n'*}"
  else
    echo "[ezomar][ai-cli] Aviso: $bin não respondeu a --version depois da instalação." >&2
    echo "[ezomar][ai-cli]   Se o aviso do npm acima citar um pacote dele, libere só esse pacote:" >&2
    echo "[ezomar][ai-cli]   npm install -g --ignore-scripts=false --allow-scripts=<pacote> ${PKGS[$i]}" >&2
  fi
done

echo "[ezomar][ai-cli] Concluído. Logins ficam para depois (exigem browser):"
echo "  codex login          (uma vez por CODEX_HOME, ver módulo 64)"
echo "  gemini               (OAuth no primeiro uso)"
echo "  grok login           (device code, conta SuperGrok)"
