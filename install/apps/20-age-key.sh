#!/usr/bin/env bash
set -euo pipefail

# Restore the age identity that decrypts the dotfiles.
#
# This is the one step that cannot be reordered or skipped. Everything
# encrypted in the dotfiles repo (.bashrc, .zshrc.local, .ssh/config and the
# four Claude profile settings holding API tokens) is unreadable without it,
# and chezmoi does not fail loudly when it is missing: you get a machine that
# applied 400 files and is still broken.
#
# The key deliberately does not live in the dotfiles repo. It is the bootstrap
# secret, so it has to arrive out of band, from the vault.
#
# A fonte principal é o 1Password: o item tem o mesmo nome nos dois cofres
# (EZOMAR_AGE_ITEM), no 1Password como documento (keys.txt). O Bitwarden fica
# de reserva, com a mesma chave duplicada de propósito: esta chave destrava todo
# o resto, e a conta do 1Password é a da empresa. Se ela um dia sumir, a cópia
# do cofre pessoal é o que sobra.
#
# A sessão do 1Password vem de ~/.op_session (o que o `ops` grava e o
# pw-keepalive renova) ou do próprio `op whoami`. Na máquina nova, antes do
# chezmoi, o helper `ops` ainda não existe; o format-day pede o login puro:
#   (umask 077; op signin --account <shorthand> --raw > ~/.op_session)
#
# Onde procurar o cofre do Bitwarden destravado. No dia a dia o helper `bws personal` do
# zshrc usa ~/.bw-profiles/personal e grava ~/.bw_session_personal. No disco
# recém-formatado nem o zshrc nem ~/.bw-profiles existem ainda (os dois só
# voltam depois do chezmoi e do restore-ai), então o que o humano roda é o
# `bw login`/`bw unlock` puro, que usa o diretório padrão do bw
# (~/.config/Bitwarden CLI). Até 12/12/2026 este módulo só olhava o perfil
# personal e falhava dizendo "cofre bloqueado" com o cofre aberto ao lado. Agora
# ele tenta, nesta ordem:
#   1. BITWARDENCLI_APPDATA_DIR, se vier exportado
#   2. ~/.bw-profiles/personal com ~/.bw_session_personal
#   3. o diretório padrão do bw com ~/.bw_session
# Em cada um vale primeiro o BW_SESSION do ambiente e depois o arquivo. O
# format-day chama `20-age-key.sh --check-vault` para conferir o login com
# exatamente esta mesma regra, sem buscar nada.

export PATH="$HOME/.local/bin:$PATH"

say() { echo "[ezomar][age] $*"; }

KEY_FILE="$HOME/.config/age/keys.txt"
DEFAULT_DIR="__default__"

CHECK_ONLY=false
[ "${1:-}" = "--check-vault" ] && CHECK_ONLY=true

# Roda um comando com o bw apontado para o diretório $1 (ou o padrão).
bw_in() {
  local dir="$1"; shift
  if [ "$dir" = "$DEFAULT_DIR" ]; then
    env -u BITWARDENCLI_APPDATA_DIR "$@"
  else
    BITWARDENCLI_APPDATA_DIR="$dir" "$@"
  fi
}

# Tenta o diretório $1 com o BW_SESSION do ambiente e com o arquivo $2. Se um
# deles destravar, guarda o par em FOUND_DIR/FOUND_SESSION.
try_candidate() {
  local dir="$1" file="$2" session
  local -a sessions=()
  [ -n "${ENV_SESSION:-}" ] && sessions+=("$ENV_SESSION")
  [ -s "$file" ] && sessions+=("$(<"$file")")
  for session in "${sessions[@]}"; do
    if BW_SESSION="$session" bw_in "$dir" bw status 2>/dev/null \
      | grep -Eq '"status"[[:space:]]*:[[:space:]]*"unlocked"'; then
      FOUND_DIR="$dir"
      FOUND_SESSION="$session"
      return 0
    fi
  done
  return 1
}

ENV_SESSION="${BW_SESSION:-}"
FOUND_DIR=""
FOUND_SESSION=""

find_unlocked() {
  local explicit="${BITWARDENCLI_APPDATA_DIR:-}" file
  if [ -n "$explicit" ]; then
    case "$explicit" in
      "$HOME"/.bw-profiles/*) file="$HOME/.bw_session_${explicit##*/}" ;;
      *) file="$HOME/.bw_session" ;;
    esac
    try_candidate "$explicit" "$file" && return 0
  fi
  try_candidate "$HOME/.bw-profiles/personal" "$HOME/.bw_session_personal" && return 0
  try_candidate "$DEFAULT_DIR" "$HOME/.bw_session" && return 0
  return 1
}

require_bw() { command -v bw >/dev/null 2>&1 || { say "bw não encontrado." >&2; exit 1; }; }

# Deixa o `op` pronto para os comandos seguintes: exporta OP_SESSION_<conta> com
# a sessão de ~/.op_session para a conta que a aceitar, ou confia numa sessão
# que o próprio op já tenha. Retorna 1 se não houver login.
op_ready() {
  local session shorthand
  command -v op >/dev/null 2>&1 || return 1
  if [ -s "$HOME/.op_session" ] && [ -r "$HOME/.config/op/config" ] && command -v jq >/dev/null 2>&1; then
    session="$(<"$HOME/.op_session")"
    while IFS= read -r shorthand; do
      [ -n "$shorthand" ] || continue
      if env "OP_SESSION_${shorthand}=$session" op whoami >/dev/null 2>&1; then
        export "OP_SESSION_${shorthand}=$session"
        return 0
      fi
    done < <(jq -r '.accounts[]?.shorthand // empty' "$HOME/.config/op/config" 2>/dev/null)
  fi
  op whoami >/dev/null 2>&1
}

# Busca a identidade no 1Password: primeiro como documento, depois como nota
# (o que vier com AGE-SECRET-KEY-1 vale). Imprime a chave; retorna 1 se não achar.
# O erro do op ("More than one item matches", rede, sessão vencida) vai para
# OP_ERR_FILE, para a mensagem de reserva dizer o motivo de verdade.
OP_ERR_FILE="$(mktemp)"
trap 'rm -f "$OP_ERR_FILE"' EXIT
op_fetch() {
  local item="$1" out
  out="$(op document get "$item" 2>"$OP_ERR_FILE" || true)"
  if ! printf '%s' "$out" | grep -q "AGE-SECRET-KEY-1"; then
    out="$(op item get "$item" --fields notesPlain --reveal 2>>"$OP_ERR_FILE" || true)"
  fi
  printf '%s' "$out" | grep -q "AGE-SECRET-KEY-1" || return 1
  printf '%s\n' "$out"
}

# A conta cadastrada (o ~/.config/op volta no começo do format). Sem ela, o
# `op signin --account` não tem o que abrir e o primeiro passo é `op account add`.
op_signin_hint() {
  local account
  account="$(jq -r '.accounts[0]?.shorthand // empty' "$HOME/.config/op/config" 2>/dev/null || true)"
  if [ -n "$account" ]; then
    say "  Para usar o 1Password: (umask 077; op signin --account $account --raw > ~/.op_session)"
  else
    say "  Para usar o 1Password: op account add, e depois (umask 077; op signin --raw > ~/.op_session)"
  fi
}

if [ "$CHECK_ONLY" = true ]; then
  op_ready && exit 0
  command -v bw >/dev/null 2>&1 || exit 1
  find_unlocked
  exit $?
fi

# Com a chave no lugar o bw nem é preciso: rodar de novo numa máquina pronta
# não pode falhar só porque o bw saiu do PATH.
if [ -s "$KEY_FILE" ] && grep -q "AGE-SECRET-KEY-1" "$KEY_FILE"; then
  say "Chave já presente em $KEY_FILE. Pulando."
  exit 0
fi

# shellcheck source=../lib/config.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../lib" && pwd)/config.sh"

ezomar_config_require EZOMAR_AGE_ITEM \
  "Nome do item no cofre com a identidade age" \
  "ex: age identity"
ITEM="$EZOMAR_AGE_ITEM"

write_key() {
  install -d -m 0700 "$(dirname "$KEY_FILE")"
  umask 077
  printf '%s\n' "$1" > "$KEY_FILE"
  chmod 600 "$KEY_FILE"
  say "Instalada em $KEY_FILE (0600), vinda do $2."
}

if op_ready; then
  say "1Password logado; buscando \"$ITEM\"..."
  if KEY="$(op_fetch "$ITEM")"; then
    write_key "$KEY" "1Password"
    exit 0
  fi
  say "\"$ITEM\" não veio do 1Password: $(tr '\n' ' ' <"$OP_ERR_FILE")" >&2
  say "Tentando o Bitwarden (reserva)." >&2
else
  say "1Password sem login; tentando o Bitwarden (reserva)."
  op_signin_hint
fi

require_bw
if ! find_unlocked; then
  say "Nenhum cofre Bitwarden destravado. Faça login/unlock e reexecute. Qualquer um serve:"
  say "  bw login; (umask 077; bw unlock --raw > ~/.bw_session)   # diretório padrão do bw"
  say "  bws personal                                             # helper do zshrc (~/.bw-profiles/personal)"
  exit 1
fi

if [ "$FOUND_DIR" = "$DEFAULT_DIR" ]; then
  say "Cofre destravado no diretório padrão do bw."
else
  say "Cofre destravado em $FOUND_DIR."
fi

say "Buscando \"$ITEM\"..."
ERR_FILE="$(mktemp)"
trap 'rm -f "$ERR_FILE" "$OP_ERR_FILE"' EXIT
if ! NOTES="$(BW_SESSION="$FOUND_SESSION" bw_in "$FOUND_DIR" bw get notes "$ITEM" 2>"$ERR_FILE")"; then
  # A mensagem do bw ("Not found.", "More than one result was found", erro de
  # rede) é o que diz o que consertar; engolir ela só deixava "não encontrado".
  say "bw get notes \"$ITEM\" falhou: $(tr '\n' ' ' <"$ERR_FILE")" >&2
  exit 1
fi

if ! printf '%s' "$NOTES" | grep -q "AGE-SECRET-KEY-1"; then
  say "O item \"$ITEM\" existe, mas as notas dele não têm uma identidade age (AGE-SECRET-KEY-1...)." >&2
  exit 1
fi

write_key "$NOTES" "Bitwarden"
