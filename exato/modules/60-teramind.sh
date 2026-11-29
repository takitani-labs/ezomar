#!/usr/bin/env bash
set -euo pipefail
# EXATO_TERAMIND=false: não instala monitoramento.
# EXATO_TERAMIND_DEB: arquivo oficial fornecido pelo admin, nunca versionado.
# EXATO_TERAMIND_INSTANCE: tenant (ou prompt com TTY); EXATO_TERAMIND_ROUTER: opcional.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
# Protege também logs antigos nos caminhos dispensados e nas saídas por erro.
# EXATO_ROOT é recusado pelo runner; permite ensaiar sem tocar o sistema real.
target_root="${EXATO_ROOT:-}"
log="$target_root/var/log/tmagent-install.log"
cert="$target_root/var/lib/tmagent/certs/quick-web-proxy.cer"
build_dir=""
state_dir=""
secure_log() {
  if [ -e "$log" ]; then chmod 600 "$log" && chown root:root "$log"; fi
}
cleanup() {
  local status=$?
  if [ -n "$build_dir" ] && ! rm -rf -- "$build_dir"; then status=1; fi
  if [ -n "$state_dir" ] && ! rm -rf -- "$state_dir"; then status=1; fi
  if ! secure_log; then say 'Não foi possível proteger o log Teramind.'; status=1; fi
  exit "$status"
}
trap cleanup EXIT
secure_log
prepare_log() {
  mkdir -p "${log%/*}"
  (umask 077; : >>"$log")
  secure_log
}
repair_ca() {
  if [ "$EXATO_FLAVOR" = omarchy ] && [ -f "$cert" ]; then
    # Confere SHA256 mesmo no no-op e retira âncoras antigas após rotação.
    exato_teramind_ca_repair "$cert"
  fi
}
exato_off EXATO_TERAMIND && exit 0
if [ -z "${EXATO_TERAMIND_DEB:-}" ]; then say 'Sem EXATO_TERAMIND_DEB: agente pulado; forneça o .deb oficial para completar o piloto.'; exit 0; fi
[ -f "$EXATO_TERAMIND_DEB" ] || { say 'Arquivo .deb não encontrado.'; exit 1; }
if [ -z "${EXATO_TERAMIND_INSTANCE:-}" ]; then
  if [ -t 0 ]; then
    say 'Informe a instância Teramind (entrada oculta para proteger o tenant).'
    read -rs EXATO_TERAMIND_INSTANCE
    printf '\n'
    export EXATO_TERAMIND_INSTANCE
  else
    say 'Sem TTY e sem EXATO_TERAMIND_INSTANCE; não é possível registrar o agente.'; exit 1
  fi
fi
exato_teramind_validate
installed=false
deployed=false
if [ "$EXATO_FLAVOR" = omarchy ]; then
  package_dir="$EXATO_DIR/arch/tmagent-bin"
  # O PKGBUILD público é confiável; só lemos metadados, sem rodar prepare/package.
  read -r version release checksum < <(bash -c '. "$1"; printf "%s %s %s\n" "$pkgver" "$pkgrel" "${sha256sums[0]}"' _ "$package_dir/PKGBUILD")
  if [ "$(sha256sum "$EXATO_TERAMIND_DEB" | cut -d' ' -f1)" != "$checksum" ]; then
    say 'Versão/checksum incompatível. Atualize pkgver/sha256sums no PKGBUILD após validar o novo .deb.'; exit 1
  fi
  if [ "$(pacman -Q tmagent-bin 2>/dev/null || true)" = "tmagent-bin $version-$release" ]; then installed=true; fi
  backend=ebpf
else
  version="$(dpkg-deb -f "$EXATO_TERAMIND_DEB" Version)"
  [ "$(dpkg-deb -f "$EXATO_TERAMIND_DEB" Package)" = tmagent ] || { say 'O .deb deve conter o pacote tmagent.'; exit 1; }
  if [ "$(dpkg-query -W -f='${Status} ${Version}' tmagent 2>/dev/null || true)" = "install ok installed $version" ]; then installed=true; fi
  backend=auto
fi
# install.env é apenas o último resultado confirmado, nunca a prova de registro.
if [ "$installed" = true ] && exato_teramind_configured; then
  repair_ca
  exato_install_env
  say 'Teramind já instalado e configurado nesta versão.'; exit 0
fi
prepare_log
if [ "$installed" = false ] && [ "$EXATO_FLAVOR" = omarchy ]; then
  pacman -S --needed --noconfirm base-devel iptables iproute2 curl gnupg p11-kit ca-certificates-utils
  build_dir="$(mktemp -d /tmp/exato-tmagent.XXXXXX)"
  cp "$package_dir/PKGBUILD" "$package_dir/tmagent.install" "$build_dir/"
  cp -- "$EXATO_TERAMIND_DEB" "$build_dir/tmagent_${version}_ubuntu24_amd64.deb"
  chmod 755 "$build_dir"
  chown -R "$EXATO_USER:$(id -gn "$EXATO_USER")" "$build_dir"
  # makepkg recusa root; o build não recebe nenhuma variável de tenant.
  # As expansões de $1 pertencem ao bash do build.
  # shellcheck disable=SC2016
  runuser -u "$EXATO_USER" -- env -u EXATO_TERAMIND_INSTANCE -u EXATO_TERAMIND_ROUTER \
    bash -c 'cd -- "$1"; makepkg --cleanbuild --noconfirm' _ "$build_dir"
  packages=("$build_dir"/tmagent-bin-*.pkg.tar.*)
  [ -f "${packages[0]}" ] || { say 'Build não produziu pacote.'; exit 1; }
  # O sinal do hook fica separado do build gravável pelo funcionário.
  state_dir="$(mktemp -d /tmp/exato-tmagent-state.XXXXXX)"
  # O hook recebe o tenant novo sem sobrescrever o último install.env válido.
  if ! TMINSTANCE="$EXATO_TERAMIND_INSTANCE" TMROUTER="$(exato_teramind_router)" \
      EXATO_TERAMIND_DEPLOY_RESULT="$state_dir/deploy.status" \
      pacman -U --noconfirm "${packages[0]}" >>"$log" 2>&1; then
    say 'Instalação Teramind falhou; confira o log privado localmente.'; exit 1
  fi
  if [ -f "$state_dir/deploy.status" ] && grep -qx success "$state_dir/deploy.status"; then
    deployed=true
  fi
elif [ "$installed" = false ]; then
  # Copia sem tokens no nome: variantes popup ignoram o ambiente do postinst.
  build_dir="$(mktemp -d /tmp/exato-tmagent.XXXXXX)"
  cp -- "$EXATO_TERAMIND_DEB" "$build_dir/agent.deb"
  # Console do fornecedor vai somente ao log privado. Desliga o term.log do
  # apt e mantém umask 077 inclusive para arquivos abertos pelo postinst.
  if ! (umask 077; cd "$build_dir"; TMINSTANCE="$EXATO_TERAMIND_INSTANCE" TMROUTER="$(exato_teramind_router)" \
      FILE_TRACKER_BACKEND=auto INSTALL_LOG_OUTPUT=console \
      apt -o Dir::Log::Terminal=/dev/null install -y ./agent.deb) >>"$log" 2>&1; then
    say 'Instalação oficial falhou; confira o log privado localmente.'; exit 1
  fi
  if exato_teramind_configured; then deployed=true; fi
fi
# Pacote já presente com outro tenant, ou hook que não conseguiu configurar:
# só nesses casos o módulo precisa chamar deploy.sh diretamente.
if [ "$deployed" = false ]; then
  if ! TMINSTANCE="$EXATO_TERAMIND_INSTANCE" TMROUTER="$(exato_teramind_router)" \
      PACKAGE_MODE=installed "$target_root/usr/share/tmagent/deploy.sh" --install --auto-bpf \
      --file-tracker-backend "$backend" >>"$log" 2>&1; then
    say 'Registro Teramind falhou; confira o log privado localmente.'; exit 1
  fi
fi
if ! exato_teramind_configured; then
  say 'Configuração efetiva difere da solicitada; preservando install.env anterior.'; exit 1
fi
exato_install_env
repair_ca
say 'Teramind instalado; faça login gráfico e confirme o registro na console.'
say 'Hyprland: apps/sites/arquivos/DLP funcionam; gravação de tela exige GNOME Mutter ScreenCast.'
