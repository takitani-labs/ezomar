#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TPL="$ROOT/install/templates/herdr-open-files"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

export HOME="$TMP/home" LOG="$TMP/opened.log"
mkdir -p "$HOME/bin" "$TMP/files/with space"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${@: -1}" >> "$LOG"\n' > "$HOME/bin/systemd-run"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$HOME/herdr.log"\n' > "$HOME/bin/herdr"
printf '#!/usr/bin/env bash\necho "codex-cli ${CODEX_TEST_VERSION:-0.180.0}"\n' > "$HOME/bin/codex"
chmod +x "$HOME/bin/"*
export PATH="$HOME/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }

opens() { # $1=url  $2=expected path
  : > "$LOG"
  HERDR_PLUGIN_CLICKED_URL="$1" bash "$TPL/open-local-file.sh" || fail "should open $1"
  [ "$(cat "$LOG")" = "$2" ] || fail "$1 opened '$(cat "$LOG")', expected '$2'"
}
refuses() { # $1=url
  : > "$LOG"
  if HERDR_PLUGIN_CLICKED_URL="$1" bash "$TPL/open-local-file.sh" 2>/dev/null; then fail "should refuse $1"; fi
  [ ! -s "$LOG" ] || fail "$1 was refused but still opened something"
}

F="$(realpath "$TMP/files")"
touch "$F/report.html" "$F/bundle.zip" "$F/with space/relatório \$HOME.pdf" "$F/run.html"
chmod +x "$F/run.html"

opens "file://$F/report.html" "$F/report.html"
opens "file://localhost$F/report.html" "$F/report.html"
opens "file://$(python3 -c 'import socket; print(socket.gethostname())')$F/report.html" "$F/report.html"
opens "file://$F/with%20space/relat%C3%B3rio%20%24HOME.pdf" "$F/with space/relatório \$HOME.pdf"
opens "file://$F/bundle.zip" "$F"
refuses "file://another-host$F/report.html"
refuses "file://$F/missing.html"
refuses "file://$F/run.html"
refuses "https://example.com/report.html"
mkdir "$F/folder.html"
refuses "file://$F/folder.html"

# O padrão decide o que sai do terminal; código e linha específica ficam no agente.
python3 - "$TPL/herdr-plugin.toml" <<'PY'
import re, sys, tomllib
manifest = tomllib.load(open(sys.argv[1], "rb"))
handler = manifest["link_handlers"][0]
assert handler["action"] in {a["id"] for a in manifest["actions"]}
matches = re.compile(handler["pattern"]).search
for url in ("file:///a/b.html", "file://host/a/B.PDF", "file:///a/c%20d.zip", "file:///a/x.tar.gz"):
    assert matches(url), url
for url in ("file:///a/b.rs", "file:///a/b.md", "file:///a/b.html#L12", "https://x.com/a.html", "file:///a/b.sh"):
    assert not matches(url), url
PY

out="$(bash "$ROOT/install/apps/69-herdr-open-files.sh")"
[ -x "$HOME/.local/share/herdr-open-files/open-local-file.sh" ] || fail "script not installed"
grep -qx "plugin link $HOME/.local/share/herdr-open-files" "$HOME/herdr.log" || fail "plugin not linked"
! grep -q Aviso <<<"$out" || fail "warned about a new enough Codex"
out="$(CODEX_TEST_VERSION=0.179.0 bash "$ROOT/install/apps/69-herdr-open-files.sh")"
grep -q 'Codex 0.179.0' <<<"$out" || fail "did not warn about an old Codex"

echo "herdr-open-files: ok"
