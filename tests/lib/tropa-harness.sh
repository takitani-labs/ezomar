# shellcheck shell=bash
# Ambiente dos testes do tropa: HOME e estado descartáveis, contas falsas, git,
# dotnet, Muse e herdr de mentira. Deixa prontos ROOT, TPL, TMP, TROPA e fail.
# Incluído por tests/tropa.sh e tests/tropa-fim.sh.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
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
