#!/usr/bin/env bash
set -euo pipefail

# Exercita scripts/claude-quota-failover.sh com herdr, switcher e
# claude-best-account falsos, em HOME isolado. Cobre o que deu errado em
# 17/12/2026: várias sessões da mesma conta batendo no limite juntas, uma delas
# com o pane preso em "working", e o destino sendo uma conta que tinha acabado
# de esgotar.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
cleanup() { rm -rf -- "$TMP"; }
trap cleanup EXIT
# Cópia no TMP: assim wait_workers só enxerga os workers deste teste, e não um
# worker de verdade que esteja rodando na máquina.
HOOK="$TMP/claude-quota-failover.sh"
cp "$ROOT/scripts/claude-quota-failover.sh" "$HOOK"

fail() { echo "FALHOU: $*" >&2; exit 1; }

BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/home/.config/ezomar" "$TMP/panes" "$TMP/sessions"
export HOME="$TMP/home"
export XDG_STATE_HOME="$TMP/state"
STATE="$XDG_STATE_HOME/ezomar"
export EZOMAR_QUOTA_FAILOVER_IDLE_WAIT_SEC=2

# herdr falso: o status de cada pane vem de $TMP/panes/<pane>.
cat >"$BIN/herdr" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2" = "pane get" ] || exit 1
status="\$(cat "$TMP/panes/\$3" 2>/dev/null || echo idle)"
session="\$(cat "$TMP/sessions/\$3" 2>/dev/null)"
printf '{"result":{"pane":{"agent_status":"%s","agent_session":{"value":"%s"}}}}\n' "\$status" "\$session"
EOF

# Switcher falso: registra pane e destino.
cat >"$BIN/switch" <<EOF
#!/usr/bin/env bash
echo "\$HERDR_PANE_ID \$HERDR_SWITCH_PROFILE" >>"$TMP/switched"
EOF

# best-account falso: registra os --exclude e devolve a primeira conta da lista
# que não foi excluída.
cat >"$BIN/best" <<EOF
#!/usr/bin/env bash
ex=""
while [ "\$#" -gt 0 ]; do
  [ "\$1" = --exclude ] && { ex="\$ex \$2"; shift 2; continue; }
  shift
done
echo "\$ex" >>"$TMP/excludes"
for p in \$(cat "$TMP/accounts"); do
  case " \$ex " in *" \$p "*) continue ;; esac
  echo "\$p"; exit 0
done
exit 1
EOF

cat >"$BIN/notify-send" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$TMP/notified"
EOF
chmod +x "$BIN"/*
export PATH="$BIN:$PATH"
export HERDR_SWITCH_BIN="$BIN/switch" CLAUDE_BEST_BIN="$BIN/best"

hook() { # <conta> <sessão> <pane>
  printf '{"session_id":"%s"}' "$2" |
    CLAUDE_CONFIG_DIR="$HOME/.claude-profiles/$1" HERDR_PANE_ID="$3" bash "$HOOK"
}

# Espera os workers em background terminarem (eles seguram a trava da sessão).
wait_workers() {
  local _
  for _ in $(seq 1 100); do
    pgrep -f "$HOOK --worker" >/dev/null || return 0
    sleep 0.1
  done
  fail "worker não terminou"
}

echo "papi-max team-max personal-max" >"$TMP/accounts"

# 1. Três sessões da papi-max esgotam juntas; a primeira tem o pane preso em
# "working". As outras duas precisam trocar mesmo assim.
echo working >"$TMP/panes/p1"
hook papi-max s1 p1
hook papi-max s1 p1 # o StopFailure repete para o mesmo turno
hook papi-max s2 p2
hook papi-max s3 p3
wait_workers

grep -qx "p2 team-max" "$TMP/switched" || fail "s2 não trocou: $(cat "$TMP/switched" 2>/dev/null)"
grep -qx "p3 team-max" "$TMP/switched" || fail "s3 não trocou"
grep -q "^p1 " "$TMP/switched" && fail "p1 estava working e mesmo assim trocou"
[ "$(wc -l <"$TMP/switched")" = 2 ] || fail "esperava 2 trocas, vieram $(wc -l <"$TMP/switched")"
[ -f "$STATE/failover-sessao-s1.stamp" ] || fail "s1 falhou sem cooldown próprio"
[ -f "$STATE/failover-sessao-s2.stamp" ] && fail "s2 trocou e ficou com cooldown"
[ -f "$STATE/esgotada-papi-max" ] || fail "papi-max não foi marcada como esgotada"

# 2. O cooldown de s1 não volta a tentar s1 ...
: >"$TMP/switched"
echo idle >"$TMP/panes/p1"
hook papi-max s1 p1
wait_workers
[ -s "$TMP/switched" ] && fail "s1 tentou de novo dentro do cooldown"

# 3. ... e uma proton-max que esgota depois não vai para a papi-max, mesmo com o
# best-account achando que ela tem folga.
echo "papi-max team-max" >"$TMP/accounts"
hook proton-max s4 p4
wait_workers
grep -qx "p4 team-max" "$TMP/switched" || fail "s4 não foi para team-max: $(cat "$TMP/switched")"
tail -1 "$TMP/excludes" | grep -qw papi-max || fail "papi-max esgotada não foi excluída"

# 4. Marca de esgotada velha não exclui mais.
touch -d '-2 hours' "$STATE/esgotada-papi-max" "$STATE/esgotada-proton-max"
hook team-max s5 p5
wait_workers
grep -qx "p5 papi-max" "$TMP/switched" || fail "marca velha ainda excluiu a papi-max"

# 5. Um claude filho no mesmo pane (outra sessão) não abre segundo worker.
: >"$TMP/switched"
echo "personal-max" >"$TMP/accounts"
echo working >"$TMP/panes/p8"
hook team s8 p8
sleep 0.3
hook team s8-filho p8
echo idle >"$TMP/panes/p8"
wait_workers
[ "$(grep -c '^p8 ' "$TMP/switched")" = 1 ] || fail "o pane p8 foi trocado $(grep -c '^p8 ' "$TMP/switched") vezes"

# 6. Uma sessão em background herda o HERDR_PANE_ID do pane onde o daemon
# nasceu. Esgotar nela marca a conta, mas não mexe no pane, que roda outra.
: >"$TMP/switched"
echo "personal-max" >"$TMP/accounts"
echo s9-pane >"$TMP/sessions/p9"
hook kimi s9-bg p9
wait_workers
[ -s "$TMP/switched" ] && fail "trocou o pane p9 por causa de uma sessão que não era dele"
[ -f "$STATE/esgotada-kimi" ] || fail "a conta da sessão em background não foi marcada"

# 7. A pessoa troca na mão enquanto o worker espera: ele não troca de novo.
echo working >"$TMP/panes/p10"
echo s10 >"$TMP/sessions/p10"
hook kimi s10 p10
sleep 0.3
echo s10-nova >"$TMP/sessions/p10"
echo idle >"$TMP/panes/p10"
wait_workers
[ -s "$TMP/switched" ] && fail "trocou o p10 depois de a pessoa já ter trocado"

# 8. Sem destino: avisa uma vez por conta, mas cada sessão continua tentando.
: >"$TMP/notified"
: >"$TMP/accounts"
hook team s6 p6
hook team s7 p7
[ "$(grep -c 'Cota esgotada' "$TMP/notified")" = 1 ] || fail "aviso de sem destino repetiu"
[ "$(grep -c 'sem conta alternativa' "$STATE/quota-failover.log")" = 2 ] || fail "segunda sessão nem tentou"

echo "claude-quota-failover: ok"
