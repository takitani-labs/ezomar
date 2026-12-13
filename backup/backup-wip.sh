#!/usr/bin/env bash
set -euo pipefail

# Capture the parts of a working tree that a clone cannot reconstruct, while
# agents keep writing. GIT_OPTIONAL_LOCKS prevents read-only Git commands from
# refreshing indexes, so this script does not quietly mutate the repos it saves.
#
#   bash backup/backup-wip.sh [diretório-destino]
#
# Knob:
#   EZOMAR_REPO_ROOTS   ':'-separated roots (default ~/work/repos:~/Devel)

DEST_DIR="${1:-$HOME/backups}"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$DEST_DIR/ezomar-wip-$STAMP.tar.zst"
export GIT_OPTIONAL_LOCKS=0

say() { echo "[ezomar][backup-wip] $*"; }
die() { echo "[ezomar][backup-wip] $*" >&2; exit 1; }

command -v git >/dev/null 2>&1 || die "git não encontrado."
command -v zstd >/dev/null 2>&1 || die "zstd não encontrado."

IFS=: read -r -a ROOTS <<<"${EZOMAR_REPO_ROOTS:-$HOME/work/repos:$HOME/Devel}"
SCAN_ROOTS=()
for root in "${ROOTS[@]}"; do [ -d "$root" ] && SCAN_ROOTS+=("$root"); done
[ ${#SCAN_ROOTS[@]} -gt 0 ] || die "nenhuma raiz de repos existe."

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
MANIFEST="$TMP_DIR/manifest.tsv"
: >"$MANIFEST"
mkdir -p "$TMP_DIR/repos"
mkdir -p "$TMP_DIR/shared"
TOTAL=0
WITH_WIP=0
CAPTURE_FAIL=0

# Tudo que tem .git dentro das raízes, mais os worktrees ligados que moram FORA
# delas (em /tmp, por exemplo). Esses nunca apareciam no find: sete worktrees em
# /tmp ficaram sem backup em 12/2026. `git worktree list` do repositório dono
# diz onde cada um está, sem precisar varrer o disco. Os extras saem depois da
# lista ordenada, então o dono vem sempre antes deles no manifesto.
#
# Roda no shell principal e grava em arquivo antes do laço. Dentro de um <(...)
# a morte da varredura não chegava aqui: o laço lia vazio e o script fechava um
# tarball "OK" sem repositório nenhum.
SCAN_ALL="$TMP_DIR/scan.all"
declare -A OUTSIDE=()
declare -A REL_SEEN=()
OUTSIDE_TOTAL=0
SCAN_GAPS=false
scan_gitdirs() {
  local raw="$TMP_DIR/scan.raw" list="$TMP_DIR/scan.list" err="$TMP_DIR/scan.err"
  local g line wt real is_main rc=0
  local -a owner
  local -A seen=()
  # O find sai com 1 por qualquer pasta ilegível (volume de docker de outro
  # uid) ou que sumiu no meio da varredura. Isso não pode derrubar o backup dos
  # repositórios que ele leu, e também não pode passar calado.
  find "${SCAN_ROOTS[@]}" \
    \( -type d -name '*.git' -prune -print0 \) -o \
    \( -type f -name .git -print0 \) >"$raw" 2>"$err" || rc=$?
  [ "$rc" -le 1 ] || die "find das raízes morreu (código $rc); nenhum tarball foi escrito."
  if [ "$rc" -ne 0 ]; then
    SCAN_GAPS=true
    say "Aviso: o find não leu tudo dentro das raízes; o que ficou de fora não entra no backup:" >&2
    head -n 5 "$err" >&2
  fi
  sort -zu "$raw" >"$list"
  cat "$list" >"$SCAN_ALL"
  # A chave é o caminho real: o mesmo worktree pode chegar por symlink, por
  # raiz escrita com barra no fim ou por mais de um dono.
  while IFS= read -r -d '' real; do
    seen["$real"]=1
  done < <(xargs -0 -r readlink -z -f -- <"$list" 2>/dev/null)
  while IFS= read -r -d '' g; do
    if [ -d "$g" ] && [ "${g##*/}" != .git ]; then
      # Repositório bare também é dono de worktree.
      owner=(--git-dir="$g")
    else
      if [ -f "$g" ]; then
        # .git de worktree ligado: o dono dele já está na lista.
        line=""
        IFS= read -r line <"$g" || true
        case "$line" in "gitdir: "*/worktrees/*) continue ;; esac
      fi
      owner=(-C "${g%/.git}")
    fi
    is_main=true
    while IFS= read -r -d '' line; do
      case "$line" in "worktree "*) wt="${line#worktree }" ;; *) continue ;; esac
      # O primeiro registro é o próprio dono.
      if [ "$is_main" = true ]; then is_main=false; continue; fi
      if [ ! -f "$wt/.git" ]; then
        # Pasta que ficou sem o .git é a marca da limpeza do /tmp. Pasta que
        # sumiu inteira é só registro velho (prunable) e não merece aviso.
        if [ -d "$wt" ]; then
          say "Aviso: worktree $wt está oco (sem .git); nada a capturar." >&2
        fi
        continue
      fi
      real="$(readlink -f -- "$wt/.git" 2>/dev/null)" || real="$wt/.git"
      [ -z "${seen["$real"]:-}" ] || continue
      seen["$real"]=1
      OUTSIDE["$wt/.git"]=1
      printf '%s\0' "$wt/.git" >>"$SCAN_ALL"
    done < <(git "${owner[@]}" worktree list --porcelain -z 2>/dev/null)
  done <"$list"
}
scan_gitdirs

while IFS= read -r -d '' gitdir; do
  is_bare=false
  if [ "${gitdir##*/}" = .git ]; then
    repo="${gitdir%/.git}"
  elif [ -d "$gitdir" ] \
       && [ "$(git --git-dir="$gitdir" rev-parse --is-bare-repository 2>/dev/null || true)" = true ]; then
    repo="$gitdir"
    is_bare=true
  else
    continue
  fi
  case "$repo" in */.git/*) continue ;; esac
  if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    say "Aviso: $repo tem .git inválido; não há um repositório legível para capturar."
    continue
  fi
  TOTAL=$((TOTAL + 1))
  id="$(printf '%06d' "$TOTAL")"
  artifact="$TMP_DIR/repos/$id"
  mkdir -p "$artifact"
  outside=false
  if [ -n "${OUTSIDE["$gitdir"]:-}" ]; then
    outside=true
    OUTSIDE_TOTAL=$((OUTSIDE_TOTAL + 1))
  fi
  rel="${repo#"$HOME"/}"
  # Fora do $HOME não existe caminho relativo para restaurar. O worktree volta
  # dentro de ~/work/repos com o caminho original inteiro por baixo: achatar em
  # um nome só fazia /tmp/a_b/c e /tmp/a/b_c caírem na mesma pasta.
  outside_home=false
  case "$repo" in
    "$HOME"/*) ;;
    *) rel="work/repos/_fora-das-raizes/${repo#/}"
       outside_home=true ;;
  esac
  # Duas entradas com o mesmo rel seriam restauradas uma por cima da outra, e o
  # restore diria "completo" para as duas. Acontece depois de um restore: a
  # pasta em _fora-das-raizes passa a ser um repo das raízes, e um worktree novo
  # no caminho original de /tmp cai no mesmo rel. Quem chega depois muda de nome.
  if [ -n "${REL_SEEN["$rel"]:-}" ]; then
    rel_base="$rel"
    rel_n=0
    while [ -n "${REL_SEEN["$rel"]:-}" ]; do
      rel_n=$((rel_n + 1))
      rel="$rel_base.dup$rel_n"
    done
    say "Aviso: ~/$rel_base já é o destino de outra entrada; $repo volta em ~/$rel."
  elif [ "$outside_home" = true ]; then
    say "$repo fica fora do \$HOME; no restore volta em ~/$rel."
  fi
  REL_SEEN["$rel"]=1
  branch="$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null || printf '%s' '-')"
  head="$(git -C "$repo" rev-parse --verify HEAD 2>/dev/null || printf '%s' '-')"
  remote="$(git -C "$repo" remote get-url origin 2>/dev/null || printf '%s' '-')"
  common_dir="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  common_key="$(printf '%s' "$(readlink -f "$common_dir")" | sha256sum | cut -d' ' -f1)"
  owns_refs=false
  if [ "$is_bare" = true ] \
     || [ "$(readlink -f "$common_dir")" = "$(readlink -f "$repo/.git")" ]; then
    owns_refs=true
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$id" \
    "$(printf '%s' "$rel" | base64 -w0)" \
    "$(printf '%s' "$branch" | base64 -w0)" \
    "$(printf '%s' "$remote" | base64 -w0)" \
    "$common_key" \
    "$owns_refs" \
    "$(printf '%s' "$head" | base64 -w0)" \
    "$is_bare" >>"$MANIFEST"
  kept=0

  # Linked worktrees share every ref and object with the main checkout. Bundling
  # refs in each worktree multiplies gigabytes without preserving one extra
  # commit; the main checkout owns the bundle while every distinct patch and
  # untracked file is still captured below.
  if [ "$owns_refs" = true ] && [ -n "$(git -C "$repo" rev-list --branches --tags --not --remotes 2>/dev/null | head -1)" ]; then
    if git -C "$repo" bundle create "$TMP_DIR/shared/$common_key-commits.bundle" --branches --tags --not --remotes >/dev/null 2>&1; then
      kept=$((kept + 1))
    else
      rm -f "$TMP_DIR/shared/$common_key-commits.bundle"
      say "Aviso: $rel tem commits sem remote, mas o bundle falhou."
      CAPTURE_FAIL=$((CAPTURE_FAIL + 1))
    fi
  fi

  # A linked worktree's detached HEAD has no ref in the shared common dir. Give
  # it an artifact of its own whenever the commit is not recoverable remotely.
  if [ "$branch" = - ] && [ "$head" != - ] \
     && [ -n "$(git -C "$repo" rev-list HEAD --not --remotes 2>/dev/null | head -1)" ]; then
    if git -C "$repo" bundle create "$artifact/detached.bundle" HEAD --not --remotes >/dev/null 2>&1; then
      kept=$((kept + 1))
    else
      rm -f "$artifact/detached.bundle"
      say "Aviso: não consegui empacotar o HEAD destacado de $rel."
      CAPTURE_FAIL=$((CAPTURE_FAIL + 1))
    fi
  fi

  if [ "$owns_refs" = true ] && git -C "$repo" rev-parse --verify refs/stash >/dev/null 2>&1; then
    if git -C "$repo" bundle create "$TMP_DIR/shared/$common_key-stash.bundle" refs/stash >/dev/null 2>&1; then
      kept=$((kept + 1))
    else
      rm -f "$TMP_DIR/shared/$common_key-stash.bundle"
      say "Aviso: não consegui empacotar o stash de $rel."
      CAPTURE_FAIL=$((CAPTURE_FAIL + 1))
    fi
  fi

  if [ "$is_bare" = false ] && git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
    git -C "$repo" diff --binary HEAD >"$artifact/worktree.patch"
  elif [ "$is_bare" = false ]; then
    git -C "$repo" diff --binary --cached >"$artifact/worktree.patch"
    git -C "$repo" diff --binary >"$artifact/unstaged.patch"
  fi
  for patch in "$artifact/worktree.patch" "$artifact/unstaged.patch"; do
    if [ -s "$patch" ]; then kept=$((kept + 1)); else rm -f "$patch"; fi
  done

  if [ "$is_bare" = false ]; then
    git -C "$repo" ls-files --others --exclude-standard -z >"$artifact/untracked.list"
    if [ -s "$artifact/untracked.list" ]; then
      tar -C "$repo" --null --verbatim-files-from -T "$artifact/untracked.list" -cf "$artifact/untracked.tar"
      kept=$((kept + 1))
    fi
    rm -f "$artifact/untracked.list"
  fi

  # Worktree de fora das raízes volta só pelo restore-wip: o repos-manifest não
  # sai das raízes, e o restore-wip pula entrada sem artefato. Limpo, ele não
  # era recriado por ninguém. O registro abaixo mantém a entrada viva; o
  # conteúdo é o caminho de origem, para quem abrir o tarball.
  if [ "$outside" = true ]; then
    printf '%s\n' "$repo" >"$artifact/outside-roots.path"
  fi

  if [ "$kept" -gt 0 ]; then
    WITH_WIP=$((WITH_WIP + 1))
    say "$rel: $kept artefato(s)."
  elif [ "$outside" = true ]; then
    say "$rel: limpo, fora das raízes; o restore-wip recria o checkout."
  else
    rmdir "$artifact"
  fi
done <"$SCAN_ALL"

# Varredura vazia não vira tarball: o restore-wip só reclamaria de "manifesto
# ausente" depois do format, quando não há mais de onde tirar outro.
[ "$TOTAL" -gt 0 ] || die "nenhum repositório legível em ${SCAN_ROOTS[*]}; nenhum tarball foi escrito."
[ "$CAPTURE_FAIL" -eq 0 ] || die "$CAPTURE_FAIL artefato(s) obrigatório(s) falharam; nenhum tarball incompleto será mantido."
mkdir -p "$DEST_DIR"
# Git bundles are already compressed and can be gigabytes. Removing each staged
# artifact only after tar has streamed it prevents staging plus final output
# from briefly requiring twice the fleet's size; the trap still owns leftovers.
tar --remove-files -C "$TMP_DIR" -cf - manifest.tsv repos shared 2>/dev/null | zstd -T0 -8 -q -o "$OUT"
(cd "$DEST_DIR" && sha256sum "$(basename "$OUT")" >"$(basename "$OUT").sha256")

say "OK: $OUT ($(du -h "$OUT" | cut -f1))"
say "$TOTAL repo(s) lidos sem alterar histórico; $WITH_WIP com artefatos não vazios."
[ "$OUTSIDE_TOTAL" -eq 0 ] || say "$OUTSIDE_TOTAL worktree(s) de fora das raízes incluído(s)."
# Repetido aqui porque o aviso do começo some atrás de centenas de linhas.
[ "$SCAN_GAPS" = false ] || say "Aviso: o find não leu tudo dentro das raízes; veja as pastas no começo desta saída."
say "Checksum: $OUT.sha256"
