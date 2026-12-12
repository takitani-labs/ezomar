#!/usr/bin/env bash
set -euo pipefail

# Ollama local, na placa de vídeo daqui pelo Vulkan, para o `en` e o `en-prompt`
# (tradução de prompt para inglês, Super+Alt+E).
#
# Até 26/11/2026 o Ollama rodava no kage e chegava por um túnel ssh. O kage foi
# aposentado e a RX 7600 dele veio para o takidesk; com ela o gemma4:e4b traduz
# um prompt em 0,4 a 0,6 s, sem rede no meio, e o túnel (que tentava reconectar a
# cada 10 s, mais de 4 mil vezes por dia com o kage desligado) deixou de existir.
#
# Instala a release oficial do GitHub no home, sem sudo, e só o backend de CPU e
# o de Vulkan: as bibliotecas CUDA são da NVIDIA e somam uns 4 GB. AMD vai pelo
# Vulkan (vulkan-radeon), sem ROCm. O serviço é do usuário e escuta só em
# localhost:11434, a porta que o `en` já usa.
#
# Botões:
#   EZOMAR_OLLAMA_VERSION   release do GitHub, ex: v0.40.22 (padrão: a mais recente)
#   EZOMAR_OLLAMA_MODELS    modelos a baixar, separados por espaço (padrão gemma4:e4b)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/ollama"
APP="$HOME/.local/share/ollama-app"
UNIT_DIR="$HOME/.config/systemd/user"
MODELS="${EZOMAR_OLLAMA_MODELS-gemma4:e4b}"

say() { echo "[ezomar][ollama] $*"; }

# O gh só fica logado depois do restore-ai, e o format-day roda este módulo
# antes dele. Por isso a versão vem da API pública do GitHub (sem token, 60
# consultas por hora bastam) e o download é a URL pública da release; o gh logado
# entra só como alternativa. Se nenhum dos dois responder e o Ollama já estiver
# instalado, segue com o que tem em vez de derrubar o install.sh.
latest_version() {
  local v
  v="$(curl -fsSL -m 15 -H 'Accept: application/vnd.github+json' \
        https://api.github.com/repos/ollama/ollama/releases/latest 2>/dev/null \
      | jq -r '.tag_name // empty' 2>/dev/null || true)"
  if [ -z "$v" ] && command -v gh >/dev/null 2>&1; then
    v="$(gh release view -R ollama/ollama --json tagName -q .tagName 2>/dev/null || true)"
  fi
  printf '%s' "$v"
}

current="$("$APP/bin/ollama" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -1 || true)"
version="${EZOMAR_OLLAMA_VERSION:-$(latest_version)}"
# As tags do upstream têm o v na frente; aceita "0.40.22" e "v0.40.22" igual,
# senão a comparação abaixo nunca bate e a URL de download dá 404.
if [ -n "$version" ]; then version="v${version#v}"; fi

if [ -z "$version" ]; then
  if [ -n "$current" ]; then
    say "Não consegui consultar a release mais recente; mantendo a v$current instalada." >&2
  else
    say "Não consegui descobrir a versão do Ollama (api.github.com nem gh responderam)." >&2
    say "Defina EZOMAR_OLLAMA_VERSION=vX.Y.Z e rode de novo." >&2
    exit 1
  fi
elif [ "v$current" = "$version" ]; then
  say "Já na $version."
else
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp" "$APP.new"' EXIT
  asset="ollama-linux-amd64.tar.zst"
  if ! curl -fsSL -m 900 -o "$tmp/$asset" \
       "https://github.com/ollama/ollama/releases/download/$version/$asset"; then
    rm -f "$tmp/$asset"
    gh release download "$version" -R ollama/ollama -p "$asset" -D "$tmp"
  fi
  rm -rf "$APP.new" && mkdir -p "$APP.new"
  tar -C "$APP.new" --exclude='lib/ollama/cuda_v*' -xf "$tmp/$asset"
  rm -rf "$tmp" "$APP" && mv "$APP.new" "$APP"
  say "Instalado $version em $APP."
fi
ln -sfn "$APP/bin/ollama" "$HOME/.local/bin/ollama"

install -D -m 0644 "$TPL/ollama.service" "$UNIT_DIR/ollama.service"
systemctl --user daemon-reload
systemctl --user enable ollama.service >/dev/null 2>&1
systemctl --user restart ollama.service

for _ in $(seq 1 30); do
  curl -fsS -m 2 localhost:11434/api/version >/dev/null 2>&1 && break
  sleep 1
done
for m in $MODELS; do
  if "$HOME/.local/bin/ollama" pull "$m" >/dev/null; then
    say "Modelo pronto: $m"
  else
    say "Aviso: falhou baixar o modelo $m; o en/en-prompt não traduz sem ele. Rode: ollama pull $m" >&2
  fi
done
say "Ollama $(curl -fsS -m 2 localhost:11434/api/version | jq -r .version) em localhost:11434."
