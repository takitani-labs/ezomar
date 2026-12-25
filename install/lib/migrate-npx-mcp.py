#!/usr/bin/env python3
"""Troca o registro antigo dos MCPs de navegador (npx) pelo binário instalado.

Uso: migrate-npx-mcp.py <nome> <comando> [args...] -- <arquivo>...

Mexe só na entrada <nome> que ainda chama o npx e preserva o resto do arquivo.
Cobre os JSON com `command` em texto ou em lista (opencode) e o TOML do Codex e
do Grok, que é editado como texto para não perder comentários.

O .claude.json é reescrito o tempo todo pelas sessões abertas, então a troca pega
a mesma trava que o Claude Code usa (a pasta <arquivo>.lock).
"""

import contextlib
import json
import os
import re
import sys
import tempfile
import time


@contextlib.contextmanager
def locked(path):
    if os.path.basename(path) != ".claude.json":
        yield
        return
    lock = f"{path}.lock"
    for _ in range(100):
        try:
            os.mkdir(lock)
            break
        except FileExistsError:
            time.sleep(0.1)
    else:
        raise ValueError("arquivo travado por outro processo há 10 s")
    try:
        yield
    finally:
        os.rmdir(lock)


def migrate_json(text, name, server):
    data = json.loads(text)
    changed = False

    def walk(node):
        nonlocal changed
        if isinstance(node, dict):
            entry = node.get(name)
            if isinstance(entry, dict):
                if entry.get("command") == "npx":
                    entry["command"], entry["args"] = server[0], server[1:]
                    changed = True
                elif isinstance(entry.get("command"), list) and entry["command"][:1] == ["npx"]:
                    entry["command"] = server
                    changed = True
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(data)
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n" if changed else None


def migrate_toml(text, name, server):
    section = re.search(rf"^\[mcp_servers\.{re.escape(name)}\]\n(?:(?!\[).*\n?)*", text, re.M)
    if not section or not re.search(r'^command = "npx"$', section.group(), re.M):
        return None
    block = section.group().replace('command = "npx"', f"command = {json.dumps(server[0])}")
    args = f"args = {json.dumps(server[1:], ensure_ascii=False)}"
    block, count = re.subn(r"^args = \[.*?\]$", lambda _: args, block, count=1, flags=re.M | re.S)
    if count != 1:
        raise ValueError(f"[mcp_servers.{name}] sem args reconhecível")
    return text[: section.start()] + block + text[section.end() :]


def migrate_file(path, name, server):
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    new = (migrate_toml if path.endswith(".toml") else migrate_json)(text, name, server)
    if new is None:
        return False
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".mcp-")
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write(new)
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)
    return True


def main():
    split = sys.argv.index("--", 3)
    name, server, files = sys.argv[1], sys.argv[2:split], sys.argv[split + 1 :]
    failed = False
    for path in files:
        # realpath: o config.toml de cada conta do Codex é um link para o shared.
        real = os.path.realpath(path)
        if not os.path.isfile(real) or not os.path.getsize(real):
            continue
        try:
            with locked(real):
                changed = migrate_file(real, name, server)
        except ValueError as error:
            print(f"{path}: {error}; corrija à mão.", file=sys.stderr)
            failed = True
            continue
        if changed:
            print(f"{path}: {name} agora roda sem o npx.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
