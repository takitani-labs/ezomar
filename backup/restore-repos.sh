#!/usr/bin/env bash
set -uo pipefail

# Nenhuma etapa daqui pode parar esperando um humano digitar senha. Um único
# remote https no meio de centenas de repositórios pendura o restore inteiro em
# "Username for ...", e sem -e ele nem sequer morreria: ficaria parado para
# sempre. Sem prompt, o repositório problemático entra na lista de falhas.
export GIT_TERMINAL_PROMPT=0
export GIT_ASKPASS=/bin/true
export SSH_ASKPASS=/bin/true
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

# Reclona, na máquina nova, os repos do manifesto gerado antes do format, cada
# um no mesmo caminho de antes.
#
#   bash backup/restore-repos.sh [manifesto.tsv]
#
#   EZOMAR_REPOS_JOBS=6               quantos clones correm ao mesmo tempo
#   EZOMAR_REPOS_REFERENCES=blobless  como clonar o que fica sob references/
#                                     (blobless ou full)
#
# Sem -e de propósito: um repo que falha (rede, acesso revogado, remote que
# mudou de dono) não pode derrubar o resto da lista. As falhas são coletadas e
# impressas no fim, e rodar de novo é seguro, porque o que já existe é pulado.
#
# Pré-requisito: uma chave SSH que o GitHub/GitLab aceite. Numa máquina recém
# formatada ela vem do repo de dotfiles, que por sua vez precisa da chave age,
# então este script roda depois do install.sh, não antes.
#
# No primeiro format-day isto levou 1h40 para 327 entradas, em série: cada
# worktree ligado foi baixado de novo como clone completo, e um único repo de
# referência com 22 GB de história tomou quase uma hora. Daí as três escolhas
# abaixo: worktree sai do dono (sem rede), clones independentes correm em
# paralelo, e o que fica sob references/ vem sem os blobs antigos.
#
# Download e checkout são dois passos separados, com uma marca entre eles: o
# clone nasce com --no-checkout e ezomar.checkoutPending no config, o worktree
# nasce com --no-checkout e trancado com um motivo conhecido. A marca só sai
# depois do checkout. Interrompido no meio (Ctrl-C, queda de rede no fetch de
# blobs, energia), o que fica no disco é reconhecível, e a próxima execução
# refaz só o checkout em vez de contar a entrada como pronta.

say() { echo "[ezomar][restore-repos] $*"; }

JOBS="${EZOMAR_REPOS_JOBS:-6}"
case "$JOBS" in
  ''|*[!0-9]*|0) say "EZOMAR_REPOS_JOBS='$JOBS' não é um número positivo; usando 6."; JOBS=6 ;;
esac

# Blobless (--filter=blob:none) e não shallow: o restore-wip confere os bundles
# contra o grafo de commits e volta ao HEAD arquivado, e um --depth 1 só tem a
# ponta de hoje, numa branch só. Sem os blobs antigos o download cai para
# commits, árvores e os arquivos do checkout; log funciona offline e o resto o
# git busca sob demanda.
REF_MODE="${EZOMAR_REPOS_REFERENCES:-blobless}"
case "$REF_MODE" in
  blobless|full) ;;
  *) echo "[ezomar][restore-repos] EZOMAR_REPOS_REFERENCES='$REF_MODE' inválido (use blobless ou full)." >&2; exit 1 ;;
esac

MANIFEST="${1:-}"
if [ -z "$MANIFEST" ]; then
  for c in "$HOME/.ezomar-repos-manifest.tsv" "$HOME/.ezarch-repos-manifest.tsv"; do
    [ -f "$c" ] && { MANIFEST="$c"; break; }
  done
fi
[ -n "$MANIFEST" ] && [ -f "$MANIFEST" ] || {
  echo "[ezomar][restore-repos] manifesto não encontrado (procurei ~/.ezomar-repos-manifest.tsv)." >&2
  echo "[ezomar][restore-repos] ele vem dentro do tarball; rode o restore-ai.sh antes." >&2
  exit 1
}
say "Manifesto: $MANIFEST"

# O restore-wip.sh repete estes dois valores e pula a entrada que ainda tem a
# marca. Mudou aqui, muda lá.
MARK_KEY=ezomar.checkoutPending
MARK_LOCK="ezomar restore-repos: checkout pendente"

TMP="$(mktemp -d)" || exit 1

# Cada job nasce no seu próprio grupo de processos (set -m só no instante do
# fork). O git não trabalha sozinho: clone chama remote-https e index-pack, e o
# checkout de um clone blobless chama um fetch. Com o grupo, o cleanup alcança
# todos eles sem caçar processo por nome.
# Fora do grupo do terminal, quem tentasse ler ou escrever nele ficaria parado
# para sempre (SIGTTIN/SIGTTOU); ignorados, a leitura falha e a escrita passa.
spawn() {
  set -m
  { set +m; trap '' TTOU TTIN; "$@"; } </dev/null &
  set +m
}

# shellcheck disable=SC2329  # chamada pelos traps
cleanup() {
  local p pids i
  # Só os jobs vivos: o PID de um job já encerrado pode ser de outro processo.
  pids="$(jobs -pr)"
  for p in $pids; do
    kill -TERM -- "-$p" 2>/dev/null || kill -TERM "$p" 2>/dev/null
  done
  # Sair com um git ainda escrevendo deixaria o disco mudando depois de o
  # script morrer. Com TERM o git apaga o próprio clone incompleto e os locks.
  for p in $pids; do
    wait "$p" 2>/dev/null
    for ((i = 0; i < 50; i++)); do
      kill -0 -- "-$p" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL -- "-$p" 2>/dev/null
  done
  rm -rf "$TMP"
}
# Limpa e morre DO sinal, não com "exit 130". O format-day só aborta num Ctrl-C
# quando o filho morreu de SIGINT; com um exit comum ele tratava a interrupção
# como "alguns repos falharam", gravava o checkpoint e seguia para o próximo
# passo com quase nada clonado.
# shellcheck disable=SC2329  # chamada pelos traps
on_signal() {
  trap '' INT TERM HUP
  cleanup
  trap - EXIT "$1"
  kill -s "$1" "$$"
  exit 1
}
trap cleanup EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP

# A quinta coluna (o dono, quando a entrada é um worktree ligado) e a sexta (o
# commit do HEAD) só existem nos manifestos novos. Num manifesto antigo elas vêm
# vazias e tudo é clone independente, como sempre foi: adivinhar pelo remote
# igual não serve, porque há clones independentes do mesmo remote (15 do datajud
# nesta máquina).
N=0
REL=(); URL=(); BRANCH=(); DIRTY=(); OWNER=(); HEADS=(); ANC=(); KIDS=(); INPOOL=(); STATE=()
declare -A IDX=()
while IFS=$'\t' read -r rel url branch dirty owner head _; do
  [ -n "${rel:-}" ] || continue
  [ -z "${IDX[$rel]+x}" ] || continue
  REL[N]="$rel"; URL[N]="${url:--}"; BRANCH[N]="${branch:--}"
  DIRTY[N]="${dirty:-}"; OWNER[N]="${owner:--}"; HEADS[N]="${head:--}"
  IDX[$rel]=$N
  N=$((N + 1))
done <"$MANIFEST"

for ((n = 0; n < N; n++)); do
  # Dono que não está no manifesto, ou que é ele mesmo um worktree, não serve
  # de dono: a entrada volta a ser um clone comum.
  o="${OWNER[n]}"
  if [ "$o" != - ]; then
    if [ -z "${IDX[$o]+x}" ] || [ "$o" = "${REL[n]}" ] || [ "${OWNER[${IDX[$o]}]}" != - ]; then
      OWNER[n]=-
    fi
  fi
  # Entrada dentro de outra entrada (um repo clonado dentro de outro) depende
  # do de fora: criada antes, deixaria o caminho do de fora não vazio e o clone
  # dele falharia para sempre.
  ANC[n]=-
  p="${REL[n]}"
  while [[ "$p" == */* ]]; do
    p="${p%/*}"
    [ -n "${IDX[$p]+x}" ] && { ANC[n]="${IDX[$p]}"; break; }
  done
done

# Resultado de uma entrada: estado, tipo, motivo e a nota de branch, um por linha.
put() { printf '%s\n' "${@:2}" >"$TMP/res.$1"; }
res_st() {
  local st=""
  [ -f "$TMP/res.$1" ] && IFS= read -r st <"$TMP/res.$1"
  printf '%s' "$st"
}

# Um remote com credencial embutida não pode ir parar no log.
redact() { sed -E 's#(://)[^/@[:space:]]+@#\1***@#g'; }

empty_dir() { [ -d "$1" ] && [ ! -L "$1" ] && [ -z "$(ls -A -- "$1" 2>/dev/null)" ]; }

# Existir um .git não basta: um .git que o git não abre é resto de execução
# interrompida. O cdup vazio garante que o repo é o do próprio caminho, e não um
# de fora que o git achou subindo os diretórios.
is_repo() {
  local up
  [ -e "$1/.git" ] && up="$(git -C "$1" rev-parse --show-cdup 2>/dev/null)" && [ -z "$up" ]
}

# O commit está neste repo? Sem rede: num clone blobless a pergunta dispararia
# um fetch.
has_commit() {
  [[ "$2" =~ ^[0-9a-f]{40,64}$ ]] \
    && GIT_NO_LAZY_FETCH=1 git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null
}

# Estado de uma entrada no disco: absent, ready, pending-clone ou pending-wt. O
# tipo do pendente sai do que está no disco, não do manifesto.
probe() {
  local dest="$HOME/${REL[$1]}" out gd
  if [ ! -e "$dest/.git" ] \
     || ! out="$(git -C "$dest" rev-parse --show-cdup --absolute-git-dir 2>/dev/null)" \
     || [ -n "${out%%$'\n'*}" ]; then
    echo absent
    return
  fi
  gd="${out#*$'\n'}"
  if [ -f "$gd/commondir" ]; then
    [ "$(cat "$gd/locked" 2>/dev/null)" = "$MARK_LOCK" ] && { echo pending-wt; return; }
  elif [ "$(git -C "$dest" config --local --type=bool --get "$MARK_KEY" 2>/dev/null)" = true ]; then
    echo pending-clone
    return
  fi
  echo ready
}

RE_AUTH='permission denied \(|authentication failed|could not read (username|password)|terminal prompts disabled|invalid username|host key verification failed'
RE_DEAD='repository not found|repository .* not found|does not appear to be a git repository'
RE_NET='could not resolve host|timed out|unreachable|connection refused|connection reset|temporary failure'
RE_GH_HTTPS='^https://([^/@]*@)?github\.com/'

# Classifica o stderr do git. A ordem importa: sem credencial o GitHub responde
# "não encontrado" tanto para repo morto quanto para repo privado, então
# autenticação é testada antes.
fail_clone() {
  local n="$1" err="$TMP/err.$1" kind reason
  if grep -qiE "$RE_AUTH" "$err" 2>/dev/null; then
    kind=auth; reason="autenticação recusada pelo remote"
  elif grep -qiE "$RE_DEAD" "$err" 2>/dev/null; then
    # Com credencial, o GitHub dá o mesmo 404 para repo que não existe e para
    # repo privado que a conta ativa do gh não enxerga. Daqui não dá para saber
    # qual dos dois; o resumo decide o tom olhando os vizinhos.
    if [[ "${URL[n]}" =~ $RE_GH_HTTPS ]]; then
      kind=gh404; reason="o GitHub respondeu 'não encontrado': ou o repositório não existe mais nesse endereço, ou a conta ativa do gh não enxerga ele"
    else
      kind=dead; reason="remote morto: o repositório não existe mais nesse endereço, ou esta conta perdeu o acesso"
    fi
  elif grep -qiE "$RE_NET" "$err" 2>/dev/null; then
    kind=net; reason="rede: não consegui chegar ao servidor"
  else
    kind=other; reason="git clone falhou"
  fi
  put "$n" fail "$kind" "$reason"
  say "  ! ${REL[n]}: $reason"
}

# A linha do git que explica a falha, para o resumo.
git_line() {
  local err="$TMP/err.$1" line
  [ -s "$err" ] || return 0
  line="$(grep -m1 -iE "$RE_AUTH|$RE_DEAD|$RE_NET" "$err")" \
    || line="$(grep -m1 -E '^(fatal|error):' "$err")" \
    || line="$(grep -v '^[[:space:]]*$' "$err" | tail -n 1)"
  printf '%s' "$line" | redact
}

# O download deu certo e o checkout não: categoria própria. Não é "nada foi
# clonado" (o repo está no disco) nem "já existia" (faltam os arquivos).
partial() {
  put "$1" partial "$2" "checkout incompleto"
  say "  ! ${REL[$1]}: está no disco, mas o checkout não terminou"
}

# Segunda metade de um clone, e a única quando a execução anterior parou no
# meio: checkout, e só então a marca sai. $2 é clone ou resumed.
finish_clone() {
  local n="$1" how="$2" note="$3" t0="$4"
  local rel="${REL[$1]}" dest="$HOME/${REL[$1]}" branch="${BRANCH[$1]}" head="${HEADS[$1]}"
  local err="$TMP/err.$1" off="" cur mk=() ref="" g
  g=(git -C "$dest")
  # Quem põe os arquivos no disco é o "reset --hard", que só grava o índice
  # depois do último arquivo e não grava nada quando falha. O "git checkout -f"
  # gravava o índice e saía com erro faltando arquivos, e gravava antes de mover
  # o HEAD; por isso ele não é mais usado aqui. Com essa ordem, índice no lugar
  # é um reset que terminou (ou um comando de outra pessoa): forçar de novo
  # passaria por cima do que alguém tenha editado ali desde então. Sem índice
  # essa proteção não existe, e o reset desfaz o que estiver na árvore: é por
  # isso que o restore-wip não aplica nada na entrada marcada.
  if [ ! -e "$dest/.git/index" ]; then
    # Primeiro o HEAD, só com refs. Interrompido em qualquer ponto daqui, nada
    # foi escrito na árvore nem no índice, e a próxima execução repete tudo.
    if [ "$branch" != - ] && "${g[@]}" show-ref --verify --quiet "refs/heads/$branch"; then
      ref="refs/heads/$branch"
    elif [ "$branch" != - ] && "${g[@]}" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
      mk=(branch --quiet --track "$branch" "origin/$branch"); ref="refs/heads/$branch"
    # Branch que nunca foi enviada, mas cujo commit veio por outra: volta
    # exatamente onde estava. Sem o commit, quem a traz é o restore-wip.
    elif [ "$branch" != - ] && has_commit "$dest" "$head"; then
      mk=(branch --quiet "$branch" "$head"); ref="refs/heads/$branch"
      note+="branch $branch recriada em ${head:0:8}, "
    elif [ "$branch" = - ] && has_commit "$dest" "$head"; then
      mk=(update-ref --no-deref HEAD "$head")
    fi
    # HEAD sem commit: remote vazio, não há o que pôr no disco.
    if ! { { [ ${#mk[@]} -eq 0 ] || "${g[@]}" "${mk[@]}" >/dev/null 2>"$err"; } \
           && { [ -z "$ref" ] || "${g[@]}" symbolic-ref HEAD "$ref" 2>"$err"; } \
           && { ! "${g[@]}" rev-parse -q --verify 'HEAD^{commit}' >/dev/null 2>&1 \
                || "${g[@]}" reset --quiet --hard --no-recurse-submodules >/dev/null 2>"$err"; }; }; then
      partial "$n" clone
      return
    fi
  fi
  if ! "${g[@]}" config --unset "$MARK_KEY" 2>"$err"; then
    partial "$n" clone
    return
  fi
  if [ "$branch" != - ]; then
    cur="$("${g[@]}" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
    [ "$cur" = "$branch" ] || off="a branch $branch não está no remote; ficou em ${cur:-HEAD destacado}"
  fi
  put "$n" "$how" "" "" "$off"
  [ -z "$off" ] || note+="$off, "
  say "  + $rel (${note}$((SECONDS - t0))s)"
}

clone_repo() {
  local n="$1" rel="${REL[$1]}" dest="$HOME/${REL[$1]}" t0=$SECONDS note=""
  local args=(--quiet --no-checkout -c "$MARK_KEY=true")
  case "$rel" in
    references/*|*/references/*)
      [ "$REF_MODE" = blobless ] && { args+=(--filter=blob:none); note="blobless, "; } ;;
  esac
  mkdir -p "$(dirname "$dest")"
  if git clone "${args[@]}" -- "${URL[n]}" "$dest" 2>"$TMP/err.$n"; then
    finish_clone "$n" clone "$note" "$t0"
  else
    fail_clone "$n"
  fi
}

resume_clone() {
  local n="$1" dest="$HOME/${REL[$1]}"
  # Nenhuma ref quer dizer que nem o download terminou (kill -9, energia): não
  # há o que retomar. A marca prova que o diretório é deste script e nunca teve
  # arquivo de ninguém; mesmo assim só é refeito se dentro dele só houver o .git.
  if [ -z "$(git -C "$dest" for-each-ref --count=1 2>/dev/null)" ]; then
    if [ -d "$dest/.git" ] && [ ! -L "$dest/.git" ] && [ "$(ls -A -- "$dest" 2>/dev/null)" = .git ]; then
      rm -rf -- "$dest/.git"
      clone_repo "$n"
    else
      echo "error: o download não chegou ao fim e o diretório tem outros arquivos; não apaguei nada" >"$TMP/err.$n"
      partial "$n" clone
    fi
    return
  fi
  # Lock de um checkout que morreu sem poder limpar; o dono dele não existe mais.
  [ -e "$dest/.git/index" ] || rm -f -- "$dest/.git/index.lock"
  finish_clone "$n" resumed "checkout retomado, " "$SECONDS"
}

# Quem está com a branch $2 no repo $1 (caminho do worktree), ou nada.
branch_holder() {
  git -C "$1" worktree list --porcelain 2>/dev/null \
    | awk -v b="branch refs/heads/$2" '/^worktree /{w=substr($0,10)} $0==b{print w; exit}'
}

# Registro que o repo $1 guarda para o caminho $2, numa linha: o commit quando o
# HEAD dele é destacado (ou -), tab, o motivo da tranca (ou -). Falha quando não
# há registro.
wt_record() {
  git -C "$1" worktree list --porcelain 2>/dev/null \
    | awk -v w="worktree $(realpath -m -- "$2")" '
        /^worktree /{hit = ($0 == w); if (hit) found = 1; next}
        hit && /^HEAD /{sha = $2}
        hit && $0 == "detached"{det = 1}
        hit && /^locked/{locked = 1; why = substr($0, 8)}
        END{if (!found) exit 1; printf "%s\t%s\n", (det ? sha : "-"), (locked ? why : "-")}'
}

# O registro que o repo $1 guarda para o caminho $2 tem, no index dele, mudança
# preparada (git add) que o HEAD dele não tem? Registro sem index não tem.
wt_staged() {
  local common f p want
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  want="$(realpath -m -- "$2/.git")"
  for f in "$common"/worktrees/*/gitdir; do
    p="$(cat "$f" 2>/dev/null)" || continue
    [[ "$p" == /* ]] || p="${f%/gitdir}/$p"
    [ "$(realpath -m -- "$p")" = "$want" ] || continue
    [ -e "${f%/gitdir}/index" ] || return 1
    ! GIT_DIR="${f%/gitdir}" git diff-index --cached --quiet HEAD -- 2>/dev/null
    return
  done
  return 1
}

# Segunda metade de um worktree: checkout, e só então o destrancamento.
finish_worktree() {
  local n="$1" how="$2" note="$3" t0="$4" off="$5"
  local rel="${REL[$1]}" dest="$HOME/${REL[$1]}" branch="${BRANCH[$1]}" err="$TMP/err.$1" gd cur
  gd="$(git -C "$dest" rev-parse --absolute-git-dir 2>"$err")" || { partial "$n" worktree; return; }
  # Mesma regra do clone: com índice, o checkout já tinha terminado.
  if [ ! -e "$gd/index" ]; then
    rm -f -- "$gd/index.lock"
    # O mesmo comando que o "git worktree add" roda por dentro, só que como
    # filho direto: interrompido aqui, o registro e a tranca ficam inteiros.
    if ! git -C "$dest" reset --quiet --hard --no-recurse-submodules >/dev/null 2>"$err"; then
      partial "$n" worktree
      return
    fi
  fi
  if ! git -C "$dest" worktree unlock "$dest" 2>"$err"; then
    partial "$n" worktree
    return
  fi
  # Confere em vez de supor que a branch pedida foi a selecionada.
  if [ "$branch" != - ] && [ -z "$off" ]; then
    cur="$(git -C "$dest" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
    [ "$cur" = "$branch" ] || off="HEAD destacado: não deu para selecionar $branch"
  fi
  put "$n" "$how" "" "" "$off"
  [ -z "$off" ] || note+="$off, "
  say "  + $rel (${note}$((SECONDS - t0))s)"
}

# Mesmo gesto do restore-wip: o worktree ligado sai do dono, sem rede, e os
# objetos continuam compartilhados como na máquina de origem.
add_worktree() {
  local n="$1" rel="${REL[$1]}" branch="${BRANCH[$1]}" owner="${OWNER[$1]}" head="${HEADS[$1]}"
  local dest="$HOME/${REL[$1]}" odir="$HOME/${OWNER[$1]}" err="$TMP/err.$1" t0=$SECONDS
  local note="worktree de ${OWNER[$1]}, " off="" holder og add sel rec dsha lock why="git worktree add falhou"
  if ! is_repo "$odir"; then
    case "$(res_st "${IDX[$owner]}")" in
      noremote) put "$n" noremote ;;
      deferred) put "$n" deferred "$owner" ;;
      *)
        put "$n" fail owner "é worktree de $owner, que não voltou"
        say "  ! $rel: é worktree de $owner, que não voltou"
        ;;
    esac
    return
  fi
  og=(git -C "$odir")
  add=(worktree add --quiet --no-checkout --lock --reason "$MARK_LOCK")
  mkdir -p "$(dirname "$dest")"
  # O dono ainda tem registro para este caminho e a pasta não existe ou está
  # vazia (apagada à mão, ou um "worktree add" morto no meio): enquanto ele
  # ficar, o add recusa em toda execução. Sai só este registro. Um "worktree
  # prune" do dono levaria junto os de outros worktrees ocos, e com eles o que
  # segura os commits destacados de lá.
  if rec="$(wt_record "$odir" "$dest")"; then
    IFS=$'\t' read -r dsha lock <<<"$rec"
    if [ "$lock" = "$MARK_LOCK" ]; then
      # Tranca deste script: o checkout nunca terminou ali, não há commit de
      # ninguém para segurar.
      "${og[@]}" worktree unlock "$dest" 2>/dev/null && lock=-
      dsha=-
    fi
    # Tranca de outra origem ninguém tira; o add falha e o resumo mostra o
    # recado do git. Sem tranca, o registro também fica quando o HEAD dele é um
    # commit que nenhuma ref alcança, ou quando o index dele guarda mudança
    # preparada: o remédio que o git sugere perderia os dois.
    if [ "$lock" = - ]; then
      if [ "$dsha" != - ] && [ -z "$("${og[@]}" for-each-ref --count=1 --contains "$dsha" 2>/dev/null)" ]; then
        why+=": o registro antigo deste caminho segura o commit ${dsha:0:8}, que nenhuma branch ou tag alcança; não apaguei o registro"
      elif wt_staged "$odir" "$dest"; then
        why+=": o index do registro antigo deste caminho guarda mudanças preparadas (git add) que não estão em commit nenhum; não apaguei o registro"
      else
        rmdir -- "$dest" 2>/dev/null
        "${og[@]}" worktree remove "$dest" >/dev/null 2>&1
      fi
    fi
  fi
  if [ "$branch" = - ]; then
    # Destacado na origem: no mesmo commit quando ele veio no clone do dono.
    sel=(--detach "$dest")
    ! has_commit "$odir" "$head" || sel+=("$head")
  elif "${og[@]}" show-ref --verify --quiet "refs/heads/$branch"; then
    holder="$(branch_holder "$odir" "$branch")"
    if [ -z "$holder" ]; then
      sel=("$dest" "$branch")
    else
      # O git não deixa dois worktrees na mesma branch. Fica destacado, no
      # commit de antes quando dá, e o resumo diz quem está com ela.
      sel=(--detach "$dest")
      if has_commit "$odir" "$head"; then sel+=("$head"); else sel+=("refs/heads/$branch"); fi
      if [ "$holder" -ef "$odir" ]; then
        off="HEAD destacado: a branch $branch está em uso pelo próprio dono ($owner)"
      else
        off="HEAD destacado: a branch $branch está em uso por outro worktree (${holder#"$HOME"/})"
      fi
    fi
  elif "${og[@]}" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
    sel=(--track -b "$branch" "$dest" "origin/$branch")
  # Branch livre que não existe no remote. Com o commit dela no clone do dono,
  # é recriada exatamente ali. Sem ele os commits só existem no bundle do
  # restore-wip, e criá-la em outro ponto faria o restore-wip ver divergência
  # e não importar a branch arquivada.
  elif has_commit "$odir" "$head"; then
    sel=(-b "$branch" "$dest" "$head")
    note+="branch $branch recriada em ${head:0:8}, "
  else
    sel=(--detach "$dest")
    off="HEAD destacado: a branch $branch não está no remote"
    # Manifesto antigo não traz o commit: aí não dá para dizer mais que isso.
    [ "$head" = - ] || off+=", e o commit dela não veio no clone do dono"
  fi
  if ! "${og[@]}" "${add[@]}" "${sel[@]}" >/dev/null 2>"$err"; then
    # A escolha acima não passou (um nome que o git recusa, por exemplo).
    # Destacado ainda é melhor que ausente.
    if [ "${sel[0]}" != --detach ] && "${og[@]}" "${add[@]}" --detach "$dest" >/dev/null 2>"$err"; then
      off="HEAD destacado: não deu para selecionar $branch"
    else
      put "$n" fail worktree "$why"
      say "  ! $rel: $why"
      return
    fi
  fi
  finish_worktree "$n" worktree "$note" "$t0" "$off"
}

process() {
  local n="$1" dest="$HOME/${REL[$1]}" a="${ANC[$1]}" reason
  case "${STATE[n]}" in
    ready) put "$n" skip; return ;;
    pending-clone) resume_clone "$n"; return ;;
    pending-wt) finish_worktree "$n" resumed "checkout retomado, " "$SECONDS" ""; return ;;
  esac
  if [ "${OWNER[n]}" = - ] && [ "${URL[n]}" = - ]; then
    put "$n" noremote
    return
  fi
  if [ "$a" != - ] && ! is_repo "$HOME/${REL[a]}"; then
    # O de fora não ter voltado só é falha quando ele devia ter voltado aqui.
    # Repo sem remote é recriado depois, pelo restore-wip.
    case "$(res_st "$a")" in
      noremote|deferred)
        put "$n" deferred "${REL[a]}"
        return
        ;;
    esac
    reason="fica dentro de ${REL[a]}, que não voltou"
    put "$n" fail dep "$reason"
    say "  ! ${REL[n]}: $reason"
    return
  fi
  # Só um arquivo .git que não aponta para lugar nenhum: casca de um "git
  # worktree add" que morreu no meio. Não há conteúdo de ninguém para preservar.
  if [ -f "$dest/.git" ] && [ ! -L "$dest/.git" ] && [ "$(ls -A -- "$dest" 2>/dev/null)" = .git ]; then
    rm -f -- "$dest/.git"
  fi
  # Qualquer coisa que já esteja no caminho e não seja um diretório vazio é de
  # alguém: nem clone nem worktree passam por cima.
  if { [ -e "$dest" ] || [ -L "$dest" ]; } && ! empty_dir "$dest"; then
    reason="o caminho já existe e não é um repo git; não toquei nele"
    put "$n" fail path "$reason"
    say "  ! ${REL[n]}: $reason"
    return
  fi
  if [ "${OWNER[n]}" != - ]; then add_worktree "$n"; else clone_repo "$n"; fi
}

# Um job é um repo independente seguido dos worktrees dele, em série: dois
# "git worktree add" ao mesmo tempo no mesmo dono disputam o lock do config.
for ((n = 0; n < N; n++)); do
  o="${OWNER[n]}"
  if [ "$o" = - ]; then
    [ "${ANC[n]}" != - ] || INPOOL[n]=root
  else
    oi="${IDX[$o]}"
    if [ "${ANC[oi]}" = - ] && { [ "${ANC[n]}" = - ] || [ "${ANC[n]}" = "$oi" ]; }; then
      INPOOL[n]=kid
      KIDS[oi]="${KIDS[oi]:-} $n"
    fi
  fi
done

T_CLONE=0; T_WT=0; T_HAVE=0; T_PENDING=0; T_NOREMOTE=0
for ((n = 0; n < N; n++)); do
  STATE[n]="$(probe "$n")"
  case "${STATE[n]}" in
    ready) T_HAVE=$((T_HAVE + 1)) ;;
    pending-*) T_PENDING=$((T_PENDING + 1)) ;;
    *)
      if [ "${OWNER[n]}" != - ]; then T_WT=$((T_WT + 1))
      elif [ "${URL[n]}" = - ]; then T_NOREMOTE=$((T_NOREMOTE + 1))
      else T_CLONE=$((T_CLONE + 1))
      fi
      ;;
  esac
done
say "$N entradas: $T_CLONE a clonar (até $JOBS ao mesmo tempo), $T_WT worktrees a pendurar no dono, $T_HAVE já no disco, $T_NOREMOTE sem remote."
[ "$T_PENDING" -eq 0 ] \
  || say "$T_PENDING com o checkout pela metade de uma execução interrompida: retomo daqui, sem baixar de novo."

group_has_work() {
  local k
  for k in "$1" ${KIDS[$1]:-}; do
    [ "${STATE[k]}" = ready ] || return 0
  done
  return 1
}
run_group() {
  local k
  for k in "$1" ${KIDS[$1]:-}; do process "$k"; done
}

running=0
for ((n = 0; n < N; n++)); do
  [ "${INPOOL[n]:-}" = root ] || continue
  if group_has_work "$n"; then
    if [ "$running" -ge "$JOBS" ]; then
      wait -n
      running=$((running - 1))
    fi
    spawn run_group "$n"
    running=$((running + 1))
  else
    run_group "$n"
  fi
done
wait

# O que sobrou depende de outra entrada (está dentro dela, ou é worktree de um
# dono que está dentro de outra). São poucas: em série, cada uma depois de quem
# ela depende. Ainda assim como job, para o trap não esperar o git terminar.
PENDING=()
for ((n = 0; n < N; n++)); do [ -n "${INPOOL[n]:-}" ] || PENDING+=("$n"); done
while [ ${#PENDING[@]} -gt 0 ]; do
  declare -A WAITING=()
  for n in "${PENDING[@]}"; do WAITING[$n]=1; done
  NEXT=()
  for n in "${PENDING[@]}"; do
    a="${ANC[n]}"; o="${OWNER[n]}"
    [ "$o" = - ] || o="${IDX[$o]}"
    if { [ "$a" != - ] && [ -n "${WAITING[$a]+x}" ]; } || { [ "$o" != - ] && [ -n "${WAITING[$o]+x}" ]; }; then
      NEXT+=("$n")
    else
      if [ "${STATE[n]}" = ready ]; then
        process "$n"
      else
        spawn process "$n"
        wait "$!"
      fi
      unset "WAITING[$n]"
    fi
  done
  # Dependência circular só num manifesto editado à mão; o resumo acusa.
  [ ${#NEXT[@]} -lt ${#PENDING[@]} ] || break
  PENDING=("${NEXT[@]}")
done

C_CLONE=0; C_WT=0; C_SKIP=0; C_RESUMED=0
NOREMOTE=(); DEFERRED=(); DIRTY_BACK=(); OFFBRANCH=(); PARTIAL=(); FAILED=()
declare -A SEEN_KIND=() ORG_OK=()
KIND=(); REASON=(); OFF=()
for ((n = 0; n < N; n++)); do
  st=""; kind=""; reason=""; off=""
  if [ -f "$TMP/res.$n" ]; then
    { IFS= read -r st; IFS= read -r kind; IFS= read -r reason; IFS= read -r off; } <"$TMP/res.$n"
  fi
  case "$st" in
    skip) C_SKIP=$((C_SKIP + 1)) ;;
    noremote) NOREMOTE+=("${REL[n]}") ;;
    deferred) DEFERRED+=("$n"); KIND[n]="$kind" ;;
    clone|worktree|resumed)
      case "$st" in
        clone) C_CLONE=$((C_CLONE + 1)) ;;
        worktree) C_WT=$((C_WT + 1)) ;;
        resumed) C_RESUMED=$((C_RESUMED + 1)) ;;
      esac
      [ "${DIRTY[n]}" = dirty ] && DIRTY_BACK+=("${REL[n]}")
      [ -z "$off" ] || { OFFBRANCH+=("$n"); OFF[n]="$off"; }
      # Clone que passou agora é indício de que a conta ativa enxerga essa
      # organização. Não é prova: repo público clona com qualquer conta.
      if [ "$st" = clone ] && [[ "${URL[n]}" =~ $RE_GH_HTTPS ]]; then
        org="${URL[n]#*github.com/}"; org="${org%%/*}"
        ORG_OK[$org]=$((${ORG_OK[$org]:-0} + 1))
      fi
      ;;
    partial) PARTIAL+=("$n") ;;
    *)
      [ "$st" = fail ] || { kind=other; reason="não chegou a ser processado"; }
      FAILED+=("$n"); KIND[n]="$kind"; REASON[n]="$reason"
      ;;
  esac
done

# Um 404 do GitHub por https só é tratado como remote morto quando vários repos
# da mesma organização clonaram nesta rodada, com a mesma conta. É indício, não
# prova: os vizinhos podem ser públicos, e logo depois de um restore a conta
# ativa do gh ser a errada é causa comum. Por isso a dica do gh auth sai também
# para os reclassificados; só com a de "siga sem ele", ficaria para trás um
# repo privado que um gh auth switch traz.
for n in ${FAILED[@]+"${FAILED[@]}"}; do
  if [ "${KIND[n]}" = gh404 ]; then
    SEEN_KIND[gh404]=1
    org="${URL[n]#*github.com/}"; org="${org%%/*}"
    if [ "${ORG_OK[$org]:-0}" -ge 3 ]; then
      KIND[n]=dead
      REASON[n]="provável remote morto: o GitHub respondeu 'não encontrado' e ${ORG_OK[$org]} repos de $org clonaram agora (se eles forem públicos, isso não prova que a conta ativa enxerga os privados)"
    fi
  fi
  SEEN_KIND[${KIND[n]:-other}]=1
done

summary="Resumo: $C_CLONE clonados | $C_WT worktrees pendurados no dono | $C_SKIP já existiam | ${#NOREMOTE[@]} sem remote | ${#FAILED[@]} falharam"
[ "$C_RESUMED" -eq 0 ] || summary+=" | $C_RESUMED com checkout retomado"
[ ${#PARTIAL[@]} -eq 0 ] || summary+=" | ${#PARTIAL[@]} com checkout incompleto"
[ ${#DEFERRED[@]} -eq 0 ] || summary+=" | ${#DEFERRED[@]} adiados"
say "$summary"

# No primeiro format-day cada repo sujo saía como "NÃO voltou", e isso leu como
# perda de dados. O clone deu certo; o que falta é o passo seguinte.
if [ ${#DIRTY_BACK[@]} -gt 0 ]; then
  say "Clone ok, e o trabalho não commitado volta no passo restore-wip (${#DIRTY_BACK[@]}):"
  printf '  ~ %s\n' "${DIRTY_BACK[@]}"
fi
if [ ${#NOREMOTE[@]} -gt 0 ]; then
  say "Sem remote, não há de onde clonar; quem recria é o restore-wip, pelo bundle (${#NOREMOTE[@]}):"
  printf '  ~ %s\n' "${NOREMOTE[@]}"
fi
if [ ${#DEFERRED[@]} -gt 0 ]; then
  say "Adiados, sem contar como falha: dependem de um repo sem remote, que só volta no restore-wip."
  say "Rode o restore-repos de novo depois dele (${#DEFERRED[@]}):"
  for n in "${DEFERRED[@]}"; do printf '  ~ %s (depende de %s)\n' "${REL[n]}" "${KIND[n]}"; done
fi
# O restore-wip só visita repo que tem trabalho arquivado. Um worktree limpo que
# ficou destacado aqui continua assim, então a lista precisa estar no resumo e
# não só na linha que já rolou para cima.
if [ ${#OFFBRANCH[@]} -gt 0 ]; then
  say "Voltaram fora da branch do manifesto (${#OFFBRANCH[@]}). O restore-wip recoloca os que têm"
  say "trabalho arquivado; os outros ficam assim até alguém trocar a branch à mão:"
  for n in "${OFFBRANCH[@]}"; do printf '  ~ %s\n      %s\n' "${REL[n]}" "${OFF[n]}"; done
fi

if [ ${#PARTIAL[@]} -gt 0 ]; then
  say "CHECKOUT INCOMPLETO (${#PARTIAL[@]}): o repositório está no disco, mas os arquivos não estão"
  say "todos lá. Rodar de novo retoma daqui, sem baixar o que já veio:"
  for n in "${PARTIAL[@]}"; do
    wip=""
    [ "${DIRTY[n]}" = dirty ] && wip=" (tinha trabalho não commitado)"
    printf '  ! %s%s\n' "${REL[n]}" "$wip"
    line="$(git_line "$n")"
    [ -z "$line" ] || printf '      git:    %s\n' "$line"
  done
fi

if [ ${#FAILED[@]} -eq 0 ] && [ ${#PARTIAL[@]} -eq 0 ]; then
  say "As conversas do Claude Code religam sozinhas: mesmo caminho, mesmo histórico."
  exit 0
fi

if [ ${#FAILED[@]} -gt 0 ]; then
  say "FALHARAM (${#FAILED[@]}); nada foi clonado nestes caminhos:"
  for n in "${FAILED[@]}"; do
    wip=""
    [ "${DIRTY[n]}" = dirty ] && wip=" (tinha trabalho não commitado)"
    printf '  ! %s%s\n      motivo: %s\n' "${REL[n]}" "$wip" "${REASON[n]}"
    # O remote só explica alguma coisa quando foi o clone que falhou.
    case "${KIND[n]}" in
      auth|dead|gh404|net|other) [ "${URL[n]}" = - ] || printf '      remote: %s\n' "$(printf '%s' "${URL[n]}" | redact)" ;;
    esac
    if [ "${KIND[n]}" = worktree ]; then
      # Inteiro: no recado do "worktree add" o remédio vem na segunda linha.
      [ ! -s "$TMP/err.$n" ] || redact <"$TMP/err.$n" | sed 's/^/      git:    /'
    else
      line="$(git_line "$n")"
      [ -z "$line" ] || printf '      git:    %s\n' "$line"
    fi
  done
fi
if [ -n "${SEEN_KIND[gh404]+x}" ]; then
  say "GitHub por https: 'não encontrado' também é a resposta para repo privado que a conta"
  say "ativa do gh não enxerga. Antes de dar o repo por morto, confira com 'gh auth status';"
  say "se a conta ativa for a errada, 'gh auth switch' e rode de novo."
fi
if [ -n "${SEEN_KIND[dead]+x}" ]; then
  say "Remote morto não se resolve rodando de novo: traga o repo de um backup, ou"
  say "siga sem ele com EZOMAR_ALLOW_REPO_FAILURES=true no format-day."
fi
if [ -n "${SEEN_KIND[auth]+x}" ]; then
  say "Autenticação: configure a chave SSH (ou o login do gh, para https) e rode de novo."
fi
say "Rodar de novo é seguro: o que já existe é pulado."
exit 1
