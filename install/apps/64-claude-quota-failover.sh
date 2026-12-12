#!/usr/bin/env bash
set -euo pipefail

# Registra o hook que continua a conversa em outra conta quando a cota acaba.
#
# O evento é `StopFailure` com matcher `rate_limit`: ele dispara quando o turno
# morre por erro de API e sabe distinguir o motivo. É melhor gatilho que ler o
# JSONL da conversa atrás da mensagem de erro, que muda de forma a cada versão.
#
# Vai em TODOS os perfis Claude, porque qualquer um deles pode ser o que esgota.
# Idempotente: se o hook já está lá, não duplica; se está com outro caminho,
# troca pelo canônico.
#
# O caminho canônico é o clone de trabalho (~/work/repos/takitani-labs/ezomar,
# ou EZOMAR_CANONICAL_CLONE), quando ele existe, e não o clone que está rodando.
# Os settings.json dos perfis são do chezmoi e trazem esse caminho; rodar daqui
# a partir do clone do bootstrap (~/.local/share/ezomar) reescreveria todos os
# perfis, o próximo `chezmoi apply` desfaria, e os dois ficariam se alternando.
# Sem o clone de trabalho (máquina nova, antes do restore-repos), vale o que
# está rodando.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"
CANONICAL_CLONE="${EZOMAR_CANONICAL_CLONE:-$HOME/work/repos/takitani-labs/ezomar}"
CANONICAL_HANDLER="$CANONICAL_CLONE/scripts/claude-quota-failover.sh"
HANDLER="$CANONICAL_HANDLER"
PROFILES_ROOT="${CLAUDE_PROFILES_ROOT:-$HOME/.claude-profiles}"

say() { echo "[ezomar][quota-failover] $*"; }

if [ ! -f "$HANDLER" ]; then
  # Máquina nova antes do restore-repos: o clone canônico ainda não voltou, mas
  # os settings.json do chezmoi já apontam para ele. Reescrever para o clone do
  # bootstrap seria a alternância com o chezmoi; o format-day roda este módulo
  # de novo depois do restore-repos.
  if grep -qsF "$CANONICAL_HANDLER" "$PROFILES_ROOT"/*/settings.json; then
    say "Os perfis já apontam para $CANONICAL_HANDLER, que volta com o restore-repos; nada a fazer agora."
    exit 0
  fi
  HANDLER="$SCRIPT_DIR/../../scripts/claude-quota-failover.sh"
fi

[ -f "$HANDLER" ] || { say "handler ausente: $HANDLER" >&2; exit 1; }
chmod +x "$HANDLER"

if [ ! -d "$PROFILES_ROOT" ]; then
  say "sem perfis em $PROFILES_ROOT; nada a fazer."
  exit 0
fi

if [ ! -x "$HOME/.local/bin/herdr-switch-agent-profile" ]; then
  say "herdr-switch-agent-profile não instalado; rode o módulo 69 antes."
  say "O hook vai ser registrado assim mesmo e só age quando o switcher existir."
fi

HANDLER="$(readlink -f "$HANDLER")" PROFILES_ROOT="$PROFILES_ROOT" python3 <<'PYEOF'
import json
import os
import pathlib
import stat

handler = os.environ["HANDLER"]
handler_name = os.path.basename(handler)
root = pathlib.Path(os.environ["PROFILES_ROOT"])
command = f'bash {handler}'
touched = []


def is_ours(cmd):
    # O mesmo handler pode estar registrado a partir de outro clone (o do
    # bootstrap mora em ~/.local/share/ezomar, o de trabalho em ~/work/repos) ou
    # vir assim do chezmoi. Comparar o comando inteiro fazia cada clone novo
    # acrescentar um segundo hook; o que identifica o hook é o nome do script.
    parts = (cmd or "").split()
    return bool(parts) and os.path.basename(parts[-1]) == handler_name


for profile in sorted(root.iterdir()):
    settings = profile / "settings.json"
    if not settings.is_file():
        continue
    try:
        data = json.loads(settings.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        continue

    hooks = data.setdefault("hooks", {})
    entries = hooks.setdefault("StopFailure", [])

    # Já registrado com este caminho e uma vez só? Nada a fazer. O instalador
    # roda de novo a cada máquina e a cada atualização do ezomar.
    ours = [
        h.get("command")
        for entry in entries
        for h in (entry.get("hooks") or [])
        if is_ours(h.get("command"))
    ]
    if ours == [command]:
        continue

    # Senão tira toda entrada do handler (outro caminho, ou duplicada) e põe
    # uma só, apontando para o caminho canônico.
    kept = []
    for entry in entries:
        inner = [h for h in (entry.get("hooks") or []) if not is_ours(h.get("command"))]
        if inner:
            kept.append({**entry, "hooks": inner})
        elif not entry.get("hooks"):
            kept.append(entry)
    kept.append({
        "matcher": "rate_limit",
        "hooks": [{"type": "command", "command": command}],
    })
    hooks["StopFailure"] = kept

    # Escrita atômica: um settings.json truncado deixa o perfil sem configuração
    # nenhuma, e isso só aparece na próxima vez que ele for aberto. O temporário
    # nasce com o modo do original: write_text usaria o umask (0644), e o
    # settings.json de alguns perfis é 0600 porque carrega token.
    mode = stat.S_IMODE(settings.stat().st_mode)
    tmp = settings.with_suffix(".json.tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise
    tmp.replace(settings)
    touched.append(profile.name)

print("  registrado em: " + (", ".join(touched) if touched else "(nenhum, já estava em todos)"))
PYEOF

say "Pronto. Para desligar: EZOMAR_QUOTA_FAILOVER=off em ~/.config/ezomar/config.sh"
say "Log das trocas: ~/.local/state/ezomar/quota-failover.log"
