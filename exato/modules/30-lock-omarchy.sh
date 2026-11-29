#!/usr/bin/env bash
set -euo pipefail
# EXATO_LOCK=false: não muda o bloqueio; padrão protege a sessão após 300s.
# shellcheck source=install/lib/exato.sh
. "$EXATO_DIR/../install/lib/exato.sh"
[ "$EXATO_FLAVOR" = omarchy ] || exit 0
exato_off EXATO_LOCK && exit 0
# Descoberto em /usr/share/omarchy/config/omarchy/shell.json e
# shell/plugins/services/idle/Service.qml (4.0.x): idle.lock é em segundos.
# A shell recarrega o override do usuário sem alterar arquivos do pacote.
file="$EXATO_USER_HOME/.config/omarchy/shell.json"
mkdir -p "$(dirname "$file")"
python3 - "$file" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
data = json.loads(p.read_text()) if p.exists() else {}
if data.get('idle', {}).get('lock') == 300:
    print('[exato][lock] Bloqueio já configurado para 300s.')
else:
    data.setdefault('idle', {})['lock'] = 300
    p.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')
    print('[exato][lock] Bloqueio configurado para 300s.')
PY
chown "$EXATO_USER:$(id -gn "$EXATO_USER")" "$EXATO_USER_HOME/.config/omarchy" "$file"
if exato_user_command omarchy-shell lock status; then
  exato_user_command omarchy-shell idle enable >/dev/null
  say 'Bloqueio disponível e temporizador habilitado na sessão.'
else
  say 'Sem sessão gráfica: confirme omarchy-shell lock status e idle status após login.'
fi
