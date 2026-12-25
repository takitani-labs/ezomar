# Ezomar (Ez Omarchy)

Post-install para **Omarchy** (Arch + Hyprland), no mesmo formato do
ezdora (repositório privado do autor): módulos independentes, um por
arquivo, idempotentes.

## Como usar

```bash
# Uma linha
bash <(curl -fsSL https://raw.githubusercontent.com/takitani-labs/ezomar/master/bootstrap.sh)

# Ou clonado
git clone https://github.com/takitani-labs/ezomar.git
cd ezomar && bash install.sh
```

## Por que ele é tão menor que o ezdora

O ezdora tem 99 módulos porque precisa construir o ambiente inteiro em cima de
um Fedora KDE pelado. O Omarchy já é um post-install opinado e entrega `mise`,
`git`, `docker` e `python` de fábrica. O `gh`, o `claude` e o `op` não entram
nessa lista: a imagem do 4.6.1 não traz nenhum dos três (a medição está mais
abaixo).

Medido numa instalação limpa do Omarchy 3.8.4, faltavam seis coisas. É essa a
lista aqui, e cada item entrou porque **algo quebrou**, não por precaução:

| Item | O que quebrava sem ele |
|---|---|
| `zsh` | shell de login continuava bash, então o `.zshrc` de 591 linhas nunca carregava e `bws`, `ops` e `bw-exec` não existiam |
| `nodejs` | os hooks em `settings.local.json` chamam `node .../hook.mjs` e são protegidos por `[ ! -f ]`, então falhavam em silêncio |
| `atuin` | histórico de shell; o `.zshrc` degradava com aviso |
| `bw` | é de onde vem a chave age, sem ela nada do repo decripta |
| chave age | `.bashrc`, `.zshrc.local`, `.ssh/config` e os quatro perfis do Claude com token de API |
| antigen | `.zshrc` fazia `source` dele e morria com "command not found" |

Os dois últimos foram resolvidos no próprio repo de dotfiles (a chave vem do
cofre, o antigen virou external do chezmoi). Os outros quatro estão aqui.

Remedido numa VM com Omarchy **4.0.1** zerado, porque a base andou: agora ele já
traz `claude`, `herdr`, `codex`, `gemini`, `grok`, `node`, `npm`, `jq`, `rsync` e
`yay` de fábrica. Continuam faltando `zsh`, `atuin` e `bun`, e é por isso
que os módulos 56 e 58, naquela versão, quase sempre só confirmavam o que já
existia. Eles ficam porque o repo também roda em Arch puro, onde nada disso vem
junto, e porque a base mudou de novo no 4.6.1 (abaixo).

Um dos itens saiu da lista por ser **ativamente ruim**. O `nodejs` estava aqui
desde a medição no 3.8.4, quando ele não vinha. No 4.0.1 o Omarchy administra o
node pelo **mise**, e instalar a versão do pacman por cima faz `/usr/bin/node`
sombrear o shim do mise: medido na VM, `node` resolvia para o mise antes do
`00-packages` e para o `/usr/bin` depois. Hoje as duas versões coincidem, e no dia
em que divergirem o sintoma aparece longe da causa. Saíram junto `jq`, `libpulse`
e `libnotify`, que o Omarchy já traz. `uv`, `espeak-ng` e `zenity` saíram junto com o
meeting-rig, o único módulo que os usava; o `uv` que o 73 usa vem do mise.

Remedido de novo no format de 12/12/2026, com o Omarchy 4.6.1, e parte do que
está acima deixou de valer. O Omarchy não declara mais ferramenta nenhuma no
mise (é o que diz o `/etc/mise/conf.d/omarchy-tools.toml`), então:

- O `gh` não vem. Não existe `/usr/bin/gh` nem o pacote `github-cli`. Ele entra
  pelo mise, no módulo 59, e precisa estar declarado no `config.toml` do mise
  nos dotfiles (`gh = "latest"`). Faz falta cedo: o `.gitconfig` dos dotfiles
  reescreve `git@github.com:` para https e usa o shim do mise
  (`~/.local/share/mise/shims/gh`) como credential helper, então sem ele todo
  clone privado para em "Username for 'https://github.com'".
- O `npm` não vem. O `nodejs` agora é o do pacman (dependência do
  `playwright-cli` e do `yt-dlp`), e no Arch o `npm` é um pacote separado. O 58
  morreu com "npm: command not found". Por isso o `npm` entrou no
  `00-packages.sh`. O argumento do sombreamento não vale para ele: o
  `/usr/bin/node` já está lá de fábrica e o `config.toml` dos dotfiles não
  declara node. O `nodejs` continua fora da lista.
- `codex`, `gemini` e `grok` não estavam em `/usr/bin` nessa instalação. O 58
  instalou os três de verdade, em `~/.npm-global`.
- O `claude` não vem. O Claude Code é instalação sob demanda do Omarchy: menu
  Install > AI > CLI, ou `omarchy install ai cli claude`, que instala o pacote
  `claude-code`. Nessa máquina ele foi instalado à mão, antes do `00-packages`.
  Nenhum módulo do ezomar o instala: sem ele o 40 avisa, pula e sai com 0, e a
  etapa `login-agents` do format-day pede para rodar um `claude` que não existe
  (está em `docs/pendencias.md`).
- O `op` também não vem, e esse não tem a ver com o mise: o `1password-cli` não
  está na imagem. Quem o instala é o `00-packages.sh`.

Depois a lista cresceu com o que a máquina usava todo dia e nenhum módulo
instalava: ferramentas de backup e de disco, o `1password-cli` (o app desktop
não entra), e os aplicativos `google-chrome`, `visual-studio-code-bin`,
`voxtype-bin` (do repositório do Omarchy), `fuzzel` e `firefox` (do
extra). O que só existe no AUR, hoje o `grok-bot-bin`, vai numa transação
separada pelo `omarchy pkg aur add`, para um build quebrado não levar junto os
pacotes do repositório. Uma falha no AUR vira aviso com o comando para rodar
depois, e não falha do módulo: o 00 roda antes do cofre e do chezmoi no format
day. O `rustup` fica de fora de propósito: o 54 instala pelo
`sh.rustup.rs`, que cria o `~/.cargo/env` que os dotfiles leem.

Duas coisas mudaram no 4.0.1 e custaram um módulo cada:

- **A instalação é offline.** Ela consome os pacotes do próprio ISO e nunca baixa
  os bancos dos repositórios, então numa máquina recém-instalada
  `/var/lib/pacman/sync` só tem `offline.db` e qualquer `pacman -S` morre com
  "target not found". O `00-packages.sh` sincroniza antes.
- **`pacman -Syu` direto é bloqueado** por um hook de pré-transação ("Woah
  partner..."), porque os upgrades passam por `omarchy update`, que cuida de
  snapshot, keyring e migrações. Instalar sem `-u` é a convenção da casa: o
  próprio `omarchy pkg add` é um `pacman -S --needed`. Em Arch puro o módulo usa
  `-Syu`, que lá é o certo.

## Módulos

Rodam em ordem de nome, e a numeração importa.

| Módulo | O que faz |
|---|---|
| `00-packages.sh` | o delta de pacotes via pacman (inclui o `npm`, que o Omarchy 4.6.1 não traz), mais o que só existe no AUR (`grok-bot-bin`) |
| `10-bitwarden-cli.sh` | binário oficial do `bw` em `~/.local/bin`, sem root |
| `20-age-key.sh` | restaura a identidade age do cofre: o 1Password é a fonte principal e o Bitwarden fica de reserva, com o mesmo item (`EZOMAR_AGE_ITEM`) |
| `25-linger.sh` | liga o linger do usuário, para as units de usuário (borgmatic, ollama, herdr, timers) subirem no boot sem login |
| `30-chezmoi.sh` | instala o chezmoi e aplica os dotfiles |
| `35-shell.sh` | `chsh` para zsh, depois do chezmoi ter entregue o `.zshrc` |
| `40-claude-plugins.sh` | marketplaces e os plugins do Claude Code (`codex`, `feature-dev` e `typesafe`) |
| `42-claude-mcp.sh` | registra em todos os perfis do Claude os MCPs `chrome-devtools` (o Chrome do dia a dia), `firefox` (o oficial da Mozilla, num Firefox com perfil só dos agentes em `~/.mozilla/firefox/firefox-mcp`, uma sessão por vez) e `exato`; os dois de navegador rodam pelo binário em `~/.npm-global`, atualizado por um hook de post-update do Omarchy |
| `45-webapps.sh` | remove os web apps que o Omarchy instala e esta máquina não usa |
| `48-ff.sh` | instala o `ff`, busca de arquivos estilo Everything (plocate + fd ao vivo + fzf), no Super+Shift+Espaço |
| `49-voxtype.sh` | ditado em português: modelo `large-v3-turbo`, `language = pt`, GPU quando há placa dedicada (`EZOMAR_VOXTYPE_MODEL`, `EZOMAR_VOXTYPE_LANGUAGE`, `EZOMAR_VOXTYPE_GPU`). Cria `~/.config/voxtype/config.toml` a partir do padrão do pacote antes do primeiro `config set`: sem o arquivo do usuário o voxtype tenta gravar em `/etc/voxtype` e falha |
| `50-personal.sh` | roda seus módulos privados, se houver |
| `51-gaze.sh` | instala o Gaze (reconhecimento facial) no lock do Omarchy e no sudo, pelo instalador oficial. Se o plugin de lock em `~/.config/omarchy/plugins/com.gundulabs.gaze.lock` não for o link para `/usr/share/gaze/omarchy` (um restore pode deixar ali a pasta de uma versão velha), move o que achou para `...gaze.lock.antigo-<data>` e roda `gaze-omarchy enable` |
| `52-bt-idle-off.sh` | desconecta o fone Bluetooth depois de 20 min sem som (`EZOMAR_BT_IDLE_MIN`), para ele desligar sozinho |
| `53-ollama.sh` | Ollama local na RX 7600 pelo Vulkan (release oficial no home, sem CUDA) e o `gemma4:e4b` do `en`/`en-prompt`; substituiu o túnel para o kage |
| `54-rust.sh` | toolchain Rust (stable) em `~/.cargo` pelo `sh.rustup.rs`; alvos e toolchains extras opcionais, e `lld-link` -> `rust-lld` para cross-build Windows |
| `55-tailscale.sh` | liga o Tailscale (pede para apagar o nó antigo antes do `up`), o operador e as rotas do `tailscale serve` em `EZOMAR_TAILSCALE_SERVE`. O `up` leva `--accept-routes --operator=$USER` juntos: o Omarchy já deixa as duas prefs gravadas, e o `tailscale up` recusa se alguma não for repetida |
| `56-herdr.sh` | instala o herdr pelo instalador oficial e habilita o unit, se os dotfiles o trouxeram |
| `58-npm-ai-clis.sh` | `codex`, `gemini` e `grok` via npm, em `~/.npm-global`. Sem `--allow-scripts`: o aviso do npm 12 sobre install scripts bloqueados é esperado. Depois de instalar, chama `--version` de cada um e só avisa se algum não responder |
| `59-mise-tools.sh` | roda `mise install` para o que o `~/.config/mise/config.toml` dos dotfiles declara, e é de onde vem o `gh`. Falha se o `~/.gitconfig` usa o shim do `gh` como credential helper e o shim não responde. Instala o kimi se faltar (`EZOMAR_INSTALL_KIMI=false` pula) |
| `60-cliproxyapi.sh` | instala a API local para as subscriptions de IA, sua config secreta e unit de usuário |
| `60-gh-extensions.sh` | instala as extensões do `gh` listadas em `EZOMAR_GH_EXTENSIONS` (padrão: `github/gh-gei`, o importador oficial de repositórios entre orgs). Sem login no `gh`, se adia, e o format-day roda de novo depois do restore |
| `61-ai-usagebar.sh` | instala só o binário ai-usagebar, usado como backend de quotas pelo painel nativo |
| `62-cliproxyapi-exato.sh` | cria a segunda instância do CLIProxyAPI para a conta Codex de trabalho |
| `62-omarchy-plugins.sh` | restaura os plugins de usuário do omarchy-shell listados em `EZOMAR_OMARCHY_PLUGINS` (clone git ou cópia de um built-in) |
| `64-codex-profiles.sh` | separa as contas do Codex CLI por `CODEX_HOME` e compartilha a configuração. O `~/.codex` aponta para a conta Exato (`EZOMAR_CODEX_DEFAULT`), a do `codex` sem sufixo; a pessoal abre com `codexp`. Um `~/.codex` que ainda é pasta de verdade é o home antigo, da conta pessoal (`EZOMAR_CODEX_LEGACY_PROFILE`): vai para esse perfil, e se ele já existe (o chezmoi cria um, o Codex cria a outra) mescla só o que falta e guarda o original em `~/.codex.bak-ezomar-<data>` |
| `64-kimi-profiles.sh` | cria uma pasta por conta extra do Kimi Code CLI (`KIMI_CODE_HOME`); a padrão fica em `~/.kimi-code` |
| `65-agents-mcp.sh` | registra os MCPs `chrome-devtools` (Chrome do dia a dia via CDP), `firefox` (o mesmo do 42) e `exato` (`https://mcp.exato.digital/public`, Streamable HTTP) no Codex, Gemini, Antigravity, Grok, pi, Copilot, opencode, Kimi Code e Muse (sem o `chrome-devtools`), depois dos módulos que instalam essas CLIs; o 42 cobre os três em todos os perfis do Claude |
| `65-agents-skills.sh` | instala `ezomar-sync-skills` e espelha os skills compartilhados de `~/.claude/skills` (brand, recon, triad, escadinha, etc.) para todos os perfis do Codex, Gemini/Antigravity, Kimi Code, pi e `~/.agents/skills`, sem sobrescrever symlinks nem pastas locais; também tira os skills do Omarchy e do superwhisper que a máquina não usa, agora e depois de cada update |
| `65-agent-usage-accounts.sh` | abre uma aba por conta Claude/Codex no painel nativo de agentes do Omarchy |
| `66-claude-profile-restore.sh` | instala o mapa de sessão para o herdr restaurar cada pane no perfil Claude correto |
| `67-herdr-integrations.sh` | instala os hooks oficiais de session id em todos os profiles Claude, no Codex e em cada conta Kimi |
| `68-pidbox.sh` | opt-in: guard de namespace de PID contra `kill(-1)` de suítes de teste |
| `69-herdr-open-files.sh` | liga no herdr o plugin que abre link de arquivo local (`file://`) com Ctrl+clique: HTML, PDF, imagem e Office no aplicativo padrão, compactado na pasta onde está; o Codex só manda esses links a partir da 0.180.0 |
| `69-herdr-profile-switch.sh` | instala `Ctrl+B, A` para trocar a conta do Codex ou Claude sem perder a sessão |
| `70-collie.sh` | instala opcionalmente o plugin Collie, sem publicar o bridge |
| `71-tropa.sh` | instala o `tropa`, helper do skill `tropadobolsonaro` (uma worktree e uma aba do herdr por tarefa, tocadas por agentes que não são Claude), e o elenco e os memes em `~/.config/tropa` sem pisar em edição local |
| `72-tools-repo.sh` | clona seu repo privado de ferramentas, se `EZOMAR_TOOLS_REPO` estiver definido |
| `73-gyb-mail-backup.sh` | instala o GYB do código-fonte (venv do uv), o wrapper `gyb` e o `mail-backup-sync`; liga o `mail-backup.timer` quando o `~/.config/gyb` já voltou |
| `75-printers.sh` | recria as filas do CUPS listadas em `EZOMAR_PRINTERS` (`nome\|uri`, driver IPP Everywhere) |
| `76-claude-auth-preflight.sh` | instala o unit que avisa de perfis deslogados antes do herdr subir |
| `88-tropa-sweep.sh` | liga o timer que encerra as runs do `tropa` que ficaram abertas sem dono (`tropa sweep`, a cada 30 minutos; worktree com trabalho pendente fica) |
| `77-luks-trim.sh` | faz o TRIM atravessar o LUKS do root. Onde existe `/etc/default/limine`, acrescenta `allow-discards` ao `cryptdevice=` e roda `limine-update`; no Omarchy 4.6.1, que não tem esse arquivo e já sobe com discard no cmdline, só confirma e sai |
| `78-pw-keepalive.sh` | daemon que mantém as sessões do 1Password e Bitwarden vivas |
| `80-oom-guard.sh` | sysrq e reserva de root; os limites de cgroup são opt-in |
| `81-sudoless-docker.sh` | põe o usuário no grupo `docker` (root sem senha, ao contrário do padrão do Omarchy); `EZOMAR_SUDOLESS_DOCKER=false` desliga |
| `82-watchdog.sh` | opt-in: arma o watchdog de hardware em 60s |
| `84-tmp-guard.sh` | timer que avisa quando o disco passa de 85% (`EZOMAR_DISK_WARN`), dizendo quem ocupa, e quando há worktree git dentro de `/tmp` com dono fora dele (`EZOMAR_TMP_WORKTREE_WARN=off` desliga; no máximo um aviso a cada 6 h). As duas variáveis são lidas pelo serviço, não pelo módulo |
| `84-tmp-inodes.sh` | sobe o teto de inodes do `/tmp`, que trava a máquina antes de o disco encher |
| `85-hibernate-check.sh` | instala o `hibernate-check`, que responde se dá para hibernar agora. Sem hibernação configurada e com terminal, chama `omarchy hibernation setup`, que pede a própria confirmação; `EZOMAR_HIBERNATE_SETUP=off` não oferece mais |
| `86-chrome-wayland-ime.sh` | força `text-input-v1` no Chrome/Chromium enquanto o Hyprland estiver `< 0.58.0` (evita crash silencioso do `text-input-v3`, Hyprland #16645, mantendo `ç` via `.XCompose`); remove o bloco quando a versão sair da faixa |
| `90-verify.sh` | confere o estado final e lista o que falta. A seção Backup reprova trava do format-day esquecida e `ezomar-borgmatic.timer` desabilitado, e avisa (sem reprovar) quando o `/mnt/zeus-backup` do config não está montado |
| `91-borg-backup.sh` | instala o config do borgmatic, o leitor de passphrase e o timer diário (Hetzner e ZEUS). Liga o timer com ou sem o `/mnt/zeus-backup` montado e deixa o aviso do mount por último; não copia unit por cima de máscara. Detalhes em `docs/backup.md` |

**A ordem entre 20, 30 e 35 é obrigatória.** Sem a chave age, o chezmoi aplica os
400 arquivos e reporta sucesso, mas tudo que é encriptado fica ilegível. É uma
máquina quebrada que se parece com uma máquina pronta.

O 35 vem depois do 30 pelo mesmo motivo. Trocar o shell de login antes de os
dotfiles existirem deixa um zsh sem nenhum arquivo de inicialização, e o próximo
login cai no assistente `zsh-newuser-install`. Medido numa VM sem cofre. O `chsh`
só vale no login seguinte de qualquer jeito, então adiantá-lo não comprava nada.

O 59 roda depois do 50, e isso pesa numa máquina zerada: um clone privado feito
por um script pessoal do 50 ainda não acha o `gh`. O `format-day.sh` contorna
adiantando o 59 (ver "Fase 2"). Num `bash install.sh` puro, num terminal, esse
clone não falha sozinho: o git para em "Username for 'https://github.com'" e
fica esperando, mesmo com o stderr do script escondido. Enter no usuário e de
novo na senha faz o clone falhar, e a instalação segue com o 50 na lista de
falhas. Só o format-day evita a pergunta, com `GIT_TERMINAL_PROMPT=0` no
install-rest. O `install/apps.sh` põe `~/.local/share/mise/shims` no fim do
PATH antes de rodar os módulos, para o `gh` que o 59 acabou de instalar ser
achado pelo nome pelos módulos seguintes (o 72 chama `gh auth status`). Vai no
fim para não mudar o dono de nada que já responde no PATH, como o `dotnet` e o
`uv` do sistema.

### Troca de subscription dentro do Herdr

Com um Codex ou Claude parado no prompt, `Ctrl+B, A` abre os profiles daquele
agente, encerra o processo atual e retoma o mesmo session id na conta escolhida.
O Codex entrega só o rollout atual ao outro `CODEX_HOME`; o Claude reaproveita o
`projects/` compartilhado e grava a escolha em
`~/.claude/session-profile-overrides.tsv`, para os restores seguintes manterem
o novo `CLAUDE_CONFIG_DIR`. Variáveis privadas de providers Claude são aplicadas
sem aparecer no comando ou no scrollback do pane.

O backup do ezomar já inclui `.claude` e `.codex-profiles`, portanto leva tanto
as conversas quanto os overrides intencionais para a máquina formatada.

### Por que a camada de agentes também mora aqui

Os módulos de 56 a 82 seguem o mesmo princípio de só adicionar o que já
quebrou, não o que talvez quebre. O chezmoi restaura os perfis e snippets, mas
deliberadamente não consegue entregar units systemd de usuário, binários e
configs com segredos. Sem esse complemento, as APIs locais não sobem, as contas
do Codex se misturam, panes restaurados perdem o perfil e testes com `kill(-1)`
podem derrubar a sessão; o Collie continua um opt-in sem início automático.

A numeração também é uma dependência: todos rodam **depois de
`30-chezmoi.sh`**, pois operam sobre `~/.claude-profiles`, `~/.config/zsh` e
`~/.local/bin` restaurados por ele. Por isso ficam depois de `50-personal.sh` e
antes de `90-verify.sh`.

## Configuração, e o que fica fora daqui

Nada pessoal está hard-coded neste repo. Dois valores são necessários, e a
ordem em que são precisos é o que define onde eles moram:

| Variável | O que é |
|---|---|
| `EZOMAR_DOTFILES_REPO` | seu repositório chezmoi |
| `EZOMAR_AGE_ITEM` | item no cofre com a identidade age que decripta ele |

Esses dois são precisos **antes** do chezmoi rodar, então não podem vir do repo
privado de dotfiles: é justamente ele que eles destravam. Na primeira execução o
ezomar pergunta e salva em `~/.config/ezomar/config.sh` (0600). Depois disso,
não pergunta mais. Também aceita por ambiente:

```bash
export EZOMAR_DOTFILES_REPO="git@github.com:usuario/dotfiles.git"
export EZOMAR_AGE_ITEM="Nome do item no seu cofre"
```

Um terceiro valor é opcional. Algumas ferramentas são pessoais demais para este
repo e vivas demais para uma cópia vendorizada (uma cópia é uma segunda fonte de
verdade, e envelhece em silêncio). Os módulos 72 e 76 instalam direto de um clone
do seu repo de ferramentas, e pulam se ele não estiver definido:

| Variável | O que é |
|---|---|
| `EZOMAR_TOOLS_REPO` | repo git com `scripts/claude-auth-preflight.sh` |
| `EZOMAR_TOOLS_DIR` | onde clonar; padrão `~/work/repos/<org>/<repo>`, derivado da URL |

O caminho padrão não é cosmético: o `.zshrc` dos dotfiles e o unit do preflight
apontam para os scripts por esse caminho, então mantê-lo faz tudo funcionar sem
editar nada.

Botões de ajuste, todos com padrão razoável: `EZOMAR_HERDR_CHANNEL` (`preview`),
`EZOMAR_HERDR_MEMORY_HIGH` e `EZOMAR_HERDR_MEMORY_MAX` (dimensionados pela RAM;
128G dá 64G/72G), `EZOMAR_WATCHDOG_SEC` (60).

Todo o resto que for seu é preciso **depois** do chezmoi, então pode viajar
junto com os dotfiles. Ponha em `~/.config/ezomar/apps/*.sh` no seu repo
privado, e o módulo `50-personal.sh` executa em ordem de nome. Antes do chezmoi
rodar o diretório não existe e o módulo não faz nada, o que é o comportamento
correto numa máquina zerada.

## Resiliência: o que entrou, e por que quase tudo é opt-in

A máquina antiga congelou em 2026-07-30 (36 sessões do Claude mais Chrome, zram
100% cheio por 16 horas, load 283, e nem o OOM killer do kernel nem o
systemd-oomd dispararam) e travava por completo a cada poucas semanas, sem panic
e sem log. Três módulos nasceram disso.

Só um pedaço deles roda por padrão, e a divisão é entre **capacidade** e
**seguro**. O `80-oom-guard.sh` sempre instala duas linhas de sysctl,
`kernel.sysrq=1` e `vm.admin_reserve_kbytes`: isso não previne nada, é a
habilidade de agir depois que já deu errado. Sem o sysrq, um espiral de reclaim
só termina no botão de força; com ele, termina em `Alt+SysRq+F`. Não muda o
comportamento da máquina enquanto nada acontece.

O resto espera acontecer, que é a regra da casa: **só entra o que já quebrou
aqui**. Os incidentes foram no Fedora com KDE, com metade do zram que o Omarchy
usa, e podem não se repetir.

```bash
EZOMAR_OOM_CGROUPS=true      bash install/apps/80-oom-guard.sh   # piso do desktop + teto da frota
EZOMAR_INSTALL_WATCHDOG=true bash install/apps/82-watchdog.sh    # reboot automático em travamento
EZOMAR_INSTALL_PIDBOX=true   bash install/apps/68-pidbox.sh      # conter kill(-1) de teste
```

O teto da frota tem um motivo a mais para esperar: os valores 64G/72G foram
medidos num cgroup que vivia em 69,6G **no Fedora**. Chutar isso numa máquina com
outro perfil de memória é pior do que não ter teto. Meça antes, sob carga:

```bash
systemctl --user show herdr.service -p MemoryCurrent --value
```

Ficou de fora de vez: o earlyoom (o Omarchy escolheu o oomd por PSI e o rejeita
nos próprios comentários) e o swapfile em btrfs (o zram do Omarchy já ocupa a RAM
inteira).

## O teto de inodes do `/tmp`

Aconteceu nesta máquina em 2026-08-29 e vale entender, porque não se parece com
o que é. O `/tmp` é tmpfs e o systemd o monta com `nr_inodes=1m`: um teto fixo de
1.048.576 arquivos que **não acompanha a RAM**. Com 123G de memória e 21G ainda
livres no `/tmp`, o sistema parou de conseguir criar arquivo: o `mount.cifs` do
NAS parou de montar, e até um `echo` para um arquivo falhava com `ENOSPC`. Não
faltava espaço, faltava inode.

A causa é o uso: uma única sessão de agente tinha 246.972 arquivos e 10G ali,
incluindo um venv Python inteiro. Em tmpfs, esses 10G também são 10G de RAM.

O `84-tmp-inodes.sh` sobe o teto para 4m, reescrevendo a linha `Options=` inteira
do `tmp.mount` (num `.mount` do systemd o `Options=` substitui, não acrescenta, e
perder o `mode=1777` no caminho quebraria a máquina) e remontando na hora, sem
reboot. O Omarchy tem exatamente o mesmo padrão, conferido numa VM 4.0.1.

Isso é rede de segurança. A correção da causa seria mandar os artefatos pesados
para fora do tmpfs, e aí esbarra num limite do Claude Code: **a raiz do scratchpad
não é configurável** (sem `TMPDIR`, sem chave de settings, sem flag; verificado na
documentação oficial). Como o scratchpad não sai do `/tmp`, resta a opção mais
radical, atrás de `EZOMAR_TMP_ON_DISK=true`: mascarar o `tmp.mount` e deixar o
`/tmp` no disco. Em btrfs o inode é alocado dinamicamente, o teto some, e um venv
de 10G para de ocupar memória. O preço é a velocidade do tmpfs, que num NVMe é
pequeno perto de perder 10G de RAM.

O `90-verify.sh` e o `preformat.sh` passaram a reportar o uso e quem consome,
para o limite ser visível antes de ser atingido.

## O que ele não faz

**Login de browser.** `claude`, `ops` e `bws` precisam de você. O `90-verify.sh`
lista isso no fim.

**A primeira chave SSH.** O repo de dotfiles é privado e as chaves estão dentro
dele, o que é circular. No dia da troca ela vem primeiro do tarball, antes do
`install.sh`:

```bash
EZOMAR_BACKUP_ONLY='.ssh .gnupg' bash backup/restore-ai.sh <ezomar-ai-....tar.zst>
```

O restore consulta o chezmoi mesmo nessa passagem curta e recusa continuar se o
binário não estiver disponível. `backup/format-day.sh` instala apenas esse
binário quando necessário e conduz a ordem completa.

**Os `run_once_after_*` do chezmoi.** São pulados de propósito com
`--exclude=scripts`: três dependem do 1Password logado e dois chamam
`sudo pacman`, então travam esperando um TTY que não existe numa execução
automatizada. Depois de logar nos cofres, rode `chezmoi apply` uma vez.

**Configuração do Claude.** Skills, perfis, instruções e hooks vêm do chezmoi.
As instruções ficam num arquivo só, `~/.config/agents/AGENTS.md`. Cada perfil do
Claude o lê por um link em `rules/agents.md`, sem nenhum `CLAUDE.md`.
Só os plugins são reinstalados aqui, porque carregam binário e não fazem sentido
versionados.

**Units systemd de usuário.** `herdr.service` e seus drop-ins, e qualquer outro
unit seu, vêm do repo de dotfiles. O ezomar habilita o que encontra e escreve só
os próprios drop-ins (`*/ezomar-oom-guard.conf`). O mesmo vale para
`~/.config/ai-usagebar/config.toml`, que carrega chaves de API, e para o symlink
`projects/` de cada perfil do Claude: o `90-verify.sh` reclama se faltarem.

**Uma segunda barra de uso.** A máquina primária mostrava o consumo das
subscriptions num plasmoide alimentado por um fork do ai-usagebar. O fork não
tinha nenhum commit próprio, e o widget duplicava o painel nativo
`omarchy.agents`, então nenhum plugin, plasmoide ou módulo de barra é instalado.
O binário ai-usagebar sobrevive apenas como backend: no mesmo timer de 15 minutos
do módulo 65, uma ponte transforma Z.AI, Kimi, Grok, OpenRouter, DeepSeek e
qualquer outro provider configurado em abas nativas. Anthropic e OpenAI são
ignorados nessa ponte porque os coletores do próprio Omarchy já entregam limites
mais autoritativos por conta.

Uma segunda conta Kimi precisa de uma segunda config, porque o ai-usagebar só
aceita uma seção `[kimi]` por arquivo. Cada `~/.config/ai-usagebar/accounts/NOME.toml`
é uma conta extra (modelo em
`install/templates/agent-usage-accounts/account.example.toml`): a ponte roda
`ai-usagebar --config NOME.toml usage --json` para cada uma e publica os
registros como `<id>-NOME`, então a conta `personal` vira a aba
"Kimi · personal" ao lado da "Kimi" padrão. Cada conta roda com
`XDG_CACHE_HOME=~/.cache/ai-usagebar-accounts/NOME`, porque o `usage` recusa
`--cache-dir` e, sem isso, as duas contas dividiriam o mesmo snapshot em
`~/.cache/ai-usagebar/kimi/usage.json`. Uma conta que falha só loga e deixa as
outras publicarem. Esses arquivos carregam chave e ficam fora deste repo, como o
`config.toml`.

A conta extra roda sem as variáveis `*_API_KEY` do ambiente, para não herdar a
chave da conta padrão. O modelo já vem com `credentials_path` apontando para um
caminho impossível: sem isso, uma cópia com `api_key` vazio cairia no login do
kimi CLI, que é o da conta padrão, e a aba nova mostraria a cota da outra conta
sem erro nenhum. Para pausar uma conta, renomeie o arquivo para `NOME.toml.off`;
a ponte pula a conta sem falhar o timer. `enabled = false` no `[kimi]` só pausa
se todos os outros providers do arquivo também estiverem desligados, como no
exemplo; com algum ligado, a aba do Kimi fica congelada. Conta pausada, apagada
ou renomeada perde a aba na rodada seguinte: a ponte guarda em
`~/.local/state/ezomar/ai-usagebar-accounts.tsv` qual conta publicou cada
arquivo e apaga os que ficaram sem dono. Os registros da config
padrão nunca passam por essa poda. `NOME` não deve repetir o rótulo de uma conta
nomeada do ai-usagebar, porque `kimi@personal` e a conta `personal` gerariam o
mesmo arquivo.

O painel tem um limite prático que vale saber antes de jogar sete contas nele: a
fileira de abas é um `Row` que divide a largura igualmente entre os providers
(`Panel.qml:467`), sem quebra de linha e sem rolagem, então cada aba a mais
encolhe todas. Com quatro abas o rótulo "Claude · Papi Max" já saía cortado. Por
isso o nome padrão é curto, só o rótulo do perfil, e dá para escolher quais
contas viram aba:

```bash
EZOMAR_AGENT_PROFILES="team-max papi-max personal" ezomar-agent-usage-accounts
EZOMAR_AGENT_NAME_LONG=true ezomar-agent-usage-accounts   # devolve o prefixo do vendor
```

Se a intenção for ver as sete ao mesmo tempo e legíveis, o painel nativo não dá
conta: o medidor do Akita listava na vertical e escalava melhor nesse ponto. É a
troca real entre os dois.

Uma peculiaridade do nativo que confunde: o widget se esconde da barra enquanto
nenhuma conta tiver dados. Além de prompts, sessões e dias ativos,
`providerHasData()` também aceita `limits[]` não vazio ou saldo; por isso uma
subscription que só expõe quota aparece normalmente. Para testar a ponte sem
chaves reais, rode
`ezomar-agent-usage-ai-usagebar --from-file /caminho/payload.json` ou defina
`EZOMAR_AI_USAGEBAR_FROM_FILE` com o mesmo caminho. `XDG_STATE_HOME` pode apontar
para um diretório temporário durante o ensaio. Esse modo publica só o payload,
não roda as contas extras e não apaga aba de nenhuma delas. Para ensaiar as
contas, `tests/ai-usagebar-bridge.sh`
usa um binário falso via `EZOMAR_AI_USAGEBAR_BIN`, e
`EZOMAR_AI_USAGEBAR_ACCOUNTS_DIR` troca a pasta das contas.

## Aresta conhecida: `.claude/settings.json`

Esse arquivo é versionado no chezmoi, mas o Claude Code reescreve ele ao
instalar ou habilitar plugin. Os dois disputam o mesmo arquivo, e ele não
converge entre máquinas: cada instalação registra os marketplaces de um jeito.

Por isso o módulo 30 usa `--force`. Sem ele o chezmoi para nesse arquivo
esperando um prompt que uma execução automatizada não responde, e **todo arquivo
gerenciado depois dele é pulado em silêncio**, com a execução ainda reportando
sucesso.

**Não rode `chezmoi apply --force` na mão.** Medido: sobrescrever esse arquivo
com a versão do repo desabilita os plugins que só o alvo tinha habilitados
(`✔ enabled` vira `✘ disabled`), e `claude plugin list` continua dizendo
"installed", então nada parece errado.

O `--force` só é seguro dentro do pipeline, porque o módulo 40 roda logo depois
e reabilita tudo incondicionalmente. Se for aplicar à mão, rode o módulo 40 em
seguida.

A correção de verdade seria no repo de dotfiles: separar a configuração durável
(hooks, statusline) do estado local de plugins, e versionar só a primeira.

## Ensaio numa VM, antes de tocar na máquina real

Testar este repo direto na máquina que ele vai reconstruir é o único jeito
garantido de descobrir tarde demais que um módulo quebra. O `vm/` sobe um
Omarchy de verdade numa VM e roda o repo dentro dela.

O motor é o [qemux/qemu](https://github.com/qemus/qemu): QEMU com KVM dentro de
um container, UEFI, e a tela servida no browser. Não é preciso libvirt nem
cliente de VNC no host.

São **dois motores, com papéis diferentes**, e confundi-los custa tempo:

| | Instalar | Usar |
|---|---|---|
| Script | `vm/up.sh` (container qemux) | `vm/qemu-direct.sh` (QEMU direto) |
| Tela | browser em `http://localhost:8007` | `remote-viewer spice://127.0.0.1:5902` |
| GPU | não, em host AMD (ver abaixo) | sim, virgl |
| Por que | é o único que anexa o drive de autoinstall | é o único com GL, então é o único usável |

Nunca os dois ao mesmo tempo: disputariam o mesmo disco, e o `qemu-direct` se
recusa a subir se achar o container de pé. O ciclo completo:

```bash
bash vm/autoinstall.sh      # gera o drive de instalação desatendida
bash vm/up.sh               # instala sozinho (~4 min; é offline, vem tudo do ISO)
bash vm/prepare-guest.sh    # sudo sem senha e host key do github, depois de instalar
./vm-test.sh                # roda os módulos lá dentro, e resume o que passou

docker stop ezomar-vm       # e, para de fato USAR a VM:
bash vm/qemu-direct.sh      # mesmo disco, com GPU
remote-viewer spice://127.0.0.1:5902
```

Para recomeçar do zero: `bash vm/reset.sh --up`. Ele apaga o disco e a NVRAM
seja qual for o dono dos arquivos e o motor em uso, o que não era verdade até
descobrirmos que ele dizia "disco apagado" sem apagar nada quando o container
estava parado.

A instalação é desatendida porque o instalador do Omarchy aceita um drive
rotulado `cidata` (o rótulo do NoCloud do cloud-init) com os mesmos arquivos que
o assistente gráfico produziria, e nesse caso pula o assistente. O
`vm/autoinstall.sh` gera esse drive. Isso é o que faz o ensaio ser repetível:
`bash vm/reset.sh --up` reinstala do zero sem uma tecla.

Vale pôr sua chave pública nele, o que o script faz por padrão: com um
`authorized_keys` no drive, o próprio instalador habilita o sshd, libera a porta
no ufw e instala a chave. Sem isso o Omarchy instala com sshd desligado e ufw
negando tudo, e o ensaio começa digitando comandos na GUI da VM.

| Script | O que faz |
|---|---|
| `vm/up.sh` | sobe a VM, conferindo KVM, ISO e portas antes |
| `vm/autoinstall.sh` | gera o drive `cidata` (usuário, senha, disco, chave) |
| `vm/prepare-guest.sh` | libera sudo sem senha na VM e garante o rsync |
| `vm/console.sh` | print da tela e envio de teclas pelo monitor do QEMU |
| `vm/reset.sh` | apaga disco e NVRAM de dentro do container, sem sudo no host |
| `vm/qemu-direct.sh` | sobe a mesma VM sem o container, com GPU de verdade (SPICE) |

O `vm/up.sh` liga a aceleração quando o host tem `/dev/dri`, mas há uma ressalva
medida nesta máquina: o `qemux/qemu` **desabilita a aceleração quando o host tem
CPU AMD** (`isAmdCpu` no `/run/display.sh` dele), então num Ryzen a variável não
tem efeito e o guest cai em llvmpipe. O sintoma não é só lentidão: o Hyprland por
software deixa regiões sem repintar, e pelo VNC isso vira retângulos pretos.

É para isso que existe o `vm/qemu-direct.sh`: ele sobe **o mesmo disco** sem o
container, chamando o QEMU direto com `virtio-vga-gl` e `egl-headless` sobre o
render node do host, e servindo SPICE. Medido no guest depois da troca:

```
[drm] features: +virgl +edid
```

```bash
docker stop ezomar-vm            # os dois usariam o mesmo disco
bash vm/qemu-direct.sh
remote-viewer spice://127.0.0.1:5902
bash vm/qemu-direct.sh --stop    # desligamento ACPI, não SIGKILL
```

Duas armadilhas que custaram tempo e estão resolvidas no script. O firmware UEFI
é um **par**: parear o `OVMF_CODE.fd` do host (1,9M) com a NVRAM de 4M que o
container gravou deixa o guest em "Display output is not active", então o script
reusa o `uefi.rom` do próprio storage, que é o par certo e preserva a entrada de
boot do Limine. E o `screendump` do QMP não funciona com `egl-headless`, porque o
framebuffer vive na GPU; para inspecionar a tela por script, use o caminho do
container.

O `vm-test.sh` leva a árvore de trabalho por rsync, não um clone do GitHub, então
o que é testado é o que está no disco agora, mudanças não commitadas incluídas.

Nem todo módulo roda numa VM zerada, e o script não finge que sim: 19 rodam,
4 dependem do cofre ou do repo privado de dotfiles (`20-age-key`, `30-chezmoi`,
`62-cliproxyapi-exato` e `90-verify`) e ficam de fora do conjunto padrão.
`./vm-test.sh --list` diz o porquê de cada um; `--vault` roda só esses, depois de
você logar no cofre dentro da VM.

## Antes de formatar a máquina velha

O `install.sh` responde se a máquina nova ficou pronta. O `preformat.sh` responde
a pergunta anterior, na máquina que vai ser apagada, e tem duas metades.

A primeira é o que **bloqueia**: o source do chezmoi está completo (skills,
perfis, units, configs com chave), os repos deste plano estão commitados e no
remoto, **todos** os repos sob `~/work/repos` e `~/Devel` estão limpos e
enviados, e existe um backup do estado de IA mais novo que o que ele carrega. A
varredura de repos é o coração: medida nesta máquina, 680 repos em 3 a 4
segundos, e ela achou 57 com alteração não commitada, 42 com commit que não está
em remote nenhum e 4 sem remote nenhum. Sem essa seção, formatar perderia
exatamente esses.

A segunda metade é **medição**, e nunca deixa o veredito vermelho: diretórios de
projeto sem git nenhum dentro, o que foi feito à mão em `~/.local/bin`, volumes
do Docker (é onde moram os bancos) e os maiores diretórios do `$HOME`.

```bash
bash preformat.sh          # relatório, só leitura
bash preformat.sh --fix    # chezmoi add/re-add, commit e push do source, e reconfere
```

O `--fix` só mexe no chezmoi. Ele não commita o seu trabalho, não faz push dele e
não roda o backup: essas decisões são suas.

### Fase 1: enquanto a frota continua rodando

A preparação não exige derrubar os 14 workspaces. Faça os itens que reduzem o
risco aos poucos:

1. Use o `backup-ai.sh` atualizado. Ele agora leva `.config/herdr`,
   `.local/state/herdr` e `.config/systemd/user`, mas não os plugins, logs,
   sockets nem snapshots de crash regeneráveis. Por padrão também pula o banco
   SQLite vivo de 10 GB do OpenCode; `EZOMAR_SKIP_OPENCODE_DB=false` opta por
   carregá-lo, com o custo e o risco de consistência explicados no script.
   Depois da auditoria de 13/12/2026 a lista ganhou credenciais de nuvem
   (`.config/gcloud`, `.azure`, `.gsutil`), segredos e certificados do .NET, o
   estado do collie e do hachi, alguns binários postos à mão em `~/.local/bin`
   e os transcripts do agy, que o `*/logs` genérico excluía sem querer. O que
   continua de fora, e de onde copiar, está em `docs/backup.md`.
2. Adicione `~/.config/systemd/user/herdr.service` e
   `herdr.service.d/claude-profile.conf` ao repo privado do chezmoi. O tarball é
   a rede de segurança; os dotfiles continuam sendo a origem durável dos units.
3. Tire snapshots horários do índice. O comando abaixo cria um timer transitório
   para a sessão atual; versione units equivalentes no chezmoi para fazê-lo
   sobreviver a logouts e reinstalações:

   ```bash
   systemd-run --user --unit=ezomar-herdr-snapshot \
     --on-calendar=hourly --timer-property=Persistent=true \
     "$PWD/backup/snapshot-herdr-session.sh"
   ```

4. Capture tudo que um clone perderia, sem parar agentes e sem tocar no
   histórico dos repos:

   ```bash
   bash backup/backup-wip.sh       # commits sem remote, stash, patch e untracked
   ```

   Ele varre `~/work/repos` e `~/Devel` (`EZOMAR_REPO_ROOTS` troca as raízes,
   separadas por `:`) e também captura os worktrees ligados que moram fora
   delas, em `/tmp` por exemplo: quem diz onde eles estão é o
   `git worktree list` de cada repositório dono, inclusive bare. Um worktree de
   fora entra mesmo limpo, porque nenhum outro passo o recriaria. Se o `find`
   não conseguir ler alguma pasta das raízes, o backup segue com o que leu e
   repete o aviso no fim. Se a varredura morrer, ou não achar nenhum
   repositório legível, ele sai com erro e não escreve tarball.

5. Use o relatório para limpar conscientemente os 57 repos sujos, enviar os 42
   conjuntos de commits sem remote e decidir o destino dos 4 repos sem remote.
   O tarball de WIP é recuperação, não substituto para organizar e publicar o
   trabalho que já pode ser publicado.

### Fase 2: a única parada da frota

Quando a fase anterior estiver verde, pare o herdr uma vez, faça o tarball final
e o WIP final, confira os checksums, copie os quatro arquivos (`.tar.zst` e
`.sha256` de cada backup) para o NAS ou outro desktop e só então formate:

```bash
systemctl --user stop herdr.service
bash backup/backup-ai.sh
bash backup/backup-wip.sh
(cd ~/backups && sha256sum -c ezomar-ai-*.sha256 ezomar-wip-*.sha256)
# rsync -P os tarballs e checksums para fora desta máquina
```

Na máquina Omarchy nova, o roteiro interativo guarda checkpoints e retoma da
etapa interrompida. Ele para separadamente para o cofre da chave age (o
1Password, com `op signin`; o Bitwarden, com `bw unlock`, fica de reserva),
`ops`, login do Claude e `codex login`, verifica cada um, mantém
`herdr.service` mascarado e só o inicia depois que repos, WIP, módulo 66 e
`session.json` estiverem no lugar:

```bash
EZOMAR_AI_BACKUP=/mnt/nas/ezomar-ai-....tar.zst \
EZOMAR_WIP_BACKUP=/mnt/nas/ezomar-wip-....tar.zst \
  bash backup/format-day.sh
```

Alguns módulos passam pelo install-rest antes de o que eles precisam voltar, e
só adiam. O roteiro roda de novo cada um como etapa própria: o 73 (GYB) depois
do `restore-ai`; o build do PWA do Collie (`70-collie.sh --build-only`) e o 64,
o 72 e o 76 (hook de cota, repo de ferramentas e preflight) depois do
`restore-repos`; e o 89 (ZEUS) por último, depois de o herdr subir e de os
backups serem liberados, para a falta da senha do NAS não segurar a frota nem
os backups.

O 59 é o caso contrário, e vem adiantado. A etapa `login-tools` roda o 35 e o
58 e, logo depois, o 59 direto, para o `gh` existir antes do primeiro clone
privado (o do 50, no install-rest). Uma falha do 59 ali vira só aviso: o
install-rest roda o módulo de novo, e é lá que a falha entra na lista para
alguém decidir. O install-rest roda com `GIT_TERMINAL_PROMPT=0`, porque ter o
`gh` não basta: o token dele mora no chaveiro, que só volta no `restore-ai` e
só abre depois de sair e entrar na sessão. Um clone privado nessa passada falha
na hora e o módulo aparece na lista de falhas, em vez de o dia parar em
"Username for 'https://github.com'".

As três últimas etapas são `start-herdr`, `release-backups` e `zeus-mount`,
nessa ordem. Os ids das etapas antigas não mudaram, então um checkpoint anterior
à `release-backups` continua valendo: o rerun só executa a etapa nova.

**Os backups ficam travados enquanto o home está pela metade.** O tarball traz
os timers já habilitados, e no primeiro format de verdade o
`ezomar-borgmatic.timer` disparou no meio da restauração. Antes de restaurar
qualquer coisa, o roteiro grava um drop-in com condição falsa em
`~/.config/systemd/user.control/<serviço>.d/ezomar-format-day-hold.conf` para o
`ezomar-borgmatic.service` e o `mail-backup.service`, para um backup que já
esteja rodando e confere a trava no systemd de usuário. Não é máscara: os
timers seguem normais, o 73 e o 91 conseguem ligá-los no meio do dia, e só o
disparo do serviço é pulado. A etapa `release-backups` apaga os drop-ins logo
depois de o herdr subir. Um disparo pulado não é reposto; para não esperar o
timer, `systemctl --user start ezomar-borgmatic.service`. Se o roteiro parar
antes dessa etapa, a trava fica, ele avisa isso ao sair e o `90-verify.sh`
reprova a máquina enquanto o arquivo existir. Para liberar à mão:

```bash
rm ~/.config/systemd/user.control/*.d/ezomar-format-day-hold.conf
systemctl --user daemon-reload
```

A `release-backups` também avisa quando o config do borgmatic aponta para
`/mnt/zeus-backup` e ele não está montado: nenhuma etapa cria esse mount (o 89
monta `/mnt/zeus/<share>`, que é outro), e o comando para criá-lo está em
`docs/backup.md`.

O roteiro precisa do systemd de usuário desde o começo. Se `systemctl --user`
não responde (shell sem `XDG_RUNTIME_DIR` nem `DBUS_SESSION_BUS_ADDRESS`), ele
para antes de escrever qualquer coisa, porque não teria como travar os backups
nem conferir a trava. Rode num terminal da sessão ou num login ssh.

Tudo o que o roteiro e os filhos imprimem vai também para um arquivo, em
`~/.local/state/ezomar-format-day/format-day-<AAAAMMDD-HHMMSS>.log` (pasta
0700, arquivo 0600). O caminho aparece na primeira linha e na última, que
também diz como terminou (`status N` ou `interrompido por sinal`), e cada linha
`Etapa:` leva a hora. Num terminal o roteiro se reexecuta dentro do `script`,
para os prompts (`read`, senha do sudo, `gum confirm`) continuarem funcionando.
O log é o que a tela mostrou: senha digitada sem eco não entra, resposta
digitada com eco entra. Sem terminal ele usa `tee`. A pasta fica fora do que o
`restore-ai` repõe e fora do tarball do `backup-ai.sh`, porque a saída dos
módulos pode trazer URL de login.

O checkpoint (`~/.local/state/ezomar/format-day.done`) também saiu do tarball e
do restore: a cópia da máquina antiga apagava as etapas já feitas, e um rerun
recomeçava do `credentials`. O roteiro ainda regrava as próprias linhas depois
de cada etapa e ao sair.

O id de uma execução sai do caminho e do conteúdo dos dois tarballs. Os mesmos
tarballs em outro caminho (o NAS montado noutro ponto) formam uma execução
nova, que refaria o dia inteiro por cima de um home já restaurado: derruba o
`herdr.service` e roda o `restore-ai --force`. O sinal de home em uso é outra
execução ter chegado ao `start-herdr`. Quem decide é a posição no checkpoint:
quando o `start-herdr` de outra execução vem depois da última linha da execução
de agora, ou ela não tem linha nenhuma, o roteiro para antes de tocar em
qualquer coisa e pede para digitar `REFAZER`. Isso pega também a execução
largada no meio e ultrapassada por outra que terminou o dia. Sem terminal ele
recusa. Um replay confirmado grava as etapas dele depois daquele `start-herdr`
e retoma sem pergunta nova. Para retomar a execução que terminou, chame com os
mesmos caminhos dela.

Uma execução que já subiu o herdr e acha no disco a máscara do
`herdr.service` ou a trava dos backups deixada por outra execução não dá o dia
por concluído: para e imprime os comandos para liberar à mão.

| Variável | Padrão / efeito |
|---|---|
| `EZOMAR_FORMAT_LOG` | `true`. `false` desliga o log em arquivo; `pipe` força o modo `tee` mesmo num terminal (o que foi digitado nunca entra no log, mas o `gum` não desenha a pergunta) |
| `EZOMAR_FORMAT_LOG_DIR` | `~/.local/state/ezomar-format-day`. Outra pasta não é coberta pela exclusão do `backup-ai.sh` |
| `EZOMAR_FORMAT_STATE` | `~/.local/state/ezomar/format-day.done`, o arquivo de checkpoint |
| `EZOMAR_ALLOW_FORMAT_REPLAY=true` | assume, sem terminal, a decisão de refazer o dia num home que já terminou um format-day |
| `EZOMAR_ALLOW_INSTALL_FAILURES=true` | segue com módulos em falha no install-rest, sem perguntar |
| `EZOMAR_ALLOW_REPO_FAILURES=true` | segue com repos que não clonaram. Não vale para o `restore-repos` interrompido (status de 128 para cima, Ctrl-C ou kill): aí o roteiro para e não grava a etapa |
| `EZOMAR_ALLOW_WIP_PARTIALS=true` | segue com as pendências que o `restore-wip` listou |
| `EZOMAR_ALLOW_MISSING_CWDS=true` | sobe o herdr mesmo com panes apontando para diretórios que não existem |

## O que o chezmoi não carrega, e o `backup/` carrega

Os dotfiles guardam a configuração durável. Duas coisas ficam de fora de
propósito, e o `backup/` existe para elas:

- **As conversas do Claude Code** (`~/.claude/projects`), que são dezenas de
  gigabytes reescritos a cada minuto e transformariam cada commit dos dotfiles em
  ruído.
- **Toda credencial da máquina**, de `~/.claude.json` (a lista de servidores MCP
  e seus tokens, que uma auditoria encontrou sem nenhuma origem de restauração)
  até `~/.ssh`, `~/.gnupg`, `~/.aws` e os tokens do CLIProxyAPI.

```bash
bash backup/backup-ai.sh          # gera ~/backups/ezomar-ai-<data>.tar.zst + sha256
bash backup/backup-wip.sh         # WIP que um reclone não consegue trazer
bash backup/restore-ai.sh <tar>   # mescla sem sobrescrever o que já existe
bash backup/restore-repos.sh      # reclona os repos nos mesmos caminhos
bash backup/restore-wip.sh <tar>  # reaplica sem force; conflito vira relatório
```

O manifesto dos repos (`~/.ezomar-repos-manifest.tsv`) é gerado pelo
`backup/repos-manifest.sh`, de dentro do `backup-ai.sh`, e viaja no tarball. Tem
seis colunas separadas por tab: caminho relativo ao `$HOME`, remote, branch,
estado (`clean` ou `dirty`), dono e commit do HEAD. O dono é o caminho do repo
principal quando a entrada é um worktree ligado, e `-` quando não é. Os
caminhos com `--worktrees` no nome, que antes ficavam de fora, agora entram. Um
manifesto antigo, de quatro colunas, continua aceito: sem a coluna do dono cada
entrada volta como clone independente.

O `restore-repos.sh` usa as duas colunas novas. No primeiro format ele levou
1h40 para 327 entradas, em série, baixando cada worktree como clone completo
do mesmo remote. Agora:

- Worktree ligado sai do dono com `git worktree add`, sem rede. Volta na branch
  do manifesto quando ela está livre; destacado ou em branch que nunca foi
  enviada, volta no commit exato da sexta coluna quando esse commit veio no
  clone do dono.
- Clones independentes correm em paralelo (`EZOMAR_REPOS_JOBS`, padrão 6), e o
  que fica sob `references/` vem sem os blobs antigos
  (`EZOMAR_REPOS_REFERENCES=blobless`, o padrão; `full` clona inteiro).
- Download e checkout são dois passos, com uma marca entre eles:
  `ezomar.checkoutPending` no config de um clone, e a tranca com o motivo
  `ezomar restore-repos: checkout pendente` num worktree (ele aparece como
  `locked` no `git worktree list`). Interrompida no meio, a entrada fica
  reconhecível e a execução seguinte refaz só o checkout. Um clone marcado que
  não tem ref nenhuma (o download nem terminou) é baixado de novo, desde que a
  pasta só tenha o `.git`.
- Worktree cuja pasta sumiu ou ficou vazia, mas que o dono ainda registra, é
  recriado: o script tira só o registro daquele caminho, nunca com
  `git worktree prune` no dono. O registro fica, e a entrada falha, quando a
  tranca é de outra origem, quando ele segura um commit destacado que nenhuma
  branch ou tag alcança, ou quando o index dele guarda mudanças preparadas
  (`git add`) que não estão em commit nenhum.
- Ctrl-C, TERM e HUP derrubam os clones em curso, e o script morre do próprio
  sinal. É isso que faz o `format-day.sh` parar junto em vez de gravar a etapa.

O resumo final ganhou listas próprias. "Adiados" são entradas que dependem de
um repo sem remote, que só volta no `restore-wip`: não contam como falha, e
pedem rodar o `restore-repos` de novo depois dele (o `format-day.sh` não faz
essa segunda passada). "Voltaram fora da branch do manifesto" diz o motivo de
cada uma. "CHECKOUT INCOMPLETO" é o repo que está no disco sem todos os
arquivos, e faz o script sair com 1; rodar de novo retoma, e o contador "com
checkout retomado" registra isso. Um "não encontrado" do GitHub por https só
sai como "provável remote morto" quando pelo menos três repos da mesma
organização clonaram na mesma rodada, e isso é indício, não prova: repo público
clona com qualquer conta. Por isso todo 404 desses, reclassificado ou não, traz
a dica de conferir a conta ativa com `gh auth status` e `gh auth switch`. Repo
sujo aparece como "volta no passo restore-wip", e não mais como trabalho que
"NÃO voltou".

O `restore-wip.sh` recria os worktrees de fora das raízes pendurados no dono.
O que morava dentro do `$HOME` volta no mesmo caminho; o que morava fora dele
volta em `~/work/repos/_fora-das-raizes/<caminho original>`. Duas entradas que
cairiam no mesmo destino são separadas no backup com o sufixo `.dupN`.

O restore não poda nem apaga registro de worktree no dono. Um
`git worktree prune` levaria todo registro cujo `.git` sumiu, inclusive o de
worktree oco e o de disco desmontado, e é o registro que mantém alcançáveis o
HEAD destacado e o index daquele worktree. Quando a branch está presa num
registro de pasta sumida, ela é selecionada assim mesmo
(`git checkout --ignore-other-worktrees`) e a linha da entrada diz qual é o
registro velho; presa num worktree vivo ou trancado, a recusa do git vale e os
patches ficam como pendência. Quando o dono ainda guarda um registro para o
próprio caminho que o restore ia recriar, a entrada para em `ausentes`, e a
mensagem traz o comando que serve ao estado encontrado: o `git worktree remove`
daquele registro quando a pasta sumiu; `git worktree repair` no dono quando a
pasta existe sem `.git` (ele religa todo worktree daquele dono nessa situação e
não apaga nada); e, com o registro trancado e a pasta sumida, o motivo da tranca
e o `git worktree unlock`.

Entrada que ainda traz a marca de checkout incompleto do `restore-repos`
(`ezomar.checkoutPending` num clone, a tranca dele num worktree) é pulada e
conta como parcial, com "checkout incompleto: rode o restore-repos antes". A
retomada do `restore-repos` refaz o checkout com `git reset --hard`, e o WIP
aplicado antes dela seria apagado.

Rodado na máquina de origem, sem format, ele confere o worktree que continua
vivo no caminho original em vez de pular a entrada, porque um `.git` ali não
prova que o WIP está dentro. Se o worktree vivo é do dono deste `$HOME` e está
na branch do manifesto (ou no mesmo HEAD destacado), patches e não rastreados
são aplicados em cima dele: o que já está lá fica, o que falta volta ou sai
como pendência, e a entrada traz "conferido no worktree vivo em". Em outra
branch ou outro HEAD, o worktree vivo não é tocado e a cópia volta em
`_fora-das-raizes`. Arquivo rastreado que sumiu de um worktree no caminho de
origem volta do index daquele worktree, e só ele: nada que está no disco é
sobrescrito, e a entrada diz quantos voltaram. O que o próprio WIP tinha apagado
não entra na conta. Se o arquivo que sumiu tinha edição sem `git add`, ele volta
como estava no index e o `worktree.patch` sai como conflito: a edição continua
no tarball, para aplicar à mão.

O tarball **não é encriptado** e carrega chave privada: ele viaja por ssh ou
tailscale para uma máquina sua, e para lugar nenhum além disso.

Quatro decisões que valem entender. O backup pergunta ao **chezmoi**, na hora de
rodar, o que já é gerenciado, e exclui isso do tarball; assim `~/.claude` entra
sem as skills e sem o `settings.json`, sem que ninguém precise manter uma segunda
lista que envelhece calada. O restore pergunta de novo e preserva os arquivos e
symlinks gerenciados, sem confundir os diretórios ancestrais que o comando também
lista com propriedade da árvore inteira; se a consulta falhar, ele aborta em vez
de adivinhar. Uma passagem sem `--force` aceita a lista vazia do bootstrap porque
continua preservando tudo que já existe; `--force` exige o source inicializado. E
uma restauração forçada guarda **apenas cada folha exata** que substitui, nunca
as raízes que as contêm: mover `~/.config` para extrair `.config/opencode`
apagaria em silêncio `hypr/`, `waybar/` e o resto que o Omarchy acabou de
escrever. Sem `--force`, até folhas não gerenciadas que já existem são mantidas.
Por fim, o payload descompactado é medido antes da extração e fica em
`~/.ezomar-restore-staging`, no disco do home, não no tmpfs de `/tmp`;
`EZOMAR_RESTORE_STAGING_DIR=/mnt/outro-disco` muda essa área quando necessário.

Reclonar nos mesmos caminhos não é preciosismo. O Claude Code indexa conversa
pelo caminho absoluto do diretório, então um repo que volta uma pasta ao lado
perde o histórico inteiro, sem erro nenhum. Quando o caminho mudar mesmo assim,
`backup/rebind.sh` religa as conversas, o banco do zoxide e o trust do mise.

## Contexto

Escrito em 2026-08 para uma máquina de reserva que espelha um desktop primário.
Desde então a régua mudou: o próprio desktop primário vai ser formatado com
Omarchy, e o que antes podia ficar só no post-install do Fedora (meeting-rig,
oom-guard, watchdog, preflight de login, keepalive dos cofres) passou a ter
módulo aqui, porque nada mais o reporia. O procedimento completo de bootstrap
fica documentado no seu repo de dotfiles.
