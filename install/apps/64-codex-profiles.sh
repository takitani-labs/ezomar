#!/usr/bin/env bash
set -euo pipefail

# O Codex CLI guarda autenticação dentro de CODEX_HOME. Sem separar esse home,
# trocar `--profile` muda apenas configurações e mantém uma única conta. Este
# módulo migra o home antigo e cria homes por conta, compartilhando config,
# hooks, plugins e memórias por symlink para evitar deriva entre os perfis.
#
# O snippet zsh já vem do chezmoi e não é escrito aqui.

PROFILES="${EZOMAR_CODEX_PROFILES:-personal exato}"
# A conta que o ~/.codex aponta, ou seja, a do `codex` sem sufixo. É a Exato,
# como no Kimi (kimi Exato, kimip pessoal); a pessoal abre com `codexp`.
DEFAULT_PROFILE="${EZOMAR_CODEX_DEFAULT:-exato}"
# A conta dona do ~/.codex antigo, de antes de existirem perfis: o login daquele
# diretório era o pessoal. É para lá que ele migra, e os arquivos dele semeiam o
# shared/. Não acompanha o DEFAULT_PROFILE: migrar o ~/.codex antigo para a
# Exato poria o login pessoal na pasta da Exato.
LEGACY_PROFILE="${EZOMAR_CODEX_LEGACY_PROFILE:-personal}"
ROOT="$HOME/.codex-profiles"
SHARED="$ROOT/shared"
SHARED_ITEMS=(config.toml hooks.json plugins memories)
SNIPPET="$HOME/.config/zsh/codex-profiles.zsh"

# O legado só precisa existir quando há um ~/.codex de verdade para migrar; uma
# máquina com uma conta só (EZOMAR_CODEX_PROFILES=personal e
# EZOMAR_CODEX_DEFAULT=personal) continua valendo.
required_profiles=("$DEFAULT_PROFILE")
if [ -d "$HOME/.codex" ] && [ ! -L "$HOME/.codex" ]; then
  required_profiles+=("$LEGACY_PROFILE")
fi
for wanted in "${required_profiles[@]}"; do
  profile_is_listed=false
  for profile in $PROFILES; do
    if [ "$profile" = "$wanted" ]; then
      profile_is_listed=true
      break
    fi
  done
  if [ "$profile_is_listed" != true ]; then
    echo "[ezomar][codex-profiles] Perfil '$wanted' não está em: $PROFILES" >&2
    exit 1
  fi
done

# Reparo, antes de qualquer coisa: um .json compartilhado de zero byte NÃO é JSON
# válido, e quem for lê-lo morre em "EOF while parsing a value at line 1 column
# 0". Foi assim que o `herdr integration install codex` do módulo 67 falhou. Vem
# antes do already_configured de propósito: aquele teste só olha se os symlinks
# apontam para o lugar certo, então uma máquina com o arquivo quebrado sairia
# cedo por "já configurado" e ficaria quebrada para sempre.
for item in "${SHARED_ITEMS[@]}"; do
  case "$item" in
    *.json)
      if [ -f "$SHARED/$item" ] && [ ! -s "$SHARED/$item" ]; then
        printf '{}\n' >"$SHARED/$item"
        echo "[ezomar][codex-profiles] $item estava vazio e não era JSON válido; semeado com {}."
      fi
      ;;
  esac
done

already_configured() {
  local profile item target
  [ -d "$SHARED" ] || return 1
  [ -L "$HOME/.codex" ] || return 1
  [ "$(readlink "$HOME/.codex")" = "$ROOT/$DEFAULT_PROFILE" ] || return 1
  for item in "${SHARED_ITEMS[@]}"; do
    [ -e "$SHARED/$item" ] || return 1
  done
  for profile in $PROFILES; do
    [ -d "$ROOT/$profile" ] || return 1
    for item in "${SHARED_ITEMS[@]}"; do
      target="$ROOT/$profile/$item"
      [ -L "$target" ] || return 1
      [ "$(readlink "$target")" = "$SHARED/$item" ] || return 1
    done
  done
  return 0
}

if already_configured; then
  echo "[ezomar][codex-profiles] Perfis $PROFILES já configurados; padrão $DEFAULT_PROFILE. Pulando."
  exit 0
fi

if pgrep -x codex >/dev/null 2>&1; then
  echo "[ezomar][codex-profiles] O Codex está rodando. Feche-o antes; este módulo move o home dele." >&2
  exit 1
fi

mkdir -p "$ROOT" "$SHARED"

# Sufixo de tudo que este módulo tira do caminho. Com data e hora, uma execução
# posterior nunca cai em cima do que a anterior guardou.
STAMP="$(date +%Y%m%d-%H%M%S)"

# Nome provisório das cópias da mescla: .<nome>$PART, ao lado do destino final.
PART=.ezomar-part

# Copia $1 para $2 por um nome provisório e só então renomeia. Uma cópia cortada
# no meio (disco cheio, Ctrl-C) deixa o provisório para trás, nunca um $2 pela
# metade que a próxima execução tomaria por pronto.
copy_whole() {
  local part="${2%/*}/.${2##*/}$PART"
  cp -a -- "$1" "$part"
  mv -T -- "$part" "$2"
}

# Remove sobras de cópia interrompida ($@). O cp -a devolve o modo de cada
# diretório assim que o termina, então a sobra pode ter diretório só de leitura
# que o rm não esvazia: sem o chmod, toda execução seguinte morreria aqui.
drop_stale() {
  local path
  local -a left=()
  for path in "$@"; do
    # Link na linha de comando o chmod seguiria para fora do perfil.
    [ -L "$path" ] || chmod -R u+rwX -- "$path" 2>/dev/null || true
    rm -rf -- "$path" || left+=("$path")
  done
  if [ "${#left[@]}" -gt 0 ]; then
    echo "[ezomar][codex-profiles] Não consegui remover a sobra de uma cópia interrompida. Remova à mão e rode de novo:" >&2
    printf '  %s\n' "${left[@]}" >&2
    exit 1
  fi
}

# $1 é um item compartilhado do perfil legado já ligado a shared/? É o único
# symlink de destino que a mescla atravessa: ali gravar em shared/ é a intenção.
is_shared_link() {
  local item
  for item in "${SHARED_ITEMS[@]}"; do
    if [ "$1" = "$ROOT/$LEGACY_PROFILE/$item" ] && [ -L "$1" ] &&
      [ "$(readlink "$1")" = "$SHARED/$item" ]; then
      return 0
    fi
  done
  return 1
}

# $1 é um banco SQLite? Só o cabeçalho diz: nome de arquivo não prova nada.
is_sqlite() {
  [ -f "$1" ] && cmp -s -n 16 -- "$1" <(printf 'SQLite format 3\0')
}

# Copia para $2 só o que falta nele. Do que já existe no destino, só é trocado
# o sidecar órfão de um banco SQLite que ainda falta lá (ver abaixo).
# Desce apenas em diretório que existe dos dois lados.
merge_missing() {
  local from=$1 to=$2 entry name side part
  local -a entries stale
  shopt -s nullglob dotglob
  entries=("$from"/*)
  stale=("$to"/.*"$PART")
  shopt -u nullglob dotglob
  # Sobra de uma cópia interrompida na execução anterior: é refeita do zero.
  if [ "${#stale[@]}" -gt 0 ]; then
    drop_stale "${stale[@]}"
  fi
  for entry in "${entries[@]}"; do
    name="${entry##*/}"
    case "$name" in
      .*"$PART")
        # Provisório que ficou na origem: lixo de cópia, não é dado do Codex.
        continue
        ;;
      *-wal|*-shm|*-journal)
        # WAL ou journal de SQLite ao lado de um banco que não é o dele corrompe
        # o banco. Por isso o sidecar só viaja junto do próprio banco (logo
        # abaixo) e nunca é copiado para perto de um banco que o destino já tinha.
        # Sem banco SQLite ao lado, o nome é só coincidência e o arquivo é dado
        # comum.
        if [ -f "$entry" ] && { is_sqlite "$from/${name%-*}" || is_sqlite "$to/${name%-*}"; }; then
          continue
        fi
        ;;
    esac
    if [ ! -e "$to/$name" ] && [ ! -L "$to/$name" ] && [ ! -L "$entry" ] && is_sqlite "$entry"; then
      # Banco SQLite, e só ele: ao lado de outro arquivo, <nome>-wal do destino
      # é dado de alguém e não se mexe. Sem o banco no destino, sidecar
      # que já está lá sobrou de uma execução cortada e pode ser de outra versão
      # do banco: WAL velho ao lado de banco novo o corrompe. Banco e sidecars
      # são copiados juntos para provisórios, os sidecars do destino são trocados
      # (ou removidos, se a origem não tem mais) e o banco entra por último: ele
      # no destino é o sinal de "pronto".
      for side in wal shm journal; do
        if [ -f "$entry-$side" ]; then
          cp -a -- "$entry-$side" "$to/.$name-$side$PART"
        fi
      done
      cp -a -- "$entry" "$to/.$name$PART"
      for side in wal shm journal; do
        part="$to/.$name-$side$PART"
        if [ -e "$part" ] || [ -L "$part" ]; then
          mv -fT -- "$part" "$to/$name-$side"
        else
          rm -f -- "$to/$name-$side"
        fi
      done
      mv -T -- "$to/.$name$PART" "$to/$name"
    elif [ ! -e "$to/$name" ] && [ ! -L "$to/$name" ]; then
      copy_whole "$entry" "$to/$name"
    elif [ -L "$to/$name" ] && ! is_shared_link "$to/$name"; then
      # Symlink do destino que não é o de um item compartilhado: quebrado, ou
      # apontando para fora do perfil (skill que mora num repo ou em
      # /usr/share). Gravar através dele poria arquivo onde o módulo não manda e,
      # com alvo só de leitura, falharia para sempre. Fica como está, com aviso.
      # O mesmo link dos dois lados (skills do Omarchy) não deixa nada de fora:
      # sem aviso.
      if [ ! -L "$entry" ] || [ "$(readlink "$entry")" != "$(readlink "$to/$name")" ]; then
        echo "[ezomar][codex-profiles] $to/$name é um symlink; não gravo através dele. O conteúdo de $entry fica só na cópia guardada."
      fi
    elif [ ! -e "$to/$name" ]; then
      # Item compartilhado com o link certo e o alvo ainda por criar: copiar
      # para o alvo faz o link resolver.
      drop_stale "$SHARED/.$name$PART"
      copy_whole "$entry" "$SHARED/$name"
    elif [ -d "$entry" ] && [ ! -L "$entry" ] && [ -d "$to/$name" ]; then
      merge_missing "$entry" "$to/$name"
    fi
  done
}

if [ -d "$HOME/.codex" ] && [ ! -L "$HOME/.codex" ]; then
  if [ ! -e "$ROOT/$LEGACY_PROFILE" ] && [ ! -L "$ROOT/$LEGACY_PROFILE" ]; then
    echo "[ezomar][codex-profiles] Migrando ~/.codex para $ROOT/$LEGACY_PROFILE..."
    mv "$HOME/.codex" "$ROOT/$LEGACY_PROFILE"
  elif [ -d "$ROOT/$LEGACY_PROFILE" ]; then
    # Máquina recém-instalada: o chezmoi já criou o perfil e o Codex CLI (ou
    # outro módulo) já criou um ~/.codex de verdade, com skills/, tmp/ e locks.
    # Os dois têm conteúdo, então mescla em vez de recusar. A cópia vem antes do
    # mv: se falhar no meio, o ~/.codex continua no lugar e a próxima execução
    # retoma. O original não é apagado, fica guardado ao lado.
    aside="$HOME/.codex.bak-ezomar-$STAMP"
    if [ -e "$aside" ] || [ -L "$aside" ]; then
      echo "[ezomar][codex-profiles] $aside já existe; rode de novo em um segundo." >&2
      exit 1
    fi
    echo "[ezomar][codex-profiles] ~/.codex é um diretório e $ROOT/$LEGACY_PROFILE já existe; mesclando sem sobrescrever..."
    merge_missing "$HOME/.codex" "$ROOT/$LEGACY_PROFILE"
    mv -- "$HOME/.codex" "$aside"
    echo "[ezomar][codex-profiles] ~/.codex original guardado em $aside (o que já existia no perfil foi mantido)."
  else
    echo "[ezomar][codex-profiles] $ROOT/$LEGACY_PROFILE existe e não é um diretório; não vou sobrescrever." >&2
    exit 1
  fi
fi

for item in "${SHARED_ITEMS[@]}"; do
  src="$ROOT/$LEGACY_PROFILE/$item"
  if [ -e "$src" ] && [ ! -L "$src" ]; then
    if [ -e "$SHARED/$item" ]; then
      backup="${src}.bak-ezomar-$STAMP"
      mv "$src" "$backup"
      ln -s "$SHARED/$item" "$src"
      echo "[ezomar][codex-profiles] $SHARED/$item mantido; conflito em $src movido para $backup e symlink recriado."
      continue
    fi
    mv "$src" "$SHARED/$item"
    echo "[ezomar][codex-profiles] Compartilhado: $item."
  fi
  # Semear o placeholder certo importa: um .json de zero byte NÃO é JSON válido, e
  # quem for lê-lo morre em "EOF while parsing a value at line 1 column 0". Foi
  # exatamente assim que o `herdr integration install codex` do módulo 67 falhou.
  # Um .toml vazio, ao contrário, é um documento TOML válido.
  #
  # O reparo também vale para arquivo que já existe: um .json vazio no disco veio
  # de uma execução anterior deste módulo e continua quebrado até alguém escrever
  # nele. Conserta em vez de deixar a máquina num estado que só falha depois.
  case "$item" in
    *.json)
      if [ ! -e "$SHARED/$item" ] || [ ! -s "$SHARED/$item" ]; then
        printf '{}\n' >"$SHARED/$item"
      fi
      ;;
    *.toml)
      [ -e "$SHARED/$item" ] || : >"$SHARED/$item"
      ;;
    *)
      [ -e "$SHARED/$item" ] || mkdir -p "$SHARED/$item"
      ;;
  esac
done

for profile in $PROFILES; do
  mkdir -p "$ROOT/$profile"
  for item in "${SHARED_ITEMS[@]}"; do
    target="$ROOT/$profile/$item"
    if [ -e "$target" ] && [ ! -L "$target" ]; then
      # Item de verdade num perfil que não é o legado (outro módulo escreveu ali
      # antes deste rodar): sai do caminho, não é apagado.
      mv -- "$target" "$target.bak-ezomar-$STAMP"
      echo "[ezomar][codex-profiles] $profile: $item próprio movido para $target.bak-ezomar-$STAMP; vale o compartilhado."
    elif [ -L "$target" ] && [ "$(readlink "$target")" != "$SHARED/$item" ]; then
      rm -- "$target"
    fi
    [ -L "$target" ] || ln -s "$SHARED/$item" "$target"
  done
  if [ -f "$ROOT/$profile/auth.json" ]; then
    echo "[ezomar][codex-profiles] $profile: autenticado."
  else
    echo "[ezomar][codex-profiles] $profile: ainda não autenticado."
  fi
done

if [ -L "$HOME/.codex" ] && [ "$(readlink "$HOME/.codex")" != "$ROOT/$DEFAULT_PROFILE" ]; then
  current="$(readlink "$HOME/.codex")"
  # Trocar o padrão para uma conta ainda sem login deixaria o `codex` sem
  # sufixo deslogado enquanto a outra conta funciona. Fica como está até o
  # login; a próxima execução troca.
  if [ ! -f "$ROOT/$DEFAULT_PROFILE/auth.json" ] && [ -f "$current/auth.json" ]; then
    echo "[ezomar][codex-profiles] ~/.codex continua em $current: $DEFAULT_PROFILE ainda não tem login (CODEX_HOME=$ROOT/$DEFAULT_PROFILE codex login, depois rode de novo)." >&2
  else
    rm -- "$HOME/.codex"
  fi
fi
if [ ! -e "$HOME/.codex" ]; then
  ln -s "$ROOT/$DEFAULT_PROFILE" "$HOME/.codex"
  echo "[ezomar][codex-profiles] ~/.codex aponta para $ROOT/$DEFAULT_PROFILE."
fi

if [ -f "$SNIPPET" ]; then
  echo "[ezomar][codex-profiles] Snippet zsh já restaurado pelo chezmoi."
else
  echo "[ezomar][codex-profiles] Aviso: $SNIPPET não foi encontrado; rode o módulo 30." >&2
fi

for profile in $PROFILES; do
  if [ ! -f "$ROOT/$profile/auth.json" ]; then
    echo "[ezomar][codex-profiles] Login pendente: CODEX_HOME=$ROOT/$profile codex login"
  fi
done
