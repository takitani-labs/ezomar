#!/usr/bin/env bash
set -uo pipefail

# Quando uma sessão bate no limite, continua a MESMA conversa na próxima conta.
#
# Chamado pelo hook `StopFailure` do Claude Code, com o matcher `rate_limit`.
# Esse evento existe para isto: dispara quando o turno morre por erro de API e
# sabe distinguir o motivo, então não é preciso caçar texto de erro no JSONL.
#
# Uma sessão em execução NÃO troca de conta: o `CLAUDE_CONFIG_DIR` é lido quando
# o processo nasce. O que existe é reexecutar a mesma conversa sob outro perfil,
# e isso funciona porque todos os perfis apontam `projects` para o mesmo
# `~/.claude/projects`. O trabalho pesado é do herdr-switch-agent-profile, o mesmo
# do Ctrl+B A.
#
# Dois modos, e a separação entre eles é o que faz isto funcionar:
#
#   hook     decide se vale trocar e para qual conta, dispara o worker e SAI.
#   worker   processo à parte: espera o pane ociosar e faz a troca.
#
# A primeira versão fazia tudo dentro do hook e travava. O hook roda DENTRO do
# Claude; o switcher manda o Claude sair e espera ele sair; o Claude não sai
# enquanto o hook dele ainda está rodando. Cada um esperando o outro, até o
# switcher desistir com "o Claude não encerrou em 15s". O teste manual sempre
# funcionou justamente porque o switcher foi disparado fora da árvore do Claude.
#
# Desligar: EZOMAR_QUOTA_FAILOVER=off no ~/.config/ezomar/config.sh

CONFIG="$HOME/.config/ezomar/config.sh"
# shellcheck source=/dev/null
[ -f "$CONFIG" ] && . "$CONFIG"

BEST="${CLAUDE_BEST_BIN:-$HOME/work/repos/takitani-labs/ezomar/scripts/claude-best-account.sh}"
SWITCH="${HERDR_SWITCH_BIN:-$HOME/.local/bin/herdr-switch-agent-profile}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/ezomar"
LOG="$STATE/quota-failover.log"
# Trava, cooldown e esgotamento têm donos diferentes, e misturar os três foi o
# bug de 17/12: a trava e o cooldown eram da conta, então a primeira sessão da
# papi-max que falhou ao trocar segurou a conta por uma hora, e as outras
# sessões que bateram no limite logo depois nem tentaram.
#
#   trava       por pane, que é onde o switcher age. O StopFailure dispara
#               várias vezes para o mesmo turno, e um claude filho (triad,
#               tropa) herda o HERDR_PANE_ID do pai; dois workers no mesmo
#               pane mandariam /exit na sessão que o primeiro acabou de
#               retomar. Panes diferentes da mesma conta trocam em paralelo.
#   cooldown    por sessão, e só depois de uma troca que falhou: não insistir
#               no mesmo pane que acabou de recusar.
#   esgotada    por conta. Quem esgota é a conta, e ela fica esgotada por
#               horas; a marca tira a conta da escolha do destino mesmo quando
#               o dado de cota ainda não viu o limite (a API de uso responde
#               429 justamente nessa hora).
#   sem destino por conta, e só segura o AVISO, nunca a tentativa: foi daí que
#               saíram as quatro notificações de uma noite com tudo esgotado.
COOLDOWN_MIN="${EZOMAR_QUOTA_FAILOVER_COOLDOWN_MIN:-60}"
EXHAUSTED_MIN="${EZOMAR_QUOTA_FAILOVER_EXHAUSTED_MIN:-60}"
# Quanto o worker espera o pane sair de "working". Um Workflow ou agente em
# background deixa o pane assim depois que o turno morreu; 30s não bastavam.
IDLE_WAIT_SEC="${EZOMAR_QUOTA_FAILOVER_IDLE_WAIT_SEC:-180}"

mkdir -p "$STATE"

note() { printf '%s  %s\n' "$(date -Is)" "$*" >>"$LOG"; }

notify() {
  command -v notify-send >/dev/null 2>&1 || return 0
  notify-send "$@" 2>/dev/null || true
}

key() { printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '_'; }

# A sessão que o herdr diz estar no pane. Vazio quando não sabe.
pane_session() {
  herdr pane get "$1" 2>/dev/null | python3 -c 'import json,sys
try: print(((json.load(sys.stdin)["result"]["pane"] or {}).get("agent_session") or {}).get("value") or "")
except Exception: print("")' 2>/dev/null
}

# A sessão que esgotou precisa ser a que está no pane. Uma sessão em background
# (`claude --bg`, a "cópia" que o Claude Code oferece ao trocar de conta) roda
# no daemon do perfil, e o daemon herda o HERDR_PANE_ID do pane onde nasceu: em
# 17/12 uma cópia esgotada mandou trocar um pane que rodava outra conversa, em
# outra conta, no meio de um Workflow. Sem dado do herdr, segue como antes.
owns_pane() { # <pane> <sessão>
  local seen
  [ -n "$2" ] || return 0
  seen="$(pane_session "$1")"
  [ -z "$seen" ] || [ "$seen" = "$2" ]
}

# Idade em minutos de um arquivo; enorme quando ele não existe.
age_min() {
  local mtime
  mtime="$(stat -c %Y "$1" 2>/dev/null)" || { echo 999999; return; }
  echo $(( ( $(date +%s) - mtime ) / 60 ))
}

# =============================================================================
# worker
# =============================================================================
if [ "${1:-}" = "--worker" ]; then
  current="$2"
  target="$3"
  session_id="$4"
  pane="$5"
  skey="$(key "${session_id:-$pane}")"
  stamp="$STATE/failover-sessao-$skey.stamp"

  exec 9>"$STATE/failover-pane-$(key "$pane").lock"
  flock -n 9 || exit 0

  # Espera o turno terminar de fato. O campo é `agent_status`, o mesmo que o
  # switcher consulta: ler outro nome não dá erro, dá uma espera que nunca espera.
  status=""
  for _ in $(seq 1 "$IDLE_WAIT_SEC"); do
    status="$(herdr pane get "$pane" 2>/dev/null | python3 -c 'import json,sys
try: print((json.load(sys.stdin)["result"]["pane"] or {}).get("agent_status") or "")
except Exception: print("")' 2>/dev/null)"
    [ "$status" != "working" ] && break
    sleep 1
  done

  if [ "$status" = "working" ]; then
    touch "$stamp"
    notify -u critical -a "Claude" "Não consegui trocar de conta" \
      "$current esgotou, mas o pane $pane seguiu ocupado por ${IDLE_WAIT_SEC}s (algo rodando em background?). Ctrl+B A nele para trocar na mão."
    note "pane $pane seguiu em 'working' por ${IDLE_WAIT_SEC}s; sessão $session_id ficou em $current"
    exit 0
  fi

  # De novo depois da espera: em três minutos a pessoa pode ter trocado na mão.
  if ! owns_pane "$pane" "$session_id"; then
    note "o pane $pane não está mais com a sessão $session_id; nada a trocar"
    exit 0
  fi

  note "migrando a sessão $session_id de $current para $target"
  if HERDR_PANE_ID="$pane" HERDR_SWITCH_PROFILE="$target" "$SWITCH" >>"$LOG" 2>&1; then
    rm -f "$stamp"
    notify -a "Claude" "Conta trocada" "$current esgotou. Seguindo em $target."
    note "sessão $session_id agora em $target"
  else
    touch "$stamp"
    notify -u critical -a "Claude" "Não consegui trocar de conta" \
      "$current esgotou. Troque na mão com Ctrl+B A."
    note "o switcher falhou ao migrar $session_id para $target"
  fi
  exit 0
fi

# =============================================================================
# hook
# =============================================================================
# Daqui para baixo tudo precisa ser rápido e sair 0: é o Claude esperando.

[ "${EZOMAR_QUOTA_FAILOVER:-on}" = off ] && exit 0

payload="$(timeout 2 cat 2>/dev/null || true)"
session_id="$(printf '%s' "$payload" | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("session_id") or "")
except Exception: print("")' 2>/dev/null)"

# Fora de um pane do herdr não há o que reexecutar.
[ -n "${HERDR_PANE_ID:-}" ] || { note "fora de um pane do herdr; nada a trocar"; exit 0; }
[ -x "$SWITCH" ] || { note "switcher ausente em $SWITCH"; exit 0; }

current="$(basename "${CLAUDE_CONFIG_DIR:-}" 2>/dev/null)"
[ -n "$current" ] && [ "$current" != "." ] || { note "CLAUDE_CONFIG_DIR vazio"; exit 0; }

account="$(key "$current")"
# A conta esgotou: isto vale para todas as sessões dela, então marca antes de
# qualquer saída antecipada.
touch "$STATE/esgotada-$account"

if ! owns_pane "$HERDR_PANE_ID" "$session_id"; then
  note "a sessão $session_id não é a do pane $HERDR_PANE_ID (background ou filho); nada a trocar"
  exit 0
fi

skey="$(key "${session_id:-$HERDR_PANE_ID}")"
[ "$(age_min "$STATE/failover-sessao-$skey.stamp")" -lt "$COOLDOWN_MIN" ] && exit 0

# Já tem um worker cuidando deste pane: não empilhar outro.
if ! flock -n "$STATE/failover-pane-$(key "$HERDR_PANE_ID").lock" true 2>/dev/null; then
  exit 0
fi

# Fora da escolha: a conta atual e toda conta que esgotou há pouco.
excludes=(--exclude "$current")
for mark in "$STATE"/esgotada-*; do
  [ -e "$mark" ] || continue
  [ "$(age_min "$mark")" -lt "$EXHAUSTED_MIN" ] || continue
  excludes+=(--exclude "${mark##*/esgotada-}")
done

target="$(bash "$BEST" "${excludes[@]}" 2>/dev/null)"
if [ -z "$target" ]; then
  quiet="$STATE/sem-destino-$account.stamp"
  if [ "$(age_min "$quiet")" -ge "$COOLDOWN_MIN" ]; then
    touch "$quiet"
    notify -u critical -a "Claude" "Cota esgotada" \
      "Nenhuma outra conta tem folga agora. A sessão ficou em $current."
  fi
  note "sem conta alternativa com folga; $session_id fica em $current"
  exit 0
fi

note "cota de $current esgotada; disparando worker para $target (sessão $session_id)"

# setsid + fundo: o worker sai da árvore do Claude. É isso que desfaz o impasse,
# porque o Claude pode encerrar o turno e sair enquanto o worker espera.
setsid bash "$0" --worker "$current" "$target" "$session_id" "$HERDR_PANE_ID" \
  </dev/null >/dev/null 2>&1 &

exit 0
