#!/usr/bin/env bash
set -euo pipefail

# This is a checkpointed handrail, not an unattended installer. Browser and
# vault authentication remains under human control, while every transition is
# verified before it is written to the checkpoint file.
#
#   EZOMAR_AI_BACKUP=/mnt/nas/ezomar-ai-....tar.zst \
#   EZOMAR_WIP_BACKUP=/mnt/nas/ezomar-wip-....tar.zst \
#     bash backup/format-day.sh

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
STATE="${EZOMAR_FORMAT_STATE:-$HOME/.local/state/ezomar/format-day.done}"
AI_BACKUP="${EZOMAR_AI_BACKUP:-${1:-}}"
WIP_BACKUP="${EZOMAR_WIP_BACKUP:-${2:-}}"
HERDR_GUARD="$HOME/.config/systemd/user.control/herdr.service"
# Serviços que mandam o home para fora da máquina; a trava está em guard_backups.
BACKUP_HOLD_UNITS=(ezomar-borgmatic.service mail-backup.service)
BACKUP_HOLD_NAME=ezomar-format-day-hold.conf
# Só vira true quando o guard_backups conferiu a trava no systemd de usuário.
BACKUP_HOLD_VERIFIED=false
# O assert_no_foreign_guard desliga: ele já diz como liberar, e melhor.
HOLD_REMINDER=true
LOG_FILE=""
LOG_TEE_PID=""
RUN_DONE=()
FINISHED=false
# Os shims do mise entram por último: servem para os módulos acharem pelo nome o
# gh que o 59 acabou de instalar (o 72 chama `gh auth status`), sem passar na
# frente do dotnet e do uv do sistema.
export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH:$HOME/.local/share/mise/shims"

say() { echo "[ezomar][format-day] $*"; }
die() { echo "[ezomar][format-day] $*" >&2; exit 1; }
[ -n "$AI_BACKUP" ] && [ -f "$AI_BACKUP" ] || die "defina EZOMAR_AI_BACKUP com o tarball copiado para fora da máquina antiga."
[ -n "$WIP_BACKUP" ] && [ -f "$WIP_BACKUP" ] || die "defina EZOMAR_WIP_BACKUP com o tarball de WIP."

backup_hold() { printf '%s/%s.d/%s' "$(dirname "$HERDR_GUARD")" "$1" "$BACKUP_HOLD_NAME"; }

# O checkpoint desta execução vive em RUN_DONE e o arquivo é só a cópia durável.
# O restore-ai --force repõe ~/.local/state/ezomar a partir do tarball, e o
# format-day.done da máquina antiga apagava as etapas já feitas: um rerun
# recomeçava do `credentials`. Regravar as linhas que faltam conserta isso sem
# duplicar nenhuma.
save_checkpoint() {
  local id
  [ "${#RUN_DONE[@]}" -gt 0 ] || return 0
  mkdir -p "$(dirname "$STATE")"
  for id in "${RUN_DONE[@]}"; do
    grep -Fxq "$RUN_ID:$id" "$STATE" 2>/dev/null || printf '%s:%s\n' "$RUN_ID" "$id" >>"$STATE"
  done
}

# Tudo o que este roteiro e os filhos imprimem vai também para um arquivo: no
# primeiro uso real o único registro era o scrollback do terminal. O diretório
# fica fora dos caminhos que o restore-ai repõe, e fora do tarball, porque a
# saída dos módulos pode trazer URL de login.
#   EZOMAR_FORMAT_LOG=false   desliga
#   EZOMAR_FORMAT_LOG=pipe    força o modo tee mesmo num terminal
#   EZOMAR_FORMAT_LOG_DIR     troca o diretório
#
# Num terminal o roteiro se reexecuta dentro do `script`: os filhos continuam
# vendo um tty, então read -p, [y/N], senha do sudo e `gum confirm` funcionam
# como sempre e o prompt sai na hora. O log é o que a tela mostrou: senha
# digitada sem eco não entra, resposta digitada com eco entra. Com tee num
# terminal o gum não desenha a pergunta (medido no gum 2.0.2) e o módulo parece
# travado, por isso o tee fica para quando não há terminal, onde ninguém
# pergunta nada. Lá ele é cru, sem filtro por linha, e com -i para um Ctrl-C
# não matá-lo antes das últimas linhas.
start_log() {
  local dir="${EZOMAR_FORMAT_LOG_DIR:-$HOME/.local/state/ezomar-format-day}" file
  local mode="${EZOMAR_FORMAT_LOG:-true}"
  if [ -n "${EZOMAR_FORMAT_LOG_ACTIVE:-}" ]; then
    # Já estamos dentro do `script` aberto logo abaixo.
    LOG_FILE="$EZOMAR_FORMAT_LOG_ACTIVE"
    unset EZOMAR_FORMAT_LOG_ACTIVE
  else
    if [ "$mode" = false ]; then
      say "Sem log em arquivo, por EZOMAR_FORMAT_LOG=false."
      return 0
    fi
    file="$dir/format-day-$(date +%Y%m%d-%H%M%S).log"
    if ! { { [ -d "$dir" ] || { mkdir -p "$dir" && chmod 700 "$dir"; }; } && (umask 077; : >>"$file"); } 2>/dev/null; then
      say "Aviso: não consegui criar $file; seguindo sem log em arquivo." >&2
      return 0
    fi
    if [ "$mode" != pipe ] && [ -t 0 ] && [ -t 1 ] && [ -t 2 ] && command -v script >/dev/null 2>&1; then
      # O script roda o comando com $SHELL -c, daí o %q.
      EZOMAR_FORMAT_LOG_ACTIVE="$file" exec script -qefa \
        -c "$(printf '%q ' bash "$SCRIPT_DIR/${BASH_SOURCE[0]##*/}" "$@")" "$file"
    fi
    LOG_FILE="$file"
    exec > >(tee -ia "$LOG_FILE") 2>&1
    LOG_TEE_PID=$!
  fi
  say "Log desta execução: $LOG_FILE (EZOMAR_FORMAT_LOG=false desliga)."
  say "Início: $(date '+%F %T %z')."
}

on_exit() {
  local status=$? unit outcome
  # Cobre a morte no meio do restore-ai, depois de o arquivo já ter sido trocado.
  save_checkpoint || true
  outcome="status $status"
  # Morto por sinal (Ctrl-C), o bash chega aqui com o $? do último comando que
  # terminou, quase sempre 0, e o log diria que deu certo.
  [ "$FINISHED" = true ] || [ "$status" -ne 0 ] || outcome="interrompido por sinal"
  if [ "$outcome" != "status 0" ] && [ "$HOLD_REMINDER" = true ]; then
    for unit in "${BACKUP_HOLD_UNITS[@]}"; do
      [ -e "$(backup_hold "$unit")" ] || continue
      if [ "$BACKUP_HOLD_VERIFIED" = true ]; then
        say "Os backups seguem travados (${BACKUP_HOLD_UNITS[*]}) até um format-day passar da etapa release-backups, logo depois de o herdr subir." >&2 || true
      else
        # Arquivo no disco não é trava valendo: sem a conferência não se afirma.
        say "Há trava de backup no disco, mas esta execução não a conferiu no systemd de usuário: os backups podem estar rodando ou não." >&2 || true
        say "Um format-day que passe da etapa release-backups a remove." >&2 || true
      fi
      say "Para liberar à mão: rm $(backup_hold '*') && systemctl --user daemon-reload" >&2 || true
      break
    done
  fi
  [ -n "$LOG_FILE" ] || return 0
  say "Fim: $(date '+%F %T %z'), $outcome. Log: $LOG_FILE" || true
  [ -n "$LOG_TEE_PID" ] || return 0
  # Sem fechar o pipe e esperar o tee, as últimas linhas saem depois do prompt
  # do shell. A espera tem teto porque um daemon filho que herdou o pipe
  # seguraria o tee aberto para sempre.
  exec >&- 2>&-
  for _ in $(seq 1 50); do
    kill -0 "$LOG_TEE_PID" 2>/dev/null || break
    sleep 0.1
  done
}
trap on_exit EXIT
start_log "$@"

backup_identity() {
  local backup="$1" digest
  # The checkpoint is a claim about content, not a filename. Hash the artifact
  # itself even when there is a sidecar: a corrected tarball copied in place
  # must replay completed restore steps, and a stale sidecar must not make the
  # old checkpoints look applicable. The restore scripts still verify any
  # sidecar before consuming the artifact.
  digest="$(sha256sum "$backup" | awk '{ print $1 }')"
  printf '%s|%s' "$(readlink -f "$backup")" "$digest"
}

# Scope every checkpoint to the two input artifacts. A corrected tarball must
# replay earlier restore steps even when an old state file says their names ran.
RUN_ID="$(printf '%s\n%s\n' "$(backup_identity "$AI_BACKUP")" "$(backup_identity "$WIP_BACKUP")" | sha256sum | cut -d' ' -f1)"
say "Execução ${RUN_ID:0:8}: $AI_BACKUP + $WIP_BACKUP"
if [ -f "$STATE" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$RUN_ID":?*) RUN_DONE+=("${line#"$RUN_ID":}") ;; esac
  done <"$STATE"
fi
done_before() {
  local id
  for id in "${RUN_DONE[@]}"; do
    [ "$id" != "$1" ] || return 0
  done
  return 1
}
mark_done() {
  done_before "$1" || RUN_DONE+=("$1")
  save_checkpoint
}

# O RUN_ID sai do caminho e do conteúdo dos tarballs. Os mesmos tarballs em outro
# caminho (o NAS montado noutro ponto) dão um id novo, e o roteiro refaria o dia
# inteiro por cima de um home já restaurado e em uso: derruba o herdr.service e
# roda o restore-ai --force. O sinal de home em uso é outra execução ter chegado
# ao start-herdr; o que vem depois dele (backups, ZEUS) não restaura nada.
#
# Quem decide é a posição no checkpoint, não "este id já tem etapa feita": um id
# largado no meio e depois ultrapassado por outro que terminou o dia também
# refaria tudo, e esse comando continua no histórico do shell. Pergunta quando o
# start-herdr de outro id vem depois da última linha deste, ou este não tem
# linha. Um replay já confirmado grava as linhas dele depois daquele
# start-herdr, então retoma sem pergunta nova.
#
# A posição sozinha não vê o replay confirmado, largado no meio e liberado à
# mão: as linhas dele ficam depois daquele start-herdr para sempre. Aí quem diz
# é o disco. Replay em curso tem a máscara do herdr (o guard_herdr vem antes de
# qualquer etapa, e o step_start_herdr a recoloca quando falha); sem ela o home
# voltou ao uso e a pergunta volta.
confirm_replay() {
  local prior answer="" why="a outra terminou o dia depois dela"
  done_before start-herdr && return 0
  [ -f "$STATE" ] || return 0
  prior="$(awk -F: -v id="$RUN_ID" '
    $1 == id { last = NR; next }
    $2 == "start-herdr" { at[$1] = NR }
    END { for (other in at) if (at[other] > last) print substr(other, 1, 8) }' "$STATE" | sort -u | xargs)"
  if [ -z "$prior" ] && [ ! -L "$HERDR_GUARD" ]; then
    prior="$(awk -F: -v id="$RUN_ID" '$1 != id && $2 == "start-herdr" { print substr($1, 1, 8) }' "$STATE" | sort -u | xargs)"
    why="a trava do herdr dela já saiu do disco"
  fi
  [ -n "$prior" ] || return 0
  say "Este home já passou por um format-day completo (execução $prior, em $STATE)."
  if [ "${#RUN_DONE[@]}" -eq 0 ]; then
    say "Os tarballs de agora formam uma execução nova (${RUN_ID:0:8}). O id muda com o caminho:"
    say "se a ideia era retomar aquela execução, chame de novo com os mesmos caminhos de antes."
    say "Seguir aqui refaz o dia inteiro neste home: derruba o herdr.service, trava"
  else
    say "A execução destes tarballs (${RUN_ID:0:8}) parou antes de o herdr subir, e $why."
    say "Seguir aqui retoma a execução antiga neste home: derruba o herdr.service, trava"
  fi
  say "os backups e roda o restore-ai --force por cima do que está em uso."
  if [ "${EZOMAR_ALLOW_FORMAT_REPLAY:-}" = true ]; then
    say "Seguindo, por EZOMAR_ALLOW_FORMAT_REPLAY."
    return 0
  fi
  [ -t 0 ] \
    || die "recusando refazer o format-day sem confirmação; nada foi tocado. Num terminal ele pergunta; sem terminal, EZOMAR_ALLOW_FORMAT_REPLAY=true assume a decisão."
  read -r -p "[ezomar][format-day] Para refazer tudo mesmo assim, digite REFAZER: " answer || true
  [ "$answer" = REFAZER ] || die "sem confirmação; nada foi tocado."
  say "Refazendo o format-day neste home, por decisão humana."
}

run_step() {
  local id="$1" label="$2" fn="$3"
  if done_before "$id"; then
    say "Já concluído: $label"
    return 0
  fi
  say "Etapa: $label ($(date +%T))"
  "$fn"
  mark_done "$id"
}

wait_for_human() {
  local label="$1" instruction="$2" verify="$3"
  while ! "$verify"; do
    [ -t 0 ] || die "$label precisa de um terminal humano. $instruction"
    say "$instruction"
    read -r -p "[ezomar][format-day] Depois de concluir '$label', pressione Enter para verificar: "
  done
  say "$label verificado."
}

# O login do Bitwarden só serve se o módulo 20 conseguir usar a sessão. Antes
# esta função aceitava qualquer perfil e qualquer sessão, enquanto o módulo 20
# só lia ~/.bw-profiles/personal, e o dia passava daqui para morrer no chezmoi.
# Agora a regra é uma só: a do próprio módulo 20.
verify_bw() {
  bash "$REPO_DIR/install/apps/20-age-key.sh" --check-vault
}
verify_op() {
  local session shorthand
  if [ -s "$HOME/.op_session" ]; then
    session="$(<"$HOME/.op_session")"
    if [ -r "$HOME/.config/op/config" ] && command -v jq >/dev/null 2>&1; then
      while IFS= read -r shorthand; do
        [ -n "$shorthand" ] || continue
        if env "OP_SESSION_${shorthand}=$session" op whoami >/dev/null 2>&1; then
          return 0
        fi
      done < <(jq -r '.accounts[]?.shorthand // empty' "$HOME/.config/op/config" 2>/dev/null)
    fi
  fi
  # The desktop keyring can already hold a valid session even without a file.
  op whoami >/dev/null 2>&1
}
# Duas armadilhas aqui. `claude auth status` sai com zero mesmo deslogado, então
# o que vale é o "loggedIn": true da saída, não o código de retorno. E esta
# máquina nunca usa o ~/.claude padrão: cada sessão roda sob um perfil, e é lá
# que o tarball entrega as credenciais. Basta um perfil autenticado.
claude_logged_in() {
  claude auth status 2>/dev/null | grep -Eq '"loggedIn"[[:space:]]*:[[:space:]]*true'
}

verify_claude() {
  local profile
  claude_logged_in && return 0
  for profile in "$HOME"/.claude-profiles/*/; do
    [ -f "$profile/.credentials.json" ] || continue
    if CLAUDE_CONFIG_DIR="${profile%/}" claude_logged_in; then
      say "Claude autenticado no perfil $(basename "${profile%/}")."
      return 0
    fi
  done
  return 1
}
verify_codex() { codex login status >/dev/null 2>&1; }

ensure_chezmoi() {
  if command -v chezmoi >/dev/null 2>&1; then return 0; fi
  command -v curl >/dev/null 2>&1 || die "curl ausente; não consigo instalar o binário do chezmoi para a restauração segura."
  say "Instalando somente o binário do chezmoi antes das credenciais."
  mkdir -p "$HOME/.local/bin"
  sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" >/dev/null
  command -v chezmoi >/dev/null 2>&1 || die "chezmoi não ficou disponível."
}

guard_herdr() {
  systemctl --user stop herdr.service >/dev/null 2>&1 || true
  mkdir -p "$(dirname "$HERDR_GUARD")"
  if [ -e "$HERDR_GUARD" ] || [ -L "$HERDR_GUARD" ]; then
    [ -L "$HERDR_GUARD" ] && [ "$(readlink "$HERDR_GUARD")" = /dev/null ] \
      || die "$HERDR_GUARD já existe e não é a trava esperada; não vou sobrescrever."
  else
    ln -s /dev/null "$HERDR_GUARD"
  fi
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  if systemctl --user is-active herdr.service >/dev/null 2>&1; then
    die "herdr.service continua ativo; recusando avançar sem proteger session.json."
  fi
  say "herdr.service está parado e mascarado persistentemente até session.json ser conferido."
}

# O tarball traz .config/systemd/user com os timers já habilitados
# (timers.target.wants), e eles têm Persistent=true: no primeiro format real o
# ezomar-borgmatic disparou no meio da restauração e mandou para o repositório
# offsite um home pela metade. O mail-backup.timer volta ligado do mesmo jeito.
#
# A trava mora em user.control pelo mesmo motivo da do herdr: nem o tarball nem
# o chezmoi escrevem ali, e ela sobrevive a reboot. Mas não é máscara. Os
# módulos 73 e 91 ligam os timers no meio da restauração: com máscara, o
# `enable --now mail-backup.timer` do 73 falha sob set -e e derruba a etapa, e
# o timer do borgmatic termina o dia desligado. Um drop-in com condição falsa
# deixa os timers com a vida normal e só faz o serviço ser pulado. A condição
# aponta para o próprio arquivo: a trava vale exatamente enquanto ele existir.
#
# Retorno: 0 travado e conferido; 1 ativo, ou carregado sem a trava; 2 o systemd
# de usuário não respondeu. O 2 não é "unidade que não existe": essa responde,
# com LoadState=not-found. Sem resposta não dá para afirmar nada, e antes isto
# passava por travado.
backup_held() {
  local unit="$1" props
  props="$(systemctl --user show -p LoadState -p ActiveState -p DropInPaths "$unit" 2>/dev/null)" || return 2
  case "$props" in *LoadState=*) ;; *) return 2 ;; esac
  case "$props" in
    *ActiveState=activ*|*ActiveState=reloading*|*ActiveState=deactivating*) return 1 ;;
  esac
  # Unidade que ainda não existe não tem o que conferir: o drop-in já está no
  # disco e é lido junto quando o chezmoi ou o tarball a trouxerem.
  case "$props" in *LoadState=loaded*) ;; *) return 0 ;; esac
  case "$props" in *"$(backup_hold "$unit")"*) return 0 ;; esac
  return 1
}

guard_backups() {
  local unit hold rc
  # Antes de escrever qualquer coisa. Com o gerenciador fora de alcance (shell
  # sem XDG_RUNTIME_DIR nem DBUS_SESSION_BUS_ADDRESS) a trava ficaria só no
  # disco, e quem já tem o serviço carregado dispararia o backup do mesmo jeito.
  systemctl --user show -p Version >/dev/null 2>&1 \
    || die "o systemd de usuário não responde (systemctl --user), então não dá para travar os backups nem conferir a trava. Rode o format-day num terminal da sessão ou num login ssh."
  for unit in "${BACKUP_HOLD_UNITS[@]}"; do
    hold="$(backup_hold "$unit")"
    mkdir -p "$(dirname "$hold")"
    printf '%s\n' \
      "# Trava do format-day (ezomar): sem backup de um home restaurado pela metade." \
      "# O format-day apaga este arquivo na etapa release-backups, logo depois de o herdr subir." \
      "[Unit]" \
      "ConditionPathExists=!$hold" >"$hold"
  done
  systemctl --user daemon-reload >/dev/null 2>&1 \
    || die "systemctl --user daemon-reload falhou: o systemd de usuário não leu a trava dos backups."
  for unit in "${BACKUP_HOLD_UNITS[@]}"; do
    # Um backup já em curso (rerun depois de um login) está lendo o home pela metade.
    systemctl --user stop "$unit" >/dev/null 2>&1 || true
    rc=0
    backup_held "$unit" || rc=$?
    case "$rc" in
      0) ;;
      2) die "não consegui conferir a trava de $unit (systemctl --user show falhou); recusando restaurar sem saber se o backup está travado." ;;
      *) die "$unit continua ativo ou sem a trava $(backup_hold "$unit"); recusando restaurar com backup rodando." ;;
    esac
  done
  BACKUP_HOLD_VERIFIED=true
  say "Backups travados até o herdr subir: ${BACKUP_HOLD_UNITS[*]}."
}

step_release_backups() {
  local unit hold found=false
  for unit in "${BACKUP_HOLD_UNITS[@]}"; do
    hold="$(backup_hold "$unit")"
    [ ! -e "$hold" ] || found=true
    rm -f -- "$hold"
    rmdir -- "$(dirname "$hold")" 2>/dev/null || true
  done
  # A condição olha o arquivo na hora do disparo: sem ele a trava já não vale,
  # com ou sem reload.
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  if [ "$found" = true ]; then
    say "Backups liberados: ${BACKUP_HOLD_UNITS[*]}. Disparo pulado durante a trava não é reposto;"
    say "para não esperar o timer: systemctl --user start ezomar-borgmatic.service"
  else
    # Checkpoint anterior à trava, ou trava já tirada à mão.
    say "Nenhuma trava de backup para liberar."
  fi
  # Nenhuma etapa cria o /mnt/zeus-backup: o 89 monta /mnt/zeus/<share>, que é
  # outro ponto de montagem. Só avisa, porque o Hetzner roda sem ele.
  if grep -qsE '^[^#]*/mnt/zeus-backup(/|[[:space:]]|$)' "$HOME/.config/borgmatic/config.yaml" \
     && ! mountpoint -q /mnt/zeus-backup 2>/dev/null; then
    say "Aviso: /mnt/zeus-backup não está montado; o repositório do ZEUS falha toda noite até rodar (docs/backup.md):"
    say "  secret-tool lookup server ${ZEUS_HOST:-192.168.1.3} protocol smb user ${ZEUS_USER:-admin} service zeus-mount \\"
    say "    | sudo bash $REPO_DIR/install/templates/borg-backup/setup-zeus-cifs.sh"
  fi
}

# Este id já subiu o herdr e pularia as travas e as etapas que as tiram. Trava no
# disco aqui é de outra execução (um replay confirmado que morreu no meio):
# dar o dia por concluído deixaria os backups pulados sem aviso e o herdr parado
# e mascarado depois de um "Restauração concluída". Para alto, sem liberar por
# conta própria, porque a outra execução pode ter deixado o home pela metade.
# A trava de backup só é estranha depois do release-backups deste id: antes
# disso ela pode ser a dele mesmo, e a etapa a tira.
assert_no_foreign_guard() {
  local unit holds=() masked=false
  if done_before release-backups; then
    for unit in "${BACKUP_HOLD_UNITS[@]}"; do
      [ ! -e "$(backup_hold "$unit")" ] || holds+=("$(backup_hold "$unit")")
    done
  fi
  [ ! -L "$HERDR_GUARD" ] || masked=true
  [ "${#holds[@]}" -gt 0 ] || [ "$masked" = true ] || return 0
  # O lembrete do on_exit manda esperar um release-backups que este id já pulou.
  [ "${#holds[@]}" -eq 0 ] || HOLD_REMINDER=false
  say "Esta execução (${RUN_ID:0:8}) já subiu o herdr, mas outra execução do format-day deixou o home travado e não terminou:" >&2
  [ "${#holds[@]}" -eq 0 ] || say "  backup travado, o serviço é pulado a cada disparo: ${holds[*]}" >&2
  [ "$masked" = false ] || say "  herdr.service parado e mascarado: $HERDR_GUARD" >&2
  say "O caminho normal é terminar aquela execução: o format-day com os caminhos de tarball dela." >&2
  say "Se ela foi abandonada, libere à mão:" >&2
  [ "${#holds[@]}" -eq 0 ] || say "  rm ${holds[*]} && systemctl --user daemon-reload" >&2
  if [ "$masked" = true ]; then
    say "  rm $HERDR_GUARD && systemctl --user daemon-reload && systemctl --user enable --now herdr.service" >&2
    say "  (antes de subir o herdr, confira $HOME/.config/herdr/session.json: uma restauração pela metade pode tê-lo trocado ou tirado do lugar)" >&2
  fi
  die "recusando dar o dia por concluído com trava de outra execução no disco."
}

step_credentials() {
  local key has_private=false
  ensure_chezmoi
  EZOMAR_BACKUP_ONLY='.ssh .gnupg .config/op' bash "$SCRIPT_DIR/restore-ai.sh" "$AI_BACKUP"
  for key in "$HOME/.ssh"/*; do
    [ -f "$key" ] || continue
    if grep -IqE '^-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----$' "$key" 2>/dev/null; then
      has_private=true
      break
    fi
  done
  if [ "$has_private" = false ] \
     && ! find "$HOME/.gnupg/private-keys-v1.d" -maxdepth 1 -type f -name '*.key' -size +0c -print -quit 2>/dev/null | grep -q .; then
    die "a passagem de credenciais terminou sem chave privada SSH ou GnuPG."
  fi
}

step_install_bootstrap() {
  # Only the base and the vault client can run before the vault and chezmoi.
  EZOMAR_INSTALL_ONLY='00-packages.sh 10-bitwarden-cli.sh' bash "$REPO_DIR/install.sh"
}

# O cofre que destrava a chave age. O 1Password vem primeiro: o ~/.config/op
# (a conta cadastrada) já voltou no step_credentials e o op veio no 00. O
# helper `ops` só chega com o chezmoi, então o login aqui é o op puro. O
# Bitwarden é a reserva e vale do mesmo jeito: a regra é a do módulo 20.
op_account() {
  jq -r '.accounts[0]?.shorthand // empty' "$HOME/.config/op/config" 2>/dev/null || true
}
step_bw_login() {
  local account
  account="$(op_account)"
  local signin="op account add; depois (umask 077; op signin --raw > ~/.op_session)"
  [ -n "$account" ] && signin="(umask 077; op signin --account $account --raw > ~/.op_session)"
  wait_for_human "cofre" "Em outro terminal, entre no 1Password: $signin. Se o 1Password não der, o Bitwarden serve: bw login e depois (umask 077; bw unlock --raw > ~/.bw_session)." verify_bw
}

step_login_tools() {
  # Applying chezmoi provides the ops shell helper; module 58 provides codex.
  EZOMAR_INSTALL_ONLY='35-shell.sh 58-npm-ai-clis.sh' bash "$REPO_DIR/install.sh"
  # O 59 adiantado traz o gh antes do primeiro clone privado (o 50, no
  # install-rest): o .gitconfig do chezmoi já manda o git para https com o shim
  # do gh como credential helper. Fica fora da lista acima porque lá qualquer
  # falha derruba a etapa sem saída, e o `mise install` falha por coisa pequena
  # (um download, a API do GitHub limitando). O install-rest roda o 59 de novo
  # e é lá que uma falha aparece na lista para o humano decidir.
  bash "$REPO_DIR/install/apps/59-mise-tools.sh" \
    || say "Aviso: o 59-mise-tools falhou nesta passada; o install-rest tenta de novo. Sem o gh, clone privado falha até lá." >&2
}

step_op_login() {
  wait_for_human "ops" "Em outro terminal, rode 'ops' e conclua o login do 1Password." verify_op
}

# Claude e Codex ficam DEPOIS do restore de propósito. As credenciais das cinco
# contas viajam no tarball, então quando o restore passa estes dois verificam
# sozinhos e nenhum navegador é aberto. Perguntar antes do restore obrigava um
# /login à mão para uma conta que já estava a caminho, e ainda gravava por cima
# do que o tarball traria em seguida.
step_agent_logins() {
  wait_for_human "claude login" "Em outro terminal, rode 'claude' e conclua /login no navegador." verify_claude
  wait_for_human "codex login" "Em outro terminal, rode 'codex login' e conclua o navegador." verify_codex
}

# Medido no ensaio em VM: sem a identidade age, o `chezmoi apply` aborta no
# primeiro arquivo criptografado, e aborta ANTES de criar os symlinks
# ~/.claude-profiles/*/projects. As 11 mil conversas continuam no disco sob
# ~/.claude/projects, os perfis e as credenciais voltam, e a máquina parece
# restaurada -- mas cada pane retomado abre um perfil cujo store está vazio, e
# `claude --resume` não acha transcript nenhum. Ninguém adiante percebe, então a
# checagem tem que ser aqui.
assert_chezmoi_converged() {
  local pending profile link broken=0 ok=0
  if ! pending="$(chezmoi status 2>&1)"; then
    die "o chezmoi não consegue avaliar o estado (${pending%%$'\n'*})."
  fi
  [ -z "$pending" ] || say "Aviso: o chezmoi ainda lista $(printf '%s\n' "$pending" | wc -l) caminho(s) por aplicar."

  # Aqui só se cobra que o link exista e aponte para o lugar certo. Ele fica
  # pendurado de propósito: ~/.claude/projects só chega no restore completo,
  # que roda depois deste passo. Quem cobra que ele resolva é
  # assert_profile_stores, logo antes do herdr subir.
  for profile in "$HOME"/.claude-profiles/*/; do
    [ -d "$profile" ] || continue
    link="$profile/projects"
    if [ -L "$link" ] || [ -d "$link" ]; then
      ok=$((ok + 1))
    else
      broken=$((broken + 1))
      # --force porque o chezmoi pergunta antes de reescrever um caminho que
      # mudou desde a última vez que ele o escreveu, e a pergunta morre sem TTY.
      say "Perfil sem store de conversas: ${profile%/}"
      say "  reparo: chezmoi apply --force ${profile}projects"
    fi
  done

  [ "$broken" -eq 0 ] \
    || die "$broken perfil(is) sem ~/.claude-profiles/<perfil>/projects; os panes retomariam vazios."
  [ "$ok" -gt 0 ] || die "nenhum perfil do Claude foi restaurado pelo chezmoi."
  say "Os $ok perfis têm o link para o store de conversas."
}

# O link do chezmoi pode estar certo e ainda assim não levar a lugar nenhum, se
# o restore não trouxe ~/.claude/projects. Como cada pane retomado abre
# `claude --resume <uuid>` sob o seu perfil, um link pendurado aqui significa a
# frota inteira voltando sem conversa. Por isso esta cobrança fica colada no
# início do herdr, quando o restore já passou.
assert_profile_stores() {
  local profile link dangling=0 ok=0
  for profile in "$HOME"/.claude-profiles/*/; do
    [ -d "$profile" ] || continue
    link="$profile/projects"
    [ -L "$link" ] || [ -d "$link" ] || continue
    if [ -d "$link" ]; then
      ok=$((ok + 1))
    else
      dangling=$((dangling + 1))
      say "Store de conversas não resolve: ${profile%/}/projects -> $(readlink "$link")"
    fi
  done
  [ "$dangling" -eq 0 ] \
    || die "$dangling perfil(is) com o store pendurado; os panes retomariam sem conversa."
  say "Os $ok perfis resolvem o store de conversas."
}

step_chezmoi() {
  bash "$REPO_DIR/install/apps/20-age-key.sh"
  [ -s "$HOME/.config/age/keys.txt" ] || die "a identidade age não foi restaurada pelo cofre."
  bash "$REPO_DIR/install/apps/30-chezmoi.sh"
  [ -d "$(chezmoi source-path)/.git" ] || die "o source do chezmoi não foi clonado."
  assert_chezmoi_converged
}

# O install.sh sai com erro se qualquer módulo falhar, e muitos falham por coisa
# pequena (um plugin, um webapp, a API do GitHub limitando). Derrubar o dia
# inteiro aqui faria cada nova tentativa repetir todos os módulos, inclusive o
# pull de modelo do Ollama. Mostra quem falhou e deixa o humano decidir, no
# mesmo molde do EZOMAR_ALLOW_WIP_PARTIALS.
step_remaining_install() {
  local failed_file failed="" answer=""
  failed_file="$(mktemp)"
  # O gh já existe aqui, mas o token dele mora no chaveiro, que só volta no
  # restore-ai e depois de entrar de novo na sessão. Sem token o git pedia
  # "Username for 'https://github.com'" no terminal e o dia parava no clone do
  # 50. Sem prompt o clone falha na hora e o módulo entra na lista abaixo.
  if GIT_TERMINAL_PROMPT=0 \
     EZOMAR_FAILED_MODULES_FILE="$failed_file" \
     EZOMAR_INSTALL_SKIP='10-bitwarden-cli.sh 20-age-key.sh 30-chezmoi.sh 35-shell.sh 58-npm-ai-clis.sh 90-verify.sh' \
     bash "$REPO_DIR/install.sh"; then
    rm -f "$failed_file"
    return 0
  fi
  failed="$(xargs <"$failed_file" 2>/dev/null || true)"
  rm -f "$failed_file"
  # Sem lista de módulos, o install.sh caiu antes de rodar qualquer um (pacman
  # sem rede, sudo recusado). Seguir aqui marcaria a etapa feita com nada
  # instalado, então não há confirmação nem variável que libere.
  [ -n "$failed" ] || die "install.sh falhou antes de rodar os módulos; veja a saída acima e rode de novo."
  say "install.sh terminou com módulos em falha: $failed"
  say "Para refazer só eles depois: EZOMAR_INSTALL_ONLY=\"$failed\" bash $REPO_DIR/install.sh"
  if [ "${EZOMAR_ALLOW_INSTALL_FAILURES:-}" = true ]; then
    say "Seguindo com módulos em falha, por EZOMAR_ALLOW_INSTALL_FAILURES."
    return 0
  fi
  [ -t 0 ] \
    || die "install-rest falhou. Revise a lista; EZOMAR_ALLOW_INSTALL_FAILURES=true segue depois de revisada."
  read -r -p "[ezomar][format-day] Seguir mesmo assim? A etapa fica marcada como concluída. [y/N] " answer || true
  case "$answer" in
    y|Y|yes|s|S|sim) say "Seguindo com módulos em falha, por decisão humana." ;;
    *) die "install-rest interrompido. Corrija e rode o format-day de novo." ;;
  esac
}

step_full_restore() {
  EZOMAR_DEFER_HERDR_SESSION=true bash "$SCRIPT_DIR/restore-ai.sh" "$AI_BACKUP" --force
}

# O módulo 89 já passou no install-rest, mas sem chaveiro (ele só volta no
# restore-ai) e então só adiou os shares do ZEUS. Com o chaveiro de volta, roda
# de novo. Ele sai com zero quando a senha ainda não está lá, para o install.sh
# ficar verde; por isso a etapa confere o arquivo de credencial e, sem ele, não
# se dá por concluída: um novo format-day tenta de novo.
zeus_credential_present() {
  local cred=/etc/samba/credentials/zeus-shares
  if [ -r "$cred" ]; then
    [ -s "$cred" ]
  else
    sudo -n test -s "$cred" 2>/dev/null
  fi
}
step_zeus_mount() {
  bash "$REPO_DIR/install/apps/89-zeus-mount.sh"
  zeus_credential_present && return 0
  say "A senha do NAS não voltou com o restore-ai. Se o chaveiro acabou de ser"
  say "restaurado, saia da sessão e entre de novo antes (o daemon ainda lê o antigo)."
  say "Se mesmo assim faltar, grave-a no chaveiro com:"
  say "  secret-tool store --label='ZEUS SMB' server ${ZEUS_HOST:-192.168.1.3} protocol smb user ${ZEUS_USER:-admin} service zeus-mount"
  die "shares do ZEUS sem credencial. Depois de gravar a senha, rode o format-day de novo."
}

# 60, 72 e 76 precisam do gh logado (o ezdora é privado) e o 64 precisa do clone
# canônico do ezomar para gravar o caminho do hook que o chezmoi espera. As três
# coisas só existem depois do restore-ai e do restore-repos.
step_repo_modules() {
  EZOMAR_INSTALL_ONLY='60-gh-extensions.sh 64-claude-quota-failover.sh 72-tools-repo.sh 76-claude-auth-preflight.sh' \
    bash "$REPO_DIR/install/apps.sh"
}

# O 73 também já passou no install-rest, mas só liga o mail-backup.timer com o
# ~/.config/gyb/client_secrets.json, que volta no restore-ai. Sem ele o módulo
# pula com zero, então rodar de novo aqui é o que de fato liga o backup.
step_gyb() {
  bash "$REPO_DIR/install/apps/73-gyb-mail-backup.sh"
}

# Falha de clone é fatal por padrão: quase sempre significa chave SSH ainda não
# configurada, e seguir em frente deixaria panes apontando para diretórios que
# não existem. Mas há um caso legítimo de seguir mesmo assim, o remote que
# morreu: aí não existe clone possível, o preformat já avisou antes do format, e
# a decisão de perder aquela história é do humano, não do script.
step_restore_repos() {
  local status=0
  bash "$SCRIPT_DIR/restore-repos.sh" || status=$?
  [ "$status" -ne 0 ] || return 0
  # Status de 128 para cima é o restore-repos morto por sinal (Ctrl-C dá 130,
  # kill 143) ou abortado no meio, não uma lista de remotes mortos que alguém
  # revisou. A variável abaixo não cobre isso: seguir marcaria a etapa como
  # concluída com quase nenhum repo no disco, e nenhum rerun reclonaria.
  [ "$status" -lt 128 ] \
    || die "restore-repos foi interrompido (status $status), não terminou com falhas de clone; EZOMAR_ALLOW_REPO_FAILURES não vale aqui. Rode o format-day de novo."
  [ "${EZOMAR_ALLOW_REPO_FAILURES:-}" = true ] \
    || die "reclone falhou. Revise a lista acima; EZOMAR_ALLOW_REPO_FAILURES=true segue assumindo a perda."
  say "Seguindo com repos faltando, por EZOMAR_ALLOW_REPO_FAILURES."
}
# O restore-wip sai com erro sempre que algo ficou parcial, e faz bem: parcial
# quer dizer que uma branch divergiu, um patch conflitou ou um não rastreado
# bateu de frente com outro tipo de arquivo, e em todos esses casos ele preferiu
# não forçar. Só que "não forçou" costuma ser o resultado certo, não um defeito,
# e a lista precisa de olho humano em vez de derrubar o dia inteiro.
step_restore_wip() {
  if bash "$SCRIPT_DIR/restore-wip.sh" "$WIP_BACKUP"; then
    return 0
  fi
  [ "${EZOMAR_ALLOW_WIP_PARTIALS:-}" = true ] \
    || die "restore-wip deixou pendências. Revise a lista; EZOMAR_ALLOW_WIP_PARTIALS=true segue depois de revisada."
  say "Seguindo com as pendências do WIP, por EZOMAR_ALLOW_WIP_PARTIALS."
}
# O clone do Collie só existe depois do restore-repos, e o 70 do install-rest
# adiou o build do PWA. Sem o build o plugin do herdr sobe servindo 404 em `/`.
# Sem clone o --build-only sai com zero; sem bun ou com build quebrado, falha.
step_collie_build() { bash "$REPO_DIR/install/apps/70-collie.sh" --build-only; }
step_profiles() { bash "$REPO_DIR/install/apps/66-claude-profile-restore.sh"; }

step_session() {
  EZOMAR_BACKUP_ONLY='.config/herdr' bash "$SCRIPT_DIR/restore-ai.sh" "$AI_BACKUP" --force
  session="$HOME/.config/herdr/session.json"
  [ -s "$session" ] || die "session.json não apareceu; herdr continuará bloqueado."
  jq -e '.version == 3 and (.workspaces | length > 0)' "$session" >/dev/null \
    || die "session.json não contém uma frota v3 não vazia."
}

# Medido no ensaio em VM, e é a razão de esta checagem existir: quando o herdr
# sobe e o cwd de um pane não existe, ele não apenas cai no $HOME naquele boot,
# ele REESCREVE o session.json com o fallback. No ensaio os 99 panes de agente
# colapsaram dos seus repos (30 em dd-intelligence, 14 em atta, ...) para um
# único /home/opik, e o vínculo entre pane e repo sumiu de vez: os transcripts
# continuam no disco sob o slug do caminho antigo, e nada mais aponta para eles.
# Logo, um restore-repos incompleto não pode chegar a este passo.
assert_pane_cwds() {
  local session="$HOME/.config/herdr/session.json"
  local total missing cwd
  command -v jq >/dev/null 2>&1 || { say "jq ausente; não dá para conferir os cwd." >&2; return 0; }

  mapfile -t ALL_CWDS < <(jq -r '[.. | objects | select(has("cwd") and has("agent_session")) | .cwd] | .[]' "$session" 2>/dev/null)
  total=${#ALL_CWDS[@]}
  [ "$total" -gt 0 ] || { say "Nenhum pane com sessão de agente no índice."; return 0; }

  missing=0
  declare -A MISSING_COUNT=()
  for cwd in "${ALL_CWDS[@]}"; do
    [ -n "$cwd" ] || continue
    if [ ! -d "$cwd" ]; then
      missing=$((missing + 1))
      MISSING_COUNT["$cwd"]=$(( ${MISSING_COUNT["$cwd"]:-0} + 1 ))
    fi
  done

  if [ "$missing" -eq 0 ]; then
    say "Todos os $total cwd de pane existem."
    return 0
  fi

  say "$missing de $total panes apontam para diretórios que não existem:" >&2
  for cwd in "${!MISSING_COUNT[@]}"; do
    say "  ${MISSING_COUNT[$cwd]} pane(s) em $cwd" >&2
  done
  say "Subir o herdr agora grava esses fallbacks por cima do índice, e o vínculo" >&2
  say "entre pane e repo some para sempre. Termine o restore-repos antes." >&2
  [ "${EZOMAR_ALLOW_MISSING_CWDS:-}" = "true" ] \
    || die "recusando iniciar o herdr com cwd faltando (EZOMAR_ALLOW_MISSING_CWDS=true força)."
  say "EZOMAR_ALLOW_MISSING_CWDS=true: seguindo mesmo assim, por sua conta." >&2
}

step_start_herdr() {
  [ -s "$HOME/.config/herdr/session.json" ] || die "recusando iniciar herdr.service sem session.json."
  assert_profile_stores
  assert_pane_cwds
  if [ -L "$HERDR_GUARD" ] && [ "$(readlink "$HERDR_GUARD")" = /dev/null ]; then
    rm -- "$HERDR_GUARD"
  else
    die "a trava persistente do herdr sumiu ou mudou; não vou iniciar sem revisão."
  fi
  systemctl --user unmask --runtime herdr.service >/dev/null 2>&1 || true
  if ! systemctl --user daemon-reload \
     || ! systemctl --user enable --now herdr.service; then
    guard_herdr
    die "herdr.service não pôde ser habilitado; a trava persistente foi recolocada."
  fi
  for _ in $(seq 1 30); do
    if systemctl --user is-active herdr.service >/dev/null 2>&1 \
       && herdr session list 2>/dev/null | awk '$1 == "default" && $2 == "running" { found=1 } END { exit !found }'; then
      return 0
    fi
    sleep 1
  done
  guard_herdr
  die "herdr.service não permaneceu ativo com a sessão default rodando."
}

confirm_replay
# Com o herdr de pé não sobra etapa de restauração, e um rerun (ou um checkpoint
# anterior à trava dos backups) não tem por que parar um backup em curso. A
# trava dos backups vem antes da do herdr: se ela não puder ser conferida o
# roteiro para aqui, sem deixar o herdr mascarado no disco.
if ! done_before start-herdr; then
  if ! done_before release-backups; then guard_backups; fi
  guard_herdr
else
  assert_no_foreign_guard
fi
run_step credentials "restaurar .ssh/.gnupg" step_credentials
run_step install-bootstrap "instalar base e clientes dos cofres" step_install_bootstrap
run_step login-bw "entrar no 1Password (ou no Bitwarden, de reserva)" step_bw_login
run_step chezmoi "restaurar age e aplicar chezmoi" step_chezmoi
run_step login-tools "instalar shell e Codex para os logins" step_login_tools
run_step login-op "concluir e verificar o login do 1Password" step_op_login
run_step install-rest "concluir os módulos idempotentes" step_remaining_install
run_step restore-ai "restaurar todo o estado, adiando session.json" step_full_restore
run_step gyb "ligar o backup de email com as credenciais do GYB restauradas" step_gyb
run_step login-agents "conferir Claude e Codex (o restore costuma bastar)" step_agent_logins
run_step restore-repos "reclonar repos nos caminhos absolutos" step_restore_repos
run_step collie-build "compilar o PWA do Collie a partir do clone restaurado" step_collie_build
run_step repo-modules "hook de cota, repo de ferramentas e preflight, com gh e clones de volta" step_repo_modules
run_step restore-wip "reaplicar commits, stash, patches e não rastreados" step_restore_wip
run_step profiles "reconstruir sessionId → perfil com o módulo 66" step_profiles
run_step session "colocar e validar session.json" step_session
run_step start-herdr "iniciar herdr somente depois do índice" step_start_herdr
# Com o herdr de pé o home está inteiro, e é aqui que a trava sai. Antes do
# zeus-mount de propósito: ele monta /mnt/zeus/<share>, não o /mnt/zeus-backup
# do borgmatic, e costuma parar na primeira passada (a senha do NAS só aparece
# depois de entrar de novo na sessão). Com a trava depois dele, os backups
# ficavam pulados sem aviso numa máquina que já parecia restaurada.
run_step release-backups "liberar os backups travados durante a restauração" step_release_backups
# Por último de propósito: sem a senha do NAS a etapa para, e ela não pode
# segurar a frota nem os backups, que não dependem dos shares do ZEUS.
run_step zeus-mount "montar os shares do ZEUS com o chaveiro restaurado" step_zeus_mount

say "Restauração concluída. O checkpoint idempotente ficou em $STATE."
FINISHED=true
