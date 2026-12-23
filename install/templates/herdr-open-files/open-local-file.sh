#!/usr/bin/env bash
# Abre o link file:// clicado num painel do herdr, que sozinho só abre http(s).
set -euo pipefail

path="$(python3 -I - "${HERDR_PLUGIN_CLICKED_URL:?}" <<'PY'
import os, socket, stat, sys
from urllib.parse import unquote, urlsplit

url = urlsplit(sys.argv[1])
local = ("", "localhost", socket.gethostname().lower())
if url.scheme != "file" or url.netloc.lower() not in local:
    sys.exit("not a file on this machine: " + sys.argv[1])
path = os.path.realpath(unquote(url.path))
if any(ord(c) < 32 for c in path):
    sys.exit("refusing a path with control characters")
try:
    info = os.stat(path)
except OSError as err:
    sys.exit(f"cannot open {path}: {err.strerror}")
if not stat.S_ISREG(info.st_mode):
    sys.exit("not a regular file: " + path)
# Compactado abre a pasta: o clique é para achar o arquivo, não para extrair.
if path.lower().endswith((".zip", ".tar", ".gz", ".tgz", ".7z", ".rar")):
    path = os.path.dirname(path)
# O link vem do texto de um agente, então nada executável abre com um clique.
elif info.st_mode & 0o111:
    sys.exit("refusing an executable file: " + path)
print(path)
PY
)"

# Roda pelo systemd do usuário, e não dentro do herdr.service: o servidor do
# herdr não tem WAYLAND_DISPLAY, e o aplicativo não pode morrer quando o herdr
# reinicia. KillMode=process deixa o app vivo depois que o xdg-open termina.
exec systemd-run --user --collect --quiet --expand-environment=no \
  -p KillMode=process -- xdg-open "$path"
