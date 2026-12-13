#!/usr/bin/env bash
set -euo pipefail

# Fotografa os repos git desta máquina num TSV, que viaja dentro do tarball do
# backup-ai.sh e é lido pelo restore-repos.sh do outro lado.
#
#   bash backup/repos-manifest.sh [saída.tsv]
#
# Why the path of every repo is worth preserving to the character: the Claude
# Code conversations are indexed by the slugified ABSOLUTE path of the directory
# they happened in (~/.claude/projects/-home-opik-work-repos-...). Recloning a
# repo one directory to the left leaves its entire history orphaned under the
# old slug, silently, with no error anywhere. Same path in, same history back.
#
# O manifesto guarda o estado sujo de propósito: um repo com trabalho não
# commitado não cabe num reclone, e é melhor descobrir isso aqui, antes de
# formatar, do que do outro lado.
#
# Colunas, separadas por tab: caminho relativo ao $HOME, remote, branch, estado
# (clean ou dirty), dono e commit do HEAD. O dono é o caminho do repo principal
# quando a entrada é um worktree ligado, e "-" quando não é. Sem essa coluna o
# restore-repos baixava cada worktree como clone completo do mesmo remote. O
# commit deixa o restore-repos devolver ao lugar exato um worktree destacado ou
# numa branch que nunca foi enviada, quando o commit em si está no remote. Um
# campo nunca fica vazio: o read do outro lado junta tabs seguidos.

# Como no backup-wip.sh: sem isto o "git status" reescreve o índice de cada
# worktree que ele visita, com os agentes trabalhando neles.
export GIT_OPTIONAL_LOCKS=0

ROOTS=("$HOME/work/repos" "$HOME/Devel")
OUT="${1:-$HOME/.ezomar-repos-manifest.tsv}"

say() { echo "[ezomar][repos-manifest] $*"; }

: >"$OUT"
TOTAL=0
LINKED=0
DIRTY=()
UNPUSHED=()
NOREMOTE=()

# Duas passadas: o dono de um worktree só vale se ele mesmo estiver no
# manifesto, e a ordem do find não garante que ele apareça antes. A chave é o
# caminho físico porque é assim que o git devolve o diretório comum.
REPOS=()
declare -A REL_OF=()
while IFS= read -r gitdir; do
  repo="$(dirname "$gitdir")"
  # O que mora dentro de um diretório administrativo não é repo. O segundo
  # padrão existe porque esta máquina tem um .git/.git dentro do mantis: o find
  # acha o interno, o dirname devolve ".../mantis/.git", e sem ele o manifesto
  # registra o diretório administrativo como se fosse um repo.
  # Os caminhos com "--worktrees" já foram pulados aqui, para não reclonar
  # inteiro cada worktree. Com a coluna do dono eles voltam como worktree
  # ligado, sem rede, e pulá-los deixava de fora todo worktree limpo: o
  # restore-wip só recria os que têm trabalho arquivado.
  case "$repo" in */.git/*|*/.git) continue ;; esac
  REPOS+=("$repo")
  REL_OF["$(realpath "$repo")"]="${repo#"$HOME"/}"
done < <(find "${ROOTS[@]}" -maxdepth 4 -name .git \( -type d -o -type f \) 2>/dev/null | sort)

for repo in ${REPOS[@]+"${REPOS[@]}"}; do
  rel="${repo#"$HOME"/}"
  url="$(git -C "$repo" remote get-url origin 2>/dev/null || echo '-')"
  branch="$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null || echo '-')"
  head="$(git -C "$repo" rev-parse -q --verify HEAD 2>/dev/null || echo '-')"

  dirty=clean
  [ -n "$(git -C "$repo" status --porcelain 2>/dev/null | head -1)" ] && { dirty=dirty; DIRTY+=("$rel"); }
  [ "$url" = "-" ] && NOREMOTE+=("$rel")

  # Worktree ligado: o diretório comum não é o .git da própria entrada. Um
  # submódulo também tem .git em arquivo, mas os dois caminhos coincidem.
  owner=-
  gitdirs="$(git -C "$repo" rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null || true)"
  own_dir="${gitdirs%%$'\n'*}"
  common_dir="${gitdirs##*$'\n'}"
  if [ -n "$common_dir" ] && [ "$common_dir" != "$own_dir" ] && [ "${common_dir##*/}" = .git ]; then
    owner_real="$(realpath "${common_dir%/.git}" 2>/dev/null || true)"
    [ -z "$owner_real" ] || owner="${REL_OF[$owner_real]:--}"
  fi
  if [ "$owner" != - ]; then
    LINKED=$((LINKED + 1))
  # As branches de um worktree ligado são as do dono, que está na lista e acusa
  # os commits não enviados uma vez só, em vez de uma vez por worktree.
  elif [ -n "$(git -C "$repo" log --branches --not --remotes --oneline 2>/dev/null | head -1)" ]; then
    UNPUSHED+=("$rel")
  fi

  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$rel" "$url" "$branch" "$dirty" "$owner" "$head" >>"$OUT"
  TOTAL=$((TOTAL + 1))
done

say "$TOTAL repos em $OUT ($LINKED são worktrees ligados a um dono da lista)"

# Estes três avisos são o mesmo assunto do preformat.sh, e aparecem aqui de novo
# porque o backup é a última coisa que roda antes do format: é a última chance.
report() {
  local label="$1"; shift
  [ "$#" -gt 0 ] || return 0
  say "ATENÇÃO: $# repo(s) $label:"
  printf '  - %s\n' "$@"
}
report "com mudanças não commitadas (não entram no reclone)" ${DIRTY[@]+"${DIRTY[@]}"}
report "com commits não enviados" ${UNPUSHED[@]+"${UNPUSHED[@]}"}
report "sem remote (só existem aqui)" ${NOREMOTE[@]+"${NOREMOTE[@]}"}
