#!/usr/bin/env bash
set -euo pipefail

# Testa o arquivo sem escrever /etc nem precisar de root.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=install/lib/exato.sh
. "$ROOT/install/lib/exato.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
export EXATO_ROOT="$TMP" EXATO_TERAMIND_INSTANCE=instancia-de-teste EXATO_TERAMIND_ROUTER=router.example.invalid
exato_install_env >"$TMP/log"
file="$TMP/etc/tmagent/install.env"
[ "$(stat -c %a "$TMP/etc/tmagent")" = 700 ] || fail 'diretório não é 700'
[ "$(stat -c %a "$file")" = 600 ] || fail 'arquivo não é 600'
# shellcheck disable=SC1090
. "$file"
[ "$TMINSTANCE" = "$EXATO_TERAMIND_INSTANCE" ] || fail 'instância incorreta'
[ "$TMROUTER" = "$EXATO_TERAMIND_ROUTER" ] || fail 'router incorreto'
! grep -q "$EXATO_TERAMIND_INSTANCE" "$TMP/log" || fail 'tenant exposto no log'
before="$(stat -c '%i:%Y' "$file")"
exato_install_env >/dev/null
[ "$before" = "$(stat -c '%i:%Y' "$file")" ] || fail 'reescreveu arquivo idêntico'
unset EXATO_TERAMIND_ROUTER
exato_install_env >/dev/null
# shellcheck disable=SC1090
. "$file"
[ -z "$TMROUTER" ] || fail 'router opcional não apagado'
# Conteúdo literal malicioso deve ser recusado sem execução.
# shellcheck disable=SC2016
EXATO_TERAMIND_INSTANCE='$(touch /nao-executar)'
if exato_install_env >/dev/null; then fail 'aceitou código no tenant'; fi
unset EXATO_TERAMIND_INSTANCE
if exato_install_env >/dev/null; then fail 'aceitou tenant vazio'; fi
echo '[exato][teste] install.env: ok'
