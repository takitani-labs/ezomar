#!/usr/bin/env bash
set -euo pipefail

# Executa o módulo e o hook reais com comandos falsos e um root temporário.
# Não usa rede, pacote proprietário, instalação de pacotes nem privilégios.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=install/lib/exato.sh
. "$ROOT/install/lib/exato.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
export EXATO_ROOT="$TMP/root" EXATO_DIR="$ROOT/exato" EXATO_TEST_DIR="$TMP"
export EXATO_TERAMIND_INSTANCE=tenant.example.invalid EXATO_TERAMIND_ROUTER=router.example.invalid
export EXATO_TERAMIND_DEB="$TMP/agent.deb" EXATO_USER EXATO_TEST_CHECKSUM
EXATO_USER="$(id -un)"
EXATO_TEST_CHECKSUM="$(bash -c '. "$1"; printf "%s" "${sha256sums[0]}"' _ "$ROOT/exato/arch/tmagent-bin/PKGBUILD")"
mkdir -p "$TMP/bin" "$TMP/trust-store" "$EXATO_ROOT/etc/tmagent" "$EXATO_ROOT/usr/share/tmagent" "$EXATO_ROOT/var/log"
printf 'pacote fictício\n' >"$EXATO_TERAMIND_DEB"
cat >"$EXATO_ROOT/usr/share/tmagent/deploy.sh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf 'deploy\n' >>"$EXATO_TEST_DIR/deploys"
[ "$(stat -c %a "$EXATO_ROOT/var/log/tmagent-install.log")" = 600 ] || exit 98
cmp -s "$EXATO_ROOT/etc/tmagent/install.env" "$EXATO_TEST_DIR/previous.env" || exit 97
printf 'saída privada do fornecedor: %s\n' "$TMINSTANCE"
printf 'erro privado do fornecedor: %s\n' "$TMROUTER" >&2
# Simula fornecedor que afrouxa o modo do log antes de falhar.
if [ "${EXATO_TEST_DIRTY_LOG:-false}" = true ]; then chmod 644 "$EXATO_ROOT/var/log/tmagent-install.log"; fi
[ "${EXATO_TEST_DEPLOY:-ok}" != fail ] || exit 1
[ "${EXATO_TEST_DEPLOY:-ok}" != mismatch ] || exit 0
printf '[other]\ninstance = incorreta\nrouter = incorreto\n[server_connection]\nrouter = %s\ninstance = %s\n' "$TMROUTER" "$TMINSTANCE" >"$EXATO_ROOT/etc/teramind.conf"
MOCK
cat >"$TMP/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$1" >>"$EXATO_TEST_DIR/pacman-calls"
case "$1" in
  -Q)
    [ "$EXATO_TEST_PACKAGE" = current ] || exit 1
    printf 'tmagent-bin 26.30.496-2\n' ;;
  -S) exit 0 ;;
  -U)
    [ "${EXATO_TEST_HOOK:-run}" != skip ] || exit 0
    bash -c '. "$1"; post_install' _ "$EXATO_DIR/arch/tmagent-bin/tmagent.install" ;;
  *) exit 99 ;;
esac
MOCK
cat >"$TMP/bin/sha256sum" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = "$EXATO_TERAMIND_DEB" ] || exit 99
printf '%s  %s\n' "$EXATO_TEST_CHECKSUM" "$1"
MOCK
cat >"$TMP/bin/runuser" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
shift 3
exec "$@"
MOCK
cat >"$TMP/bin/chown" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$EXATO_TEST_DIR/chown-calls"
exit 0
MOCK
cat >"$TMP/bin/makepkg" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
: >tmagent-bin-test.pkg.tar.zst
MOCK
cat >"$TMP/bin/dpkg-deb" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$3" in Version) echo 1.0 ;; Package) echo tmagent ;; *) exit 99 ;; esac
MOCK
cat >"$TMP/bin/dpkg-query" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$EXATO_TEST_PACKAGE" = current ] || exit 1
printf 'install ok installed 1.0'
MOCK
cat >"$TMP/bin/apt" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$INSTALL_LOG_OUTPUT" = console ] || exit 99
"$EXATO_ROOT/usr/share/tmagent/deploy.sh" --install
MOCK
cat >"$TMP/bin/trust" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  extract)
    [ "$2" = --filter=ca-anchors ] && [ "$3" = --format=pem-directory ] && [ "$4" = --purpose=server-auth ] && [ "$5" = --overwrite ] || exit 99
    [ "${EXATO_TEST_TRUST_FAIL:-false}" != true ] || exit 1
    for cert in "$EXATO_TEST_DIR/trust-store/"*.cer; do
      [ -f "$cert" ] || continue
      cp "$cert" "$6/${cert##*/}.pem"
    done
    chmod 555 "$6" ;;
  anchor)
    printf '%s\n' "$*" >>"$EXATO_TEST_DIR/anchors"
    fingerprint="$(openssl x509 -in "$3" -noout -fingerprint -sha256)"
    printf '%s %s\n' "$2" "$fingerprint" >>"$EXATO_TEST_DIR/ca-actions"
    if [ "$2" = --store ]; then
      cp "$3" "$EXATO_TEST_DIR/trust-store/imported.cer"
    elif [ "$2" = --remove ]; then
      for cert in "$EXATO_TEST_DIR/trust-store/"*.cer; do
        [ -f "$cert" ] || continue
        if [ "$(openssl x509 -in "$cert" -noout -fingerprint -sha256)" = "$fingerprint" ]; then rm "$cert"; fi
      done
    else exit 99; fi ;;
  *) exit 99 ;;
esac
MOCK
cat >"$TMP/bin/update-ca-trust" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = extract ] || exit 99
printf 'extract\n' >>"$EXATO_TEST_DIR/anchors"
MOCK
chmod +x "$TMP/bin/"* "$EXATO_ROOT/usr/share/tmagent/deploy.sh"
export PATH="$TMP/bin:$PATH" EXATO_TEST_PACKAGE=current EXATO_FLAVOR=omarchy
reset_env() {
  printf 'TMINSTANCE=anterior.example.invalid\nTMROUTER=anterior.example.invalid\n' >"$EXATO_ROOT/etc/tmagent/install.env"
  chmod 600 "$EXATO_ROOT/etc/tmagent/install.env"
  cp "$EXATO_ROOT/etc/tmagent/install.env" "$TMP/previous.env"
  rm -f "$TMP/deploys" "$TMP/pacman-calls"
}
run_module() { bash "$ROOT/exato/modules/60-teramind.sh" >"$TMP/console" 2>&1; }
reset_env
printf '[server_connection]\ninstance = tenant-antigo.example.invalid\nrouter = router-antigo.example.invalid\n' >"$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'não aplicou tenant diferente no pacote atual'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'tenant diferente não fez exatamente um deploy'
! grep -qx -- -U "$TMP/pacman-calls" || fail 'reinstalou pacote para mudar tenant'
exato_teramind_configured || fail 'configuração efetiva não confere'
! cmp -s "$EXATO_ROOT/etc/tmagent/install.env" "$TMP/previous.env" || fail 'não confirmou ambiente após deploy'
[ "$(stat -c %a "$EXATO_ROOT/var/log/tmagent-install.log")" = 600 ] || fail 'log não é privado'
grep -q 'saída privada' "$EXATO_ROOT/var/log/tmagent-install.log" || fail 'perdeu stdout do fornecedor'
grep -q 'erro privado' "$EXATO_ROOT/var/log/tmagent-install.log" || fail 'perdeu stderr do fornecedor'
! grep -Eq 'tenant.example.invalid|router.example.invalid|privad' "$TMP/console" || fail 'expôs dados do fornecedor no console'
# Só a versão e o arquivo efetivo autorizam o no-op; o env pode ser reparado.
reset_env
chmod 644 "$EXATO_ROOT/var/log/tmagent-install.log"
rm "$TMP/chown-calls"
run_module || fail 'no-op efetivamente configurado falhou'
[ "$(stat -c %a "$EXATO_ROOT/var/log/tmagent-install.log")" = 600 ] || fail 'no-op deixou log legível'
grep -Fxq "root:root $EXATO_ROOT/var/log/tmagent-install.log" "$TMP/chown-calls" || fail 'no-op não corrigiu dono do log'
# Saídas dispensadas e erros iniciais também devem proteger um log existente.
for scenario in disabled missingdeb invaliddeb; do
  chmod 644 "$EXATO_ROOT/var/log/tmagent-install.log"
  rm "$TMP/chown-calls"
  case "$scenario" in
    disabled) EXATO_TERAMIND=false run_module || fail 'dispensa falhou' ;;
    missingdeb) EXATO_TERAMIND_DEB='' run_module || fail 'dispensa sem pacote falhou' ;;
    invaliddeb) if EXATO_TERAMIND_DEB="$TMP/ausente.deb" run_module; then fail 'aceitou pacote ausente'; fi ;;
  esac
  [ "$(stat -c %a "$EXATO_ROOT/var/log/tmagent-install.log")" = 600 ] || fail "log exposto em $scenario"
  grep -Fxq "root:root $EXATO_ROOT/var/log/tmagent-install.log" "$TMP/chown-calls" || fail "dono incorreto em $scenario"
done
[ ! -e "$TMP/deploys" ] || fail 'repetiu deploy com versão e conf iguais'
# Um install.env já com o valor desejado não torna uma conf antiga válida.
exato_install_env >/dev/null
cp "$EXATO_ROOT/etc/tmagent/install.env" "$TMP/previous.env"
printf '[server_connection]\ninstance = antigo\nrouter = antigo\n' >"$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'tratou install.env como prova de configuração'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'não reconfigurou conf divergente'
for EXATO_TEST_DEPLOY in fail mismatch; do
  export EXATO_TEST_DEPLOY EXATO_TEST_DIRTY_LOG=true
  reset_env
  printf '[server_connection]\ninstance = antigo\nrouter = antigo\n' >"$EXATO_ROOT/etc/teramind.conf"
  if run_module; then fail "aceitou deploy $EXATO_TEST_DEPLOY"; fi
  cmp -s "$EXATO_ROOT/etc/tmagent/install.env" "$TMP/previous.env" || fail 'sobrescreveu ambiente após falha'
  [ "$(stat -c %a "$EXATO_ROOT/var/log/tmagent-install.log")" = 600 ] || fail 'erro de deploy deixou log exposto'
done
unset EXATO_TEST_DEPLOY EXATO_TEST_DIRTY_LOG
# Instalação Arch nova: o hook real faz deploy e o módulo não o repete.
reset_env
EXATO_TEST_PACKAGE=missing
rm "$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'instalação Arch simulada falhou'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'deploy duplicado entre hook e módulo'
grep -qx -- -U "$TMP/pacman-calls" || fail 'não exercitou instalação do pacote'
# Se o hook não rodou, o módulo ainda precisa completar o registro.
reset_env
export EXATO_TEST_HOOK=skip
rm "$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'fallback sem hook falhou'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'fallback não fez um único deploy'
unset EXATO_TEST_HOOK
# Ubuntu: o postinst já registra na instalação nova; tenant posterior usa deploy.
EXATO_FLAVOR=ubuntu
reset_env
rm "$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'instalação Ubuntu simulada falhou'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'repetiu deploy após postinst Ubuntu'
EXATO_TEST_PACKAGE=current
reset_env
printf '[server_connection]\ninstance = antigo\nrouter = antigo\n' >"$EXATO_ROOT/etc/teramind.conf"
run_module || fail 'não trocou tenant no Ubuntu'
[ "$(wc -l <"$TMP/deploys")" -eq 1 ] || fail 'deploy Ubuntu com tenant diferente incorreto'
# Os defaults do router precisam coincidir com compute_router() do fornecedor.
unset EXATO_TERAMIND_ROUTER
[ "$(exato_teramind_router)" = rt.teramind.co ] || fail 'router cloud padrão incorreto'
EXATO_TERAMIND_INSTANCE=onsite
[ "$(exato_teramind_router)" = 192.168.1.100 ] || fail 'router onsite padrão incorreto'
# CA: certificados reais diferentes com o mesmo CN não são a mesma identidade.
cert="$TMP/quick-web-proxy.cer"
for name in quick-web-proxy rotated unrelated; do
  subject='Proxy de teste'
  if [ "$name" = unrelated ]; then subject='Outra CA'; fi
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -keyout "$TMP/$name.key" -out "$TMP/$name.cer" -days 1 -subj "/CN=$subject" >/dev/null 2>&1
done
if exato_teramind_ca_ready "$cert"; then fail 'aceitou trust store vazio'; fi
cp "$cert" "$TMP/trust-store/current.cer"
exato_teramind_ca_ready "$cert" || fail 'não encontrou fingerprint da CA instalada'
rm "$TMP/trust-store/current.cer"
cp "$TMP/rotated.cer" "$TMP/trust-store/stale.cer"
cp "$TMP/unrelated.cer" "$TMP/trust-store/unrelated.cer"
if exato_teramind_ca_ready "$cert"; then fail 'confundiu CA rotacionada com CN idêntico'; fi
if exato_teramind_ca_ready "$TMP/ausente.cer"; then fail 'aceitou certificado ausente'; fi
if EXATO_TEST_TRUST_FAIL=true exato_teramind_ca_ready "$cert"; then fail 'aceitou falha ao exportar âncoras'; fi
# O no-op real do módulo deve importar a CA nova e retirar somente a antiga.
EXATO_FLAVOR=omarchy
EXATO_TERAMIND_INSTANCE=tenant.example.invalid
EXATO_TERAMIND_ROUTER=router.example.invalid
export EXATO_TERAMIND_ROUTER
reset_env
printf '[server_connection]\ninstance = %s\nrouter = %s\n' "$EXATO_TERAMIND_INSTANCE" "$EXATO_TERAMIND_ROUTER" >"$EXATO_ROOT/etc/teramind.conf"
mkdir -p "$EXATO_ROOT/var/lib/tmagent/certs"
cp "$cert" "$EXATO_ROOT/var/lib/tmagent/certs/quick-web-proxy.cer"
run_module || fail 'não reparou CA no no-op'
[ ! -e "$TMP/deploys" ] || fail 'repetiu deploy para rotacionar CA'
exato_teramind_ca_ready "$cert" || fail 'CA nova não ficou instalada'
[ ! -e "$TMP/trust-store/stale.cer" ] || fail 'manteve CA antiga com o mesmo CN'
[ -f "$TMP/trust-store/unrelated.cer" ] || fail 'removeu CA de outro assunto'
[ "$(grep -c '^--store ' "$TMP/ca-actions")" -eq 1 ] || fail 'não importou exatamente uma CA nova'
[ "$(grep -c '^--remove ' "$TMP/ca-actions")" -eq 1 ] || fail 'não removeu exatamente a CA antiga'
# Mesmo se o hook já importou a nova, a âncora antiga ainda precisa sair.
cp "$TMP/rotated.cer" "$TMP/trust-store/stale.cer"
run_module || fail 'não removeu âncora antiga com CA nova já presente'
[ ! -e "$TMP/trust-store/stale.cer" ] || fail 'no-op deixou âncora antiga'
[ "$(grep -c '^--store ' "$TMP/ca-actions")" -eq 1 ] || fail 'reimportou CA já presente'
rm "$TMP/anchors" "$TMP/ca-actions"
# shellcheck source=exato/arch/tmagent-bin/tmagent.install
# shellcheck disable=SC1091
. "$ROOT/exato/arch/tmagent-bin/tmagent.install"
_tmagent_ca --store "$cert" >/dev/null
_tmagent_ca --remove "$cert" >/dev/null
grep -Fxq "anchor --store $cert" "$TMP/anchors" || fail 'não ancorou quick-web-proxy.cer'
grep -Fxq "anchor --remove $cert" "$TMP/anchors" || fail 'não removeu quick-web-proxy.cer'
[ "$(grep -cx extract "$TMP/anchors")" -eq 2 ] || fail 'não regenerou trust store'
# Mesmo sob errexit do chamador, falhas não abortam hooks do pacman.
bash -e <<'HOOKS' >"$TMP/hooks-console" || fail 'falha abortou hook do pacman'
  # shellcheck source=exato/arch/tmagent-bin/tmagent.install
  . "$EXATO_DIR/arch/tmagent-bin/tmagent.install"
  _deploy() { return 1; }
  _tmagent_ca() { return 1; }
  _tmagent_log() { return 1; }
  systemctl() { return 1; }
  rm() { return 1; }
  post_install
  post_upgrade
  pre_remove
  post_remove
HOOKS
bash -c 'before=$-; . "$1"; [ "$before" = "$-" ]' _ "$ROOT/exato/arch/tmagent-bin/tmagent.install" || fail 'hook mudou opções do shell ao ser carregado'
# Certificado ausente deve aparecer pendente e tornar a verificação incompleta.
rm "$EXATO_ROOT/var/lib/tmagent/certs/quick-web-proxy.cer"
cat >"$TMP/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = is-active ]
MOCK
chmod +x "$TMP/bin/systemctl"
EXATO_FLAVOR=omarchy EXATO_FIREWALL=false EXATO_SSH=true EXATO_LOCK=false \
  EXATO_LUKS_TRIM=false EXATO_SECURE_BOOT=false \
  bash "$ROOT/exato/modules/90-verify.sh" >"$TMP/verify" && fail 'verificação aprovou CA ausente'
grep -q '✗ CA Teramind pendente' "$TMP/verify" || fail 'não marcou CA ausente como pendente'
! grep -q '✓ CA' "$TMP/verify" || fail 'CA ausente recebeu aprovação'
echo '[exato][teste] Teramind: tenant efetivo, deploy único, falhas, log privado e CA: ok'
