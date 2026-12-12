#!/usr/bin/env bash
set -euo pipefail

# Toolchain Rust pelo rustup, no layout do instalador oficial (~/.rustup e
# ~/.cargo/bin).
#
# Por que não o pacote rustup do pacman: o .zshenv, o .profile e o
# .bash_profile desta máquina fazem `. "$HOME/.cargo/env"` sem guarda, e quem
# cria esse arquivo é o instalador do rustup.rs. O build do herdr-file-viewer
# (57) também procura o cargo por ali quando o herdr sobe sem PATH de login.
# Com o pacote do pacman o ~/.cargo/env não existe e todo shell novo reclama.
#
# Quem precisa: o hachi (74 builda com cargo), o fallback `cargo install` do
# 61-ai-usagebar. Por isso o número 54, antes dos dois.
#
# Knobs (em ~/.config/ezomar/config.sh):
#   EZOMAR_RUST_TARGETS        alvos extras, ex.: "x86_64-pc-windows-msvc"
#   EZOMAR_RUST_TOOLCHAINS     toolchains fixas além da stable, ex.: "1.96.1"
#   EZOMAR_RUSTUP_MODIFY_PATH  false para o instalador não mexer nos rc files
#
# Com um alvo *-windows-msvc o módulo também cria ~/.local/bin/lld-link
# apontando para o rust-lld da stable. É o linker que o cargo-xwin chama para
# gerar o hachi.exe; sem ele o cross-build do Windows falha no link.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

say() { echo "[ezomar][rust] $*"; }

export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"

if command -v rustup >/dev/null 2>&1; then
  say "rustup já instalado: $(rustup --version 2>/dev/null | head -1)"
else
  say "Instalando rustup pelo instalador oficial (sh.rustup.rs)..."
  args=(-y --default-toolchain stable --profile default)
  [ "${EZOMAR_RUSTUP_MODIFY_PATH:-true}" = false ] && args+=(--no-modify-path)
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- "${args[@]}"
  hash -r
  command -v rustup >/dev/null 2>&1 || { say "Instalador terminou mas rustup não está em ~/.cargo/bin." >&2; exit 1; }
fi

if rustup default >/dev/null 2>&1; then
  say "Toolchain padrão: $(rustup default 2>/dev/null)"
else
  say "Sem toolchain padrão; definindo stable..."
  rustup default stable
fi

for tc in ${EZOMAR_RUST_TOOLCHAINS:-}; do
  if rustup toolchain list 2>/dev/null | grep -q "^$tc"; then
    say "Toolchain $tc já instalada."
  else
    say "Instalando toolchain $tc..."
    rustup toolchain install "$tc" --profile minimal
  fi
done

need_lld_link=0
for target in ${EZOMAR_RUST_TARGETS:-}; do
  if rustup target list --installed --toolchain stable 2>/dev/null | grep -qx "$target"; then
    say "Alvo $target já instalado."
  else
    say "Adicionando alvo $target..."
    rustup target add --toolchain stable "$target"
  fi
  case "$target" in *-windows-msvc) need_lld_link=1 ;; esac
done

if [ "$need_lld_link" -eq 1 ]; then
  sysroot="$(rustup run stable rustc --print sysroot)"
  host="$(rustup run stable rustc -vV | sed -n 's/^host: //p')"
  lld="$sysroot/lib/rustlib/$host/bin/rust-lld"
  link="$HOME/.local/bin/lld-link"
  if [ ! -x "$lld" ]; then
    say "rust-lld não encontrado em $lld; lld-link não criado." >&2
    exit 1
  elif [ -L "$link" ] && [ "$(readlink "$link")" = "$lld" ]; then
    say "lld-link já aponta para o rust-lld da stable."
  elif [ -e "$link" ] && [ ! -L "$link" ]; then
    say "Aviso: $link existe e não é symlink; deixando como está." >&2
  else
    mkdir -p "$HOME/.local/bin"
    ln -sfn "$lld" "$link"
    say "lld-link -> $lld"
  fi
fi

say "$(rustup run stable rustc --version 2>/dev/null || echo 'rustc indisponível')"
