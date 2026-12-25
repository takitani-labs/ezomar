#!/usr/bin/env bash
set -euo pipefail

# Exercita install/apps/65-agents-skills.sh e ezomar-sync-skills em HOME isolado:
# espelha os skills listados para Codex (todos os perfis com auth.json, sem
# duplicar o symlink ~/.codex), Gemini/Antigravity, ~/.agents, Kimi Code (raiz
# e perfis) e pi; migra cópias legadas do ezdora; preserva symlinks, pastas sem
# marcador e marcadores de outros módulos; garante idempotência e proteção de
# edição local em agents-skills.list.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MOD="$ROOT/install/apps/65-agents-skills.sh"
TMP="$(mktemp -d)"
cleanup() { rm -rf -- "$TMP"; }
trap cleanup EXIT

fail() { echo "FALHOU: $*" >&2; exit 1; }

H="$TMP/home"
mkdir -p \
  "$H/.claude/skills/brand-validate" \
  "$H/.claude/skills/brand-create" \
  "$H/.claude/skills/competitor-recon/reference" \
  "$H/.claude/skills/tropadobolsonaro" \
  "$H/.codex-profiles/shared" \
  "$H/.codex-profiles/personal/skills" \
  "$H/.codex-profiles/exato/skills" \
  "$H/.codex-profiles/link/skills" \
  "$H/.gemini/skills" \
  "$H/.agents/skills" \
  "$H/.kimi-code/skills" \
  "$H/.kimi-code-profiles/personal/skills" \
  "$H/.pi/agent/skills"

# Perfis reais do Codex têm auth.json; shared não tem.
printf '{}\n' >"$H/.codex-profiles/personal/auth.json"
printf '{}\n' >"$H/.codex-profiles/exato/auth.json"
printf '{}\n' >"$H/.codex-profiles/link/auth.json"
ln -s "$H/.codex-profiles/personal" "$H/.codex"

# Skills fonte
printf '# brand-validate v1\n' >"$H/.claude/skills/brand-validate/SKILL.md"
printf '# brand-create v1\n' >"$H/.claude/skills/brand-create/SKILL.md"
printf '# competitor-recon v1\n' >"$H/.claude/skills/competitor-recon/SKILL.md"
printf 'ref1\n' >"$H/.claude/skills/competitor-recon/reference/guia.md"
printf '# tropa\n' >"$H/.claude/skills/tropadobolsonaro/SKILL.md"

# Casos de proteção nos destinos:
# 1) Symlink no destino nunca é substituído (mesmo com marcador no alvo).
linked_dir="$TMP/external-skill"
mkdir -p "$linked_dir"
printf '# symlinked\n' >"$linked_dir/SKILL.md"
touch "$linked_dir/.synced-from-ezomar"
ln -s "$linked_dir" "$H/.codex-profiles/link/skills/brand-validate"

# 2) Pasta local sem marcador é preservada.
mkdir -p "$H/.gemini/skills/brand-create"
printf '# local edit\n' >"$H/.gemini/skills/brand-create/SKILL.md"

# 3) Pasta com marcador de outro módulo (71-tropa.sh) é preservada.
mkdir -p "$H/.gemini/skills/tropadobolsonaro"
printf '# tropa copy\n' >"$H/.gemini/skills/tropadobolsonaro/SKILL.md"
touch "$H/.gemini/skills/tropadobolsonaro/.synced-from-ezomar-tropa"

# 4) Cópia legada do ezdora (.synced-from-ezdora) com arquivo obsoleto é migrada.
mkdir -p "$H/.gemini/skills/competitor-recon/reference"
printf '# old\n' >"$H/.gemini/skills/competitor-recon/SKILL.md"
printf 'obsoleto\n' >"$H/.gemini/skills/competitor-recon/reference/velho.md"
touch "$H/.gemini/skills/competitor-recon/.synced-from-ezdora"

# 1. Primeira execução do módulo
HOME="$H" XDG_CONFIG_HOME="$H/.config" bash "$MOD" >/dev/null

[ -x "$H/.local/bin/ezomar-sync-skills" ] || fail "1: ezomar-sync-skills não instalado"
[ -f "$H/.config/ezomar/agents-skills.list" ] || fail "1: agents-skills.list não instalado"

# shared sem auth.json não recebe skills
[ ! -e "$H/.codex-profiles/shared/skills" ] || fail "1: shared sem auth recebeu skills"

# Todos os destinos esperados receberam brand-validate com marcador
for dst_root in \
  "$H/.codex-profiles/personal" \
  "$H/.codex-profiles/exato" \
  "$H/.gemini" \
  "$H/.agents" \
  "$H/.kimi-code" \
  "$H/.kimi-code-profiles/personal" \
  "$H/.pi/agent"; do
  dst="$dst_root/skills/brand-validate"
  [ -f "$dst/.synced-from-ezomar" ] || fail "1: marcador ausente em $dst"
  diff -rq --exclude=.synced-from-ezomar "$H/.claude/skills/brand-validate" "$dst" \
    || fail "1: cópia divergente em $dst"
done

# Proteções verificadas
[ -L "$H/.codex-profiles/link/skills/brand-validate" ] || fail "1: substituiu symlink"
[ "$(readlink "$H/.codex-profiles/link/skills/brand-validate")" = "$linked_dir" ] || fail "1: alterou alvo do symlink"
grep -q '# local edit' "$H/.gemini/skills/brand-create/SKILL.md" || fail "1: sobrescreveu pasta sem marcador"
[ ! -f "$H/.gemini/skills/brand-create/.synced-from-ezomar" ] || fail "1: marcou pasta local"

# Migração de .synced-from-ezdora -> .synced-from-ezomar + remoção de arquivo obsoleto
[ -f "$H/.gemini/skills/competitor-recon/.synced-from-ezomar" ] || fail "1: não migrou marcador do ezdora"
[ ! -e "$H/.gemini/skills/competitor-recon/.synced-from-ezdora" ] || fail "1: marcador legado sobrou"
[ ! -e "$H/.gemini/skills/competitor-recon/reference/velho.md" ] || fail "1: arquivo obsoleto sobrou"
[ -f "$H/.gemini/skills/competitor-recon/reference/guia.md" ] || fail "1: arquivo novo ausente"

# 2. Idempotência: segunda execução não reescreve cópia inalterada
touch -d '2025-01-01T00:00:00Z' "$H/.gemini/skills/brand-validate/SKILL.md"
before_ts="$(stat -c %Y "$H/.gemini/skills/brand-validate/SKILL.md")"
HOME="$H" XDG_CONFIG_HOME="$H/.config" "$H/.local/bin/ezomar-sync-skills" >/dev/null
after_ts="$(stat -c %Y "$H/.gemini/skills/brand-validate/SKILL.md")"
[ "$before_ts" = "$after_ts" ] || fail "2: reescreveu cópia inalterada"

# 3. --dry-run não escreve no disco
printf '# brand-validate v2\n' >"$H/.claude/skills/brand-validate/SKILL.md"
HOME="$H" XDG_CONFIG_HOME="$H/.config" "$H/.local/bin/ezomar-sync-skills" --dry-run >/dev/null
grep -q 'v1' "$H/.gemini/skills/brand-validate/SKILL.md" || fail "3: --dry-run alterou destino"

# 4. Atualização real propaga v2 e preserva tropadobolsonaro mesmo se passado com --skill
HOME="$H" XDG_CONFIG_HOME="$H/.config" "$H/.local/bin/ezomar-sync-skills" --skill brand-validate --skill tropadobolsonaro >/dev/null
grep -q 'v2' "$H/.gemini/skills/brand-validate/SKILL.md" || fail "4: não atualizou para v2"
grep -q '# tropa copy' "$H/.gemini/skills/tropadobolsonaro/SKILL.md" || fail "4: pisou em marcador do 71-tropa"

# 5. Edição local em agents-skills.list não é sobrescrita ao rodar o módulo de novo
printf 'brand-validate\n' >"$H/.config/ezomar/agents-skills.list"
HOME="$H" XDG_CONFIG_HOME="$H/.config" bash "$MOD" >/dev/null
[ "$(cat "$H/.config/ezomar/agents-skills.list")" = "brand-validate" ] || fail "5: sobrescreveu edição local da lista"

# 6. Skills de sistema sem uso saem, e só os links do pacote; o hook fica instalado
mkdir -p "$H/.config/omarchy/hooks" "$H/.agents/skills/omarchy-make-game"
ln -s /usr/share/omarchy/default/agents/skills/omarchy-make-app "$H/.claude/skills/omarchy-make-app"
ln -s /usr/share/omarchy/default/agents/skills/omarchy "$H/.claude/skills/omarchy"
ln -s /opt/superwhisper/assets/agent-skill/superwhisper "$H/.pi/agent/skills/superwhisper"
ln -s "$H/meu-skill" "$H/.gemini/skills/omarchy-contribute"
HOME="$H" XDG_CONFIG_HOME="$H/.config" bash "$MOD" >/dev/null
[ ! -L "$H/.claude/skills/omarchy-make-app" ] || fail "6: link do Omarchy sem uso ficou"
[ ! -L "$H/.pi/agent/skills/superwhisper" ] || fail "6: link do superwhisper ficou"
[ -L "$H/.claude/skills/omarchy" ] || fail "6: tirou um skill em uso"
[ -d "$H/.agents/skills/omarchy-make-game" ] || fail "6: tirou uma pasta do usuário"
[ -L "$H/.gemini/skills/omarchy-contribute" ] || fail "6: tirou um link do usuário"
[ -x "$H/.config/omarchy/hooks/post-update.d/21-ezomar-unused-skills" ] || fail "6: hook ausente"

echo "OK: 65-agents-skills.sh"
