#!/usr/bin/env bash
set -euo pipefail

# Comandos isolados simulam contas e privilégios; nenhum sudo real é executado.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=install/lib/exato.sh
. "$ROOT/install/lib/exato.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
export EXATO_ADMIN=admin-test EXATO_USER=opik EXATO_ADMIN_GROUP=wheel
export EXATO_ROOT="$TMP/root" EXATO_TEST_DIR="$TMP" EXATO_TEST_SCENARIO=valid
mkdir -p "$TMP/bin"
EXATO_TEST_CVTSUDOERS=$(command -v cvtsudoers || true)
export EXATO_TEST_CVTSUDOERS
if [ -z "$EXATO_TEST_CVTSUDOERS" ]; then
  echo '[exato][teste] cvtsudoers ausente: casos do parser ignorados; demais casos usam simulação.'
fi
cat >"$TMP/bin/cvtsudoers-stub" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$3" >>"$EXATO_TEST_DIR/parser-calls"
if [ -n "$EXATO_TEST_CVTSUDOERS" ]; then exec "$EXATO_TEST_CVTSUDOERS" "$@"; fi
printf '{}\n'
MOCK
cat >"$TMP/bin/getent" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = group ]; then exit 0; fi
[ "$1" = passwd ] || exit 2
[ "$EXATO_TEST_SCENARIO" != missing ] || exit 2
case "$EXATO_TEST_SCENARIO" in
  rootadmin) printf '%s:x:0:0::/root:/bin/bash\n' "$EXATO_ADMIN" ;;
  nologin) printf '%s:x:1001:1001::/home/admin-test:/usr/bin/nologin\n' "$EXATO_ADMIN" ;;
  *) printf '%s:x:1001:1001::/home/admin-test:/bin/bash\n' "$EXATO_ADMIN" ;;
esac
MOCK
cat >"$TMP/bin/passwd" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$EXATO_TEST_SCENARIO" in
  nopassword) echo 'admin-test NP' ;;
  locked) echo 'admin-test L' ;;
  *) echo 'admin-test P' ;;
esac
MOCK
cat >"$TMP/bin/chage" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
account=never password=never inactive=never
case "$EXATO_TEST_SCENARIO" in
  expired) account='Jan 01, 2000' ;;
  expiredpassword) password='Jan 01, 2000' ;;
  inactive) inactive='Jan 01, 2000' ;;
  forcedpassword) password='password must be changed' ;;
  unknownexpiry) exit 1 ;;
  future) account='Jan 01, 2999'; password='Jan 01, 2999' ;;
esac
printf 'Account expires : %s\nPassword expires : %s\nPassword inactive : %s\n' "$account" "$password" "$inactive"
MOCK
cat >"$TMP/bin/id" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ "$2" = "$EXATO_USER" ]; then cat "$EXATO_TEST_DIR/groups"; exit 0; fi
if [ "$EXATO_TEST_SCENARIO" = nogroup ]; then echo users; else echo 'users wheel'; fi
MOCK
cat >"$TMP/bin/gpasswd-stub" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = -d ] && [ "$2" = "$EXATO_USER" ] || exit 99
printf '%s\n' "$3" >>"$EXATO_TEST_DIR/removed"
awk -v group="$3" '{for(i=1;i<=NF;i++) if($i!=group) printf "%s ",$i; print ""}' \
  "$EXATO_TEST_DIR/groups" >"$EXATO_TEST_DIR/groups.new"
mv "$EXATO_TEST_DIR/groups.new" "$EXATO_TEST_DIR/groups"
if [ "${EXATO_TEST_INTERRUPT:-}" = group ]; then kill -s "${EXATO_TEST_SIGNAL:-TERM}" "$EXATO_TEST_PID"; fi
[ "${EXATO_TEST_GROUP_FAIL:-}" != "$3" ]
MOCK
cat >"$TMP/bin/usermod-stub" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = -aG ] && [ "$3" = "$EXATO_USER" ] || exit 99
# Novos sinais durante o rollback devem ser ignorados.
if [ "${EXATO_TEST_INTERRUPT:-}" = group ]; then
  kill -s "${EXATO_TEST_SIGNAL:-TERM}" "$EXATO_TEST_PID"
fi
printf '%s\n' "$2" >>"$EXATO_TEST_DIR/restored"
printf '%s %s\n' "$(cat "$EXATO_TEST_DIR/groups")" "$2" >"$EXATO_TEST_DIR/groups.new"
mv "$EXATO_TEST_DIR/groups.new" "$EXATO_TEST_DIR/groups"
MOCK
cat >"$TMP/bin/visudo-stub" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = -c ] && [ "$2" = -f ] && [ "$3" = "$EXATO_ROOT/etc/sudoers" ] || exit 99
printf 'check\n' >>"$EXATO_TEST_DIR/visudo-calls"
case "${EXATO_TEST_VISUDO_FAIL:-}" in
  before) exit 1 ;;
  after) [ -f "$EXATO_ROOT/etc/sudoers.d/04_opik" ] || exit 1 ;;
esac
MOCK
cat >"$TMP/bin/sudo-stub" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = -l ] && [ "$2" = -U ] || exit 99
if [ "$#" -eq 3 ]; then printf '%s\n' "$3" >>"$EXATO_TEST_DIR/sudo-calls"; fi
# A consulta do admin só pode acontecer após a renomeação e antes dos grupos.
[ ! -e "$EXATO_ROOT/etc/sudoers.d/04_opik" ] || exit 98
if [ "$3" = "$EXATO_ADMIN" ]; then
  [ ! -e "$EXATO_TEST_DIR/removed" ] || exit 97
  if [ "${EXATO_TEST_INTERRUPT:-}" = admin ]; then kill -s "${EXATO_TEST_SIGNAL:-TERM}" "$EXATO_TEST_PID"; fi
  if [ "$#" -eq 4 ]; then
    printf '%s\n' "$4" >>"$EXATO_TEST_DIR/probes"
    [ "${EXATO_TEST_ADMIN_SUDO:-}" != negated ] || [ "$4" != /usr/bin/bash ] || exit 1
    printf '%s\n' "$4"
    exit 0
  fi
  case "${EXATO_TEST_ADMIN_SUDO:-ok}" in
    defaults) printf 'Matching Defaults entries for admin-test on teste:\n    env_reset, targetpw\n'; echo 'User admin-test may run the following commands:'; echo '    (ALL : ALL) ALL' ;;
    runas|runasdouble|runasodd|commanddefaults)
      case "$EXATO_TEST_ADMIN_SUDO" in
        runas) option='Defaults>root runaspw' ;;
        runasdouble) option='Defaults>root !!runaspw' ;;
        runasodd) option='Defaults>root !!!runaspw' ;;
        commanddefaults) option='Defaults!/usr/bin/true !!targetpw' ;;
      esac
      printf 'Matching Defaults entries for admin-test on teste:\n    env_reset\n'
      printf 'Runas and Command-specific defaults for admin-test:\n    %s\n' "$option"
      printf 'User admin-test may run the following commands:\n    (ALL : ALL) ALL\n' ;;
    negated) printf '    (ALL : ALL) ALL\n    (ALL : ALL) !/usr/bin/bash\n' ;;
    fail) echo 'erro de consulta'; exit 1 ;;
    limited) echo '    (ALL) /usr/bin/true'; exit 0 ;;
    excluded) echo '    (ALL) ALL, !/usr/bin/bash'; exit 0 ;;
    plain) echo '    (ALL) ALL' ;;
    *) printf 'User admin-test may run the following commands:\n    (ALL : ALL) NOPASSWD: ALL\n' ;;
  esac
else
  case "${EXATO_TEST_WORK_SUDO:-denied}" in
    denied) printf 'User %s is not allowed to run sudo on teste.\n' "$EXATO_USER" >&2; exit 1 ;;
    restricted) echo '    (root) /usr/bin/true' ;;
    residual) echo '    (ALL:ALL) ALL' ;;
    fail) echo 'erro de consulta'; exit 1 ;;
  esac
fi
MOCK
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
# Variáveis apontam para nomes distintos dos comandos reais, conferindo o override.
export EXATO_SUDO="$TMP/bin/sudo-stub" EXATO_VISUDO="$TMP/bin/visudo-stub"
export EXATO_CVTSUDOERS="$TMP/bin/cvtsudoers-stub"
export EXATO_GPASSWD="$TMP/bin/gpasswd-stub" EXATO_USERMOD="$TMP/bin/usermod-stub"
reset_sudoers() {
  rm -rf "$EXATO_ROOT"
  mkdir -p "$EXATO_ROOT/etc/sudoers.d"
  rm -f "$TMP/removed" "$TMP/restored" "$TMP/visudo-calls" "$TMP/sudo-calls" "$TMP/probes" "$TMP/parser-calls"
  unset EXATO_TEST_INTERRUPT EXATO_TEST_SIGNAL EXATO_TEST_VISUDO_FAIL EXATO_TEST_ADMIN_SUDO EXATO_TEST_WORK_SUDO EXATO_TEST_GROUP_FAIL
  printf 'users wheel sudo\n' >"$TMP/groups"
  printf 'root ALL=(ALL:ALL) ALL\n@includedir %s/etc/sudoers.d\n' "$EXATO_ROOT" >"$EXATO_ROOT/etc/sudoers"
  cat >"$EXATO_ROOT/etc/sudoers.d/04_opik" <<'RULES'
# Configuração exclusiva do funcionário opik.
Defaults env_reset
opik ALL=(ALL) ALL
opik ALL=(ALL:ALL) NOPASSWD: ALL # comentário preservado
RULES
  printf '%%wheel ALL=(ALL:ALL) ALL\nopik-other ALL=(ALL) ALL # opik não é esta conta\n' >"$EXATO_ROOT/etc/sudoers.d/10-wheel"
  printf '%%wheel ALL=(ALL:ALL) ALL\n' >"$EXATO_ROOT/etc/sudoers.d/90-exato-admin"
  printf 'opik, %%wheel ALL=(ALL) ALL\n' >"$EXATO_ROOT/etc/sudoers.d/ignorado.bak"
  chmod 440 "$EXATO_ROOT/etc/sudoers" "$EXATO_ROOT/etc/sudoers.d/"*
  cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
  cp -f "$EXATO_ROOT/etc/sudoers.d/04_opik" "$TMP/direct-before"
  cp -f "$EXATO_ROOT/etc/sudoers.d/10-wheel" "$TMP/wheel-before"
  cp -f "$EXATO_ROOT/etc/sudoers.d/90-exato-admin" "$TMP/admin-before"
  cp -f "$EXATO_ROOT/etc/sudoers.d/ignorado.bak" "$TMP/ignored-before"
  direct_inode="$(stat -c %i "$EXATO_ROOT/etc/sudoers.d/04_opik")"
}
assert_groups() {
  [ "$(xargs -n1 <"$TMP/groups" | sort | xargs)" = "$1" ] || fail 'associação de grupos incorreta'
}
assert_restored() {
  cmp -s "$TMP/main-before" "$EXATO_ROOT/etc/sudoers" || fail 'alterou sudoers principal'
  cmp -s "$TMP/direct-before" "$EXATO_ROOT/etc/sudoers.d/04_opik" || fail 'não preservou/restaurou arquivo direto'
  [ "$(stat -c %i "$EXATO_ROOT/etc/sudoers.d/04_opik")" = "$direct_inode" ] || fail 'rollback não preservou inode'
  assert_groups 'sudo users wheel'
}
assert_untouched() {
  cmp -s "$TMP/wheel-before" "$EXATO_ROOT/etc/sudoers.d/10-wheel" || fail 'alterou regra de outra conta/grupo'
  cmp -s "$TMP/admin-before" "$EXATO_ROOT/etc/sudoers.d/90-exato-admin" || fail 'alterou regra administrativa'
  cmp -s "$TMP/ignored-before" "$EXATO_ROOT/etc/sudoers.d/ignorado.bak" || fail 'alterou arquivo com ponto'
}
expect_refusal() {
  if exato_drop_sudo >"$TMP/log"; then fail 'aceitou configuração insegura'; fi
  assert_restored
  assert_untouched
}
reset_sudoers
for EXATO_TEST_SCENARIO in missing nopassword locked expired expiredpassword inactive forcedpassword unknownexpiry nogroup rootadmin nologin; do
  exato_drop_sudo >"$TMP/log"
  [ ! -e "$TMP/removed" ] || fail "retirou sudo com admin $EXATO_TEST_SCENARIO"
  [ ! -e "$TMP/visudo-calls" ] || fail 'alterou sudoers antes de validar admin'
done
EXATO_TEST_SCENARIO=valid
inode="$(stat -c %i "$EXATO_ROOT/etc/sudoers.d/04_opik")"
exato_drop_sudo >"$TMP/log" || fail 'recusou concessão exclusiva válida'
[ ! -e "$EXATO_ROOT/etc/sudoers.d/04_opik" ] || fail 'não moveu o arquivo inteiro'
backups=("$EXATO_ROOT"/etc/sudoers.d/.disabled/04_opik.exato.*)
[ "${#backups[@]}" -eq 1 ] && [ -f "${backups[0]}" ] || fail 'faltou backup com ponto'
[ "$(stat -c %i "${backups[0]}")" = "$inode" ] || fail 'copiou/editou em vez de renomear'
[ "$(stat -c %a "${backups[0]}")" = 440 ] || fail 'mudou as permissões'
cmp -s "$TMP/direct-before" "${backups[0]}" || fail 'alterou o conteúdo original'
cmp -s "$TMP/main-before" "$EXATO_ROOT/etc/sudoers" || fail 'alterou /etc/sudoers'
[ "$(wc -l <"$TMP/removed")" -eq 2 ] || fail 'não retirou ambos os grupos'
[ "$(wc -l <"$TMP/visudo-calls")" -eq 2 ] || fail 'faltou visudo antes/depois'
[ "$(cat "$TMP/sudo-calls")" = $'admin-test\nopik' ] || fail 'não conferiu as duas contas'
assert_groups users
assert_untouched
# Um fragmento seguro anterior nunca pode ser movido quando outro é ambíguo.
for rule in 'opik, %wheel ALL=(ALL) ALL' 'opik , %wheel ALL=(ALL) ALL' 'User_Alias STAFF = opik, other' \
  $'opik ALL=(ALL) \\\n ALL' $'other, \\\n opik ALL=(ALL) ALL'; do
  reset_sudoers
  printf '%s\n' "$rule" >"$EXATO_ROOT/etc/sudoers.d/zz-ambiguous"
  cp -f "$EXATO_ROOT/etc/sudoers.d/zz-ambiguous" "$TMP/ambiguous-before"
  expect_refusal
  cmp -s "$TMP/ambiguous-before" "$EXATO_ROOT/etc/sudoers.d/zz-ambiguous" || fail 'alterou regra ambígua'
  grep -Eq 'zz-ambiguous:[12]:' "$TMP/log" || fail 'faltou diagnóstico de arquivo/linha'
  [ ! -e "$EXATO_ROOT/etc/sudoers.d/.disabled" ] || fail 'moveu arquivo antes de concluir análise'
  [ ! -e "$TMP/removed" ] || fail 'retirou grupos na recusa'
done
reset_sudoers
chmod u+w "$EXATO_ROOT/etc/sudoers"
printf 'opik ALL=(ALL) ALL\n' >>"$EXATO_ROOT/etc/sudoers"
cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
expect_refusal
grep -q 'sudoers:3:' "$TMP/log" || fail 'faltou linha da referência no arquivo principal'
# Arquivo misto, Defaults específico e usuário em comando também exigem revisão.
for rule in '%wheel ALL=(ALL) ALL' 'Defaults:opik !authenticate' 'other ALL=(ALL) /home/opik/bin/tool'; do
  reset_sudoers
  chmod u+w "$EXATO_ROOT/etc/sudoers.d/04_opik"
  printf '%s\n' "$rule" >>"$EXATO_ROOT/etc/sudoers.d/04_opik"
  cp -f "$EXATO_ROOT/etc/sudoers.d/04_opik" "$TMP/direct-before"
  expect_refusal
done
# Falha do admin acontece antes da remoção: arquivos voltam e grupos ficam iguais.
for scenario in fail limited excluded negated defaults runas runasdouble commanddefaults; do
  reset_sudoers
  export EXATO_TEST_ADMIN_SUDO="$scenario"
  expect_refusal
  [ ! -e "$TMP/removed" ] && [ ! -e "$TMP/restored" ] || fail 'mexeu em grupos antes de validar admin'
done
# Falhas posteriores restauram arquivos e todas as associações retiradas.
for scenario in residual query visudo wheel sudo; do
  reset_sudoers
  case "$scenario" in
    residual) export EXATO_TEST_WORK_SUDO=residual ;;
    query) export EXATO_TEST_WORK_SUDO=fail ;;
    visudo) export EXATO_TEST_VISUDO_FAIL=after ;;
    wheel|sudo) export EXATO_TEST_GROUP_FAIL="$scenario" ;;
  esac
  expect_refusal
  [ -s "$TMP/restored" ] || fail "não restaurou grupos após falha $scenario"
  [ "$(wc -l <"$TMP/removed")" -eq "$(wc -l <"$TMP/restored")" ] || fail 'restaurou quantidade incorreta de grupos'
  [ "$(stat -c %a "$EXATO_ROOT/etc/sudoers.d/04_opik")" = 440 ] || fail 'rollback mudou modo'
done
reset_sudoers
export EXATO_TEST_VISUDO_FAIL=before
expect_refusal
[ ! -e "$TMP/removed" ] || fail 'retirou grupos com sudoers inicialmente inválido'
reset_sudoers
EXATO_TEST_SCENARIO=future
export EXATO_TEST_WORK_SUDO=restricted EXATO_TEST_ADMIN_SUDO=plain
exato_drop_sudo >"$TMP/log" || fail 'recusou expiração futura válida ou concessão restrita'
reset_sudoers
EXATO_ADMIN="$EXATO_USER"
exato_drop_sudo >"$TMP/log"
[ ! -e "$TMP/removed" ] || fail 'permitiu remover o próprio admin'
# Defaults e includes são analisados antes de criar qualquer backup.
EXATO_ADMIN=admin-test EXATO_TEST_SCENARIO=valid
if [ -n "$EXATO_TEST_CVTSUDOERS" ]; then
for rule in 'Defaults>root, nobody rootpw' 'Defaults:opik, other targetpw' \
  'Defaults>#0 runaspw' 'Defaults>root !!runaspw' 'Defaults>#0 !!runaspw' 'Defaults rootpw' 'Defaults:admin-test targetpw' 'Defaults>root runaspw' \
  'Defaults env_reset, rootpw' 'Defaults@host targetpw' 'Defaults!/usr/bin/true runaspw' \
  $'Defaults env_reset, \\\n rootpw'; do
  for location in main admin included fragment; do
    reset_sudoers
    case "$location" in
      main) file="$EXATO_ROOT/etc/sudoers" ;;
      admin) file="$EXATO_ROOT/etc/sudoers.d/90-exato-admin" ;;
      fragment) file="$EXATO_ROOT/etc/sudoers.d/20-defaults" ;;
      included)
        file="$EXATO_ROOT/etc/extra.conf"
        chmod u+w "$EXATO_ROOT/etc/sudoers"
        printf '@include "extra.conf"\n' >>"$EXATO_ROOT/etc/sudoers" ;;
    esac
    [ ! -f "$file" ] || chmod u+w "$file"
    printf '%s\n' "$rule" >>"$file"
    cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
    cp -f "$EXATO_ROOT/etc/sudoers.d/90-exato-admin" "$TMP/admin-before"
    expect_refusal
    grep -Fq "$file:" "$TMP/log" || fail 'faltou diagnóstico do Defaults'
    # Confere também o parser isolado: referências a opik podem ser recusadas antes.
    if exato_sudoers_policy_safe >"$TMP/parser-log"; then fail "parser aceitou $rule"; fi
    grep -Fq "$file: Defaults" "$TMP/parser-log" || fail 'parser não identificou o Defaults inseguro'
    [ ! -e "$EXATO_ROOT/etc/sudoers.d/.disabled" ] || fail 'moveu antes de analisar Defaults'
    [ ! -e "$TMP/removed" ] || fail 'retirou grupos com Defaults inseguro'
  done
done
fi
for rule in "@include $EXATO_ROOT/etc/sudoers.d/04_opik" \
  "#include $EXATO_ROOT/etc/sudoers.d/04_opik" '@include sudoers.d/04_opik' \
  '@include "sudoers.d/04_opik"' '@include /outro/04_opik' \
  '@includedir /outro' '#includedir /outro' '@include /etc/%h'; do
  reset_sudoers
  chmod u+w "$EXATO_ROOT/etc/sudoers"
  printf '%s\n' "$rule" >>"$EXATO_ROOT/etc/sudoers"
  cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
  expect_refusal
  grep -q 'sudoers:3:' "$TMP/log" || fail 'faltou diagnóstico do include'
  [ ! -e "$EXATO_ROOT/etc/sudoers.d/.disabled" ] || fail 'moveu antes de analisar include'
done
# Um placeholder nunca pode substituir o original ainda presente.
reset_sudoers
placeholder=$(mktemp "$TMP/placeholder.XXXXXX")
EXATO_SUDOERS_ORIGINALS=("$EXATO_ROOT/etc/sudoers.d/04_opik")
EXATO_SUDOERS_BACKUPS=("$placeholder")
exato_restore_sudoers
assert_restored
[ ! -e "$placeholder" ] || fail 'deixou placeholder'
# O sinal chega ao processo da transação, inclusive dentro da consulta capturada.
for point in group admin; do
  for signal in TERM INT HUP; do
    reset_sudoers
    cp "$EXATO_ROOT/etc/sudoers.d/04_opik" "$EXATO_ROOT/etc/sudoers.d/05_opik"
    second_inode=$(stat -c %i "$EXATO_ROOT/etc/sudoers.d/05_opik")
    export EXATO_TEST_INTERRUPT=$point EXATO_TEST_SIGNAL=$signal
    if (
      export EXATO_TEST_PID=$BASHPID
      exato_drop_sudo
    ) >"$TMP/log"; then fail "ignorou $signal em $point"; fi
    assert_restored
    cmp -s "$TMP/direct-before" "$EXATO_ROOT/etc/sudoers.d/05_opik" || fail 'sinal perdeu segundo arquivo'
    [ "$(stat -c %i "$EXATO_ROOT/etc/sudoers.d/05_opik")" = "$second_inode" ] || fail 'sinal mudou segundo inode'
    [ "$(stat -c %a "$EXATO_ROOT/etc/sudoers.d/04_opik")" = 440 ] || fail 'sinal mudou modo'
    if [ "$point" = admin ]; then
      [ ! -e "$TMP/removed" ] && [ ! -e "$TMP/restored" ] || fail 'sinal no admin tocou grupos'
    else
      [ "$(wc -l <"$TMP/restored")" -eq 1 ] || fail 'rollback de sinal repetido ou ausente'
    fi
  done
done
# Uma saída inesperada usa o mesmo rollback, sem depender do status do comando.
reset_sudoers
if (
  exato_admin_policy_ready() { exit 7; }
  exato_drop_sudo
) >"$TMP/log"; then fail 'saída inesperada retornou sucesso'; fi
assert_restored
# Um erro não protegido no processo Bash ativa EXIT sob set -e.
reset_sudoers
if bash -c '
  . "$1"
  say() { false; }
  exato_drop_sudo
' _ "$ROOT/install/lib/exato.sh" >"$TMP/log"; then fail 'set -e retornou sucesso'; fi
assert_restored
[ "$(wc -l <"$TMP/restored")" -eq 2 ] || fail 'set -e não restaurou grupos'
# Arquivos ignorados pelo includedir não interferem na análise.
reset_sudoers
printf 'Defaults rootpw\n' >"$EXATO_ROOT/etc/sudoers.d/ignorado~"
exato_drop_sudo >"$TMP/log" || fail 'analisou arquivo terminado em til'
# Includes recursivos também são analisados; ciclos não repetem a visita.
reset_sudoers
chmod u+w "$EXATO_ROOT/etc/sudoers"
printf '@include "extra.conf"\n' >>"$EXATO_ROOT/etc/sudoers"
printf '@include sudoers\n@include "sudoers.d/04_opik"\n' >"$EXATO_ROOT/etc/extra.conf"
cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
expect_refusal
grep -q 'extra.conf:2:' "$TMP/log" || fail 'não analisou include recursivo'
[ ! -e "$EXATO_ROOT/etc/sudoers.d/.disabled" ] || fail 'include recursivo moveu arquivo'
# Traps anteriores são preservados tanto na recusa quanto no sucesso.
reset_sudoers
trap ':' INT TERM HUP
before_traps=$(trap -p INT TERM HUP EXIT)
export EXATO_TEST_ADMIN_SUDO=negated
expect_refusal
[ "$(trap -p INT TERM HUP EXIT)" = "$before_traps" ] || fail 'recusa alterou traps'
reset_sudoers
chmod u+w "$EXATO_ROOT/etc/sudoers"
printf 'Defaults !rootpw, !targetpw, !runaspw\n' >>"$EXATO_ROOT/etc/sudoers"
exato_drop_sudo >"$TMP/log" || fail 'recusou Defaults negados'
[ "$(trap -p INT TERM HUP EXIT)" = "$before_traps" ] || fail 'sucesso alterou traps'
trap - INT TERM HUP
[ "$(cat "$TMP/probes")" = "$(printf '%s\n' /usr/bin/true /usr/bin/bash "$(PATH=/usr/sbin:/usr/bin:/sbin:/bin command -v visudo)")" ] || fail 'faltou consulta efetiva'
reset_sudoers
(
  trap - INT TERM HUP EXIT
  exato_drop_sudo >"$TMP/log"
  [ -z "$(trap -p INT TERM HUP EXIT)" ] || fail 'sucesso deixou traps instalados'
)
# A resolução do probe não depende de um caminho fixo nem aceita visudo ausente.
reset_sudoers
if (
  trap - EXIT
  # Invocada indiretamente por exato_admin_policy_ready.
  # shellcheck disable=SC2329
  command() {
    [ "$*" != '-v visudo' ] || return 1
    builtin command "$@"
  }
  exato_drop_sudo
) >"$TMP/log"; then fail 'aceitou probe sem visudo'; fi
assert_restored
[ ! -e "$TMP/removed" ] || fail 'retirou grupos sem visudo'
grep -q 'visudo ausente' "$TMP/log" || fail 'faltou diagnóstico do probe ausente'
# O bloco adicional aceita negação ímpar, mas não a dupla negação.
reset_sudoers
export EXATO_TEST_ADMIN_SUDO=runasodd
exato_drop_sudo >"$TMP/log" || fail 'recusou negação ímpar no bloco específico'
# A ausência e a falha do conversor sempre preservam arquivos e grupos.
for converter in "$TMP/bin/ausente" /usr/bin/false; do
  reset_sudoers
  EXATO_CVTSUDOERS="$converter" expect_refusal
  grep -Fq "$EXATO_ROOT/etc/sudoers.d/90-exato-admin:" "$TMP/log" || fail 'falha do parser sem arquivo'
  [ ! -e "$TMP/removed" ] || fail 'retirou grupos sem parser'
done
# Cada arquivo é convertido, inclusive includes que não pertencem ao includedir.
reset_sudoers
chmod u+w "$EXATO_ROOT/etc/sudoers"
printf '@include extra.conf\n' >>"$EXATO_ROOT/etc/sudoers"
printf 'Defaults env_reset\n' >"$EXATO_ROOT/etc/extra.conf"
exato_drop_sudo >"$TMP/log" || fail 'recusou include seguro'
for file in "$EXATO_ROOT/etc/sudoers" "$EXATO_ROOT/etc/extra.conf" \
  "$EXATO_ROOT/etc/sudoers.d/04_opik" "$EXATO_ROOT/etc/sudoers.d/10-wheel" \
  "$EXATO_ROOT/etc/sudoers.d/90-exato-admin"; do
  grep -Fxq "$file" "$TMP/parser-calls" || fail "não converteu $file individualmente"
done
[ "$(wc -l <"$TMP/parser-calls")" -eq 5 ] || fail 'converteu arquivo ignorado'
if [ -n "$EXATO_TEST_CVTSUDOERS" ]; then
  # Vírgulas e chaves aparentes dentro de strings não são opções booleanas.
  for rule in 'Defaults lecture_file="notice, rootpw, tail"' \
    'Defaults lecture_file="/x, \"rootpw\": true, y"' \
    'Defaults !rootpw, !targetpw, !runaspw' 'Defaults>root !!!runaspw'; do
    reset_sudoers
    printf '%s\n' "$rule" >"$EXATO_ROOT/etc/sudoers.d/20-defaults"
    exato_drop_sudo >"$TMP/log" || fail "recusou Defaults seguro: $rule"
  done
  reset_sudoers
  printf 'Defaults opção inválida\n' >"$EXATO_ROOT/etc/sudoers.d/20-defaults"
  expect_refusal
  grep -Fq '20-defaults:' "$TMP/log" || fail 'erro de sintaxe sem arquivo'
fi
# Barras em quantidade par não podem ocultar a diretiva da próxima linha.
for count in 1 2 3 4; do
  reset_sudoers
  chmod u+w "$EXATO_ROOT/etc/sudoers"
  printf 'Defaults lecture_file=/x' >>"$EXATO_ROOT/etc/sudoers"
  for ((i=0; i<count; i++)); do printf "%s" "\\" >>"$EXATO_ROOT/etc/sudoers"; done
  printf '\n@include sudoers.d/04_opik\n' >>"$EXATO_ROOT/etc/sudoers"
  directives=$(exato_sudoers_directives "$EXATO_ROOT/etc/sudoers")
  if ((count%2==0)); then
    [[ "$directives" == *$'4\t@include\tsudoers.d/04_opik'* ]] || fail 'continuação par ocultou include'
    cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
    expect_refusal
    grep -q 'sudoers:4:' "$TMP/log" || fail 'faltou diagnóstico após barras pares'
  else
    [[ "$directives" != *'04_opik'* ]] || fail 'continuação ímpar foi ignorada'
  fi
done
# Alvos escapados e aspas abertas exigem revisão, mesmo se o prefixo existir.
for directive in @include '#include' @includedir '#includedir'; do
  for target in 'sudoers.d/10-wheel\ extra' '"sudoers.d/10-wheel' '"sudoers.d/10-wheel\ extra"'; do
    reset_sudoers
    chmod u+w "$EXATO_ROOT/etc/sudoers"
    printf '%s %s\n' "$directive" "$target" >>"$EXATO_ROOT/etc/sudoers"
    cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
    expect_refusal
    grep -q 'sudoers:3: include com escape ou aspas inválidas' "$TMP/log" || fail 'alvo ambíguo não recusado'
  done
done
# O include relativo usa a pasta do link, não a pasta do arquivo real.
reset_sudoers
mkdir -p "$EXATO_ROOT/etc/real" "$EXATO_ROOT/etc/links"
printf '@include child.conf\n' >"$EXATO_ROOT/etc/real/parent.conf"
printf 'Defaults env_reset\n' >"$EXATO_ROOT/etc/real/child.conf"
printf '@include ../sudoers.d/04_opik\n' >"$EXATO_ROOT/etc/links/child.conf"
ln -s ../real/parent.conf "$EXATO_ROOT/etc/links/parent.conf"
chmod u+w "$EXATO_ROOT/etc/sudoers"
printf '@include links/parent.conf\n' >>"$EXATO_ROOT/etc/sudoers"
cp -f "$EXATO_ROOT/etc/sudoers" "$TMP/main-before"
expect_refusal
grep -Fq 'links/child.conf:1:' "$TMP/log" || fail 'resolveu include relativo pela pasta real'
[ ! -e "$EXATO_ROOT/etc/sudoers.d/.disabled" ] || fail 'include via link moveu arquivo'
# O módulo final preserva acesso se algum módulo anterior falhou.
export EXATO_DIR="$ROOT/exato" EXATO_RUN_FAILED=true
bash "$ROOT/exato/modules/99-drop-sudo.sh" >"$TMP/log"
grep -q 'preservando sudo' "$TMP/log" || fail '99 não bloqueou execução após falha'
EXATO_RUN_FAILED=false EXATO_DROP_SUDO=false bash "$ROOT/exato/modules/99-drop-sudo.sh" >"$TMP/log"
grep -q 'Desligado' "$TMP/log" || fail 'ignorou piloto'
echo '[exato][teste] Proteção sudo: arquivos inteiros, recusas, consultas efetivas e rollback: ok'
