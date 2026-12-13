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
# A segunda leva saiu da varredura do takidesk antes do format de dezembro de
# 2026: pacotes que a máquina usava todo dia e que nenhum módulo instalava.
#   borg borgmatic cifs-utils  o 91 (backup) e o 89 (ZEUS) pulavam calados sem
#                              eles, e o backup noturno simplesmente não existia
#   tailscale                  o 55 liga o serviço e recria as rotas do serve
#   lm_sensors                 o 87 amostra a térmica com o `sensors`
#   smartmontools nvme-cli compsize  saúde dos NVMe e o ganho real do zstd
#   sshfs lazydocker           ferramentas de uso diário
# O app 1password (desktop) saiu: o fluxo usa só o -cli. Com ele saiu também a
# guarda do 1password-beta, que existia porque os dois conflitam e o pacman com
# --noconfirm aborta a transação INTEIRA no conflito.
# A terceira leva são os aplicativos de uso diário que a máquina tinha e nenhum
# módulo instalava: google-chrome, visual-studio-code-bin e voxtype-bin vêm do
# repositório do Omarchy (assinados por ele, sem AUR); fuzzel e firefox
# vêm do extra. O voxtype entra aqui porque o 49 só configura o ditado,
# não instala o binário.
# rustup NÃO entra: o 54 instala pelo sh.rustup.rs, que é quem cria o
# ~/.cargo/env que o .zshenv lê sem guarda. Com o /usr/bin/rustup do pacman
# presente, o 54 acharia o rustup e pularia o instalador, e todo shell novo
# reclamaria do arquivo ausente. Pelo mesmo motivo do nodejs, uv também não:
# vem do mise (59), e é ele que o 73 usa.
# npm entra por causa do Omarchy 4.6.1: ele traz o nodejs do pacman (dependência
# do playwright-cli e do yt-dlp) mas não o npm, que no Arch é pacote separado, e
# o 58 morreu com "npm: command not found" no format de dezembro de 2026. O
# receio de sombrear o shim do mise não vale para ele: o /usr/bin/node já está
# lá de fábrica e o mise config.toml dos dotfiles não declara node. O nodejs
# continua fora da lista; onde faltar, vem como dependência do npm.
# clang e llvm ficaram de fora de propósito. Esta instalação é sem -u, e o llvm
# puxa o llvm-libs da versão do repositório; numa ISO com algumas semanas, o
# mesa continua linkado no libLLVM antigo e a GPU some no reboot seguinte, sem
# erro nenhum do pacman. Instale depois de um `omarchy update`.
PKGS=(zsh atuin unzip 1password-cli gitleaks shellcheck remmina freerdp qbittorrent
  microsoft-edge-stable-bin fuse2
  borg borgmatic cifs-utils tailscale lm_sensors smartmontools nvme-cli compsize
  sshfs lazydocker
  google-chrome visual-studio-code-bin voxtype-bin fuzzel firefox
  npm)

# Do AUR, e só o que não existe em repositório nenhum (conferido com pacman -Si):
#   grok-bot-bin   o agente desktop do Grok
# Vão numa transação separada, depois do pacman, pelo `omarchy pkg aur add` (o
# mesmo caminho do 61), com yay/paru como reserva fora do Omarchy. Separada
# porque um build do AUR que falha não pode levar junto os pacotes do
# repositório. E a falha aqui é só aviso: o format-day roda este módulo antes
# do cofre e do chezmoi, e um PKGBUILD quebrado ou o AUR fora do ar não pode
# parar o dia por causa de um app de desktop.
AUR_PKGS=(grok-bot-bin)

say() { echo "[ezomar][packages] $*"; }

MISSING=()
for p in "${PKGS[@]}"; do
  pacman -Qi "$p" >/dev/null 2>&1 || MISSING+=("$p")
done
AUR_MISSING=()
for p in "${AUR_PKGS[@]}"; do
  pacman -Qi "$p" >/dev/null 2>&1 || AUR_MISSING+=("$p")
done
if [ ${#MISSING[@]} -eq 0 ] && [ ${#AUR_MISSING[@]} -eq 0 ]; then
  say "Nada a instalar."
  exit 0
fi

install_aur() {
  local helper
  if command -v omarchy >/dev/null 2>&1 && omarchy pkg aur add "$@"; then
    return 0
  fi
  for helper in yay paru; do
    if command -v "$helper" >/dev/null 2>&1 \
      && "$helper" -S --needed --noconfirm "$@"; then
      return 0
    fi
  done
  return 1
}

if [ ${#MISSING[@]} -eq 0 ]; then
  say "Repositórios: nada a instalar."
else
  say "Instalando: ${MISSING[*]}"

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
fi

if [ ${#AUR_MISSING[@]} -gt 0 ]; then
  say "Instalando do AUR: ${AUR_MISSING[*]}"
  if ! install_aur "${AUR_MISSING[@]}"; then
    say "Aviso: não consegui instalar pelo AUR (${AUR_MISSING[*]}); seguindo sem eles." >&2
    say "Instale depois com: omarchy pkg aur add ${AUR_MISSING[*]}   (ou: yay -S ${AUR_MISSING[*]})" >&2
    exit 0
  fi
fi
