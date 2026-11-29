#!/usr/bin/env bash
set -euo pipefail

# O loop real roda módulos falsos; nenhuma instalação nem sudo são necessários.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=exato/runner.sh
. "$ROOT/exato/runner.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
export EXATO_DIR="$TMP" EXATO_TEST_TRACE="$TMP/trace"
mkdir "$TMP/modules"
for name in 10-first 20-fail 30-last 90-verify 99-drop; do
  cat >"$TMP/modules/$name.sh" <<'MODULE'
#!/usr/bin/env bash
set -euo pipefail
printf '%s:%s\n' "$EXATO_MODULE" "$EXATO_RUN_FAILED" >>"$EXATO_TEST_TRACE"
[ "$EXATO_MODULE" != 20-fail ]
MODULE
done
if exato_run_modules >"$TMP/log"; then fail 'falha não propagou no runner'; fi
[ "$(wc -l <"$TMP/trace")" -eq 5 ] || fail 'runner parou no primeiro erro'
[ "$(tail -n1 "$TMP/trace")" = '99-drop:true' ] || fail 'drop não ficou por último com falha sinalizada'
grep -q 'Módulos com falha: 20-fail.sh' "$TMP/log" || fail 'resumo omitiu falha'
rm "$TMP/trace"
export EXATO_INSTALL_ONLY='99-drop.sh 10-first.sh 30-last.sh' EXATO_INSTALL_SKIP=30-last.sh
exato_run_modules >"$TMP/log" || fail 'filtros falharam'
printf '10-first:false\n99-drop:false\n' >"$TMP/expected"
cmp -s "$TMP/trace" "$TMP/expected" || fail 'filtros/ordem incorretos'
echo '[exato][teste] Runner: ok'
