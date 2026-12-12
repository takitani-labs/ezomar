#!/usr/bin/env bash
set -euo pipefail

# Backup do Gmail com o GYB (Got Your Back, GAM-team/got-your-back).
#
# O mail-backup.service/.timer vêm do chezmoi, mas o que eles executam não vinha
# de lugar nenhum: depois de um format o timer disparava de hora em hora uma
# unit sem binário. Este módulo põe no lugar as três peças que faltavam:
#
#   ~/.local/share/gyb-src   código do GYB na versão fixada, mais um .venv (uv)
#   ~/.local/bin/gyb         wrapper que roda o gyb.py com esse venv
#   ~/.local/bin/mail-backup-sync   o que a unit chama, uma conta por vez
#
# Por que do código-fonte e não o binário do release: o build PyInstaller do
# upstream quebra com o forkserver do Python 3.14. O venv usa um Python do uv
# (3.13 por padrão), separado do Python do sistema.
#
# O que é segredo NÃO passa por aqui: ~/.config/gyb (client_secrets.json e um
# token .cfg por conta) volta pelo restore-ai. Sem ele o módulo instala o resto,
# não liga o timer e avisa; o mail-backup-sync também sai limpo nesse caso.
# O acervo (~/mail-backup) é dado, não configuração: traga do disco antigo ou
# deixe o GYB baixar de novo.
#
# Knobs (em ~/.config/ezomar/config.sh):
#   EZOMAR_GYB_ACCOUNTS     "email:pasta email2:pasta2" (sem isto, o timer não liga
#                           e um mail-backup-sync antigo diferente não é trocado)
#   EZOMAR_GYB_VERSION      default 1.97 (tag v<versão> no GitHub)
#   EZOMAR_GYB_PYTHON       default 3.13
#   EZOMAR_GYB_BACKUP_DIR   default ~/mail-backup
#   EZOMAR_GYB_FULL_HOUR    hora da rodada com refresh de labels; default 04

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

TPL="$SCRIPT_DIR/../templates/gyb-mail-backup"
SRC="$HOME/.local/share/gyb-src"
BIN_DIR="$HOME/.local/bin"
GYB_CONFIG="$HOME/.config/gyb"
VERSION="${EZOMAR_GYB_VERSION:-1.97}"
PYVER="${EZOMAR_GYB_PYTHON:-3.13}"

say() { echo "[ezomar][gyb] $*"; }

# uv vem do mise (59) quando não está no pacman.
export PATH="$BIN_DIR:$HOME/.local/share/mise/shims:$PATH"

[ -d "$TPL" ] || { say "Template ausente: $TPL" >&2; exit 1; }
command -v uv >/dev/null 2>&1 || { say "uv ausente (pacman: uv, ou mise use -g uv)." >&2; exit 1; }

current=""
[ -f "$SRC/gyb.py" ] && current="$(sed -n "s/^__version__ = '\(.*\)'.*/\1/p" "$SRC/gyb.py" | head -1)"

if [ "$current" = "$VERSION" ] && [ -x "$SRC/.venv/bin/python" ]; then
  say "GYB $VERSION já instalado em $SRC."
else
  say "Baixando GYB v$VERSION (código-fonte do GitHub)..."
  stage="$(mktemp -d "${TMPDIR:-/tmp}/ezomar-gyb.XXXXXX")"
  trap 'rm -rf "$stage"' EXIT
  curl -fsSL "https://github.com/GAM-team/got-your-back/archive/refs/tags/v$VERSION.tar.gz" -o "$stage/gyb.tar.gz"
  mkdir "$stage/src"
  tar -xzf "$stage/gyb.tar.gz" -C "$stage/src" --strip-components=1
  [ -f "$stage/src/gyb.py" ] || { say "Tarball sem gyb.py; versão $VERSION existe?" >&2; exit 1; }

  # O venv guarda caminhos absolutos, então nasce já no destino final. A versão
  # anterior fica de lado até o venv novo funcionar, para uma falha de rede no
  # pip não deixar o timer sem GYB.
  mkdir -p "$(dirname "$SRC")"
  old=""
  if [ -e "$SRC" ]; then old="$SRC.old.$$"; mv "$SRC" "$old"; fi
  mv "$stage/src" "$SRC"
  say "Criando venv (Python $PYVER) e instalando dependências..."
  if uv venv --quiet --python "$PYVER" "$SRC/.venv" \
     && uv pip install --quiet --python "$SRC/.venv/bin/python" -r "$SRC/requirements.txt"; then
    [ -n "$old" ] && rm -rf "$old"
  else
    rm -rf "$SRC"
    [ -n "$old" ] && mv "$old" "$SRC"
    say "FALHA ao montar o venv; versão anterior mantida." >&2
    exit 1
  fi
  say "GYB $VERSION instalado em $SRC."
fi

# Um mail-backup-sync diferente do template sem a lista de contas no config é,
# quase sempre, a versão antiga com as contas escritas dentro. Trocar por este
# template agora faria o timer rodar sem conta nenhuma: melhor parar e avisar.
if [ -z "${EZOMAR_GYB_ACCOUNTS:-}" ] && [ -e "$BIN_DIR/mail-backup-sync" ] \
   && ! cmp -s "$TPL/mail-backup-sync" "$BIN_DIR/mail-backup-sync"; then
  say "$BIN_DIR/mail-backup-sync existe e difere do template, e EZOMAR_GYB_ACCOUNTS não está definido." >&2
  say "Ponha as contas dele em $EZOMAR_CONFIG_FILE (EZOMAR_GYB_ACCOUNTS=\"email:pasta ...\") e rode de novo." >&2
  exit 1
fi

install -D -m 0755 "$TPL/gyb" "$BIN_DIR/gyb"
install -D -m 0755 "$TPL/mail-backup-sync" "$BIN_DIR/mail-backup-sync"
"$BIN_DIR/gyb" --version >/dev/null 2>&1 || { say "O wrapper gyb não roda; veja $SRC/.venv." >&2; exit 1; }
say "gyb e mail-backup-sync em $BIN_DIR."

# Ligar o timer só quando ele tem o que fazer; do contrário vira uma falha por hora.
if ! systemctl --user cat mail-backup.timer >/dev/null 2>&1; then
  say "mail-backup.timer ausente; ele vem do repo de dotfiles (chezmoi)."
  exit 0
fi
if [ -z "${EZOMAR_GYB_ACCOUNTS:-}" ]; then
  say "EZOMAR_GYB_ACCOUNTS não definido; timer não ligado."
  say "Ex.: EZOMAR_GYB_ACCOUNTS=\"eu@empresa.com:empresa eu@gmail.com:pessoal\" em $EZOMAR_CONFIG_FILE"
  # Timer já ligado (o restore-ai traz o link em timers.target.wants) e sem
  # contas: o mail-backup-sync falha a cada hora. Melhor falhar aqui também.
  if [ "$(systemctl --user is-enabled mail-backup.timer 2>/dev/null || true)" = enabled ]; then
    say "mail-backup.timer está habilitado sem contas: o backup do Gmail está parado." >&2
    exit 1
  fi
  exit 0
fi
if [ ! -r "$GYB_CONFIG/client_secrets.json" ]; then
  say "Sem $GYB_CONFIG/client_secrets.json (volta no restore-ai); timer não ligado."
  say "Depois do restore: EZOMAR_INSTALL_ONLY=73-gyb-mail-backup.sh ./install.sh"
  exit 0
fi
BACKUP_DIR="${EZOMAR_GYB_BACKUP_DIR:-$HOME/mail-backup}"
missing_archive=()
for acct in $EZOMAR_GYB_ACCOUNTS; do
  email=${acct%%:*}; dir=${acct#*:}
  [ "$dir" = "$acct" ] && dir=$email
  [ -r "$GYB_CONFIG/$email.cfg" ] \
    || say "Aviso: sem token para $email; autorize com: gyb --email $email --config-folder $GYB_CONFIG --action estimate" >&2
  [ -f "$BACKUP_DIR/$dir/msg-db.sqlite" ] || missing_archive+=("$dir")
done

if [ "${#missing_archive[@]}" -gt 0 ]; then
  # Sem o acervo, o primeiro disparo baixaria tudo de novo (~220 mil mensagens
  # por conta) e criaria um msg-db.sqlite novo, que depois briga com o acervo
  # trazido do disco antigo. Isso vale também quando o timer já está habilitado:
  # o restore-ai traz o link em timers.target.wants, então "já ligado" é
  # justamente o caso do format. O timer fica desligado até o acervo voltar.
  systemctl --user daemon-reload
  systemctl --user disable --now mail-backup.timer >/dev/null 2>&1 || true
  say "mail-backup.timer DESLIGADO: falta o acervo de: ${missing_archive[*]}" >&2
  say "Traga o acervo do disco antigo e só então ligue o timer:" >&2
  say "  rsync -a <disco-antigo>/home/$USER/mail-backup/ $BACKUP_DIR/" >&2
  say "  systemctl --user enable --now mail-backup.timer" >&2
elif [ "$(systemctl --user is-enabled mail-backup.timer 2>/dev/null || true)" = enabled ]; then
  say "mail-backup.timer já habilitado."
else
  systemctl --user daemon-reload
  systemctl --user enable --now mail-backup.timer
  say "mail-backup.timer habilitado."
fi
