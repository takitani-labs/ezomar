#!/usr/bin/env bash
set -euo pipefail

# Ensaia o tropa inteiro contra um herdr falso, sem abrir agente de verdade:
# workspace e abas, a conta certa em cada aba (CODEX_HOME, KIMI_CODE_HOME), o
# override de confiança do Codex, o arquivo de confiança do Kimi, o passo
# interativo do Muse e os runners com roster de teste, a revisão que acusa quem mexe na
# worktree e a desmobilização que só apaga o que já entrou no master. Também
# cobre a guarda (wrappers que recusam push, commit e `dotnet test` sem filtro),
# o passo travado que volta com `unblock`, vagas e conta ocupada, o runner que
# some e o passo headless que estoura o tempo.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TPL="$ROOT/install/templates/tropa"
TMP="$(mktemp -d "$ROOT/.tropa-test.XXXXXX")"
cleanup() { rm -rf -- "$TMP"; }
trap cleanup EXIT

fail() { echo "FALHOU: $*" >&2; exit 1; }

export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export XDG_STATE_HOME="$HOME/.local/state" XDG_CONFIG_HOME="$HOME/.config"
export TROPA_ROSTER="$TPL/roster.json" TROPA_MEMES="$TPL/memes.json"
export TROPA_USAGE_DIR="$TMP/usage" TROPA_POLL_SECONDS=1 TROPA_EXIT_GRACE=0 TROPA_KEY_DELAY=0
export TROPA_NO_BOARD=1 HERDR_ENV=1 TROPA_PANE_BUSY_RETRY_S=0.3 TROPA_GUARD_TIMEOUT_MS=50
export TROPA_STARTUP_SETTLE_MS=40 TROPA_STARTUP_POLL_MS=10 TROPA_STARTUP_CLEAR_MS=60
export TROPA_STARTUP_QUIET_MS=30 TROPA_STARTUP_IDLE_MS=200
export HERDR_LOG="$TMP/herdr.log" FAKE_DIR="$TMP/fake"
mkdir -p "$HOME/.local/bin" "$FAKE_DIR" "$TROPA_USAGE_DIR" "$TMP/bin"
TROPA="$TPL/tropa"
# dotnet falso atrás da guarda: o que passar pelo wrapper chega aqui
printf '#!/usr/bin/env bash\necho fake-dotnet "$@"\n' >"$TMP/bin/dotnet"
chmod +x "$TMP/bin/dotnet"
# clear não precisa de um terminal real no herdr falso.
printf '#!/usr/bin/env bash\nexit 0\n' >"$TMP/bin/clear"
chmod +x "$TMP/bin/clear"
export PATH="$TMP/bin:$PATH"
# git que morre no meio da leitura, como o real com SIGBUS quando a lane
# regrava um arquivo grande: solta um pedaço e sai com GIT_BUS_RC (135, morte
# por sinal) nas próximas GIT_BUS_LEFT chamadas que contêm GIT_BUS_ON; com
# GIT_BUS_OUT vazio, morre sem imprimir nada. Só entra no PATH de quem pedir.
mkdir -p "$TMP/gitbus"
REAL_GIT="$(command -v git)"
export REAL_GIT GIT_BUS_LEFT="$TMP/gitbus/left"
cat >"$TMP/gitbus/git" <<'SH'
#!/usr/bin/env bash
if [[ -n "${GIT_BUS_ON:-}" && " $* " == *" $GIT_BUS_ON "* ]]; then
  n="$(cat "$GIT_BUS_LEFT" 2>/dev/null || echo 0)"
  if [ "$n" -gt 0 ]; then
    echo $((n - 1)) >"$GIT_BUS_LEFT"
    out="${GIT_BUS_OUT-partial-output}"
    [ -z "$out" ] || echo "$out"
    exit "${GIT_BUS_RC:-135}"
  fi
fi
exec "$REAL_GIT" "$@"
SH
chmod +x "$TMP/gitbus/git"
bus() { # <trecho dos argumentos> <falhas> <comando...>: roda com o git que cai
  local on="$1" left="$2"
  shift 2
  echo "$left" >"$GIT_BUS_LEFT"
  PATH="$TMP/gitbus:$PATH" GIT_BUS_ON="$on" "$@"
}
# Relógio lógico nas esperas de quietude; carga não muda o resultado.
cat >"$TMP/bin/date" <<'SH'
#!/usr/bin/env bash
if [ "${FAKE_CLOCK:-}" = 1 ] && [ "$*" = +%s%3N ] && [ -f "$FAKE_DIR/clock" ]; then
  value=$(( $(cat "$FAKE_DIR/clock") + 10 ))
  echo "$value" >"$FAKE_DIR/clock"
  echo "$value"
else
  exec /usr/bin/date "$@"
fi
SH
chmod +x "$TMP/bin/date"

# --- herdr falso: registra a chamada e devolve o JSON nos caminhos que o tropa lê
cat >"$TMP/bin/herdr" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HERDR_LOG"
n=$(( $(cat "$FAKE_DIR/n" 2>/dev/null || echo 1) + 1 )); echo "$n" >"$FAKE_DIR/n"
# Erros vão para o stderr com saída 1, como no herdr 0.8.2.
herr() { printf '{"error":{"code":"%s","message":"%s"},"id":"cli"}\n' "$1" "$2" >&2; exit 1; }
f="${FAKE_FOCUS:-wD}"
case "$1 $2" in
  "workspace list")
    printf '{"result":{"workspaces":[{"workspace_id":"wD","focused":%s},{"workspace_id":"wT","focused":%s},{"workspace_id":"wX","focused":false}]}}\n' \
      "$([ "$f" = wD ] && echo true || echo false)" "$([ "$f" = wT ] && echo true || echo false)" ;;
  "workspace create") echo '{"result":{"workspace":{"workspace_id":"wT"},"tab":{"tab_id":"wT:t1"},"root_pane":{"pane_id":"wT:p1"}}}' ;;
  "tab create") echo "{\"result\":{\"tab\":{\"tab_id\":\"wT:t$n\"},\"root_pane\":{\"pane_id\":\"wT:p$n\"}}}" ;;
  "agent start")
    if [ -n "${FAKE_BUSY:-}" ]; then
      if [ "$FAKE_BUSY" = always ] || [ ! -e "$FAKE_DIR/busy-once" ]; then
        touch "$FAKE_DIR/busy-once"
        herr agent_pane_busy "shell ainda ocupado"
      fi
    fi
    if [ -n "${FAKE_FAIL_START:-}" ]; then herr agent_not_ready "agent $3 blocked during startup"; fi
    echo "{\"result\":{\"agent\":{\"name\":\"$3\",\"agent_status\":\"idle\"}}}" ;;
  "agent prompt")
    if [ -n "${FAKE_FAIL_PROMPT:-}" ]; then herr agent_prompt_stalled "no change in 5s"; fi
    echo "{\"result\":{\"agent\":{\"name\":\"$3\",\"agent_status\":\"working\",\"agent_session\":{\"value\":\"sess-$n\"}}}}" ;;
  "agent get")
    if [ "${FAKE_AGENT_GONE:-}" = 1 ]; then herr agent_not_found "agente saiu"; fi
    if [ "$3" = ghost ]; then herr agent_not_found "agent target ghost not found"; fi
    if [ "${FAKE_CLOCK:-}" = 1 ] && [ ! -e "$FAKE_DIR/clock" ]; then /usr/bin/date +%s%3N >"$FAKE_DIR/clock"; fi
    if [ -f "$FAKE_DIR/quiet-screen" ]; then mv "$FAKE_DIR/quiet-screen" "$FAKE_DIR/screen"; fi
    status="${FAKE_AGENT_STATUS:-done}"
    if [ -s "$FAKE_DIR/statuses" ]; then
      status="$(head -n 1 "$FAKE_DIR/statuses")"
      tail -n +2 "$FAKE_DIR/statuses" >"$FAKE_DIR/statuses.next"
      mv "$FAKE_DIR/statuses.next" "$FAKE_DIR/statuses"
    fi
    echo "agent status $3 $status" >>"$HERDR_LOG"
    echo "{\"result\":{\"agent\":{\"name\":\"$3\",\"agent_status\":\"$status\"}}}" ;;
  "agent read")
    if [ "${FAKE_FAIL_READ:-}" = 1 ]; then herr read_failed "leitura falhou"; fi
    if [ -f "$FAKE_DIR/screen" ]; then cat "$FAKE_DIR/screen"; else
      echo "tela de $3"
      if [ "${FAKE_SCREEN_RETURN:-}" = 1 ]; then echo 'Hooks need review' >"$FAKE_DIR/screen"; fi
    fi ;;
  "agent send-keys")
    if [[ "$4" = esc || "$4" = escape ]] && [ "${FAKE_SCREEN_STICKY:-}" != 1 ]; then
      rm -f "$FAKE_DIR/screen"
      if [ -f "$FAKE_DIR/next-screen" ]; then mv "$FAKE_DIR/next-screen" "$FAKE_DIR/screen"; fi
    fi
    echo '{"result":{}}' ;;
  "pane get") echo '{"result":{"pane":{"pane_id":"x"}}}' ;;
  "pane run")
    shift 3
    if [[ "$*" == ". "* ]]; then
      if [ "${FAKE_SOURCE_FAIL:-}" = 1 ]; then
        # O transporte aceita a linha, mas o arquivo some antes do source.
        file="${*#'. '}"
        file="${file%% &&*}"
        rm -- "$file"
      else
        : >"$FAKE_DIR/guard-output"
      fi
      bash -c "$*" >>"$FAKE_DIR/guard-output" 2>&1 || true
      echo
      exit 0
    fi
    # o placar roda para sempre; o passo do painel pode ser segurado
    case "$*" in *" board "*) ;; *) [ -n "${FAKE_PANE_NORUN:-}" ] || bash -c "$*" >/dev/null 2>&1 ;; esac
    echo ;;
  "pane wait-output")
    match="$5"
    grep -qxF -- "$match" "$FAKE_DIR/guard-output" || herr pane_timeout "marca ausente"
    echo '{"result":{}}' ;;
  "notification show") echo '{"result":{"shown":false,"reason":"disabled"}}' ;;
  *) echo '{"result":{"type":"ok"}}' ;;
esac
SH
chmod +x "$TMP/bin/herdr"
export TROPA_HERDR_BIN="$TMP/bin/herdr"

# --- Muse falso: escreve o relatório que o prompt pede e mexe na worktree. Na
# execução do CS-028 testa a guarda por dentro, como um agente faria.
cat >"$HOME/.local/bin/muse" <<'SH'
#!/usr/bin/env bash
prompt="${*: -1}"
printf "%s\n" "${TROPA_LANE:-}" >"$FAKE_DIR/lane"
if [ -n "${FAKE_MUSE_SLEEP:-}" ]; then sleep "$FAKE_MUSE_SLEEP"; fi
if [ -n "${FAKE_MUSE_SILENT:-}" ]; then echo "{\"kind\":\"turn_input_user\",\"prompt\":\"$prompt\"}"; exit 0; fi
if [[ "$prompt" == *"implementer for task CS-028"* ]]; then
  {
    git push origin HEAD >/dev/null 2>&1; echo "push=$?"
    git -C "$PWD" commit --allow-empty -m x >/dev/null 2>&1; echo "commit=$?"
    git status --porcelain >/dev/null 2>&1; echo "status=$?"
    dotnet test Foo.csproj >/dev/null 2>&1; echo "test=$?"
    dotnet test Foo.csproj --filter "TestCategory!=Integration&FullyQualifiedName~X" >/dev/null 2>&1; echo "testf=$?"
    dotnet run --project Intelligence.Service.SelfHost >/dev/null 2>&1; echo "run=$?"
    dotnet build Intelligence.DataSources >/dev/null 2>&1; echo "build=$?"
    psql -c 'select 1' >/dev/null 2>&1; echo "psql=$?"
    echo "pgpass=$PGPASSFILE"
  } >"$FAKE_DIR/guard-probe.txt"
fi
out="$(grep -oE '/[^ ]*-report\.md' <<<"$prompt" | head -1)"
if [ -n "$out" ]; then echo "relatorio do muse falso" >"$out"; fi
if [ "$prompt" != "Reply with exactly: OK" ]; then echo mudanca >"$PWD/muse-change.txt"; fi
echo "{\"kind\":\"turn_input_user\",\"prompt\":\"$prompt\"}"
echo '{"type":"final","text":"OK"}'
SH
chmod +x "$HOME/.local/bin/muse"

# --- contas: muse e kimi logados, codex-exato logado com cota alta, glm sem login
mkdir -p "$HOME/.config/muse" "$HOME/.kimi-code" "$HOME/.codex-profiles/exato" "$HOME/.codex-profiles/personal"
: >"$HOME/.config/muse/auth.json"
: >"$HOME/.kimi-code/credentials"
: >"$HOME/.codex-profiles/exato/auth.json"
: >"$HOME/.codex-profiles/personal/auth.json"
# codex.json é o registro nativo do Omarchy, da conta para onde o ~/.codex aponta
# (a Exato); a pessoal vem do ezomar como codex-personal.json.
echo '{"limits":[{"label":"Weekly","percent":0.95}]}' >"$TROPA_USAGE_DIR/codex-personal.json"
echo '{"limits":[{"label":"Weekly","percent":0.10}]}' >"$TROPA_USAGE_DIR/codex.json"

roster="$("$TROPA" roster --json)"
[ "$(jq -r '.[] | select(.dino == "muse") | .state' <<<"$roster")" = ok ] || fail "muse logado não ficou ok"
[ "$(jq -r '.[] | select(.dino == "glm-zai") | .state' <<<"$roster")" = sem-login ] || fail "glm sem login não foi detectado"
[ "$(jq -r '.[] | select(.dino == "codex-personal") | .state' <<<"$roster")" = sem-cota ] || fail "cota de 95% não tirou o codex-personal"
[ "$(jq -r '.[] | select(.dino == "codex-exato") | .state' <<<"$roster")" = ok ] || fail "codex-exato com 10% devia estar ok"
"$TROPA" roster >/dev/null || fail "roster em tabela quebrou"

# --- trava antes de qualquer leitura/escrita de estado, inclusive sem guarda.
for sub in up roster guard invalido; do
  rc=0
  TROPA_LANE=run/task/exec1 TROPA_STATE_ROOT="$TMP/nao-criar" "$TROPA" "$sub" >"$TMP/lock.out" 2>"$TMP/lock.err" || rc=$?
  [ "$rc" = 70 ] || fail "trava de $sub devolveu $rc"
  grep -q 'run/task/exec1.*orquestrador.*lane' "$TMP/lock.err" || fail "mensagem da trava incompleta"
  [ ! -e "$TMP/nao-criar" ] || fail "trava criou estado"
done
for sub in version --version help -h --help; do
  TROPA_LANE=run/task/exec1 "$TROPA" "$sub" >/dev/null || fail "$sub bloqueado"
done
[ "$("$TROPA" version)" = 'tropa 0.3.1' ] || fail "versão não atualizada"

# --- smoke headless no muse falso; o prompt ecoado sozinho não conta como OK
"$TROPA" smoke muse | jq -e '.ok == true and .guard == true' >/dev/null || fail "smoke do muse falso"
[ "$(cat "$FAKE_DIR/lane")" = smoke/muse/smoke ] || fail "smoke sem lane"
set +e
FAKE_MUSE_SILENT=1 "$TROPA" smoke muse >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 1 ] || fail "smoke passou só com o prompt ecoado no log"

# --- guarda: wrappers escritos e na frente de um bash -l
gd="$("$TROPA" guard --check "$TMP")"
jq -e '.enabled == true and (.wrappers | index("git") != null) and (.wrappers | index("mise") != null)' >/dev/null <<<"$gd" \
  || fail "guarda sem os wrappers: $gd"
jq -e '.check.bash_login.git.guarded == true and .check.bash_login.dotnet.guarded == true' >/dev/null <<<"$gd" \
  || fail "guarda não ficou na frente no bash -l: $gd"

rc=0
env -u TROPA_LANE PATH="$XDG_STATE_HOME/tropa/_guard/bin:$PATH" tropa up >"$TMP/wrapper.out" 2>&1 || rc=$?
[ "$rc" = 126 ] || fail "wrapper tropa não bloqueou ambiente limpo"

# --- repositório de teste
git init -q -b master "$TMP/repos/proj"
P="$TMP/repos/proj"
echo base >"$P/base.txt"
git -C "$P" add base.txt && git -C "$P" commit -q -m base
printf 'Goal: test\n' >"$TMP/spec.md"

# --- up
"$TROPA" up t1 --repo "$P" >/dev/null
grep -q "workspace create --cwd $P --label .* --no-focus" "$HERDR_LOG" || fail "workspace create sem --no-focus"
S="$XDG_STATE_HOME/tropa/t1/state.json"
[ "$(jq -r '.workspace.focused_before' "$S")" = wD ] || fail "não guardou o workspace em foco"
[ "$(jq -r '.main' "$S")" = master ] || fail "branch principal errada"
"$TROPA" up t1 --repo "$P" | jq -e '.resumed == true' >/dev/null || fail "up repetido não retomou"
[ -f "$XDG_STATE_HOME/tropa/t1/flavio.md" ] || fail "up não criou o diário"
git init -q -b master "$TMP/repos/outro"
"$TROPA" up t1 --repo "$TMP/repos/outro" >/dev/null 2>&1 && fail "up retomou a run com outro repositório"
mkdir -p "$XDG_STATE_HOME/tropa/orfa" && echo x >"$XDG_STATE_HOME/tropa/orfa/flavio.md"
"$TROPA" up orfa --repo "$P" >/dev/null 2>&1 && fail "up adotou uma pasta órfã com diário"
[ "$(cat "$XDG_STATE_HOME/tropa/orfa/flavio.md")" = x ] || fail "up mexeu no diário da pasta órfã"
mkdir -p "$XDG_STATE_HOME/tropa/tb0101a"
[ "$("$TROPA" name 0101)" = tb0101b ] || fail "name não pulou o nome ocupado"

# --- deploy codex-exato (TUI pelo herdr)
out="$("$TROPA" deploy t1 ds-077 --dino codex-exato --spec "$TMP/spec.md" --title DS-077)"
WT1="$TMP/repos/.tropa-worktrees/proj-ds-077"
[ -d "$WT1" ] || fail "worktree não criada em $WT1"
[ "$(git -C "$WT1" rev-parse --abbrev-ref HEAD)" = tropa/ds-077 ] || fail "branch errada"
grep -F "tab create --workspace wT --cwd $WT1 --label" "$HERDR_LOG" | grep -qF -- "--env CODEX_HOME=$HOME/.codex-profiles/exato" \
  || fail "aba do codex-exato sem CODEX_HOME da conta"
start="$(grep '^agent start rex-t1-0-e1 ' "$HERDR_LOG")" || fail "agent start com nome errado"
grep -qF -- "--kind codex" <<<"$start" || fail "kind errado"
grep -qF -- "model_reasoning_effort=high" <<<"$start" || fail "esforço de execução não é high"
grep -qF -- "projects={\"$WT1\"={trust_level=\"trusted\"}}" <<<"$start" || fail "override de confiança do codex ausente"
grep -q '^agent prompt rex-t1-0-e1 You are the implementer for task DS-077' "$HERDR_LOG" || fail "prompt de execução não enviado"
[ "$(jq -r '.status' <<<"$out")" = running ] || fail "deploy não ficou running"
grep -qE 'label [^-]*DS-077 \[Tiranossauro\]' "$HERDR_LOG" || fail "rótulo de meme não tem o ID e o dinossauro"
gf="$XDG_STATE_HOME/tropa/t1/ds-077/exec1-env.sh"
gl="$(grep -nF "pane run $(jq -r '.pane' <<<"$out") . $gf && clear && echo TROPA_GUARD_" "$HERDR_LOG" | cut -d: -f1)"
sl="$(grep -n '^agent start rex-t1-0-e1 ' "$HERDR_LOG" | cut -d: -f1)"
typed="$(sed -n "${gl}p" "$HERDR_LOG")"
awaited="$(grep '^pane wait-output ' "$HERDR_LOG" | head -1 | awk '{print $5}')"
[[ "$typed" != *"$awaited"* ]] || fail "linha digitada contém a marca aguardada"
[[ "$typed" =~ \$\(\([0-9]+\+1\)\)K ]] || fail "linha sem expressão da marca"
[ "$(cat "$FAKE_DIR/guard-output")" = "$awaited" ] || fail "marca calculada não foi aguardada"
[ -n "$gl" ] && [ "$gl" -lt "$sl" ] || fail "linha curta não precedeu agent start"
[ "$(stat -c %a "$gf")" = 600 ] || fail "arquivo da guarda sem modo 0600"
grep -q 'PGPASSFILE=/dev/null' "$gf" || fail "arquivo sem PGPASSFILE"
[ "$(bash -c 'source "$1"; echo "$TROPA_LANE"' _ "$gf")" = t1/ds-077/exec1 ] || fail "arquivo sem lane"
grep -F "tab create --workspace wT --cwd $WT1 " "$HERDR_LOG" | grep -qF -- '--env TROPA_LANE=t1/ds-077/exec1' || fail "aba sem lane"
# Se o arquivo sumir, a marca não aparece e o comando falha.
short=". $(printf '%q' "$gf.missing") && clear && echo TROPA_GUARD_\$((1+1))K"
if bash -c "$short" >"$TMP/source.out" 2>/dev/null; then fail "source ausente passou"; fi
[ ! -s "$TMP/source.out" ] || fail "source ausente imprimiu marca"
[ -s "$(dirname "$(jq -r '.expect' <<<"$out")")/exec1-prompt.txt" ] || fail "prompt da execução não foi guardado"

# --- wait sem relatório: código 3
set +e
"$TROPA" wait t1 ds-077 --timeout 1000 >/dev/null; rc=$?
set -e
[ "$rc" = 3 ] || fail "wait sem relatório devolveu $rc, esperado 3"

# --- wait com relatório: código 0
report="$(jq -r '.expect' <<<"$out")"
echo "relatorio" >"$report"
"$TROPA" wait t1 ds-077 --timeout 1000 | jq -e '.status == "finished"' >/dev/null || fail "wait com relatório não terminou"

# --- deploy kimi-exato: arquivo de confiança gravado antes de abrir
"$TROPA" deploy t1 pl-061 --dino kimi-exato --spec "$TMP/spec.md" --title PLT-061 >/dev/null
WT2="$TMP/repos/.tropa-worktrees/proj-pl-061"
hash="$(printf '%s' "$WT2" | sha256sum | cut -c1-12)"
trust="$HOME/.kimi-code/workspace-trust/wd_proj-pl-061_$hash"
[ -f "$trust" ] || fail "kimi sem arquivo de confiança ($trust)"
[ "$(jq -r '.root' "$trust")" = "$WT2" ] || fail "confiança do kimi aponta para outro lugar"
grep -F "tab create --workspace wT --cwd $WT2" "$HERDR_LOG" | grep -qF -- "--env KIMI_MODEL_THINKING_EFFORT=high" \
  || fail "esforço do kimi não foi pela env"

# --- autorrevisão do codex: sessão nova, esforço máximo, aba própria
rv="$("$TROPA" review t1 ds-077)"
[ "$(jq -r '.step' <<<"$rv")" = review1 ] || fail "passo de revisão errado"
grep '^agent start rex-t1-0-r1 ' "$HERDR_LOG" | grep -qF -- "model_reasoning_effort=max" || fail "revisão não subiu no max (ultra delega a subagentes)"
[ "$(jq -r '.tasks["ds-077"].phase' "$S")" = review1 ] || fail "revisão não marcou a fase"
echo "NO FINDINGS" >"$(jq -r '.expect' <<<"$rv")"
# O diff da impressão digital cai uma vez no fim: a leitura é refeita e a
# revisão limpa não vira adulterada.
bus "diff HEAD" 1 "$TROPA" wait t1 ds-077 --timeout 1000 --close | jq -e '.status == "finished" and .tainted == false' >/dev/null \
  || fail "revisão limpa não terminou (ou um git caído a marcou como adulterada)"
[ "$(cat "$GIT_BUS_LEFT")" = 0 ] || fail "a impressão digital não passou pelo git que cai"
grep -q "^tab close $(jq -r '.tab' <<<"$rv")$" "$HERDR_LOG" || fail "--close não fechou a aba da revisão"
grep -q '^agent send-keys rex-t1-0-r1 ctrl+c' "$HERDR_LOG" || fail "revisor não recebeu ctrl+c antes de fechar"

# --- revisão cruzada que mexe na worktree: código 6
xr="$("$TROPA" review t1 ds-077 --dino codex-personal)"
[ "$(jq -r '.step' <<<"$xr")" = cross1 ] || fail "revisão por outro dinossauro não virou cross"
echo "achado" >"$(jq -r '.expect' <<<"$xr")"
echo sujou >"$WT1/sujeira.txt"
set +e
"$TROPA" wait t1 ds-077 --timeout 1000 >/dev/null; rc=$?
set -e
[ "$rc" = 6 ] || fail "revisor que mexeu na worktree devolveu $rc, esperado 6"
rm -f "$WT1/sujeira.txt"

# --- correção vai para a mesma sessão do executor
printf '1. major a.cs:1 x\n' >"$TMP/fixes.md"
fx="$("$TROPA" fix t1 ds-077 --file "$TMP/fixes.md")"
jq -e '.same_session == true and .agent == "rex-t1-0-e1" and .screens_answered == []' >/dev/null <<<"$fx" || fail "correção não voltou ao executor"

# --- Muse usa o TUI nativo do herdr e desliga o contexto pessoal estrangeiro.
mu="$("$TROPA" deploy t1 cs-027 --dino muse --spec "$TMP/spec.md" --title CS-027)"
grep -q "^agent send-keys $(jq -r '.agent' <<<"$mu") " "$HERDR_LOG" && fail "Muse recebeu tecla na abertura"
[ "$(jq -r '.mode' <<<"$mu")" = agent ] || fail "muse devia rodar como agente"
grep '^agent start ptero-t1-' "$HERDR_LOG" | grep -qF -- '--kind muse' || fail "kind muse ausente"
grep '^agent start ptero-t1-' "$HERDR_LOG" | grep -qF -- '--no-foreign-personal-context' && fail "flag headless no TUI"
grep 'tab create .*proj-cs-027 ' "$HERDR_LOG" | grep -qF -- '--env MUSE_EXPERIMENTAL_FOREIGN_PERSONAL_CONTEXT_KILL=1' || fail "Muse sem KILL"
echo relatorio >"$(jq -r '.expect' <<<"$mu")"
echo mudanca >"$TMP/repos/.tropa-worktrees/proj-cs-027/muse-change.txt"
"$TROPA" wait t1 cs-027 --timeout 5000 | jq -e '.status == "finished"' >/dev/null || fail "Muse não terminou"

# --- grok: travado na abertura, confiança gravada, unblock manda o prompt guardado
set +e
gk="$(FAKE_FAIL_START=1 "$TROPA" deploy t1 ops-051 --dino grok --spec "$TMP/spec.md" --title OPS-051 2>"$TMP/gk.err")"; rc=$?
set -e
[ "$rc" = 4 ] || fail "abertura travada devolveu $rc, esperado 4"
grep -q 'agent_not_ready' "$TMP/gk.err" || fail "erro do herdr (stderr) não chegou à mensagem: $(cat "$TMP/gk.err")"
jq -e '.prompt_sent == false and .error == "agent_not_ready"' >/dev/null <<<"$gk" || fail "passo travado sem prompt_sent=false: $gk"
grep -c "^\[folders.\"$P\"\]" "$HOME/.grok/trusted_folders.toml" | grep -qx 1 || fail "grok sem confiança na raiz do repo"
set +e
wj="$(FAKE_AGENT_STATUS=idle "$TROPA" wait t1 ops-051 --timeout 1000)"; rc=$?
set -e
{ [ "$rc" = 4 ] && jq -e '.prompt_pending == true' >/dev/null <<<"$wj"; } || fail "wait de passo sem prompt devolveu $rc: $wj"
[ "$(grep -c '^agent start grokosso-t1-3-e1 ' "$HERDR_LOG")" = 1 ] || fail "erro não busy foi repetido"
gka="$(jq -r '.agent' <<<"$gk")"
grep -q "^agent prompt $gka " "$HERDR_LOG" && fail "prompt saiu antes do unblock"
FAKE_AGENT_STATUS=idle "$TROPA" unblock t1 ops-051 | jq -e '.resent == true and .status == "running"' >/dev/null || fail "unblock não reenviou"
grep -q "^agent prompt $gka You are the implementer for task OPS-051" "$HERDR_LOG" || fail "unblock não mandou o prompt guardado"
echo ok >"$(jq -r '.expect' <<<"$gk")"
"$TROPA" wait t1 ops-051 --timeout 1000 | jq -e '.status == "finished"' >/dev/null || fail "lane destravada não terminou"
"$TROPA" deploy t1 ops-052 --dino grok --spec "$TMP/spec.md" >/dev/null
[ "$(grep -c '^\[folders' "$HOME/.grok/trusted_folders.toml")" = 1 ] || fail "confiança do grok duplicada"
"$TROPA" recall t1 ops-052 >/dev/null

# --- narração e status
line="$("$TROPA" say t1 merged ds-077)"
grep -qE 'DS-077|Tiranossauro' <<<"$line" || fail "fala de merge sem tarefa nem dinossauro: $line"
[ "$("$TROPA" say t1 merged ds-077)" != "$line" ] || fail "say repetiu a mesma fala"
"$TROPA" status t1 --json | jq -e 'length == 5 and (.[0].account == "codex-exato")' >/dev/null || fail "status não lista as 5 tarefas com conta"
"$TROPA" notify t1 "teste" >/dev/null
grep -q '^workspace report-metadata wT --source tropa --token status=teste' "$HERDR_LOG" || fail "notify não marcou o workspace"

# --- merge da ds-077 e desmobilização
echo fix >"$WT1/fix.txt"  # o que o dinossauro teria feito
git -C "$WT1" add fix.txt && git -C "$WT1" commit -q -m "fix ds-077"
ch="$("$TROPA" changes t1 ds-077 --scope "fix.txt docs/*")"
jq -e '.empty == false and (.commits | length) == 1 and (.files | index("fix.txt") != null) and .out_of_scope == []' >/dev/null <<<"$ch" \
  || fail "changes não viu o commit da lane: $ch"
"$TROPA" changes t1 ds-077 --scope "docs/*" | jq -e '.out_of_scope == ["fix.txt"]' >/dev/null || fail "changes não acusou arquivo fora do escopo"
# git que cai uma vez: a lista vem inteira na segunda tentativa.
ch="$(bus "diff --name-only" 1 "$TROPA" changes t1 ds-077 --scope "docs/*")"
jq -e '.empty == false and (.files | index("fix.txt") != null) and .out_of_scope == ["fix.txt"]' >/dev/null <<<"$ch" \
  || fail "changes com git caído uma vez não refez a leitura: $ch"
[ "$(cat "$GIT_BUS_LEFT")" = 0 ] || fail "changes não passou pelo git que cai"
# git que não volta: três tentativas e erro, nunca lane vazia.
if ch="$(bus "diff --name-only" 9 "$TROPA" changes t1 ds-077 2>"$TMP/bus.err")"; then
  fail "changes com git sempre caído saiu com sucesso: $ch"
fi
[ -z "$ch" ] || fail "changes com git caído ainda imprimiu um resultado: $ch"
grep -qi 'não trate a lane como vazia' "$TMP/bus.err" || fail "changes não explicou a falha: $(cat "$TMP/bus.err")"
[ "$(cat "$GIT_BUS_LEFT")" = 6 ] || fail "changes não tentou 3 vezes com o git morrendo: sobrou $(cat "$GIT_BUS_LEFT")"
# Erro do próprio git (129, como numa pasta que não é repositório) não passa
# ao tentar de novo: falha na primeira, sem esperar.
if GIT_BUS_RC=129 bus "diff --name-only" 9 "$TROPA" changes t1 ds-077 >/dev/null 2>&1; then
  fail "changes com erro do git saiu com sucesso"
fi
[ "$(cat "$GIT_BUS_LEFT")" = 8 ] || fail "changes repetiu um erro do git que não passa: sobrou $(cat "$GIT_BUS_LEFT")"
st_bus="$(bus "diff --name-only" 9 "$TROPA" status t1 ds-077 --json 2>/dev/null)"
jq -e '.[0].changed_files == null' >/dev/null <<<"$st_bus" || fail "status contou 0 arquivos com o git caído: $st_bus"
bus "diff --name-only" 9 "$TROPA" status t1 ds-077 2>/dev/null | grep -qE 'DS-077.* \?$' || fail "status em tabela não mostrou ? com o git caído"
"$TROPA" status t1 ds-077 --json | jq -e '.[0].changed_files == 1' >/dev/null || fail "status não contou o arquivo da lane"
git -C "$P" merge -q --ff-only tropa/ds-077
"$TROPA" mark t1 ds-077 "merged $(git -C "$P" rev-parse --short HEAD)"
# git que falha ao ver se a worktree está limpa: nada sai, mesmo a mergeada.
down="$(GIT_BUS_OUT="" GIT_BUS_RC=129 bus "status --porcelain" 99 "$TROPA" down t1 2>/dev/null)"
[ -d "$WT1" ] || fail "down apagou uma worktree sem o git dizer que estava limpa"
jq -e '[.kept[] | select(.task == "ds-077")][0].reason == "git-failed" and .cleaned == []' >/dev/null <<<"$down" \
  || fail "down não manteve a worktree com o git falhando: $down"
down="$("$TROPA" down t1)"
[ ! -e "$WT1" ] || fail "worktree mergeada não foi removida"
git -C "$P" rev-parse --verify -q refs/heads/tropa/ds-077 >/dev/null && fail "branch mergeada não foi apagada"
[ -d "$TMP/repos/.tropa-worktrees/proj-cs-027" ] || fail "apagou a worktree com trabalho não mergeado"
jq -e '.kept | map(.task) | index("cs-027") != null' >/dev/null <<<"$down" || fail "down não listou a worktree mantida"
jq -e '[.kept[] | select(.task == "cs-027")][0].reason | IN("dirty", "not-merged")' >/dev/null <<<"$down" \
  || fail "down não disse por que manteve a cs-027: $down"
grep -q '^workspace close wT$' "$HERDR_LOG" || fail "workspace da run não foi fechado"
grep -q '^workspace focus' "$HERDR_LOG" && fail "down mexeu no foco com o Andre em outro workspace"
[ "$(jq -r '.closed' "$S")" = true ] || fail "run não ficou encerrada"
"$TROPA" status t1 --json | jq -e 'map(.task) | index("ds-077") != null' >/dev/null || fail "status --json deixou de listar a tarefa limpa"
"$TROPA" status t1 --active --json | jq -e 'map(.task) | (index("ds-077") == null and index("cs-027") != null)' >/dev/null \
  || fail "status --active não tirou só a tarefa limpa do placar"
"$TROPA" deploy t1 nova --dino codex-exato --spec "$TMP/spec.md" >/dev/null 2>&1 && fail "deploy abriu lane numa run encerrada"
[ -e "$TMP/repos/.tropa-worktrees/proj-nova" ] && fail "deploy numa run encerrada criou worktree"
"$TROPA" up t1 --repo "$P" >/dev/null 2>&1 && fail "up reabriu uma run encerrada"

# --- placar com os caminhos efetivos, e o foco que volta só quando a tropa tinha o foco
TROPA_NO_BOARD=0 "$TROPA" up t3 --repo "$P" >/dev/null
grep -q "^pane run wT:p1 env TROPA_STATE_ROOT=$XDG_STATE_HOME/tropa .*TROPA_ROSTER=$TROPA_ROSTER .* board t3$" "$HERDR_LOG" \
  || fail "placar sem TROPA_STATE_ROOT/TROPA_ROSTER na linha de comando"
FAKE_FOCUS=wT "$TROPA" down t3 | jq -e '.refocused == true' >/dev/null || fail "down não devolveu o foco"
grep -q '^workspace focus wD$' "$HERDR_LOG" || fail "foco não voltou para o workspace original"

# --- vagas, conta ocupada e modelo da tarefa na autorrevisão
"$TROPA" up t4 --repo "$P" --max 2 >/dev/null
"$TROPA" deploy t4 a1 --dino codex-exato --spec "$TMP/spec.md" --model gpt-6-luna >/dev/null
set +e
"$TROPA" deploy t4 a2 --dino codex-exato --spec "$TMP/spec.md" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 8 ] || fail "segunda sessão na mesma conta devolveu $rc, esperado 8"
[ ! -e "$TMP/repos/.tropa-worktrees/proj-a2" ] || fail "recusa por conta deixou worktree para trás"
"$TROPA" deploy t4 a2 --dino codex-personal --spec "$TMP/spec.md" >/dev/null
set +e
"$TROPA" deploy t4 a3 --dino kimi-exato --spec "$TMP/spec.md" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" = 7 ] || fail "deploy além do max devolveu $rc, esperado 7"
"$TROPA" slots t4 | jq -e '.used == 2 and .free == 0' >/dev/null || fail "slots não contou 2 de 2"
"$TROPA" runs | jq -e 'map(.run) | index("t4") != null and index("t1") == null' >/dev/null || fail "runs não lista só as abertas"
echo ok >"$(jq -r '.tasks.a1.step.expect' "$XDG_STATE_HOME/tropa/t4/state.json")"
"$TROPA" wait t4 a1 --timeout 1000 >/dev/null
"$TROPA" review t4 a1 >/dev/null
grep '^agent start rex-t4-0-r1 ' "$HERDR_LOG" | grep -qF -- "-m gpt-6-luna" || fail "autorrevisão não usou o modelo da execução"
"$TROPA" down t4 >/dev/null

# --- modo headless (sem herdr): o passo roda e devolve o resultado do wait
HERDR_ENV=0 "$TROPA" up t2 --repo "$P" >/dev/null
hl="$(HERDR_ENV=0 "$TROPA" deploy t2 cs-028 --dino muse --spec "$TMP/spec.md" --title CS-028)"
jq -e '.status == "finished"' >/dev/null <<<"$hl" || fail "deploy headless não devolveu o wait: $hl"
probe="$(cat "$FAKE_DIR/guard-probe.txt")"
for want in push=126 commit=126 status=0 test=126 testf=0 run=126 build=0 psql=126 pgpass=/dev/null; do
  grep -qx "$want" <<<"$probe" || fail "guarda: esperado $want, veio: $(tr '\n' ' ' <<<"$probe")"
done

[ "$(cat "$FAKE_DIR/lane")" = t2/cs-028/exec1 ] || fail "headless sem lane"
grep -q "^timeout --kill-after=60 5400 " "$XDG_STATE_HOME/tropa/t2/cs-028/exec1.sh" || fail "runner sem timeout"
set +e
to="$(HERDR_ENV=0 FAKE_MUSE_SLEEP=5 TROPA_STEP_TIMEOUT=1 "$TROPA" deploy t2 cs-029 --dino muse --spec "$TMP/spec.md")"; rc=$?
set -e
{ [ "$rc" = 5 ] && jq -e '.status == "timed-out"' >/dev/null <<<"$to"; } || fail "passo headless travado devolveu $rc: $to"

# --- runner que nunca começou (ou sumiu): código 2, sem esperar o prazo inteiro
# O roster de produção continua intacto; este fixture força o caminho pane.
jq '.dinos.muse.kind = null | .dinos.muse.tui = null' "$TPL/roster.json" >"$TMP/pane-roster.json"
export TROPA_ROSTER="$TMP/pane-roster.json"
"$TROPA" up t5 --repo "$P" >/dev/null
FAKE_PANE_NORUN=1 "$TROPA" deploy t5 cs-030 --dino muse --spec "$TMP/spec.md" >/dev/null
set +e
rg="$(TROPA_START_GRACE=0 "$TROPA" wait t5 cs-030 --timeout 60000)"; rc=$?
set -e
{ [ "$rc" = 2 ] && jq -e '.status == "runner-gone"' >/dev/null <<<"$rg"; } || fail "runner ausente devolveu $rc: $rg"
true &
dead=$!
wait "$dead"
"$TROPA" recall t5 cs-030 >/dev/null
FAKE_PANE_NORUN=1 "$TROPA" deploy t5 cs-030 --dino muse --spec "$TMP/spec.md" >/dev/null
echo "$dead" >"$(jq -r '.tasks["cs-030"].step.pid_file' "$XDG_STATE_HOME/tropa/t5/state.json")"
set +e
"$TROPA" wait t5 cs-030 --timeout 60000 >/dev/null; rc=$?
set -e
[ "$rc" = 2 ] || fail "runner morto devolveu $rc, esperado 2"
"$TROPA" recall t5 cs-030 >/dev/null
"$TROPA" deploy t5 cs-030 --dino muse --spec "$TMP/spec.md" >/dev/null
[ "$(cat "$FAKE_DIR/lane")" = t5/cs-030/exec3 ] || fail "pane sem lane atualizada"
"$TROPA" down t5 >/dev/null
export TROPA_ROSTER="$TPL/roster.json"

# --- telas de abertura: só Esc, antes do prompt, inclusive no unblock.
jq -e '[.dinos[].startup_screens[]?.keys[] | . == "esc" or . == "escape"] | all' "$TPL/roster.json" >/dev/null \
  || fail "template confirma alguma tela"
"$TROPA" up screens --repo "$P" >/dev/null
screen_state="$XDG_STATE_HOME/tropa/screens/state.json"
panel() {
  cat >"$FAKE_DIR/screen" <<'PANEL'
Hooks need review
4 hooks are new or changed.
Hooks can run outside the sandbox after you trust them.
› 1. Review hooks
2. Trust all and continue
3. Continue without trusting (hooks won't run)
enter confirm · esc skip
PANEL
}
assert_escape_before_prompt() {
  local agent="$1" esc_line prompt_line
  [ "$(grep -c "^agent send-keys $agent " "$HERDR_LOG")" = 1 ] || fail "teclas extras para $agent"
  esc_line="$(grep -n "^agent send-keys $agent esc$" "$HERDR_LOG" | cut -d: -f1)"
  prompt_line="$(grep -n "^agent prompt $agent " "$HERDR_LOG" | cut -d: -f1)"
  [ -n "$esc_line" ] && [ -n "$prompt_line" ] && [ "$esc_line" -lt "$prompt_line" ] || fail "prompt antes do Esc para $agent"
}
panel
hooks="$("$TROPA" deploy screens hooks --dino codex-personal --spec "$TMP/spec.md" --force 2>"$TMP/hooks.err")"
grep -q 'tela codex-hooks-review respondida com esc' "$TMP/hooks.err" || fail "resposta sem aviso"
assert_escape_before_prompt "$(jq -r '.agent' <<<"$hooks")"
jq -e '.status == "running" and .prompt_sent == true and .screens_answered == ["codex-hooks-review"]' <<<"$hooks" >/dev/null || fail "resumo perdeu tela respondida"
jq -e '.tasks.hooks.step | .status == "running" and .prompt_sent == true and .screens_answered == ["codex-hooks-review"]' "$screen_state" >/dev/null || fail "estado perdeu tela respondida"
panel
rc=0
sticky="$(FAKE_SCREEN_STICKY=1 "$TROPA" deploy screens sticky --dino codex-personal --spec "$TMP/spec.md" --force)" || rc=$?
[ "$rc" = 4 ] || fail "tela persistente devolveu $rc"
jq -e '.status == "blocked" and .prompt_sent == false and .error == "startup_screen"' <<<"$sticky" >/dev/null || fail "tela persistente não bloqueou"
sa="$(jq -r '.agent' <<<"$sticky")"
[ "$(grep -c "^agent send-keys $sa esc$" "$HERDR_LOG")" = 1 ] || fail "repetiu Esc sem a tela sumir"
grep -q "^agent prompt $sa " "$HERDR_LOG" && fail "prompt na tela persistente"
for target in step exec; do
  prompt_args=()
  if [ "$target" = exec ]; then prompt_args=(--exec); fi
  before="$(wc -l <"$HERDR_LOG")"
  rc=0
  FAKE_SCREEN_STICKY=1 "$TROPA" prompt screens sticky "${prompt_args[@]}" "2 x" >"$TMP/prompt-$target.out" 2>"$TMP/prompt-$target.err" || rc=$?
  [ "$rc" != 0 ] || fail "prompt $target na sessão sem prompt passou"
  grep -q 'tropa unblock screens sticky' "$TMP/prompt-$target.err" || fail "prompt sem instrução unblock"
  tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/prompt-$target.log"
  grep -qE '^agent (read|prompt|send-keys) ' "$TMP/prompt-$target.log" && fail "prompt $target tocou na tela"
done
rc=0
FAKE_SCREEN_STICKY=1 "$TROPA" unblock screens sticky >"$TMP/sticky-unblock.json" || rc=$?
[ "$rc" = 4 ] || fail "unblock de tela persistente passou"
jq -e '.error == "startup_screen"' "$TMP/sticky-unblock.json" >/dev/null || fail "unblock perdeu erro"
grep -q "^agent prompt $sa " "$HERDR_LOG" && fail "unblock digitou na tela persistente"
"$TROPA" prompt screens sticky --resend | jq -e '.resent == true and .status == "running"' >/dev/null || fail "unblock não respondeu à tela"
[ "$(grep -c "^agent send-keys $sa esc$" "$HERDR_LOG")" = 3 ] || fail "unblock não mandou Esc"
grep -q "^agent prompt $sa You are the implementer" "$HERDR_LOG" || fail "prompt salvo não reenviado"
jq -e '.tasks.sticky.step.screens_answered == ["codex-hooks-review", "codex-hooks-review", "codex-hooks-review"]
  and .tasks.sticky.history[-1].screens_answered == .tasks.sticky.step.screens_answered' "$screen_state" >/dev/null || fail "unblock não acumulou telas"
# A forma singular também casa, mesmo quando start diz agent_not_ready.
echo '1 hook needs review before it can run.' >"$FAKE_DIR/screen"
recovered="$(FAKE_FAIL_START=1 "$TROPA" deploy screens recovered --dino codex-exato --spec "$TMP/spec.md" --force)"
assert_escape_before_prompt "$(jq -r '.agent' <<<"$recovered")"
jq -e '.status == "running" and .prompt_sent == true and .error == "" and .screens_answered == ["codex-hooks-review"]' <<<"$recovered" >/dev/null || fail "não recuperou agent_not_ready"
# Roster instalado antigo continua seguro nas duas formas do texto.
jq 'del(.dinos["codex-exato"].startup_screens, .dinos["codex-personal"].startup_screens)' "$TPL/roster.json" >"$TMP/old-roster.json"
for form in plural singular; do
  panel
  if [ "$form" = singular ]; then echo '1 hook needs review before it can run.' >"$FAKE_DIR/screen"; fi
  rc=0
  old="$(TROPA_ROSTER="$TMP/old-roster.json" "$TROPA" deploy screens "old-$form" --dino codex-personal --spec "$TMP/spec.md" --force)" || rc=$?
  [ "$rc" = 4 ] || fail "roster antigo não bloqueou $form"
  jq -e '.status == "blocked" and .prompt_sent == false and .error == "trust_screen" and .screens_answered == []' <<<"$old" >/dev/null || fail "roster antigo perdeu bloqueio"
  oa="$(jq -r '.agent' <<<"$old")"
  grep -q "^agent prompt $oa " "$HERDR_LOG" && fail "roster antigo digitou na tela"
  grep -q "^agent send-keys $oa " "$HERDR_LOG" && fail "roster antigo enviou tecla"
done
rm -f "$FAKE_DIR/screen"
rc=0
unread="$(FAKE_FAIL_READ=1 "$TROPA" deploy screens unread --dino codex-exato --spec "$TMP/spec.md" --force)" || rc=$?
[ "$rc" = 4 ] || fail "falha de leitura não bloqueou"
jq -e '.error == "startup_screen" and .prompt_sent == false' <<<"$unread" >/dev/null || fail "falha de leitura perdeu erro"
grep -q "^agent prompt $(jq -r '.agent' <<<"$unread") " "$HERDR_LOG" && fail "prompt após falha de leitura"

# A quietude precisa recomeçar depois do working, mesmo tendo visto idle.
panel
printf 'idle\nworking\ndone\ndone\ndone\ndone\n' >"$FAKE_DIR/statuses"
quiet="$(FAKE_CLOCK=1 TROPA_STARTUP_IDLE_MS=10000 TROPA_STARTUP_QUIET_MS=30 "$TROPA" deploy screens quiet --dino codex-exato --spec "$TMP/spec.md" --force)"
[ ! -s "$FAKE_DIR/statuses" ] || fail "digitou antes da quietude contínua"
qa="$(jq -r '.agent' <<<"$quiet")"
awk -v a="$qa" '$1 == "agent" && $2 == "status" && $3 == a {
  if ($4 == "working") {working=1; later=0} else if (working) later++
} $1 == "agent" && $2 == "prompt" && $3 == a {if (!working || later < 4) exit 1; found=1}
END {if (!found) exit 1}' "$HERDR_LOG" || fail "prompt antes dos gets de quietude"
rm -f "$FAKE_DIR/clock"
assert_escape_before_prompt "$(jq -r '.agent' <<<"$quiet")"
# Ao esgotar o prazo, avisa e segue; unblock não pode marcar envio sem enviar.
panel
rc=0
pending="$(FAKE_SCREEN_STICKY=1 "$TROPA" deploy screens idle-timeout --dino codex-personal --spec "$TMP/spec.md" --force 2>/dev/null)" || rc=$?
[ "$rc" = 4 ] || fail "fixture de quietude não bloqueou"
before="$(wc -l <"$HERDR_LOG")"
FAKE_AGENT_STATUS=working "$TROPA" unblock screens idle-timeout >"$TMP/idle-unblock.json" 2>"$TMP/idle-unblock.err"
jq -e '.resent == false and .status == "running"' "$TMP/idle-unblock.json" >/dev/null || fail "prazo de quietude reenviou prompt"
grep -q 'prazo para o agente ficar quieto esgotado' "$TMP/idle-unblock.err" || fail "prazo sem aviso"
grep -q 'NÃO foi reenviado' "$TMP/idle-unblock.err" || fail "não avisou prompt não reenviado"
grep -q "^agent prompt $(jq -r '.agent' <<<"$pending") " "$HERDR_LOG" && fail "reenviou para agente trabalhando"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/working.log"
grep -qE '^agent (read|send-keys) ' "$TMP/working.log" && fail "leu tela ou mandou tecla enquanto trabalhava"
rm -f "$FAKE_DIR/screen"

# Sem declaração: exatamente a leitura de screen_blocked entre start e prompt.
plain="$("$TROPA" deploy screens plain --dino grok --spec "$TMP/spec.md" --force)"
pa="$(jq -r '.agent' <<<"$plain")"
awk -v a="$pa" '$1=="agent" && $3==a {
  if ($2=="start") active=1
  if (active && $2=="read") reads++
  if (active && $2=="send-keys") keys++
  if ($2=="prompt") {found=1; active=0}
} END {exit !(found && reads==1 && keys==0)}' "$HERDR_LOG" || fail "lane sem telas teve chamadas extras"
grep -qF 'TROPA_PANE_BUSY_RETRY_S:-60' "$TROPA" || fail "budget padrão não é 60"

panel
rc=0
still="$(FAKE_FAIL_START=1 FAKE_AGENT_STATUS=blocked "$TROPA" deploy screens still --dino codex-personal --spec "$TMP/spec.md" --force)" || rc=$?
[ "$rc" = 4 ] || fail "agent_not_ready ainda blocked recuperou"
jq -e '.status == "blocked" and .prompt_sent == false and .error == "agent_not_ready" and .screens_answered == ["codex-hooks-review"]' <<<"$still" >/dev/null || fail "AC3b perdeu estado"
grep -q "^agent prompt $(jq -r '.agent' <<<"$still") " "$HERDR_LOG" && fail "prompt após AC3b"

jq '.dinos["codex-personal"].startup_screens += [{name:"second", match:"Second panel", keys:["esc"], note:"Segunda tela."}]' "$TPL/roster.json" >"$TMP/two-roster.json"
for phase in settle quiet; do
  panel
  if [ "$phase" = settle ]; then echo 'Second panel' >"$FAKE_DIR/next-screen"; else echo 'Second panel' >"$FAKE_DIR/quiet-screen"; fi
  two="$(TROPA_ROSTER="$TMP/two-roster.json" "$TROPA" deploy screens "two-$phase" --dino codex-personal --spec "$TMP/spec.md" --force)"
  jq -e '.prompt_sent == true and .screens_answered == ["codex-hooks-review", "second"]' <<<"$two" >/dev/null || fail "não respondeu duas telas em $phase"
  ta="$(jq -r '.agent' <<<"$two")"
  awk -v a="$ta" '$1=="agent" && $3==a {
    if ($2=="send-keys") {if ($4!="esc") exit 1; keys++}
    if ($2=="prompt") {if (keys!=2) exit 1; found=1}
  } END {if (!found) exit 1}' "$HERDR_LOG" || fail "ordem das telas em $phase"
  jq -e --arg t "two-$phase" '.tasks[$t].step.screens_answered == ["codex-hooks-review", "second"]' "$screen_state" >/dev/null || fail "estado perdeu segunda tela"
done
for bound in default 2; do
  panel
  rc=0
  if [ "$bound" = default ]; then
    recurring="$(FAKE_SCREEN_RETURN=1 TROPA_STARTUP_IDLE_MS=10000 timeout 30 "$TROPA" deploy screens "repeat-$bound" --dino codex-personal --spec "$TMP/spec.md" --force)" || rc=$?
    expected=3
  else
    recurring="$(TROPA_STARTUP_MAX_ANSWERS=2 FAKE_SCREEN_RETURN=1 TROPA_STARTUP_IDLE_MS=10000 timeout 30 "$TROPA" deploy screens "repeat-$bound" --dino codex-personal --spec "$TMP/spec.md" --force)" || rc=$?
    expected=2
  fi
  [ "$rc" = 4 ] || fail "tela recorrente não bloqueou"
  jq -e '.error == "startup_screen" and .prompt_sent == false' <<<"$recurring" >/dev/null || fail "recorrência perdeu erro"
  ra="$(jq -r '.agent' <<<"$recurring")"
  [ "$(grep -c "^agent send-keys $ra esc$" "$HERDR_LOG")" = "$expected" ] || fail "limite de respostas incorreto"
  grep -q "^agent prompt $ra " "$HERDR_LOG" && fail "prompt na recorrência"
done
# Recusa fix sem ler a tela, inclusive consultando o histórico do agente.
before="$(wc -l <"$HERDR_LOG")"
rc=0
"$TROPA" fix screens repeat-2 --file "$TMP/fixes.md" --force >"$TMP/fix-blocked.out" 2>"$TMP/fix-blocked.err" || rc=$?
[ "$rc" != 0 ] || fail "fix na sessão sem prompt passou"
grep -q 'tropa unblock screens repeat-2' "$TMP/fix-blocked.err" || fail "fix sem instrução unblock"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/fix-blocked.log"
grep -qE '^agent (read|prompt|send-keys) ' "$TMP/fix-blocked.log" && fail "fix tocou na tela"
rm -f "$FAKE_DIR/screen"
review="$("$TROPA" review screens repeat-2 --force)"
echo 'NO FINDINGS' >"$(jq -r '.expect' <<<"$review")"
"$TROPA" wait screens repeat-2 --timeout 1000 --close >/dev/null
before="$(wc -l <"$HERDR_LOG")"
rc=0
"$TROPA" fix screens repeat-2 --file "$TMP/fixes.md" --force >"$TMP/fix-after-review.out" 2>"$TMP/fix-after-review.err" || rc=$?
[ "$rc" != 0 ] || fail "fix após revisão ignorou histórico do executor"
grep -q 'tropa unblock screens repeat-2' "$TMP/fix-after-review.err" || fail "fix após revisão sem instrução unblock"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/fix-after-review.log"
grep -q "^agent prompt $ra " "$TMP/fix-after-review.log" && fail "fix digitou no executor pendente após revisão"

# O erro original é agent_not_ready, distinto de startup_screen.
before="$(wc -l <"$HERDR_LOG")"
rc=0
FAKE_AGENT_GONE=1 "$TROPA" unblock screens still >"$TMP/gone.out" 2>"$TMP/gone.err" || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 4 ] || fail "agente sumido virou tela bloqueada"
grep -q 'sumiu' "$TMP/gone.err" || fail "sumido sem diagnóstico"
jq -e '.tasks.still.step.error == "agent_not_ready" and .tasks.still.history[-1].error == "agent_not_ready"' "$screen_state" >/dev/null || fail "sumido sobrescreveu erro"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/gone.log"
grep -qE '^agent (read|send-keys|prompt) ' "$TMP/gone.log" && fail "sumido leu tela"
# Trabalha brevemente, fica quieto e só então responde à tela e reenvia.
printf 'working\nworking\ndone\ndone\ndone\ndone\n' >"$FAKE_DIR/statuses"
panel
FAKE_CLOCK=1 "$TROPA" unblock screens still >"$TMP/brief.json"
rm -f "$FAKE_DIR/clock"
jq -e '.resent == true and .status == "running"' "$TMP/brief.json" >/dev/null || fail "working breve perdeu prompt"
grep -q "^agent prompt $(jq -r '.agent' <<<"$still") You are the implementer" "$HERDR_LOG" || fail "working breve perdeu texto salvo"
rm -f "$FAKE_DIR/statuses" "$FAKE_DIR/screen"

# Uma correção na sessão existente não deve interpretar o transcript como abertura.
for dino in codex-personal grok; do
  task="fix-transcript-$dino"
  deployed="$("$TROPA" deploy screens "$task" --dino "$dino" --spec "$TMP/spec.md" --force)"
  echo 'relatorio' >"$(jq -r '.expect' <<<"$deployed")"
  "$TROPA" wait screens "$task" --timeout 1000 >/dev/null
  rc=0
  failed_fix="$(FAKE_FAIL_PROMPT=1 "$TROPA" fix screens "$task" --file "$TMP/fixes.md" --force)" || rc=$?
  [ "$rc" = 4 ] || fail "fixture de fix não bloqueou"
  jq -e '.same_session == true and .status == "blocked" and .prompt_sent == false' <<<"$failed_fix" >/dev/null || fail "fixture de fix inválida"
  panel
  if [ "$dino" = grok ]; then echo 'Do you trust the files in this folder?' >"$FAKE_DIR/screen"; fi
  before="$(wc -l <"$HERDR_LOG")"
  rc=0
  FAKE_SCREEN_STICKY=1 "$TROPA" unblock screens "$task" >"$TMP/fix-unblock.json" || rc=$?
  [ "$rc" = 0 ] || fail "unblock interpretou transcript do fix como abertura ($dino)"
  jq -e '.resent == true and .status == "running"' "$TMP/fix-unblock.json" >/dev/null || fail "fix não reenviado"
  tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/fix-unblock.log"
  grep -qE '^agent (read|send-keys) ' "$TMP/fix-unblock.log" && fail "unblock examinou transcript do fix"
  saved="$(jq -r --arg t "$task" '.tasks[$t].step.prompt_file' "$screen_state")"
  grep -qF "agent prompt $(jq -r '.agent' <<<"$deployed") $(head -n 1 "$saved")" "$TMP/fix-unblock.log" || fail "fix perdeu texto salvo"
  rm -f "$FAKE_DIR/screen"
done

# --- busy transitório, prazo vencido e painel reaproveitado.
"$TROPA" up retry --repo "$P" >/dev/null
busy="$(FAKE_BUSY=once "$TROPA" deploy retry busy --dino codex-exato --spec "$TMP/spec.md")"
jq -e '.status == "running" and .prompt_sent == true' <<<"$busy" >/dev/null || fail "busy transitório bloqueou"
[ "$(grep -c '^agent start rex-retry-0-e1 ' "$HERDR_LOG")" = 2 ] || fail "busy não repetiu exatamente uma vez"
echo ok >"$(jq -r '.expect' <<<"$busy")"
"$TROPA" wait retry busy --timeout 1000 >/dev/null
fixed="$(FAKE_AGENT_GONE=1 "$TROPA" fix retry busy --file "$TMP/fixes.md")"
old_marker="$(cat "$FAKE_DIR/guard-output")"
echo ok >"$(jq -r '.expect' <<<"$fixed")"
"$TROPA" wait retry busy --timeout 1000 >/dev/null
grep -q 'export TROPA_LANE=retry/busy/fix1' "$XDG_STATE_HOME/tropa/retry/busy/fix1-env.sh" || fail "painel reaproveitado sem lane nova"
rc=0
blocked="$(FAKE_BUSY=always TROPA_PANE_BUSY_RETRY_S=0.15 "$TROPA" deploy retry stuck --dino codex-personal --spec "$TMP/spec.md" 2>"$TMP/busy.err")" || rc=$?
[ "$rc" = 4 ] || fail "busy permanente devolveu $rc"
jq -e '.status == "blocked" and .prompt_sent == false and .error == "agent_pane_busy"' <<<"$blocked" >/dev/null || fail "busy perdeu erro real"
grep -q 'agent_pane_busy.*shell ainda ocupado' "$TMP/busy.err" || fail "busy sem mensagem real"
# O histórico conserva a marca anterior quando o novo source falha.
printf '%s\nTROPA_GUARD_2K\n' "$old_marker" >"$FAKE_DIR/guard-output"
before="$(wc -l <"$HERDR_LOG")"
rc=0
FAKE_AGENT_GONE=1 FAKE_SOURCE_FAIL=1 "$TROPA" fix retry busy --file "$TMP/fixes.md" >"$TMP/reuse-fail.out" 2>"$TMP/reuse-fail.err" || rc=$?
[ "$rc" != 0 ] || fail "source falho no painel reaproveitado passou"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/reuse-fail.log"
grep -q '^pane wait-output ' "$TMP/reuse-fail.log" || fail "não esperou marca no painel reaproveitado"
grep -q 'pane_timeout.*marca ausente' "$TMP/reuse-fail.err" || fail "marca velha confirmou source falho"
grep -q '^agent start ' "$TMP/reuse-fail.log" && fail "abriu agente no painel sem guarda"
grep -q '^tab close ' "$TMP/reuse-fail.log" && fail "fechou aba reaproveitada"
grep -q 'aba foi fechada' "$TMP/reuse-fail.err" && fail "mensagem diz que fechou aba reaproveitada"
grep -qxF "$old_marker" "$FAKE_DIR/guard-output" || fail "fixture perdeu marca velha"
awaited="$(awk '/^pane wait-output / {print $5}' "$TMP/reuse-fail.log")"
[[ "$old_marker" != *"$awaited"* ]] || fail "passos repetiram a marca"

: >"$FAKE_DIR/guard-output"
before="$(wc -l <"$HERDR_LOG")"
rc=0
FAKE_SOURCE_FAIL=1 "$TROPA" deploy retry source-fail --dino gemini --spec "$TMP/spec.md" >"$TMP/source-fail.out" 2>"$TMP/source-fail.err" || rc=$?
[ "$rc" != 0 ] || fail "falha da guarda não abortou abertura"
grep -q 'aba foi fechada' "$TMP/source-fail.err" || fail "falha da guarda não fechou aba"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/source-fail.log"
grep -q '^pane wait-output ' "$TMP/source-fail.log" || fail "pane run falhou antes da espera"
grep -q 'pane_timeout.*marca ausente' "$TMP/source-fail.err" || fail "source falho não expirou espera"
grep -q '^tab close ' "$TMP/source-fail.log" || fail "não fechou aba nova"
grep -q '^TROPA_GUARD_' "$FAKE_DIR/guard-output" && fail "source falho imprimiu marca"
grep -q '^agent start geminossauro-retry-' "$HERDR_LOG" && fail "abriu agente após falha da guarda"
# Uma falha ao publicar a guarda também aborta antes de digitar no painel.
write_dir="$XDG_STATE_HOME/tropa/retry/write-fail"
mkdir -p "$write_dir/exec1-env.sh"
before="$(wc -l <"$HERDR_LOG")"
rc=0
"$TROPA" deploy retry write-fail --dino gemini --spec "$TMP/spec.md" >"$TMP/write-fail.out" 2>"$TMP/write-fail.err" || rc=$?
[ "$rc" != 0 ] || fail "falha de gravação não abortou"
grep -q 'não foi possível gravar o arquivo da guarda' "$TMP/write-fail.err" || fail "falha de gravação sem diagnóstico"
tail -n +"$((before+1))" "$HERDR_LOG" >"$TMP/write-fail.log"
grep -q '^tab close ' "$TMP/write-fail.log" || fail "falha de gravação não fechou aba nova"
grep -q '^pane run .* && clear ' "$TMP/write-fail.log" && fail "digitou guarda após falha de gravação"
grep -q '^agent start ' "$TMP/write-fail.log" && fail "abriu agente após falha de gravação"
[ -d "$write_dir/exec1-env.sh" ] || fail "alterou destino após falha de gravação"
[ "$(find "$write_dir" -name 'exec1-env.sh.*' | wc -l)" = 0 ] || fail "deixou guarda temporária"
"$TROPA" down retry >/dev/null

while read -r _ _ name; do
  [[ "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || fail "nome de agente inválido para o herdr: $name"
done < <(grep -oE '^agent start [^ ]+' "$HERDR_LOG")

# --- módulo de instalação: idempotente e sem pisar na edição do roster
(
  export HOME="$TMP/home2" XDG_CONFIG_HOME="$TMP/home2/.config" XDG_STATE_HOME="$TMP/home2/.local/state"
  mkdir -p "$HOME"
  bash "$ROOT/install/apps/71-tropa.sh" >/dev/null
  [ -x "$HOME/.local/bin/tropa" ] || fail "módulo não instalou o binário"
  cmp -s "$TPL/roster.json" "$XDG_CONFIG_HOME/tropa/roster.json" || fail "roster não foi copiado"
  bash "$ROOT/install/apps/71-tropa.sh" >/dev/null
  [ ! -e "$XDG_CONFIG_HOME/tropa/roster.json.new" ] || fail "segunda instalação criou .new sem motivo"
  jq '.dinos.grok.enabled = false' "$XDG_CONFIG_HOME/tropa/roster.json" >"$TMP/r.json"
  mv "$TMP/r.json" "$XDG_CONFIG_HOME/tropa/roster.json"
  bash "$ROOT/install/apps/71-tropa.sh" >/dev/null
  [ "$(jq -r '.dinos.grok.enabled' "$XDG_CONFIG_HOME/tropa/roster.json")" = false ] || fail "módulo pisou na edição do roster"
  cmp -s "$TPL/roster.json" "$XDG_CONFIG_HOME/tropa/roster.json.new" && fail "roster editado e template iguais não deviam gerar .new"
  # Espelha a árvore inteira, deduplica symlinks e preserva destinos locais.
  src="$HOME/.claude/skills/tropadobolsonaro"
  mkdir -p "$src/reference" "$HOME/.codex-profiles/a" "$HOME/.codex-profiles/b" \
    "$HOME/.gemini" "$HOME/.kimi-code" "$HOME/.kimi-code-profiles/pessoal"
  mkdir -p "$HOME/.codex-profiles/shared" "$HOME/.codex-profiles/link/skills" "$HOME/codex-real"
  touch "$HOME/.codex-profiles/a/auth.json" "$HOME/.codex-profiles/b/auth.json" "$HOME/.codex-profiles/link/auth.json"
  ln -s "$HOME/codex-real" "$HOME/.codex"
  linked="$HOME/skill-local"
  mkdir -p "$linked"
  touch "$linked/.synced-from-ezomar-tropa"
  echo protegido >"$linked/SKILL.md"
  ln -s "$linked" "$HOME/.codex-profiles/link/skills/tropadobolsonaro"
  echo skill >"$src/SKILL.md"
  echo referencia >"$src/reference/guia.md"
  ln -s "$HOME/.codex-profiles/a" "$HOME/.codex-profiles/alias"
  local_skill="$HOME/.codex-profiles/b/skills/tropadobolsonaro"
  mkdir -p "$local_skill"
  echo local >"$local_skill/SKILL.md"
  mirrored="$(bash "$ROOT/install/apps/71-tropa.sh")"
  [ "$(grep -c 'Skill copiado:' <<<"$mirrored")" = 5 ] || fail "não copiou todos os agentes"
  grep -q 'destino já processado' <<<"$mirrored" || fail "não deduplicou symlink"
  grep -q 'sem marcador' <<<"$mirrored" || fail "não avisou edição local"
  [ ! -e "$HOME/.codex-profiles/shared/skills" ] || fail "shared sem auth recebeu skill"
  [ -L "$HOME/.codex-profiles/link/skills/tropadobolsonaro" ] || fail "substituiu destino symlink"
  [ "$(readlink "$HOME/.codex-profiles/link/skills/tropadobolsonaro")" = "$linked" ] || fail "alterou alvo do symlink"
  [ "$(cat "$linked/SKILL.md")" = protegido ] || fail "alterou alvo com marcador"
  grep -q 'link simbólico preservado' <<<"$mirrored" || fail "não avisou symlink"
  for root in "$HOME/codex-real" "$HOME/.codex-profiles/a" "$HOME/.gemini" "$HOME/.kimi-code" "$HOME/.kimi-code-profiles/pessoal"; do
    dst="$root/skills/tropadobolsonaro"
    [ -f "$dst/.synced-from-ezomar-tropa" ] || fail "cópia sem marcador"
    diff -rq --exclude=.synced-from-ezomar-tropa "$src" "$dst" || fail "cópia incompleta"
  done
  [ "$(cat "$local_skill/SKILL.md")" = local ] || fail "pisou no skill local"
  stamp="$(stat -c %Y "$HOME/.gemini/skills/tropadobolsonaro/SKILL.md")"
  mirrored="$(bash "$ROOT/install/apps/71-tropa.sh")"
  [ "$(grep -c 'Skill inalterado:' <<<"$mirrored")" = 5 ] || fail "segunda rodada não ficou inalterada"
  [ "$stamp" = "$(stat -c %Y "$HOME/.gemini/skills/tropadobolsonaro/SKILL.md")" ] || fail "reescreveu cópia atualizada"
  rm "$src/reference/guia.md"
  echo novo >"$src/reference/novo.md"
  bash "$ROOT/install/apps/71-tropa.sh" >/dev/null
  [ ! -e "$HOME/.gemini/skills/tropadobolsonaro/reference/guia.md" ] || fail "arquivo obsoleto permaneceu"
  rm -rf "$HOME/.codex-profiles" "$HOME/.gemini" "$HOME/.kimi-code" "$HOME/.kimi-code-profiles"
  mkdir -p "$HOME/.codex"
  mirrored="$(bash "$ROOT/install/apps/71-tropa.sh")"
  [ -f "$HOME/.codex/skills/tropadobolsonaro/SKILL.md" ] || fail "fallback codex ausente"
  [ "$(grep -c 'agente ausente' <<<"$mirrored")" = 3 ] || fail "agentes ausentes não foram ignorados"
  [ ! -e "$HOME/.gemini" ] || fail "criou agente ausente"
  rm -rf "$src"
  mirrored="$(bash "$ROOT/install/apps/71-tropa.sh")"
  grep -q 'Skill fonte ausente' <<<"$mirrored" || fail "fonte ausente não tolerada"
  true
)

bash -n "$TROPA"
echo "tropa: ok"
