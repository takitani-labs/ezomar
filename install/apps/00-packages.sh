#!/usr/bin/env bash
set -euo pipefail

# O delta de pacotes. Todo módulo que precisa de pacote lista aqui; nenhum outro
# chama o pacman por conta própria.
#
# A lista é curta porque foi medida numa instalação limpa, não montada por
# precaução, e encolheu quando foi remedida no Omarchy 4.0.1. O que saiu, e por
# quê, está no README; o caso que importa é o `nodejs`: o Omarchy administra o
# node pelo mise, e instalar a versão do pacman por cima faz o /usr/bin/node
# sombrear o shim do mise. Hoje as duas versões coincidem, e no dia em que
# divergirem o sintoma aparece longe da causa.
#
#   zsh     o shell de login; sem ele o .zshrc de 591 linhas nunca carrega
#   atuin   histórico de shell; o .zshrc degrada com aviso sem ele
#   unzip   usado pelos instaladores que baixam zip
#   mosh    shells que sobrevivem a um link ruim
# 1password-cli porque o format-day manda o humano rodar `ops` antes de qualquer
# outra coisa, e sem o binário esse passo ficava num laço pedindo um comando que
# não existia. O Omarchy serve a mesma versão do próprio repositório.
# gitleaks e shellcheck não são ferramentas de conforto: o hook de pre-push
# chama o gitleaks e, sem ele, o push segue SEM varrer segredos, avisando que
# isso não deveria acontecer numa estação da Exato. O shellcheck é o que este
# repo exige de todo script; sem ele o lint simplesmente não roda e ninguém
# percebe. Os dois faltaram na primeira máquina Omarchy e só apareceram quando
# alguma coisa passou batido.
# remmina e freerdp entram juntos e nessa ordem de importância: o remmina
# sozinho abre, lista os perfis e falha em CONECTAR, porque o protocolo RDP vem
# do plugin que depende do freerdp. Quem instala só o primeiro descobre isso no
# pior momento, com a janela aberta e a conexão recusada sem dizer por quê.
# Os perfis (~/.local/share/remmina) e o segredo que cifra as senhas gravadas
# (~/.config/remmina/remmina.pref) moram no $HOME e entram no backup do borg;
# o que faltava era só o programa.
# qbittorrent é o aplicativo com interface, não o qbittorrent-nox. O -nox é o
# daemon com interface web, pensado para servidor: fica rodando o tempo todo,
# abre uma porta HTTP e precisa de unidade systemd. Aqui o uso é abrir quando há
# o que baixar e fechar depois, então o app comum é o certo, e ele já traz o
# .desktop que o lançador do Omarchy enxerga sem configuração nenhuma.
# microsoft-edge-stable-bin vem do repositório do próprio Omarchy, empacotado e
# assinado por ele como o google-chrome, e não do AUR. Por isso entra aqui no
# pacman junto com o resto, sem helper de AUR nem build local.
# fuse2 porque AppImage ainda monta pela libfuse.so.2; o Omarchy só traz o
# fuse3, e sem ele todo .appimage morre com "error loading libfuse.so.2".
# O Flea (gerenciador de arquivos) NÃO entra aqui: vem da release do GitHub,
# pelo flea-bin do AUR, e quem instala é o módulo 46.
# A segunda leva saiu da varredura do takidesk antes do format de dezembro de
# 2026: pacotes que a máquina usava todo dia e que nenhum módulo instalava.
#   borg borgmatic cifs-utils  o 91 (backup) e o 89 (ZEUS) pulavam calados sem
#                              eles, e o backup noturno simplesmente não existia
#   tailscale                  o 55 liga o serviço e recria as rotas do serve
#   lm_sensors                 o 87 amostra a térmica com o `sensors`
#   smartmontools nvme-cli compsize  saúde dos NVMe e o ganho real do zstd
#   sshfs lazydocker           ferramentas de uso diário
#   1password                  o app; o -cli acima não destrava o agente SSH
# clang e llvm ficaram de fora de propósito. Esta instalação é sem -u, e o llvm
# puxa o llvm-libs da versão do repositório; numa ISO com algumas semanas, o
# mesa continua linkado no libLLVM antigo e a GPU some no reboot seguinte, sem
# erro nenhum do pacman. Instale depois de um `omarchy update`.
PKGS=(zsh atuin unzip mosh 1password-cli gitleaks shellcheck remmina freerdp qbittorrent
  microsoft-edge-stable-bin fuse2
  borg borgmatic cifs-utils tailscale lm_sensors smartmontools nvme-cli compsize
  sshfs lazydocker 1password)

# Dependências do meeting-rig (módulo 74), que só roda quando o repo de
# ferramentas está configurado. Instalar sempre deixaria dois pacotes de áudio e
# um de diálogo GTK numa máquina que nunca vai usá-los. libpulse e libnotify,
# que ele também precisa, já vêm no Omarchy.
if [ -n "${EZOMAR_TOOLS_REPO:-}" ]; then
  PKGS+=(uv espeak-ng zenity)
fi

MISSING=()
for p in "${PKGS[@]}"; do
  # O 1password conflita com o -beta; com --noconfirm o pacman responde "não" ao
  # conflito e aborta a transação INTEIRA, levando junto borg e tailscale.
  if [ "$p" = 1password ] && pacman -Qq 1password-beta 1password-beta-bin >/dev/null 2>&1; then
    continue
  fi
  pacman -Qi "$p" >/dev/null 2>&1 || MISSING+=("$p")
done
if [ ${#MISSING[@]} -eq 0 ]; then
  echo "[ezomar][packages] Nada a instalar."
  exit 0
fi
echo "[ezomar][packages] Instalando: ${MISSING[*]}"

# Sincronizar os bancos e obrigatorio, e nao e detalhe: a instalacao do Omarchy
# e offline, ela consome os pacotes do proprio ISO e nunca baixa os bancos dos
# repositorios. Numa maquina recem-instalada /var/lib/pacman/sync so tem
# offline.db, e qualquer `pacman -S` morre com "target not found: zsh". Medido
# numa VM com Omarchy 4.0.1 zerado.
sudo pacman -Sy --noconfirm >/dev/null

if command -v omarchy >/dev/null 2>&1; then
  # No Omarchy, instalar sem -u e a convencao da casa, nao uma concessao: o
  # proprio `omarchy pkg add` e um `pacman -S --needed`, e um hook de
  # pre-transacao recusa `-Syu` direto ("Woah partner...") porque os upgrades
  # passam por `omarchy update`, que cuida de snapshot, keyring e migracoes.
  sudo pacman -S --needed --noconfirm "${MISSING[@]}"
  echo "[ezomar][packages] Para atualizar o resto do sistema, use: omarchy update"
else
  # Arch puro nao tem esse guarda-corpo, e ai sincronizar sem atualizar deixaria
  # a maquina num upgrade parcial, que e a forma classica de quebrar uma Arch.
  sudo pacman -Syu --needed --noconfirm "${MISSING[@]}"
fi
