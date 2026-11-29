#!/usr/bin/env bash
set -euo pipefail

# Testa a recuperação de ambiente gráfico e os donos de diretórios sem root.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=install/lib/exato.sh
. "$ROOT/install/lib/exato.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
export EXATO_USER EXATO_ROOT="$TMP/root" EXATO_DIR="$ROOT/exato" EXATO_TEST_DIR="$TMP"
EXATO_USER="$(id -un)"
uid="$(id -u)"
runtime="$EXATO_ROOT/run/user/$uid"
mkdir -p "$TMP/bin" "$runtime/hypr/antiga" "$runtime/hypr/recente"
touch -d '2000-01-01' "$runtime/hypr/antiga"
touch -d '2001-01-01' "$runtime/hypr/recente"
python3 - "$runtime" <<'PY'
import socket, sys
for name in ['wayland-1', 'wayland-2']:
    with socket.socket(socket.AF_UNIX) as sock:
        sock.bind(sys.argv[1] + '/' + name)
PY
cat >"$TMP/bin/runuser" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = -u ] && [ "$3" = -- ] || exit 99
shift 3
exec "$@"
MOCK
cat >"$TMP/bin/chown" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" >>"$EXATO_TEST_DIR/chown-calls"
MOCK
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH" OMARCHY_PATH="$TMP/omarchy"
# Valores herdados de outra sessão não devem prevalecer sobre o usuário alvo.
export WAYLAND_DISPLAY=wayland-99 HYPRLAND_INSTANCE_SIGNATURE=incorreta
exato_user_command env >"$TMP/env"
grep -Fxq "OMARCHY_PATH=$OMARCHY_PATH" "$TMP/env" || fail 'omitiu OMARCHY_PATH'
grep -Fxq 'WAYLAND_DISPLAY=wayland-1' "$TMP/env" || fail 'não selecionou primeiro socket'
grep -Fxq 'HYPRLAND_INSTANCE_SIGNATURE=recente' "$TMP/env" || fail 'não selecionou instância mais recente'
grep -Fxq "XDG_RUNTIME_DIR=$runtime" "$TMP/env" || fail 'runtime incorreto'
grep -Fxq "DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime/bus" "$TMP/env" || fail 'DBus incorreto'
unset OMARCHY_PATH
exato_user_command env >"$TMP/env"
if [ -d /usr/share/omarchy ]; then
  grep -Fxq 'OMARCHY_PATH=/usr/share/omarchy' "$TMP/env" || fail 'omitiu padrão OMARCHY_PATH'
fi
rm -rf "$runtime"
exato_user_command env >"$TMP/env"
! grep -Eq '^(WAYLAND_DISPLAY|HYPRLAND_INSTANCE_SIGNATURE)=' "$TMP/env" || fail 'herdou sessão inexistente'
export EXATO_USER_HOME="$TMP/homes/novo/work" EXATO_FLAVOR=ubuntu
bash "$ROOT/exato/modules/31-lock-ubuntu.sh" >"$TMP/log"
for dir in "$TMP/homes" "$TMP/homes/novo" "$EXATO_USER_HOME" "$EXATO_USER_HOME/.config" "$EXATO_USER_HOME/.config/hypr"; do
  grep -Fxq "$dir" "$TMP/chown-calls" || fail "não atribuiu diretório criado: $dir"
done
! grep -Fxq "$TMP" "$TMP/chown-calls" || fail 'alterou dono de ancestral preexistente'
: >"$TMP/chown-calls"
bash "$ROOT/exato/modules/31-lock-ubuntu.sh" >"$TMP/log"
! grep -Fxq "$EXATO_USER_HOME/.config" "$TMP/chown-calls" || fail 'reexecução alterou pai preexistente'
echo '[exato][teste] Ambiente gráfico e diretórios Ubuntu: ok'
