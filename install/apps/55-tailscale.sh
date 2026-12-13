#!/usr/bin/env bash
set -euo pipefail

# Tailscale: serviço, operador e as rotas do `tailscale serve`.
#
# O serve é configuração do daemon, não do usuário, então nada no $HOME o traz
# de volta. Depois do format de setembro o collie subia local e não respondia no
# endereço do tailnet até alguém lembrar o comando. As rotas agora moram em
# ~/.config/ezomar/config.sh (que viaja no chezmoi), uma por item:
#
#   EZOMAR_TAILSCALE_SERVE="443=http://127.0.0.1:8787 8443=http://127.0.0.1:5155"
#
# Antes do `tailscale up` de uma máquina formatada, apague o nó antigo no painel
# de admin. Se não apagar, a máquina nova entra como <nome>-1 e todo endereço
# *.ts.net (e o certificado HTTPS do serve) muda de nome.
#
# Nunca usa funnel: todas as rotas ficam só no tailnet.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

say() { echo "[ezomar][tailscale] $*"; }

if ! command -v tailscale >/dev/null 2>&1; then
  say "tailscale não instalado; o 00-packages deveria ter instalado." >&2
  exit 1
fi

if ! systemctl is-enabled tailscaled >/dev/null 2>&1; then
  if [ ! -t 0 ]; then
    say "tailscaled desligado e sem terminal para o login. Rode à mão:" >&2
    say "  omarchy-install-service-tailscale" >&2
    exit 1
  fi
  say "Antes de seguir: apague o nó antigo desta máquina em https://login.tailscale.com/admin/machines,"
  say "senão ela entra com o nome trocado (<nome>-1)."
  read -r -p "[ezomar][tailscale] Enter para continuar: " _
  if command -v omarchy-install-service-tailscale >/dev/null 2>&1; then
    omarchy-install-service-tailscale
  else
    sudo systemctl enable --now tailscaled.service
    sudo tailscale up --accept-routes --operator="$USER"
    sudo tailscale set --operator="$USER"
  fi
fi

# Também cobre a execução anterior interrompida no meio do login: o serviço
# ficou habilitado, mas o nó nunca entrou no tailnet.
if ! tailscale status >/dev/null 2>&1; then
  if [ ! -t 0 ]; then
    say "tailscaled ligado mas não logado. Rode: sudo tailscale up --accept-routes --operator=$USER" >&2
    exit 1
  fi
  say "tailscaled ligado mas não logado. Se a máquina foi formatada, apague o nó antigo"
  say "em https://login.tailscale.com/admin/machines antes de autorizar o login."
  # O --operator vai junto de propósito: com prefs já gravadas (o Omarchy deixa
  # operador e accept-routes), o `up` recusa se alguma não for repetida. Outras
  # prefs fora do padrão fazem ele recusar de novo, dizendo quais flags faltam;
  # --reset passaria, mas apagaria essas prefs.
  sudo tailscale up --accept-routes --operator="$USER"
fi

# O operador deixa o usuário mexer no serve sem sudo; o Omarchy já faz isso no
# instalador dele, mas uma máquina que ligou o serviço por outro caminho não.
if [ "$(tailscale debug prefs 2>/dev/null | jq -r '.OperatorUser // empty')" != "$USER" ]; then
  sudo tailscale set --operator="$USER"
fi

if [ -z "${EZOMAR_TAILSCALE_SERVE:-}" ]; then
  say "Sem EZOMAR_TAILSCALE_SERVE em $EZOMAR_CONFIG_FILE; nenhuma rota de serve a recriar."
  exit 0
fi

set -f
for route in $EZOMAR_TAILSCALE_SERVE; do
  port="${route%%=*}"
  target="${route#*=}"
  if [ -z "$port" ] || [ "$port" = "$route" ] || [ -z "$target" ]; then
    say "Rota inválida '$route'; o formato é <porta>=<alvo>." >&2
    exit 1
  fi
  # A saída fica visível e há um teto de tempo: com o Serve ou o HTTPS desligados
  # no tailnet, o CLI imprime a URL para habilitar e espera, e sem ver a URL o
  # módulo pareceria travado.
  if ! timeout 120 tailscale serve --bg --https="$port" "$target"; then
    say "serve :$port falhou ou expirou; habilite Serve/HTTPS no tailnet e rode de novo." >&2
    exit 1
  fi
done
set +f
say "Rotas ativas:"
tailscale serve status
