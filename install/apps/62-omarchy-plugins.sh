#!/usr/bin/env bash
set -euo pipefail

# Recoloca os plugins de usuário do omarchy-shell em ~/.config/omarchy/plugins.
#
# O shell.json (chezmoi) já diz quais plugins estão ligados e onde ficam na
# barra, mas os arquivos dos plugins não estão em lugar nenhum: nem no chezmoi,
# nem no Omarchy base. Depois de um format a barra referencia ids que não
# existem, o widget some, e o 63-agents-panel pula porque não acha o plugin.
#
# Dois tipos de origem, configurados em EZOMAR_OMARCHY_PLUGINS (lista separada
# por espaço, formato id=origem):
#
#   id=https://github.com/dono/repo.git   plugin de terceiros: git clone
#   id=clone:omarchy.<nome>               cópia editável de um plugin de fábrica,
#                                         o mesmo que `omarchy plugin clone` faz
#
# Exemplo:
#   EZOMAR_OMARCHY_PLUGINS="acme.weather=https://github.com/acme/omarchy-weather.git
#                           fulano.agents=clone:omarchy.agents"
#
# A cópia é feita aqui, sem passar pelo `omarchy plugin clone`, porque ele
# exige o omarchy-shell rodando e reescreve o shell.json, que é do chezmoi. O
# shell.json que volta do chezmoi já liga o plugin; só faltam os arquivos.
#
# Um clone tirado de um Omarchy mais novo pode não ser igual ao que se tinha:
# o plugin de fábrica muda entre versões. Por isso o backup-ai leva também
# ~/.config/omarchy/plugins inteiro, e o restore traz a cópia exata. Este
# módulo só cria o que está faltando, então não briga com o restore.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

say() { echo "[ezomar][omarchy-plugins] $*"; }

PLUGINS_DIR="$HOME/.config/omarchy/plugins"
# omarchy-plugin-catalog lê OMARCHY_PATH; um shell do herdr nem sempre tem.
export OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
export GIT_TERMINAL_PROMPT=0

command -v jq >/dev/null 2>&1 || { say "jq ausente." >&2; exit 1; }
if [ -z "${EZOMAR_OMARCHY_PLUGINS:-}" ]; then
  # Sem sair aqui: a varredura do shell.json lá embaixo é justamente o aviso
  # de que falta configurar esta lista.
  say "EZOMAR_OMARCHY_PLUGINS não definido; nada a instalar."
  say "Formato: EZOMAR_OMARCHY_PLUGINS=\"id=https://github.com/dono/repo.git id2=clone:omarchy.agents\""
fi

mkdir -p "$PLUGINS_DIR"
changed=0
failed=()

validate() {
  if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    omarchy-plugin-validate "$1"
  else
    jq -e '.id' "$1/manifest.json" >/dev/null
  fi
}

install_git() {
  local id="$1" url="$2" stage got
  stage="$(mktemp -d "$PLUGINS_DIR/.ezomar.XXXXXX")"
  if ! git clone --quiet -- "$url" "$stage/src"; then
    rm -rf "$stage"; say "FALHA ao clonar $url" >&2; return 1
  fi
  got="$(jq -r '.id // empty' "$stage/src/manifest.json" 2>/dev/null || true)"
  if [ "$got" != "$id" ]; then
    rm -rf "$stage"; say "FALHA: $url traz o id '$got', esperado '$id'." >&2; return 1
  fi
  if ! validate "$stage/src"; then
    rm -rf "$stage"; say "FALHA: $id não passou na validação." >&2; return 1
  fi
  mv "$stage/src" "$PLUGINS_DIR/$id"
  rm -rf "$stage"
}

# Espelha o copy_plugin/update_manifest do omarchy-plugin-clone para o caso
# comum (pasta com manifest.json). Plugins de fábrica no formato
# <nome>.manifest.json com clonePaths ficam para o comando oficial.
install_clone() {
  local id="$1" source_id="$2" info source_dir manifest source_name stage
  info="$(omarchy-plugin-catalog | jq -r --arg id "$source_id" '
    .[] | select(.firstParty and .id == $id) | [.sourceDir, .manifestPath, (.name // .id)] | @tsv')"
  if [ -z "$info" ]; then
    say "FALHA: plugin de fábrica $source_id não existe neste Omarchy." >&2; return 1
  fi
  IFS=$'\t' read -r source_dir manifest source_name <<<"$info"
  if [ "${manifest##*/}" != manifest.json ]; then
    say "FALHA: $source_id usa manifest com clonePaths; rode: omarchy plugin clone $source_id" >&2
    return 1
  fi
  # Chamada dentro de `if`, esta função roda sem errexit: cada passo que pode
  # falhar precisa do seu próprio || return, senão um cp ou jq quebrado deixa
  # um plugin pela metade que as próximas rodadas dão como "já instalado".
  stage="$(mktemp -d "$PLUGINS_DIR/.ezomar.XXXXXX")" || return 1
  cp -aL "$source_dir/." "$stage/" \
    || { rm -rf "$stage"; say "FALHA ao copiar $source_dir" >&2; return 1; }
  jq --arg id "$id" --arg name "My $source_name" --arg sourceId "$source_id" '
      .id = $id | .name = $name
      | if (.barWidget | type) == "object" then .barWidget.displayName = $name else . end
      | .omarchy = ((if (.omarchy | type) == "object" then .omarchy else {} end) + {clonedFrom: $sourceId})
      | del(.omarchy.clonePaths)' "$stage/manifest.json" > "$stage/manifest.json.tmp" \
    || { rm -rf "$stage"; say "FALHA ao reescrever o manifest de $id" >&2; return 1; }
  mv "$stage/manifest.json.tmp" "$stage/manifest.json" \
    || { rm -rf "$stage"; return 1; }
  validate "$stage" \
    || { rm -rf "$stage"; say "FALHA: $id não passou na validação." >&2; return 1; }
  mv "$stage" "$PLUGINS_DIR/$id" || { rm -rf "$stage"; return 1; }
}

for spec in ${EZOMAR_OMARCHY_PLUGINS:-}; do
  id="${spec%%=*}"
  src="${spec#*=}"
  if [ -z "$id" ] || [ "$id" = "$spec" ] || [ -z "$src" ] \
     || [[ ! $id =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || $id == *..* ]]; then
    say "Entrada inválida em EZOMAR_OMARCHY_PLUGINS: '$spec'" >&2
    failed+=("$spec"); continue
  fi

  target="$PLUGINS_DIR/$id"
  if [ -e "$target" ] || [ -L "$target" ]; then
    if [[ $src != clone:* ]] && [ -d "$target/.git" ]; then
      have="$(git -C "$target" remote get-url origin 2>/dev/null || true)"
      [ "${have%.git}" = "${src%.git}" ] \
        || say "Aviso: $id aponta para '$have', não para '$src'; deixando como está." >&2
    fi
    say "$id já instalado."
    continue
  fi

  case "$src" in
    clone:*)
      say "Criando $id como cópia de ${src#clone:}..."
      if install_clone "$id" "${src#clone:}"; then changed=1; else failed+=("$id"); fi
      ;;
    *)
      say "Clonando $id de $src..."
      if install_git "$id" "$src"; then changed=1; else failed+=("$id"); fi
      ;;
  esac
done

# Ids que o shell.json liga e que continuam sem pasta: avisa, para não virar
# um buraco silencioso na barra.
SHELL_JSON="$HOME/.config/omarchy/shell.json"
if [ -r "$SHELL_JSON" ]; then
  while IFS= read -r ref; do
    case "$ref" in omarchy.*) continue ;; esac
    [ -e "$PLUGINS_DIR/$ref" ] && continue
    omarchy-plugin-catalog 2>/dev/null | jq -e --arg id "$ref" 'any(.[]; .id == $id)' >/dev/null 2>&1 && continue
    say "Aviso: o shell.json usa o plugin '$ref', que não está instalado nem em EZOMAR_OMARCHY_PLUGINS." >&2
  done < <(jq -r '.. | objects | .id? // empty | strings | select(test("^[A-Za-z0-9_-]+\\.[A-Za-z0-9._-]+$"))' "$SHELL_JSON" | sort -u)
fi

if [ "$changed" -eq 1 ] && command -v omarchy-shell >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 \
    || say "Shell não respondeu; os plugins aparecem no próximo login (ou: omarchy-restart-shell)."
fi

if [ ${#failed[@]} -gt 0 ]; then
  say "Com falha: ${failed[*]}" >&2
  exit 1
fi
say "Plugins do Omarchy em dia."
