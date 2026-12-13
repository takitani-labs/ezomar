#!/usr/bin/env bash
set -euo pipefail

# Backup diário do home com borgmatic, para dois repositórios: a storage box do
# Hetzner (offsite) e o NAS ZEUS (cópia local).
#
# Instala o config, o leitor de passphrase e o timer. Não cria repositório e não
# roda backup: `borg init` grava chave nova, e fazer isso dentro de um instalador
# que roda de novo a cada máquina é como se perde a chave da vez anterior.
#
# O que este passo NÃO faz, e precisa de root uma vez: o mount cifs do ZEUS em
# /mnt/zeus-backup (setup-zeus-cifs.sh, veja docs/backup.md). O módulo 89 não
# resolve isso, ele monta os shares em /mnt/zeus, que é outro ponto de montagem.
#
# O timer é ligado com ou sem o mount. O Hetzner não depende do NAS, e sem o
# mount o repositório do ZEUS falha toda noite com aviso na tela (OnFailure),
# que é o lembrete de rodar o setup. Timer desligado à espera do mount seria
# backup nenhum, e em silêncio.
#
# No format-day este módulo roda na etapa install-rest, e num disco recém
# formatado o mount ainda não existe ali: nenhuma etapa cria o
# /mnt/zeus-backup, e a senha do NAS está no chaveiro, que só volta depois, na
# restore-ai, e só abre ao entrar de novo na sessão. O módulo liga o timer e
# avisa; o setup-zeus-cifs.sh fica para depois do format-day, à mão. Durante a
# restauração quem segura o backup é uma trava no serviço (um drop-in posto
# pelo backup/format-day.sh), não uma máscara: o timer dispara e o serviço é
# pulado enquanto a trava existir. Se o timer estiver mascarado, o módulo
# respeita: não instala por cima e não falha.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TPL="$SCRIPT_DIR/../templates/borg-backup"
BIN_DIR="$HOME/.local/bin"
CFG_DIR="$HOME/.config/borgmatic"
UNIT_DIR="$HOME/.config/systemd/user"
ZEUS_MOUNT=/mnt/zeus-backup
TIMER=ezomar-borgmatic.timer
UNITS=(ezomar-borgmatic.service "$TIMER" ezomar-borgmatic-failure@.service)

say() { echo "[ezomar][borg] $*"; }

# Mascarada de vez (symlink para /dev/null em $UNIT_DIR) ou só nesta sessão
# (mask --runtime). O teste do symlink vale mesmo sem o systemd de usuário de pé.
unit_masked() {
  local unit="$1"
  [ "$(readlink -f -- "$UNIT_DIR/$unit" 2>/dev/null || true)" = /dev/null ] && return 0
  case "$(systemctl --user is-enabled "$unit" 2>/dev/null || true)" in
    masked|masked-runtime) return 0 ;;
  esac
  return 1
}

for f in borg-passphrase config.yaml "${UNITS[@]}"; do
  [ -f "$TPL/$f" ] || { say "Template ausente: $TPL/$f" >&2; exit 1; }
done

if ! command -v borgmatic >/dev/null 2>&1; then
  say "borgmatic não instalado. Rode: sudo pacman -S --needed borg borgmatic cifs-utils"
  exit 0
fi

install -D -m 0755 "$TPL/borg-passphrase" "$BIN_DIR/borg-passphrase"

# O config não é sobrescrito: depois da primeira instalação ele é do Andre, e as
# exclusões vão mudando conforme o que aparece no home.
if [ -f "$CFG_DIR/config.yaml" ]; then
  say "Config já existe em $CFG_DIR/config.yaml; mantido."
else
  install -D -m 0600 "$TPL/config.yaml" "$CFG_DIR/config.yaml"
  say "Config instalado em $CFG_DIR/config.yaml."
fi

# O `install` troca o destino sem perguntar, e a máscara do systemd é justamente
# um symlink para /dev/null nesse destino: copiar por cima a desfaria calado.
for unit in "${UNITS[@]}"; do
  if unit_masked "$unit"; then
    say "Unit $unit mascarada; não instalo por cima."
    continue
  fi
  install -D -m 0644 "$TPL/$unit" "$UNIT_DIR/$unit"
done
systemctl --user daemon-reload

if "$BIN_DIR/borg-passphrase" >/dev/null 2>&1; then
  say "Passphrase legível do 1Password."
else
  say "Passphrase NÃO está legível. O backup vai falhar até 'ops' rodar." >&2
fi

if unit_masked "$TIMER"; then
  say "Com o $TIMER mascarado, NENHUM backup diário roda." >&2
  say "Para ligar: systemctl --user unmask $TIMER (com --runtime, se foi assim que mascarou)" >&2
  say "e depois: bash $SCRIPT_DIR/91-borg-backup.sh" >&2
  exit 0
fi

# Sem `|| true` com mensagem de sucesso depois: era assim que um timer que não
# ligou passava por ligado.
TIMER_ON=false
if systemctl --user enable --now "$TIMER" >/dev/null 2>&1; then
  TIMER_ON=true
  say "Timer diário ligado. Para rodar agora: systemctl --user start ezomar-borgmatic.service"
else
  say "NÃO consegui ligar o $TIMER. Veja: systemctl --user status $TIMER" >&2
fi

# Por último, para ser a última coisa na tela. O timer já foi ligado acima de
# propósito: o motivo está no cabeçalho.
if ! mountpoint -q "$ZEUS_MOUNT" 2>/dev/null; then
  say "ATENÇÃO: $ZEUS_MOUNT não está montado." >&2
  if [ "$TIMER_ON" = true ]; then
    say "O timer foi ligado assim mesmo: o Hetzner (offsite) roda, e o repositório do ZEUS vai FALHAR toda noite, com aviso na tela, até o mount existir." >&2
  fi
  say "É um mount cifs de kernel, feito uma vez com root (docs/backup.md):" >&2
  say "  secret-tool lookup server 192.168.1.3 protocol smb user admin service zeus-mount \\" >&2
  say "    | sudo bash $TPL/setup-zeus-cifs.sh" >&2
  say "A senha sai do chaveiro. No format-day ele só volta na etapa restore-ai e só abre ao entrar de novo na sessão: rode o comando depois disso." >&2
  if [ "$TIMER_ON" = true ]; then
    say "Depois do mount não precisa rodar este módulo de novo: o timer já está ligado." >&2
  fi
fi
