#!/usr/bin/env bash
set -euo pipefail

# Instala o que o ~/.config/mise/config.toml declara.
#
# O arquivo vem do chezmoi (módulo 30). O que faltava era alguém rodar
# `mise install` depois que ele chega, então numa máquina limpa nenhuma das
# ferramentas aparecia e só se descobria quando o comando não existia.
#
# A lista mora nos dotfiles e muda (hoje: aws-cli, azure-cli, bun, dotnet, gh,
# go, pre-commit, terraform, uv). A que o resto do fluxo cobra é o gh: o
# .gitconfig dos dotfiles reescreve git@github.com: para https e chama o shim
# do mise como credential helper, pelo caminho absoluto. Todo clone privado
# feito depois do chezmoi (50, 72, restore-repos) depende deste módulo já ter
# rodado; sem o shim o git para pedindo usuário no terminal.
#
# Nada aqui depende do 58. O número vem de quando o config.toml declarava
# codex e grok, que o npm também instala; hoje ele não declara nenhum dos dois,
# nem o node.

command -v mise >/dev/null 2>&1 || {
  echo "[ezomar][mise] mise não encontrado. O Omarchy costuma trazer; instale antes." >&2
  exit 1
}

CONFIG="$HOME/.config/mise/config.toml"
if [ ! -f "$CONFIG" ]; then
  echo "[ezomar][mise] Sem $CONFIG: o chezmoi (módulo 30) ainda não entregou os dotfiles."
  echo "[ezomar][mise] Rode este módulo de novo depois do chezmoi:"
  echo "[ezomar][mise]   bash install/apps/59-mise-tools.sh"
  exit 0
fi

DECLARED="$(grep -cE '^\s*"?[a-z@:./-]+"?\s*=' "$CONFIG" | head -1 || echo 0)"
echo "[ezomar][mise] $CONFIG declara $DECLARED ferramenta(s). Instalando o que faltar..."

# --yes porque um install limpo precisa aceitar cada backend novo, e travar
# esperando confirmação no meio do dia do format não ajuda ninguém.
mise install --yes

# A lista sai do próprio mise, e não de nomes escritos aqui, porque a lista
# escrita envelheceu junto com o config.toml e passou a acusar AUSENTE para
# ferramenta que ninguém declarava mais.
echo "[ezomar][mise] Instalado. O que o mise entrega agora:"
{ mise ls --current --no-header 2>/dev/null || true; } | while IFS= read -r line; do
  echo "[ezomar][mise]   $line"
done

# O teste é pelo caminho que o .gitconfig chama, não por `command -v gh`: um gh
# de outro lugar no PATH passaria aqui e o helper continuaria quebrado. No
# format de 12/2026 o config.toml não declarava o gh e o primeiro clone privado
# parou em "Username for 'https://github.com'".
#
# O shim é chamado, e não só procurado: ele é um link para /usr/bin/mise e
# continua executável depois que o gh sai do config.toml, quando passa a
# responder "No version is set for shim: gh". Roda a partir do $HOME para
# valer o config global, e não um mise.toml do diretório de onde o módulo foi
# chamado.
GH_SHIM="$HOME/.local/share/mise/shims/gh"
RC=0
if grep -qsF 'mise/shims/gh' "$HOME/.gitconfig" \
  && ! (cd "$HOME" && timeout 60 "$GH_SHIM" --version >/dev/null 2>&1 </dev/null); then
  echo "[ezomar][mise] O ~/.gitconfig usa $GH_SHIM como credential helper e ele não responde" >&2
  echo "[ezomar][mise] (não existe, ou o config.toml deixou de declarar o gh)." >&2
  echo "[ezomar][mise] Clone de repo privado do GitHub vai pedir usuário até isso ser corrigido:" >&2
  echo "[ezomar][mise]   mise use -g gh@latest" >&2
  echo "[ezomar][mise] e leve a linha gh = \"latest\" para dot_config/mise/config.toml nos dotfiles." >&2
  RC=1
fi

# O kimi não é gerenciado pelo mise nem por npm: é um binário próprio em
# ~/.kimi-code que se atualiza sozinho por CDN. Numa restauração ele já volta
# inteiro, porque .kimi-code está na lista do backup-ai; o instalador só é
# necessário numa máquina que nasce sem backup.
#
# O script oficial também mexe em .bashrc, .profile e config.fish para pôr o
# binário no PATH. Aqui isso é ruído: quem manda no PATH é o chezmoi. Ele é
# idempotente, então rodar de novo depois de uma restauração não quebra nada,
# mas também não há motivo para rodar.
#
# O teste é pelo binário nativo e não por `command -v kimi`: o Omarchy declara o
# kimi no omarchy-tools.toml do mise com lazy_bins, e o `mise reshim --system`
# deixa um shim ~/.local/share/mise/shims/kimi no PATH antes de existir qualquer
# ~/.kimi-code. Com `command -v` o instalador nunca rodava, e o 64-kimi-profiles
# saía sem criar perfil nenhum porque o binário nativo não estava lá.
if [ -x "$HOME/.kimi-code/bin/kimi" ]; then
  echo "[ezomar][mise] kimi já presente ($("$HOME/.kimi-code/bin/kimi" --version 2>/dev/null || echo '?'))."
elif [ "${EZOMAR_INSTALL_KIMI:-true}" != true ]; then
  echo "[ezomar][mise] kimi ausente; instalação desligada por EZOMAR_INSTALL_KIMI."
elif ! command -v curl >/dev/null 2>&1; then
  echo "[ezomar][mise] kimi ausente e curl não existe; instale à mão." >&2
else
  echo "[ezomar][mise] Instalando o kimi pelo instalador oficial..."
  if curl -fsSL https://code.kimi.ai/kimi-code/install.sh | bash; then
    echo "[ezomar][mise] kimi instalado em ~/.kimi-code."
  else
    echo "[ezomar][mise] Aviso: o instalador do kimi falhou; siga sem ele." >&2
  fi
fi

exit "$RC"
