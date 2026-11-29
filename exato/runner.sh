#!/usr/bin/env bash
set -euo pipefail

# A ordem numérica é parte da segurança: 90 verifica; 99 tira sudo por último.
# EXATO_INSTALL_ONLY/SKIP: nomes completos separados por espaços, como apps.sh.
EXATO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export EXATO_DIR
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
exato_run() {
  local flavor=$1
  export EXATO_FLAVOR="$flavor" EXATO_MODULE=runner LC_ALL=C
  [ -z "${EXATO_ROOT:-}" ] || { say 'EXATO_ROOT é reservado aos testes das funções.'; return 1; }
  # shellcheck disable=SC1091
  . /etc/os-release
  case "$flavor:${ID:-}:${VERSION_ID:-}" in
    omarchy:omarchy:*|ubuntu:ubuntu:26.04) ;;
    *) say 'Distribuição incorreta: use Omarchy ou Ubuntu 26.04 com a entrada correspondente.'; return 1 ;;
  esac
  [ "$EUID" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] || {
    say 'Execute via sudo a partir da conta de trabalho; login root direto é recusado.'; return 1;
  }
  export EXATO_USER="${EXATO_USER:-$SUDO_USER}" EXATO_ADMIN="${EXATO_ADMIN:-exato-admin}"
  [[ "$EXATO_ADMIN" =~ ^[a-z_][a-z0-9_-]*$ ]] || { say 'Nome de admin inválido.'; return 1; }
  [ "$EXATO_USER" != root ] && id "$EXATO_USER" >/dev/null || return 1
  [ "$EXATO_USER" != "$EXATO_ADMIN" ] || { say 'As contas devem ser distintas.'; return 1; }
  export EXATO_USER_HOME
  EXATO_USER_HOME="$(getent passwd "$EXATO_USER" | cut -d: -f6)"
  if [ "$flavor" = omarchy ]; then export EXATO_ADMIN_GROUP=wheel; else export EXATO_ADMIN_GROUP=sudo; fi
  exato_run_modules
}

exato_run_modules() {
  local script name selected skipped skip
  local failed=()
  export EXATO_RUN_FAILED=false
  for script in "$EXATO_DIR"/modules/[0-9][0-9]-*.sh; do
    name="${script##*/}"; skip=0
    if [ -n "${EXATO_INSTALL_ONLY:-}" ]; then
      skip=1
      for selected in $EXATO_INSTALL_ONLY; do
        if [ "$name" = "$selected" ]; then skip=0; break; fi
      done
    fi
    for skipped in ${EXATO_INSTALL_SKIP:-}; do
      if [ "$name" = "$skipped" ]; then skip=1; break; fi
    done
    if [ "$skip" -eq 1 ]; then say "$name pulado pelos filtros EXATO_INSTALL_ONLY/SKIP."; continue; fi
    export EXATO_MODULE="${name%.sh}"
    say 'Executando módulo.'
    if bash "$script"; then :; else
      say 'FALHOU; seguindo para o próximo módulo.'
      failed+=("$name")
      export EXATO_RUN_FAILED=true
    fi
  done
  export EXATO_MODULE=runner
  if [ "${#failed[@]}" -gt 0 ]; then
    say "Módulos com falha: ${failed[*]}. Corrija e reexecute."
    return 1
  fi
  say 'Módulos selecionados concluídos.'
}
