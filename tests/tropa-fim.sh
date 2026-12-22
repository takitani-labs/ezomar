#!/usr/bin/env bash
set -euo pipefail

# O fim de uma run do tropa: a fase final que fecha as abas da lane, o `down`
# que não diz que encerrou quando o herdr recusou, o `reopen` que continua o que
# ficou e o `sweep`, que fecha o que o Flávio largou aberto. Metade dos casos é
# do que NÃO pode acontecer: fechar agente trabalhando, aba ou workspace do
# Andre, ou apagar worktree com trabalho pendente ou de outra run.
#
# Sem argumento roda todas as partes ao mesmo tempo, cada uma no seu ambiente
# descartável; `tests/tropa-fim.sh sweep` roda só uma.
PARTES=(mark down alheio interrompido sweep donos)
if [ $# = 0 ]; then
  dir="$(mktemp -d)"
  trap 'rm -rf -- "$dir"' EXIT
  for parte in "${PARTES[@]}"; do
    { bash "${BASH_SOURCE[0]}" "$parte" >"$dir/$parte" 2>&1 || echo "$parte" >>"$dir/falhas"; } &
  done
  wait
  [ -f "$dir/falhas" ] || { echo "tropa-fim: ok"; exit 0; }
  while IFS= read -r parte; do
    echo "=== $parte"
    tail -n 15 "$dir/$parte"
  done <"$dir/falhas"
  exit 1
fi

# shellcheck source=tests/lib/tropa-harness.sh
. "$(dirname -- "${BASH_SOURCE[0]}")/lib/tropa-harness.sh"

# --- herdr falso com memória: um arquivo por workspace (o nome) e um por aba. A
# primeira linha da aba é o painel dela (nome da aba, agente, situação, pasta); as
# outras são painéis divididos à mão (id, agente, situação, pasta). O resto cai no
# herdr do harness.
H="$FAKE_DIR/h"
export H
mkdir -p "$H/ws" "$H/tabs"
echo "do Andre" >"$H/ws/wD"
echo wD >"$H/focus"
mv "$TMP/bin/herdr" "$TMP/bin/herdr-base"
cat >"$TMP/bin/herdr" <<'SH'
#!/usr/bin/env bash
herr() { printf '{"error":{"code":"%s","message":"%s"},"id":"cli"}\n' "$1" "$2" >&2; exit 1; }
opt() { # <nome> <args...>: o valor de uma opção
  local n="$1"; shift
  while [ $# -gt 1 ]; do if [ "$1" = "$n" ]; then echo "$2"; return; fi; shift; done
}
echo "$*" >>"$HERDR_LOG"
[ "${FAKE_SERVER_DOWN:-}" != 1 ] || herr server_not_running "no herdr server"
[ "${FAKE_FAIL:-}" != "$1 $2" ] || herr internal_error "não deu"
tabs_json() { # <ws>
  local f
  for f in "$H/tabs/$1:"*; do
    [ -f "$f" ] || continue
    jq -nR --arg t "$(basename -- "$f")" '[inputs | split("|")] | .[0][0] as $l | to_entries[]
      | .value as [$first, $a, $s, $cwd]
      | {tab_id: $t, label: $l, agent_status: $s, cwd: ($cwd // "/"), main: (.key == 0),
         pane_id: (if .key == 0 then $t | sub(":t"; ":p") else $first end)}
        + (if ($a // "") == "" then {} else {agent: $a} end)' <"$f"
  done | jq -s .
}
tab_of() { grep -lE "^[^|]*\|$1\|" "$H"/tabs/* 2>/dev/null | head -n 1; } # <agente>
case "$1 $2" in
  "workspace list")
    for f in "$H"/ws/*; do
      jq -n --arg w "$(basename -- "$f")" --arg l "$(cat "$f")" --arg f "$(cat "$H/focus")" \
        '{workspace_id: $w, label: $l, focused: ($w == $f)}'
    done | jq -s '{result: {workspaces: .}}' ;;
  "workspace create")
    n=$(($(cat "$H/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$H/n"
    opt --label "$@" >"$H/ws/wR$n"
    echo "sem nome||unknown" >"$H/tabs/wR$n:t1"
    echo "{\"result\":{\"workspace\":{\"workspace_id\":\"wR$n\"},\"tab\":{\"tab_id\":\"wR$n:t1\"},\"root_pane\":{\"pane_id\":\"wR$n:p1\"}}}" ;;
  "workspace close")
    [ -f "$H/ws/$3" ] || herr workspace_not_found "workspace $3 not found"
    rm -f "$H/ws/$3" "$H/tabs/$3:"*; echo '{"result":{}}' ;;
  "workspace focus") echo "$3" >"$H/focus"; echo '{"result":{}}' ;;
  "tab create")
    w="$(opt --workspace "$@")"
    [ -f "$H/ws/$w" ] || herr workspace_not_found "workspace $w not found"
    n=2; while [ -e "$H/tabs/$w:t$n" ]; do n=$((n + 1)); done
    echo "$(opt --label "$@")||unknown|$(opt --cwd "$@")" >"$H/tabs/$w:t$n"
    echo "{\"result\":{\"tab\":{\"tab_id\":\"$w:t$n\"},\"root_pane\":{\"pane_id\":\"$w:p$n\"}}}" ;;
  "tab close")
    # gancho: o que acontece no meio de um fechamento
    if [ -f "$H/hook" ]; then mv "$H/hook" "$H/hook.run"; bash "$H/hook.run" >>"$H/hook.out" 2>&1; fi
    [ -f "$H/tabs/$3" ] || herr tab_not_found "tab $3 not found"
    rm "$H/tabs/$3"; echo '{"result":{}}' ;;
  "tab rename") sed -i "1s/^[^|]*/$4/" "$H/tabs/$3"; echo '{"result":{}}' ;;
  "tab list") [ -f "$H/ws/$4" ] || herr workspace_not_found "x"; tabs_json "$4" | jq '{result: {tabs: map(select(.main))}}' ;;
  "pane list")
    if [ $# -gt 2 ]; then [ -f "$H/ws/$4" ] || herr workspace_not_found "x"; tabs_json "$4"
    else for f in "$H"/ws/*; do tabs_json "$(basename -- "$f")"; done | jq -s add
    fi | jq '{result: {panes: .}}' ;;
  "pane get")
    tabs_json "${3%%:*}" | jq -e --arg p "$3" '[.[] | select(.pane_id == $p)][0] // empty | {result: {pane: .}}' \
      || herr pane_not_found "pane $3 not found" ;;
  "agent start")
    # mata o próprio tropa (o pai é só o subshell da captura), como o timeout
    # da sessão que chamou o deploy
    if [ -n "${FAKE_KILL_START:-}" ]; then kill -9 "$(ps -o ppid= -p "$PPID" | tr -d ' ')"; exit 1; fi
    # e, com MID, só depois que o agente subiu e já trabalha
    p="$(opt --pane "$@")"; t="$H/tabs/${p/:p/:t}"
    IFS='|' read -r label _ _ cwd <"$t"; echo "$label|$3|${FAKE_KILL_MID:+working}${FAKE_KILL_MID:-idle}|$cwd" | sed 's/working1/working/' >"$t"
    if [ -n "${FAKE_KILL_MID:-}" ]; then kill -9 "$(ps -o ppid= -p "$PPID" | tr -d ' ')"; exit 1; fi
    echo "{\"result\":{\"agent\":{\"name\":\"$3\",\"agent_status\":\"idle\"}}}" ;;
  "agent prompt" | "agent get")
    t="$(tab_of "$3")"; [ -n "$t" ] || herr agent_not_found "agent $3 not found"
    IFS='|' read -r label _ status cwd <"$t"
    if [ "$2" = prompt ]; then status=working; echo "$label|$3|working|$cwd" >"$t"; fi
    echo "{\"result\":{\"agent\":{\"name\":\"$3\",\"agent_status\":\"$status\",\"agent_session\":{\"value\":\"s\"}}}}" ;;
  *) exec "$(dirname -- "$0")/herdr-base" "$@" ;;
esac
SH
chmod +x "$TMP/bin/herdr"

git init -q -b master "$TMP/repos/proj"
P="$TMP/repos/proj"
echo base >"$P/base.txt"
git -C "$P" add base.txt && git -C "$P" commit -q -m base
git init -q -b master "$TMP/repos/outro"
printf 'Goal: test\n' >"$TMP/spec.md"
echo "mais uma coisa" >"$TMP/fix.md"
WTS="$TMP/repos/.tropa-worktrees"

sj() { echo "$XDG_STATE_HOME/tropa/$1/state.json"; }
sq() { jq -r "$2" "$(sj "$1")"; }            # <run> <filtro>
ws() { sq "$1" .workspace.id; }
tab() { sq "$1" ".tasks[\"$2\"].history[-1].tab"; }
tabs_de() { sq "$1" ".tasks[\"$2\"].tabs | length"; }
status() { local l a c; IFS='|' read -r l a _ c <"$H/tabs/$1"; echo "$l|$a|$2|$c" >"$H/tabs/$1"; } # <aba> <situação>
divide() { echo "${1%%:*}:p$2|claude|$3|${4:-/}" >>"$H/tabs/$1"; } # <aba> <n> <situação> [pasta]: o Andre divide a aba e abre um agente
junta() { sed -i '2,$d' "$H/tabs/$1"; }       # <aba>: ele fechou o painel dividido
up() { "$TROPA" up "$1" --repo "$P" --label "WS $1" --max 9 >/dev/null; }
deploy() { "$TROPA" deploy "$1" "$2" --dino codex-exato --spec "$TMP/spec.md" --force >/dev/null; }
lane() { # <run> <tarefa>: abre a lane e entrega o relatório do passo
  deploy "$1" "$2"
  echo ok >"$(sq "$1" ".tasks[\"$2\"].step.expect")"
  status "$(tab "$1" "$2")" "done"
  "$TROPA" wait "$1" "$2" --timeout 1000 >/dev/null
}
commita() { echo "$1" >"$WTS/proj-$1/$1.txt"; git -C "$WTS/proj-$1" add -A; git -C "$WTS/proj-$1" commit -q -m "$1"; }
velha() { find "$XDG_STATE_HOME/tropa/$1" -exec touch -d "$2" {} +; }
fecha() { grep -c "^$1\$" "$HERDR_LOG" || true; }
espera_rc() { # <código> <comando...>
  local want="$1" rc=0; shift
  "$@" >"$TMP/out" 2>"$TMP/err" || rc=$?
  [ "$rc" = "$want" ] || fail "código $rc, esperado $want: $* ($(tail -n 2 "$TMP/err"))"
}

parte_mark() {
up a
lane a m1
lane a m2
lane a m3
for fase in approved ready ready-for-review merging; do
  out="$("$TROPA" mark a m1 "$fase")"
  { [ "$(tabs_de a m1)" = 1 ] && [ -z "$out" ]; } || fail "mark $fase fechou a aba ou anunciou o fim: $out"
done
# agente trabalhando, ou que o herdr não sabe classificar: a fase entra, a aba fica
for s in working unknown; do
  status "$(tab a m1)" "$s"
  espera_rc 0 "$TROPA" mark a m1 ready-to-merge
  [ "$(tabs_de a m1)$(sq a .tasks.m1.phase)" = 1ready-to-merge ] || fail "mark fechou a aba de um agente $s"
  grep -q 'tropa recall a m1' "$TMP/err" || fail "mark não disse como recolher depois"
done
# o Andre reabriu o agente na aba: outro nome, mas trabalhando
echo "x|outro-nome|working" >"$H/tabs/$(tab a m1)"
"$TROPA" mark a m1 merged 2>/dev/null
[ -f "$H/tabs/$(tab a m1)" ] || fail "mark fechou a aba de um agente reaberto à mão"
status "$(tab a m1)" idle
# o herdr recusou: a aba continua no estado, e o recall não diz que recolheu
FAKE_FAIL="tab close" "$TROPA" mark a m1 merged 2>/dev/null
[ "$(tabs_de a m1)" = 1 ] || fail "mark esqueceu uma aba que o herdr não fechou"
espera_rc 1 env FAKE_FAIL="tab close" "$TROPA" recall a m1
jq -e '.recalled == false' >/dev/null "$TMP/out" || fail "recall disse que recolheu com a aba aberta"
out="$("$TROPA" mark a m1 "merged abc123")"
{ [ "$(tabs_de a m1)" = 0 ] && [ ! -f "$H/tabs/$(tab a m1)" ] && [ -z "$out" ]; } || fail "mark merged não fechou a aba: $out"
# lane travada e entregue: a conta fica livre
st_blocked='.tasks.m2.step.status = "blocked"'
jq "$st_blocked" "$(sj a)" >"$TMP/s" && cp "$TMP/s" "$(sj a)"
rm "$H/tabs/$(tab a m2)" # aba que já não existe conta como fechada
"$TROPA" mark a m2 handed-over >/dev/null
[ "$(tabs_de a m2)$(sq a .tasks.m2.step.status)" = 0recalled ] || fail "lane travada continuou ocupando a conta"
# a fila decide se zerou, na forma de lista ou de objeto
Q="$XDG_STATE_HOME/tropa/a/queue.json"
for q in '[{"task":"m9","status":"queued"}]' '{"tasks":[{"id":"m9","status":"queued_pending_smoke"}]}' 'quebrada'; do
  echo "$q" >"$Q"
  [ -z "$("$TROPA" mark a m3 discarded)" ] || fail "mark anunciou o fim com a fila: $q"
done
echo '[{"task":"m9","status":"handed-over"},{"task":"m1","status":"queued"}]' >"$Q"
"$TROPA" mark a m3 discarded | grep -q 'Zerou.*tropa down a$' || fail "a última lane não anunciou o fim da run"
"$TROPA" runs | jq -e '.[] | select(.run == "a") | .resolved == 3' >/dev/null || fail "runs não contou as lanes resolvidas"

# ---------------------------------------------------------------- wait --close
up w
lane w r1
"$TROPA" review w r1 >/dev/null
echo ok >"$(sq w .tasks.r1.step.expect)"
status "$(tab w r1)" "done"
espera_rc 0 env FAKE_FAIL="tab close" "$TROPA" wait w r1 --close --timeout 1000
jq -e '.status == "finished"' >/dev/null "$TMP/out" || fail "wait --close perdeu o resultado quando a aba não fechou"
}

parte_down() {
up w
lane w r1
lane w r2
status "$(tab w r2)" working
espera_rc 1 "$TROPA" down w
{ grep -q r2 "$TMP/err" && [ "$(sq w .closed)$(tabs_de w r2)" = false1 ]; } || fail "down encerrou com agente trabalhando"
for f in "pane list" "tab list" "workspace list"; do
  espera_rc 1 env FAKE_FAIL="$f" "$TROPA" down w
  [ "$(tabs_de w r2)" = 1 ] || fail "down fechou aba sem saber se havia agente trabalhando ($f)"
done
status "$(tab w r2)" idle
espera_rc 1 env FAKE_FAIL="workspace close" "$TROPA" down w
jq -e '.workspace == "failed" and .workspace_closed == false' >/dev/null "$TMP/out" || fail "down não contou a falha"
[ "$(sq w .closed)" = false ] || fail "down marcou como encerrada uma run com workspace aberto"
{ [ -d "$WTS/proj-r1" ] && [ -d "$WTS/proj-r2" ]; } || fail "down que falhou limpou worktree"
# herdr parado: as abas voltam com ele, então a run não fecha
espera_rc 1 env FAKE_SERVER_DOWN=1 "$TROPA" down w
[ "$(sq w .closed)" = false ] || fail "down encerrou a run com o herdr parado"
echo wip >"$WTS/proj-r1/wip.txt"
commita r2
"$TROPA" mark w r2 "merged-integration abc123" >/dev/null
lane w r3
"$TROPA" mark w r3 handed-over >/dev/null
lane w r4
W="$(ws w)"
espera_rc 0 "$TROPA" down w
jq -e '.workspace == "closed" and .cleaned == ["r4"] and (.kept | map({(.task): .reason}) | add)
  == {r1: "dirty", r2: "not-merged", r3: "handed-over"} and (.to_continue | test("tropa reopen w --repo"))' >/dev/null "$TMP/out" \
  || fail "down limpou errado: $(cat "$TMP/out")"
{ [ ! -e "$H/ws/$W" ] && [ "$(sq w .closed)" = true ] && [ -f "$WTS/proj-r1/wip.txt" ]; } || fail "down não encerrou direito"

# disco cheio (jq que não consegue gravar): o estado não pode ser zerado
up d
lane d j1
REAL_JQ="$(command -v jq)"
export REAL_JQ
mkdir "$TMP/badjq"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nif [[ "$*" == *recalled_at* ]]; then exit 2; fi\nexec "$REAL_JQ" "$@"\n' >"$TMP/badjq/jq"
chmod +x "$TMP/badjq/jq"
PATH="$TMP/badjq:$PATH" "$TROPA" mark d j1 merged >/dev/null 2>&1 || true
[ "$(sq d .run)" = d ] || fail "um jq que falhou zerou o estado da run"
"$TROPA" down d >/dev/null

# aba que não é da tropa: o workspace fica só com ela, e o --force fecha
up e
lane e k1
W="$(ws e)"
echo "claude do Andre|andre|working" >"$H/tabs/$W:t77"
espera_rc 0 "$TROPA" down e
jq -e --arg t "$W:t77" '.workspace == "kept" and .foreign_tabs == [{tab: $t, label: "claude do Andre"}]' >/dev/null "$TMP/out" \
  || fail "down não contou a aba alheia: $(cat "$TMP/out")"
[ "$(cd "$H/tabs" && ls -d "$W":*)" = "$W:t77" ] || fail "down fechou aba alheia ou deixou aba da tropa"
"$TROPA" down e --force | jq -e '.workspace == "closed"' >/dev/null || fail "down --force não fechou o que sobrou"
[ ! -e "$H/ws/$W" ] || fail "workspace sobrou depois do --force"

# a tropa perdeu o workspace e o herdr deu o id a um do Andre: não é dela
up g
lane g l1
W="$(ws g)"
echo "novo do Andre" >"$H/ws/$W"
echo "zsh||unknown" >"$H/tabs/$W:t1"
echo "claude do Andre|andre|working" >"$H/tabs/$(tab g l1)"
espera_rc 1 "$TROPA" deploy g l2 --dino codex-exato --spec "$TMP/spec.md" --force
{ grep -q 'tropa reopen g' "$TMP/err" && [ ! -e "$WTS/proj-l2" ]; } || fail "deploy abriu lane no workspace de outra pessoa"
espera_rc 1 "$TROPA" fix g l1 --file "$TMP/fix.md" --force
jq '.tasks.l1.step.kind = "review"' "$(sj g)" >"$TMP/s" && cp "$TMP/s" "$(sj g)"
"$TROPA" wait g l1 --close --timeout 1000 >/dev/null 2>&1 || true
[ -e "$H/tabs/$(tab g l1)" ] || fail "wait --close fechou a aba de outra pessoa com o id reaproveitado"
"$TROPA" down g 2>/dev/null | jq -e '.workspace == "gone"' >/dev/null || fail "down não viu que o workspace é de outro"
{ [ -e "$H/ws/$W" ] && [ -e "$H/tabs/$(tab g l1)" ]; } || fail "down fechou o workspace de outra pessoa com o id reaproveitado"

# deploy no meio do fechamento: recusado, em vez de aberto e morto
up i
lane i n1
printf '"%s" deploy i n2 --dino codex-exato --spec "%s" --force; echo "rc=$?"\n' "$TROPA" "$TMP/spec.md" >"$H/hook"
"$TROPA" down i >/dev/null
grep -q 'rc=9' "$H/hook.out" || fail "deploy entrou no meio do down: $(cat "$H/hook.out")"
[ "$(sq i '.tasks | keys | join(",")')" = n1 ] || fail "deploy recusado deixou lane no estado"
# agente que volta a trabalhar no meio: o resto fica
up k
lane k o1
lane k o2
printf 'echo "x|andre|working" >"%s"\n' "$H/tabs/$(tab k o2)" >"$H/hook"
espera_rc 1 "$TROPA" down k
{ [ -e "$H/tabs/$(tab k o2)" ] && [ "$(sq k .closed)" = false ]; } || fail "down fechou um agente que voltou a trabalhar"
status "$(tab k o2)" idle
"$TROPA" down k >/dev/null

# ---------------------------------------------------------------- reopen
espera_rc 1 "$TROPA" reopen w
espera_rc 1 "$TROPA" reopen w --repo "$TMP/repos/outro"
"$TROPA" reopen w --repo "$P" | jq -e '.reopened == true and .with_worktree == ["r1", "r2", "r3"]' >/dev/null \
  || fail "reopen não listou as lanes com worktree"
espera_rc 1 "$TROPA" reopen w --repo "$P"
"$TROPA" fix w r3 --file "$TMP/fix.md" --force >/dev/null || fail "fix não abriu sessão na lane entregue depois do reopen"
[ -f "$H/tabs/$(tab w r3)" ] || fail "fix depois do reopen não abriu aba no workspace novo"
espera_rc 1 "$TROPA" fix w r4 --file "$TMP/fix.md"
grep -q 'worktree de r4 sumiu' "$TMP/err" || fail "fix não explicou a worktree ausente"
# workspace fechado à mão: up aponta a saída, down encerra, aba nenhuma sobra
rm "$H/ws/$(ws w)" "$H/tabs/$(ws w):"*
espera_rc 1 "$TROPA" up w --repo "$P"
grep -q 'tropa reopen w' "$TMP/err" || fail "up não apontou o reopen"
"$TROPA" down w | jq -e '.workspace == "gone" and .workspace_closed == true' >/dev/null || fail "down falhou com o workspace já fechado"
}

parte_alheio() {
# o Andre só mudou o nome do workspace: continua sendo o da run
up h
lane h u1
W="$(ws h)"
echo "nome novo" >"$H/ws/$W"
status "$(tab h u1)" working
espera_rc 1 "$TROPA" down h
{ grep -q u1 "$TMP/err" && [ -d "$WTS/proj-u1" ]; } || fail "down não reconheceu o workspace renomeado"
status "$(tab h u1)" idle
"$TROPA" down h | jq -e '.workspace == "closed"' >/dev/null || fail "down não fechou o workspace renomeado"
[ ! -e "$H/ws/$W" ] || fail "o workspace renomeado sobrou"

# duas runs com o mesmo nome e o mesmo id: ele é da mais nova
up r1
lane r1 v1
up r2
lane r2 v2
jq --arg w "$(ws r2)" --arg l "$(sq r2 .workspace.label)" '.workspace += {id: $w, label: $l} | .created_at = "2020-01-01T00:00:00-03:00"' \
  "$(sj r1)" >"$TMP/s" && cp "$TMP/s" "$(sj r1)"
"$TROPA" down r1 2>/dev/null | jq -e '.workspace == "gone"' >/dev/null || fail "down não viu que o id passou para outra run"
[ -e "$H/tabs/$(tab r2 v2)" ] || fail "down da run velha fechou a run nova"
"$TROPA" down r2 | jq -e '.workspace == "closed"' >/dev/null || fail "a run nova não fecha o próprio workspace"

# agente do Andre dentro das abas da tropa: no QG ou num painel dividido
up t
lane t y1
W="$(ws t)"
for onde in "$W:t1" "$(tab t y1)"; do
  divide "$onde" 90 working
  espera_rc 1 "$TROPA" down t
  { [ -e "$H/tabs/$onde" ] && [ "$(sq t .closed)" = false ]; } || fail "down fechou um agente trabalhando em $onde"
  junta "$onde"
done
divide "$(tab t y1)" 90 idle
espera_rc 0 "$TROPA" mark t y1 handed-over
[ -e "$H/tabs/$(tab t y1)" ] || fail "mark fechou o painel que o Andre dividiu na aba da lane"
divide "$W:t1" 91 idle
espera_rc 0 "$TROPA" down t
jq -e --arg a "$W:t1" --arg b "$(tab t y1)" '.workspace == "kept" and (.foreign_tabs | map(.tab) | sort) == ([$a, $b] | sort)' >/dev/null "$TMP/out" \
  || fail "down não separou as abas com agente do Andre: $(cat "$TMP/out")"
# reabrir volta ao mesmo workspace, e o --force fecha tudo no fim
"$TROPA" reopen t --repo "$P" >/dev/null
[ "$(ws t)" = "$W" ] || fail "reopen largou para trás o workspace que o down deixou de pé"
[ "$(sq t .workspace.tab)" != "$W:t1" ] || fail "reopen não abriu QG novo"
# quem roda o down de dentro do workspace não perde a própria aba, nem com --force
divide "$(sq t .workspace.tab)" 92 working
HERDR_PANE_ID="$W:p92" "$TROPA" down t --force | jq -e '.workspace == "kept" and (.foreign_tabs | length) == 1' >/dev/null \
  || fail "down --force fechou a aba de quem o chamou"
"$TROPA" down t --force | jq -e '.workspace == "closed"' >/dev/null || fail "down --force não fechou depois do reopen"

# aba da tropa que saiu do estado sem fechar (tropa 0.3.1), ao lado de uma alheia
up q
lane q z1
W="$(ws q)"
jq '.tasks.z1.tabs = []' "$(sj q)" >"$TMP/s" && cp "$TMP/s" "$(sj q)"
echo "do Andre|andre|idle" >"$H/tabs/$W:t77"
status "$(tab q z1)" working
espera_rc 1 "$TROPA" down q
[ -e "$H/tabs/$(tab q z1)" ] || fail "down fechou um agente trabalhando numa aba fora do estado"
status "$(tab q z1)" idle
"$TROPA" down q | jq -e '.workspace == "kept"' >/dev/null || fail "down travou numa aba que só está no histórico"
[ "$(cd "$H/tabs" && ls -d "$W":*)" = "$W:t77" ] || fail "sobrou aba da tropa ao lado da alheia"
# e run que o 0.3.1 deu por encerrada com o workspace aberto
jq 'del(.workspace.kept)' "$(sj q)" >"$TMP/s" && cp "$TMP/s" "$(sj q)"
"$TROPA" down q --force | jq -e '.workspace == "closed"' >/dev/null || fail "down não fechou o workspace de uma run já encerrada"

# clean: quem o mark protegeu continua protegido, e a pasta em uso fica
up c
lane c c1
commita c1
git -C "$P" merge -q --no-edit tropa/c1
status "$(tab c c1)" working
"$TROPA" mark c c1 merged 2>/dev/null
espera_rc 1 "$TROPA" clean c c1
{ [ -d "$WTS/proj-c1" ] && [ -e "$H/tabs/$(tab c c1)" ]; } || fail "clean passou por cima de um agente trabalhando"
# o agente saiu e ficou só o shell, numa aba que o herdr não fecha
echo "x||unknown|$WTS/proj-c1" >"$H/tabs/$(tab c c1)"
espera_rc 1 env FAKE_FAIL="tab close" "$TROPA" clean c c1
[ -d "$WTS/proj-c1" ] || fail "clean removeu a worktree com a aba ainda aberta"
echo "claude do Andre|andre|working|$WTS/proj-c1/sub" >"$H/tabs/wD:t5"
"$TROPA" down c | jq -e '.kept == [{task: "c1", worktree: .kept[0].worktree, reason: "in-use"}]' >/dev/null || fail "down removeu a pasta onde há um agente"
espera_rc 1 "$TROPA" clean c c1
rm "$H/tabs/wD:t5"
"$TROPA" down c | jq -e '.cleaned == ["c1"]' >/dev/null || fail "down não limpou depois que a pasta ficou livre"
}

parte_interrompido() {
# correção morta no meio da abertura: ninguém digita no agente que já está lá
up f
lane f f1
"$TROPA" mark f f1 handed-over >/dev/null
(FAKE_KILL_MID=1 "$TROPA" fix f f1 --file "$TMP/fix.md" --force) >/dev/null 2>&1 || true
[ "$(tabs_de f f1)$(sq f .tasks.f1.step.name)" = 1exec1 ] || fail "o fix interrompido chegou ao fim; o caso não testa nada"
antes="$(fecha 'pane run .*')"
for c in "fix f f1 --file $TMP/fix.md --force" "review f f1 --force" "prompt f f1 --exec oi"; do
  # shellcheck disable=SC2086
  espera_rc 1 "$TROPA" $c
  grep -q 'tropa recall f f1' "$TMP/err" || fail "não disse como sair da abertura interrompida: $c"
done
[ "$(fecha 'pane run .*')" = "$antes" ] || fail "digitou no painel de um agente vivo"
"$TROPA" recall f f1 >/dev/null
"$TROPA" fix f f1 --file "$TMP/fix.md" --force >/dev/null || fail "fix não voltou a funcionar depois do recall"
# o mesmo painel com outro agente, sem a marca de abertura
echo ok >"$(sq f .tasks.f1.step.expect)"
echo "x|outro|working" >"$H/tabs/$(tab f f1)"
"$TROPA" wait f f1 --timeout 1000 >/dev/null 2>&1 || true
espera_rc 1 "$TROPA" fix f f1 --file "$TMP/fix.md" --force
grep -q 'tem um agente que não é o do passo' "$TMP/err" || fail "fix digitaria no painel de outro agente"
"$TROPA" down f --force >/dev/null

# run headless: recall derruba o passo, e down --force encerra com um rodando
HERDR_ENV=0 "$TROPA" up hl --repo "$P" --headless >/dev/null
passo_preso() { # <tarefa>: deploy em background com um CLI que não volta
  FAKE_MUSE_SLEEP=300 "$TROPA" deploy hl "$1" --dino muse --spec "$TMP/spec.md" --force >/dev/null 2>&1 &
  for _ in {1..100}; do
    if pgrep -P "$(cat "$XDG_STATE_HOME/tropa/hl/$1/exec1.pid" 2>/dev/null || echo 0)" -x timeout >/dev/null; then return 0; fi
    sleep 0.1
  done
  fail "o passo headless não começou"
}
passo_parou() { # <tarefa>: o runner sai logo; senão derruba, para o teste falhar e não pendurar
  local runner="$XDG_STATE_HOME/tropa/hl/$1/exec1.sh"
  for _ in {1..50}; do pgrep -f "$runner" >/dev/null || return 0; sleep 0.1; done
  pkill -TERM -P "$(cat "${runner%.sh}.pid")" -x timeout || true
  return 1
}
passo_preso b1
espera_rc 9 "$TROPA" down hl
grep -q 'em campo: b1' "$TMP/err" || fail "down não disse que lane segura a run"
espera_rc 0 "$TROPA" recall hl b1
passo_parou b1 || fail "recall deixou o passo headless rodando"
passo_preso b2
espera_rc 0 "$TROPA" down hl --force
{ [ "$(sq hl .closed)" = true ] && passo_parou b2; } || fail "down --force não encerrou a run headless"
}

parte_sweep() {
up a
lane a m1
"$TROPA" mark a m1 merged >/dev/null
up s1 # zerada
lane s1 p1
"$TROPA" mark s1 p1 merged >/dev/null
up s2 # parada no meio
lane s2 p2
up s3 # recente
lane s3 p3
echo '[{"task":"p9","status":"queued"}]' >"$XDG_STATE_HOME/tropa/s1/queue.json"
for r in a s1 s2; do velha "$r" '2 hours ago'; done
"$TROPA" sweep --dry-run | jq -e 'map(.run) == ["a"] and .[0].action == "would-close"' >/dev/null || fail "sweep escolheu errado"
[ "$(sq a .closed)" = false ] || fail "sweep --dry-run encerrou uma run"
rm "$XDG_STATE_HOME/tropa/s1/queue.json"
velha s1 '2 hours ago'
velha s2 '20 hours ago'
acao() { "$TROPA" sweep --dry-run 2>/dev/null | jq -r --arg r "$1" '.[] | select(.run == $r) | .action'; }
for s in working unknown; do
  status "$(tab s2 p2)" "$s"
  [[ "$(acao s2)" = skip:* ]] || fail "sweep fecharia um agente $s"
done
status "$(tab s2 p2)" idle
ws s2 >"$H/focus"
[ "$(acao s2)" = "skip: workspace em foco" ] || fail "sweep fecharia o workspace em foco"
echo wD >"$H/focus"
[ -z "$(FAKE_SERVER_DOWN=1 "$TROPA" sweep 2>/dev/null)" ] || fail "sweep agiu com o herdr parado"
# falhou uma vez: a próxima rodada tenta de novo, sem esperar outras 12 horas
espera_rc 1 env FAKE_FAIL="workspace close" "$TROPA" sweep
{ [ "$(sq s2 .closed)" = false ] && [ "$(acao s2)" = would-close ]; } || fail "um sweep que falhou adiou o próximo"
# retomar a run conta como atividade
velha s2 '20 hours ago'
"$TROPA" up s2 --repo "$P" >/dev/null
[ -z "$(acao s2)" ] || fail "sweep fecharia uma run que acabou de ser retomada"
# agente trabalhando no QG
velha s2 '20 hours ago'
divide "$(ws s2):t1" 90 working
[ "$(acao s2)" = "skip: agente trabalhando em aba QG do Flávio" ] || fail "sweep fecharia um agente no QG: $(acao s2)"
junta "$(ws s2):t1"
# o Andre abre o workspace no meio do fechamento
lane s2 p2a
lane s2 p2b
velha s2 '20 hours ago'
echo "ws=$(ws s2); echo \"\$ws\" >'$H/focus'" >"$H/hook"
W="$(ws s2)"
espera_rc 1 "$TROPA" sweep
{ [ -e "$H/ws/$W" ] && [ "$(sq s2 .closed)" = false ]; } || fail "sweep fechou o workspace que o Andre acabou de abrir"
[ -e "$H/tabs/$(tab s2 p2b)" ] || fail "sweep continuou fechando abas com o workspace em foco"
echo wD >"$H/focus"
espera_rc 0 "$TROPA" sweep
{ [ ! -e "$H/ws/$W" ] && [ "$(sq s2 .closed_by)" = sweep ]; } || fail "sweep não fechou a run parada: $(cat "$TMP/out")"
{ [ -d "$WTS/proj-p1" ] && [ -d "$WTS/proj-p2" ]; } || fail "sweep removeu worktree"
[ "$(sq s3 .closed)" = false ] || fail "sweep encerrou uma run recente"
grep -q 'tropa sweep fechou.*tropa reopen s2 --repo' "$XDG_STATE_HOME/tropa/s2/flavio.md" || fail "sweep não deixou recado no diário"
[ "$("$TROPA" sweep)" = "[]" ] || fail "segundo sweep achou o que fazer"
# a run fechada pelo sweep continua à vista até alguém limpar ou retomar
"$TROPA" runs | jq -e '[.[] | select(.closed_by == "sweep") | .run] | index("s1") != null and index("s2") != null' >/dev/null \
  || fail "runs escondeu a run fechada pelo sweep"
"$TROPA" down s1 | jq -e '.cleaned == ["p1"]' >/dev/null || fail "down não limpou o que o sweep fechou"
"$TROPA" runs | jq -e 'map(.run) | index("s1") == null' >/dev/null || fail "runs continuou listando a run já limpa"
"$TROPA" reopen s2 --repo "$P" >/dev/null
[ "$(sq s2 '.closed_by // "nada"')" = nada ] || fail "reopen não apagou a marca do sweep"
}

parte_donos() {
# outra run abriu a mesma tarefa depois que esta limpou a dela
up x1
lane x1 q1
"$TROPA" mark x1 q1 merged >/dev/null
"$TROPA" clean x1 q1 >/dev/null
up x2
lane x2 q1
"$TROPA" down x1 | jq -e '.cleaned == [] and .kept == []' >/dev/null || fail "down reivindicou a worktree de outra run"
espera_rc 1 "$TROPA" clean x1 q1
# sem a marca de dono (worktree aberta por um tropa antigo), vale o "já limpei"
rm "$(git -C "$WTS/proj-q1" rev-parse --absolute-git-dir)/tropa-lane"
"$TROPA" down x1 | jq -e '.cleaned == [] and .kept == []' >/dev/null || fail "down reivindicou uma worktree que já tinha limpado"
# e sem o "já limpei" (alguém apagou a pasta à mão), vale a marca de dono
up x3
lane x3 q3
git -C "$P" worktree remove "$WTS/proj-q3" && git -C "$P" branch -q -D tropa/q3
lane x2 q3
"$TROPA" down x3 | jq -e '.cleaned == [] and .kept == []' >/dev/null || fail "down levou a worktree que outra run abriu no mesmo caminho"
[ -d "$WTS/proj-q3" ] || fail "a worktree da outra run sumiu"
{ [ -d "$WTS/proj-q1" ] && git -C "$P" rev-parse -q --verify refs/heads/tropa/q1 >/dev/null; } || fail "a worktree de outra run foi removida"

# deploy morto no meio da abertura: a aba é da tropa, e o down a fecha
(FAKE_KILL_START=1 deploy x2 q2) 2>/dev/null || true
[ "$(sq x2 .tasks.q2.step)" = null ] || fail "o deploy interrompido chegou ao fim; o caso não testa nada"
[ "$(tabs_de x2 q2)" = 1 ] || fail "deploy interrompido não registrou a aba"
"$TROPA" down x2 | jq -e '.workspace == "closed"' >/dev/null || fail "a aba de um deploy interrompido virou alheia"

# ---------------------------------------------------------------- módulo do timer
(
  export HOME="$TMP/home3"
  mkdir -p "$HOME/.local/bin" "$TMP/sysbin"
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\necho "$*" >>"$SYSTEMCTL_LOG"\n' >"$TMP/sysbin/systemctl"
  chmod +x "$TMP/sysbin/systemctl"
  export PATH="$TMP/sysbin:$PATH" SYSTEMCTL_LOG="$TMP/systemctl.log"
  : >"$SYSTEMCTL_LOG"
  M="$ROOT/install/apps/88-tropa-sweep.sh"
  espera_rc 1 bash "$M"
  printf '#!/usr/bin/env bash\necho "tropa 0.3.1"\n' >"$HOME/.local/bin/tropa"
  chmod +x "$HOME/.local/bin/tropa"
  espera_rc 1 bash "$M"
  ! grep -q enable "$SYSTEMCTL_LOG" || fail "módulo ligou o timer com um tropa sem sweep"
  cp "$TPL/tropa" "$HOME/.local/bin/tropa"
  espera_rc 0 bash "$M"
  grep -q 'enable --now ezomar-tropa-sweep.timer' "$SYSTEMCTL_LOG" || fail "módulo não ligou o timer"
  [ -f "$HOME/.config/systemd/user/ezomar-tropa-sweep.service" ] || fail "módulo não instalou o serviço"
)
}

"parte_$1"
echo "tropa-fim $1: ok"
