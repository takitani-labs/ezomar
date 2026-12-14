#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "$ROOT/.herdr-dedupe-test.XXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "FALHOU: $*" >&2; exit 1; }
export HOME="$TMP/home com espaço" EZOMAR_CODEX_HOOK_PROFILE=personal
unset CODEX_HOME
export HERDR_TEST_LOG="$TMP/herdr.log"
mkdir -p "$TMP/bin" "$HOME/.codex-profiles/"{shared,personal,exato}
cat >"$TMP/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf '%s|%s\n' "${CODEX_HOME:-}" "$*" >>"$HERDR_TEST_LOG"
exit 0
FAKE
chmod +x "$TMP/bin/herdr"
export PATH="$TMP/bin:$PATH"
real="$HOME/.codex-profiles/shared/hooks.json"
for account in personal exato; do
  ln -s ../shared/hooks.json "$HOME/.codex-profiles/$account/hooks.json"
done
ln -s .codex-profiles/personal "$HOME/.codex"
run() { bash "$ROOT/install/apps/67-herdr-integrations.sh" >"$TMP/out" 2>&1; }
backups() { find "${real%/*}" -name 'hooks.json.bak-*'; }
snapshot() {
  touch -t 200101010101 "$real"
  cp -p "$real" "$TMP/before"
  stamp="$(stat -c '%y' "$real")"
}
unchanged() {
  cmp -s "$TMP/before" "$real" || fail 'conteúdo alterado'
  [ "$stamp" = "$(stat -c '%y' "$real")" ] || fail 'mtime alterado'
  [ -z "$(backups)" ] || fail 'backup sem remoção'
}
assert_links() {
  [ -L "$HOME/.codex" ] || fail 'link .codex substituído'
  for account in personal exato; do
    [ -L "$HOME/.codex-profiles/$account/hooks.json" ] || fail 'link do perfil substituído'
    [ "$(readlink -f "$HOME/.codex-profiles/$account/hooks.json")" = "$real" ] || fail 'alvo alterado'
  done
}
fixture() {
  jq -n --arg home "$HOME" '
    def group($path): {matcher:"", hooks:[{type:"command", command:("bash '\''" + $path + "/herdr-agent-state.sh'\'' session")}]};
    {hooks:{SessionStart:[group($home+"/.codex-profiles/personal"),
                          group($home+"/.codex"), group($home+"/.codex-profiles/exato")],
            PostToolUse:[group($home+"/.codex")], Stop:[group($home+"/.codex-profiles/exato")]},
     metadata:{keep:"intacto"}}' >"$real"
}
assert_result() {
  jq -S 'del(.hooks.SessionStart)' "$TMP/before" >"$TMP/others-before"
  jq -S 'del(.hooks.SessionStart)' "$real" >"$TMP/others-after"
  cmp -s "$TMP/others-before" "$TMP/others-after" || fail 'outros eventos alterados'
  [ "$(backups | wc -l)" = 1 ] || fail 'esperado um backup'
  [[ "$(basename "$(backups)")" =~ ^hooks.json.bak-[0-9]{8}-[0-9]{6}$ ]] || fail 'nome do backup'
  cmp -s "$TMP/before" "$(backups)" || fail 'backup não contém original'
  assert_links
  rm -- "$(backups)"
}

# Três caminhos para o mesmo reporter; só o primeiro grupo deve permanecer.
fixture
snapshot
run || { cat "$TMP/out"; fail 'deduplicação'; }
jq -e -s '.[1].hooks.SessionStart == [.[0].hooks.SessionStart[0]]' "$TMP/before" "$real" >/dev/null
[ "$(grep -c 'removidos 2 grupos duplicados' "$TMP/out")" = 1 ] || fail 'contagem das remoções'
assert_result
printf '%s|integration install codex\n|integration\n' "$HOME/.codex-profiles/personal" >"$TMP/expected-calls"
cmp -s "$HERDR_TEST_LOG" "$TMP/expected-calls" || fail 'chamadas ao herdr inesperadas'

# Arquivo limpo: nem reformatação, nem backup, nem mensagem adicional.
snapshot
run
unchanged
grep -q 'removidos' "$TMP/out" && fail 'mensagem sem remoção'

# Duplicata idêntica do padrão; grupos alheios e mistos ficam na mesma ordem.
fixture
jq '.hooks.SessionStart |= ([{hooks:[{type:"command",command:"echo hi"}]}] +
    [.[1], .[0], .[0], {hooks:[.[2].hooks[0], {type:"command",command:"echo hi"}]}, .[2]] +
    [{hooks:[]}, {hooks:[{type:"command",command:"echo herdr-agent-state.sh"}]}])' "$real" >"$TMP/mixed"
mv "$TMP/mixed" "$real"
snapshot
run
jq -e -s '.[0].hooks.SessionStart as $s | .[1].hooks.SessionStart == [$s[0],$s[2],$s[4],$s[6],$s[7]]' "$TMP/before" "$real" >/dev/null
assert_result

# Compound commands and paths with shell expansions are unrelated groups, even
# if they name the reporter.
fixture
jq '.hooks.SessionStart += [{hooks:[{type:"command",
    command:"bash /tmp/bootstrap.sh;/x/herdr-agent-state.sh session"}]},
  {hooks:[{type:"command",command:"bash \"$(printf /x)/herdr-agent-state.sh\" session"}]},
  {hooks:[{type:"command",command:"bash \"`printf /x`/herdr-agent-state.sh\" session"}]},
  {hooks:[{type:"command",command:"bash \"$X/herdr-agent-state.sh\" session"}]},
  {hooks:[{type:"command",command:"bash \"/x\\\\\"/herdr-agent-state.sh\" session"}]}]' "$real" >"$TMP/compound"
mv "$TMP/compound" "$real"
snapshot
run
jq -e -s '.[0].hooks.SessionStart as $s | .[1].hooks.SessionStart == [$s[0],$s[3],$s[4],$s[5],$s[6],$s[7]]' \
  "$TMP/before" "$real" >/dev/null || fail 'compound command group removed'
grep -q 'removidos 2 grupos duplicados' "$TMP/out" || fail 'compound command counted as removal'
assert_result

# Different default groups must survive reduction and fail validation safely.
fixture
jq '.hooks.SessionStart |= [.[0], (.[0] | .matcher = "different"), .[1]]' "$real" >"$TMP/different"
mv "$TMP/different" "$real"
snapshot
if run; then fail 'different default groups should fail closed'; fi
unchanged
grep -q 'validação falhou' "$TMP/out" || fail 'missing validation explanation'
grep -q 'Falharam:.*deduplicação' "$TMP/out" || fail 'different defaults failure not collected'

# Without removals, different default groups remain a silent no-op.
jq 'del(.hooks.SessionStart[2])' "$real" >"$TMP/different"
mv "$TMP/different" "$real"
snapshot
run
unchanged
grep -q 'removidos' "$TMP/out" && fail 'message without removal'

# Non-array events must never be converted into arrays or silently accepted.
for event_type in object string number null; do
  fixture
  jq --arg kind "$event_type" '.hooks.SessionStart |=
    if $kind == "object" then {default:.[0], foreign:.[1]}
    elif $kind == "string" then "invalid"
    elif $kind == "number" then 42 else null end' "$real" >"$TMP/non-array"
  mv "$TMP/non-array" "$real"
  snapshot
  if run; then fail "$event_type SessionStart should fail"; fi
  unchanged
  grep -q 'SessionStart deve ser um array' "$TMP/out" || fail 'missing non-array explanation'
  grep -q 'Falharam:.*deduplicação' "$TMP/out" || fail 'non-array failure not collected'
done

# Tabs separate the same literal invocation and must allow foreign removal.
fixture
jq '.hooks.SessionStart |= [.[0], (.[1] | .hooks[0].command |=
    (sub("^bash "; "bash\t") | sub(" session$"; "\t session\t")))]' "$real" >"$TMP/tabs"
mv "$TMP/tabs" "$real"
snapshot
run
jq -e -s '.[1].hooks.SessionStart == [.[0].hooks.SessionStart[0]]' \
  "$TMP/before" "$real" >/dev/null || fail 'tab-separated foreign hook kept'
grep -q 'removidos 1 grupos duplicados' "$TMP/out" || fail 'tab removal count'
assert_result

# JSON inválido e validação sem grupo padrão preservam bytes e mtime.
for scenario in invalid missing-default; do
  if [ "$scenario" = invalid ]; then
    printf '{invalid\n' >"$real"
  else
    fixture
    jq 'del(.hooks.SessionStart[0])' "$real" >"$TMP/foreign"
    mv "$TMP/foreign" "$real"
  fi
  snapshot
  if run; then fail "$scenario deveria falhar"; fi
  unchanged
  grep -q 'original preservado' "$TMP/out" || fail 'falha sem explicação'
  grep -q 'Falharam:.*deduplicação' "$TMP/out" || fail 'falha não coletada'
done

# Evento ausente e arquivo ausente não exigem reparo.
printf '{"hooks":{"Stop":[]}}\n' >"$real"
snapshot
run
unchanged
rm "$real"
run
[ ! -e "$real" ] || fail 'criou arquivo ausente'
assert_links
[ -z "$(find "${real%/*}" -name 'hooks.json.tmp.*')" ] || fail 'temporário abandonado'
echo 'herdr integrations codex dedupe: ok'
