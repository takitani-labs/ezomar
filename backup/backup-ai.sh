#!/usr/bin/env bash
set -euo pipefail

# Roda na máquina VELHA. Gera um tar.zst com paths relativos a $HOME,
# restaurável pelo restore-ai.sh na máquina nova.
#
#   bash backup/backup-ai.sh [dir-destino]      (padrão: ~/backups)
#
# Why a tarball at all, when a chezmoi repo already rebuilds the machine:
# chezmoi carries the durable configuration (skills, profile settings, hooks,
# CLAUDE.md) and deliberately refuses two kinds of thing. The first is the
# Claude Code conversations under ~/.claude/projects, 589 repo slugs and tens of
# gigabytes rewritten every minute, which would turn every commit of the
# dotfiles repo into noise. The second is every credential on the machine, from
# ~/.claude.json (the MCP server list and its tokens) down to ~/.ssh. This
# tarball is exactly that gap. An audit before the format found that nothing at
# all restored ~/.claude.json, which is why it is the first entry below.
#
# The tarball is NOT encrypted. It carries private keys and OAuth tokens, so it
# travels over tailscale/ssh to a machine you own, and nowhere else.
#
# Knobs:
#   EZOMAR_BACKUP_ONLY   lista de caminhos relativos a $HOME, separados por
#                        espaço, que SUBSTITUI a lista padrão. Serve para
#                        ensaiar o par backup/restore sem embarcar credencial
#                        nenhuma, e para tirar um tarball só de credenciais
#                        (sem as conversas, que são o grosso do tamanho).
#   EZOMAR_SKIP_OPENCODE_DB  true (padrão) pula opencode.db, opencode.db-wal e
#                        afins; false leva o banco vivo inteiro.

DEST_DIR="${1:-$HOME/backups}"
STAMP="$(date +%Y%m%d-%H%M)"
OUT="$DEST_DIR/ezomar-ai-$STAMP.tar.zst"

# Lista dos caminhos arquivados, gravada como PRIMEIRO membro do tarball.
# The restore side reads it back instead of keeping its own copy of this list:
# two lists that have to agree is the drift this repo keeps paying for, and it
# is also what makes EZOMAR_BACKUP_ONLY work on the restore side for free.
PATHS_MEMBER=".ezomar-backup-paths"
MANIFEST_REL=".ezomar-repos-manifest.tsv"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

say() { echo "[ezomar][backup-ai] $*"; }
die() { echo "[ezomar][backup-ai] $*" >&2; exit 1; }

command -v zstd >/dev/null 2>&1 || die "zstd não instalado (pacman -S zstd)."

# O que entra. Só o que existir de fato entra no tarball.
INCLUDE=(
  # --- Claude Code: as conversas e as credenciais, não a configuração -------
  .claude                     # projects/ (as conversas), history, file-history
  .claude-profiles            # por perfil: .credentials.json, .claude.json, projects@
  .claude.json                # servidores MCP e tokens; nada mais restaura isto

  # --- os outros CLIs de agente: OAuth, config e sessões -------------------
  .codex-profiles             # um CODEX_HOME por conta (módulo 64): auth.json + config.toml
  .codex                      # o symlink que aponta para a conta ativa
  .kimi-code                  # conta Kimi padrão e hooks do herdr (o binário fica de fora)
  .kimi-code-profiles         # uma pasta por conta Kimi além da padrão (módulo 64)
  .kimi                       # home anterior à migração; ainda guarda credentials
  .gemini
  .grok
  .config/opencode
  .local/share/opencode       # auth.json e opencode.db (as conversas)
  .config/muse                # auth.json do Muse (o herdr retoma com `muse resume <id>`)
  .local/share/muse           # sessions/ e session-index.db: sem eles o resume não acha nada
  .local/bin/muse             # o launcher: nenhum módulo instala o Muse, e é ele
                              # que baixa o muse-bin (469 MB, que fica de fora)
  .config/antigravity         # escopo da credencial do agy; as conversas ficam em .gemini

  # --- the fleet must exist before its service is allowed to start ----------
  .config/herdr               # session.json is the only durable fleet index
                              # (inclui session-snapshots/, as cópias horárias)
  .local/state/ezomar         # uuids colhidos do scrollback: o único lugar onde
                              # sobrevive o vínculo pane -> conversa de um agente
                              # que morreu antes de o índice ser copiado (o
                              # format-day.done sai nas exclusões)
  .local/state/herdr          # small state; caches are harmless to regenerate
  .local/state/collie         # CREDENCIAL (local-secret) e paired-devices.json:
                              # sem eles cada aparelho tem de parear de novo
  .config/systemd/user        # herdr.service and its login-selecting drop-in

  # --- as APIs locais das subscriptions ------------------------------------
  .cli-proxy-api              # config.yaml (api-key local) + tokens OAuth
  .cli-proxy-api-exato        # segunda instância, conta Codex de trabalho (módulo 62)
  .config/ai-usagebar         # config.toml carrega chaves de API

  # --- credenciais da máquina: pequenas, e clássicas de se perder no format --
  .ssh
  .gnupg
  .aws
  .kube
  .config/gh
  .pgpass
  .npmrc
  .docker/config.json
  .bw-profiles                # os três perfis do bw (persona, personal, work)
  .config/op                  # inscrição do 1Password: sem ela, entrar exige a
                              # Secret Key do Emergency Kit. São 4 KB, e o
                              # tarball já carrega chave SSH privada e GnuPG.
  .local/share/keyrings       # cofre do gnome-keyring: senhas de banco do hachi
  .local/share/kwalletd       # e as chaves de API que ele guarda. Ficam aqui as
                              # duas variantes porque o cofre muda com o ambiente
                              # gráfico e um não lê o outro: sair do KDE para o
                              # Hyprland apagou as senhas do hachi sem apagar
                              # arquivo nenhum, e as conexões passaram a falhar
                              # com "invalid configuration". O arquivo é cifrado
                              # com a senha de login, então numa máquina com
                              # outra senha ele não abre: a recuperação de
                              # verdade é hachi-secrets-from-pgpass.
  # A auditoria de 13/12/2026 achou estes só no disco velho. Todos guardam
  # CREDENCIAL ou chave privada e viajam em claro, como o resto desta seção.
  .config/gcloud              # credentials.db, access_tokens.db e o ADC; os
                              # 142 MB de logs/ saem pelo '*/logs'
  .azure                      # msal_token_cache.json e azureProfile.json
  .gsutil                     # credstore2, o OAuth do gsutil
  .config/basecamp            # token.json do CLI do Basecamp
  .config/miau                # tokens/ (OAuth do e-mail) e config.yaml; o banco
                              # de 2,1 GB em data/ fica de fora
  .microsoft                  # usersecrets do .NET: segredo em texto puro
  .aspnet                     # DataProtection-Keys dos apps .NET em dev
  .dotnet/corefx/cryptography/x509stores  # certificados do usuário no .NET
                              # (o HTTPS de dev), com chave privada
  .pki                        # nssdb: certificados e chaves que o Chrome usa
  .terraform.d                # hoje só checkpoint_signature; é aqui que o
                              # `terraform login` grava credentials.tfrc.json

  # --- sessões de aplicativo: o que se perde sem barulho ---------------------
  # Nenhuma destas é credencial nem código, e por isso passaram batido: são as
  # janelas abertas. Sem elas a máquina nova liga funcionando e vazia, e o que
  # se perde só aparece semanas depois, quando alguém procura uma aba ou uma
  # query que estava ali.
  .config/JetBrains           # consoles SQL do DataGrip (367 arquivos aqui) e as
                              # fontes de dados; o volume real está em
                              # .local/share/JetBrains, que fica de fora
  .mozilla/firefox            # os cinco perfis e suas abas; nada disso está em
                              # sync de nuvem nenhum
  .config/google-chrome       # Sessions/ carrega as abas abertas
  .config/hachi               # bancos registrados (também no chezmoi, cifrado)
  .local/share/hachi
  .local/state/hachi          # session.toml (as conexões da sessão), hachi.db
                              # e agents.jsonl

  # --- estado que ninguém mais reporia --------------------------------------
  .local/share/atuin          # histórico do shell (history.db) e a chave do sync
  .zsh_history                # histórico do zsh anterior ao atuin
  .psql_history               # histórico do psql; trate como CREDENCIAL, porque
                              # guarda qualquer senha digitada num ALTER ROLE
  .config/voxtype             # config.toml do ditado. O 49 recria só o padrão do
                              # pacote; o que foi ajustado à mão está aqui
  .config/environment.d       # variáveis da sessão gráfica (Firefox em Wayland)
  .local/share/zoxide         # o ranking de diretórios; recomeçar do zero é lento
  .local/share/remmina        # conexões RDP/VNC salvas
  .config/remmina             # preferências do Remmina
  .config/superwhisper        # credencial da nuvem, preferências e atalhos do ditado
  .local/share/superwhisper/database  # estatísticas de gravação do ditado (56K)
  .config/omarchy/plugins     # plugins da barra. O 62 refaz sysmetrics (git) e
                              # opik.agents (cópia do omarchy.agents), mas a
                              # cópia tem edições locais e o plugin de fábrica
                              # muda entre versões: daqui volta a cópia exata.
                              # superwhisper-panel e io.voxtype.settings são
                              # symlinks para /opt/superwhisper e /usr/share/voxtype,
                              # que só funcionam com o pacote instalado
                              # (superwhisper-bin não vem do ezomar; voxtype-bin
                              # vem do 00). O com.gundulabs.gaze.lock o
                              # `gaze-omarchy enable` do 51 recria, mas sem o
                              # patch local para o Omarchy 4.5 (pendencias.md):
                              # a cópia daqui é a que funciona.
  .config/gyb                 # OAuth do GYB por conta e o client_secrets.json
  .local/share/terraform-state  # tfstate local, que não está em backend remoto
                                # nenhum; o .terraform (providers) fica de fora
  # Os segredos abaixo (partner-api, portal, dedup, imovel-finder, gogcli) também
  # estão no 1Password, vault Employee, como documentos com a tag
  # disk-only-secret (copiados em 12/12/2026). O tarball é a restauração rápida;
  # o cofre é a cópia que sobrevive a perder os dois discos.
  .config/exato               # credencial da partner-api da Exato
  .config/exato-web           # chave JWT do portal em dev
  .config/dedup-fallback      # chave dos fallbacks do dedup
  .config/dedup-gpu-batch.env # env do batch de GPU do dedup
  .config/tpff                # perfis do tpff
  .local/share/tpff           # tpff.db, o banco que acompanha os perfis
  .config/gogcli              # client OAuth e config do gog (Gmail, Calendar, Drive)
  .config/imovel-finder       # OAuth do Google e envs do túnel e do atta
  .local/share/exato-agents   # scripts das lanes de agente, feitos à mão e fora
                              # de qualquer repositório
  # Postos à mão em ~/.local/bin: nenhum módulo nem o chezmoi os repõe. Um por
  # linha, e não a pasta, porque o resto dela é dos módulos e a cópia velha,
  # restaurada com --force, cairia por cima da que o módulo acabou de instalar.
  # Binário novo instalado à mão só viaja se ganhar uma linha aqui.
  .local/bin/kimi             # wrapper que chama o kimi pelo mise
  .local/bin/vivo-test        # teste da rota da Vivo no UCG
  .local/bin/gaze-omarchy-local  # variante local do gaze-omarchy (Gaze, em pendencias.md)
  .local/bin/herdr-core       # binário avulso, sem origem registrada
  .local/bin/hc               # symlink para o herdr-core
  .local/bin/crane            # os três abaixo são downloads avulsos de release
  .local/bin/session-manager-plugin
  .local/bin/cargo-xwin
  "$MANIFEST_REL"             # manifesto dos repos, gerado abaixo
)

# Fora daqui de propósito:
#   ~/.zshrc, ~/.tmux.conf, ~/.gitconfig, ~/.config/ezomar/config.sh  o chezmoi
#     carrega os quatro. Uma segunda cópia aqui é uma segunda fonte de verdade,
#     que envelhece calada e um dia é restaurada por cima da boa.
#   ~/.config/age/keys.txt   o módulo 20 tira do Bitwarden. Guardar a chave que
#     decripta os dotfiles num tarball em claro anularia a encriptação deles.
#   ~/.op_session, ~/.bw_session*   tokens de sessão, renovados pelo
#     pw-keepalive; na máquina nova nascem mortos.
#   ~/.local/share/gyb-src   código do GYB baixado do upstream mais um .venv de
#     139 MB; o módulo 73-gyb-mail-backup refaz tudo. O estado do GYB está em ~/.config/gyb.
#   ~/.config/git/hooks, ~/.config/git/allowed_signers, ~/.local/bin/mic   no
#     chezmoi.
#   ~/.local/state/ezomar-format-day   os logs do format-day. A saída dos
#     módulos pode trazer URL de login e resposta digitada com eco, e este
#     tarball viaja em claro.
#   ~/.local/share/mantis-lanes, ~/.nuget, ~/.cargo e afins   grande demais ou
#     regenerável. A tabela do que se copia do borg ou do disco velho, e do que
#     se deixa refazer, está em docs/backup.md.

if [ -n "${EZOMAR_BACKUP_ONLY:-}" ]; then
  read -r -a ONLY_RAW <<<"$EZOMAR_BACKUP_ONLY"
  # Forma canônica: sem "./" na frente, sem barra repetida nem final. As
  # comparações de raiz abaixo (chezmoi, transcripts do agy) são por prefixo
  # "raiz/"; com "./.ssh" ou ".ssh/" nada casava e o arquivo gerenciado entrava
  # no tarball. O restore-ai.sh normaliza a mesma variável do mesmo jeito.
  ONLY_NORM=()
  for raw in "${ONLY_RAW[@]}"; do
    p="$raw"
    case "$p" in /*) die "EZOMAR_BACKUP_ONLY: '$raw' é absoluto; os caminhos são relativos a \$HOME." ;; esac
    while :; do case "$p" in *//*) p="${p//\/\//\/}" ;; *) break ;; esac; done
    while :; do case "$p" in ./*) p="${p#./}" ;; *) break ;; esac; done
    p="${p%/}"
    # "." e "./" pedem o $HOME inteiro, raiz que nenhum prefixo acima alcança.
    case "$p" in ''|.) die "EZOMAR_BACKUP_ONLY: '$raw' não aponta para um caminho dentro de \$HOME." ;; esac
    # Com "." ou ".." no meio (".ssh/.", ".config/./gh") o prefixo também não
    # casa, e ".ssh/.." ou ".." arquivam o $HOME inteiro ou o pai dele.
    case "/$p/" in */./*|*/../*) die "EZOMAR_BACKUP_ONLY: '$raw' tem um componente '.' ou '..'; escreva o caminho direto, relativo a \$HOME." ;; esac
    ONLY_NORM+=("$p")
  done
  # A mesma raiz duas vezes, ou uma raiz dentro de outra, ia em dobro para o
  # tarball, e o restore-ai.sh o recusava: o tar dá o nome repetido como "Not
  # found in archive". Symlink não conta como raiz que contém outra, porque o
  # tar arquiva só o link.
  INCLUDE=()
  for p in "${ONLY_NORM[@]}"; do
    for q in "${INCLUDE[@]}"; do
      if [ "$p" = "$q" ]; then continue 2; fi
    done
    for q in "${ONLY_NORM[@]}"; do
      case "$p" in "$q"/*)
        if [ -d "$HOME/$q" ] && [ ! -L "$HOME/$q" ]; then
          # Link no meio do caminho: o tar guarda o link, e só esta entrada
          # carrega o conteúdo que está atrás dele.
          mid="${p%/*}"; behind_link=false
          while [ "$mid" != "$q" ]; do
            if [ -L "$HOME/$mid" ]; then behind_link=true; break; fi
            mid="${mid%/*}"
          done
          [ "$behind_link" = true ] || continue 2
        fi
        ;;
      esac
    done
    INCLUDE+=("$p")
  done
  say "EZOMAR_BACKUP_ONLY ativo: a lista padrão foi substituída por ${#INCLUDE[@]} caminho(s)."
fi

# Lixo: o que o próprio CLI recria, ou o que o ezomar reinstala.
EXCLUDE_PATTERNS=(
  '.local/share/muse/local-tracing'   # logs de diagnóstico do Muse
  # Units do worktree-janitor, módulo removido: sem o binário viram units órfãs.
  '.config/systemd/user/ezomar-worktree-janitor*'
  # Os plugins do Claude Code voltam pelo módulo 40 e carregam binário.
  '.claude/plugins'
  '.claude-profiles/*/plugins'
  # Estado de runtime, recriado no primeiro uso.
  '*/shell-snapshots'
  '*/shell_snapshots'
  '*/statsig'
  '*/telemetry'
  '*/paste-cache'
  '*/session-env'
  '.claude/local'
  '.claude/cache'
  '.claude/backups'
  '.claude/backup-rename-*'
  '.kimi-code/cache'
  '.kimi-code/search-index'
  '.kimi-code-profiles/*/cache'
  '.kimi-code-profiles/*/search-index'
  '.grok/marketplace-cache'
  '.gemini/tmp'
  # Binários que o CLI rebaixa sozinho na primeira execução.
  '.kimi-code/bin'
  '.grok/bin'
  '.grok/bundled'
  '.grok/vendor'
  '.gemini/antigravity-browser-profile'
  # Logs.
  '*/logs'
  '*/log'
  '*.log'
  '.codex-profiles/*/logs_*.sqlite*'
  # 6,2G de transcrição do grok que ninguém relê; o auth.json é o que importa.
  '.grok/sessions'
  '.local/share/opencode/snapshot'
  # herdr installs its plugins again and recreates runtime/cache state. Keeping
  # the 323 MB tree would also preserve an orphaned 311 MB clone forever.
  # O Chrome guarda 4 GB de Service Worker, quase tudo cache de site. O
  # IndexedDB NÃO entra nesta lista: parece cache e não é. O Session Buddy
  # guarda ali as 254 abas de cada sessão salva, junto de 26 MB em Local
  # Extension Settings, e excluir a pasta inteira apagaria justamente o que se
  # queria salvar. Só o IndexedDB de site (http/https) sai; o de extensão fica.
  '.config/google-chrome/*/Service Worker'
  '.config/google-chrome/*/IndexedDB/http_*'
  '.config/google-chrome/*/IndexedDB/https_*'
  '.config/google-chrome/*/Cache'
  '.config/google-chrome/*/Code Cache'
  '.config/google-chrome/*/GPUCache'
  '.mozilla/firefox/*/cache2'
  '.mozilla/firefox/*/storage/default/*/cache'
  # (os plugins do herdr são excluídos logo abaixo, um a um, preservando config/)
  '.config/herdr/*.log'
  '.config/herdr/*.sock'
  '.config/herdr/config.toml.bak'
  '.config/herdr/session.json.pre-crash-*'
  '*/node_modules'
  '*.sock'
  # 675 MB de providers que o `terraform init` baixa de novo; o tfstate fica.
  '.local/share/terraform-state/*/.terraform'
  # O banco local do miau: 2,1 GB, grande demais para cá. Está na lista de
  # cópia do docs/backup.md; daqui vão só o config.yaml e os tokens.
  '.config/miau/data'
  # Sockets vivos do collie (hold/sock, walky/sock): o tar não arquiva socket
  # e reclama de cada um. O '*.sock' acima não pega arquivo chamado só "sock".
  '.local/state/collie/*/sock'
  # O checkpoint do format-day descreve a restauração em curso na máquina de
  # destino; a cópia da máquina antiga só atrapalhava lá (o restore-ai a pula).
  '.local/state/ezomar/format-day.done'
  # Os logs do format-day não estão no INCLUDE. A exclusão segura um
  # EZOMAR_BACKUP_ONLY que alcance a pasta: o motivo está no bloco acima.
  '.local/state/ezomar-format-day'
)

# The 10 GB SQLite database is live while the fleet runs, so copying it by
# default costs time and can capture a WAL-dependent point-in-time image. The
# auth/config beside it still travels; set this false only when those OpenCode
# conversations are worth the large final tarball and its consistency risk.
if [ "${EZOMAR_SKIP_OPENCODE_DB:-true}" = "true" ]; then
  EXCLUDE_PATTERNS+=('.local/share/opencode/opencode.db*')
  say "opencode.db* será pulado (EZOMAR_SKIP_OPENCODE_DB=false para incluir o banco vivo)."
fi

# Snapshot dos repos, só quando o manifesto vai de fato neste tarball.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
for p in "${INCLUDE[@]}"; do
  if [ "$p" = "$MANIFEST_REL" ] && [ -f "$SCRIPT_DIR/repos-manifest.sh" ]; then
    # The manifest belongs in the archive, not as new state under $HOME on the
    # disk about to be wiped. Staging preserves its relative restore path.
    bash "$SCRIPT_DIR/repos-manifest.sh" "$TMP_DIR/$MANIFEST_REL"
    break
  fi
done

# Filtra o que existe (-L pega symlink quebrado, que ainda assim vale arquivar:
# ~/.codex é um symlink para dentro de ~/.codex-profiles).
EXISTING=()
ABSENT=()
for p in "${INCLUDE[@]}"; do
  if [ "$p" = "$MANIFEST_REL" ] && [ -s "$TMP_DIR/$MANIFEST_REL" ]; then
    EXISTING+=("$p")
  elif [ -e "$HOME/$p" ] || [ -L "$HOME/$p" ]; then
    EXISTING+=("$p")
  else
    ABSENT+=("$p")
  fi
done
[ ${#EXISTING[@]} -gt 0 ] || die "nenhum dos caminhos pedidos existe em \$HOME."

# --- a sobreposição com o chezmoi ------------------------------------------------
#
# ~/.claude e ~/.claude-profiles são PARCIALMENTE gerenciados: settings.json,
# CLAUDE.md, hooks/ e as 291 skills são do chezmoi; projects/, .credentials.json
# e .claude.json não são de ninguém além deste tarball.
#
# Resolving that by hardcoding "chezmoi owns these subpaths" would create the
# exact failure this repo keeps finding: a second list, which goes stale the day
# a new skill or profile lands, and whose staleness is invisible. So ask chezmoi
# at backup time and turn every managed path under an included root into a tar
# --exclude. The tarball ends up holding precisely the complement, for every
# root, not just those two: ~/.ssh goes in whole except ~/.ssh/config.
#
# One consequence is worth naming: ~/.claude/settings.json is managed, so it
# never enters the tarball. That is the file the README warns about (Claude Code
# rewrites it with plugin state, and it does not converge between machines); a
# copy of it riding in here would land on the new machine and fight módulo 40
# for the same file.
declare -A MANAGED_SET=()
if command -v chezmoi >/dev/null 2>&1; then
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    MANAGED_SET["${m#"$HOME"/}"]=1
  # Directory ancestors are structural output, not ownership of their whole
  # subtree. In particular, excluding a managed profile directory would also
  # drop its unmanaged .credentials.json. Files and symlinks are the leaves.
  done < <(chezmoi managed --include=files,symlinks --path-style absolute 2>/dev/null || true)
fi
if [ ${#MANAGED_SET[@]} -eq 0 ]; then
  say "Aviso: chezmoi não respondeu; o tarball vai duplicar o que os dotfiles já carregam." >&2
fi

MANAGED_EXCLUDES=()
KEEP=()
for r in "${EXISTING[@]}"; do
  # Um caminho da lista que é ele próprio um arquivo gerenciado não tem por que
  # estar aqui: quem restaura ele é o chezmoi.
  if [ -n "${MANAGED_SET[$r]:-}" ] && [ ! -d "$HOME/$r" ]; then
    say "$r está no chezmoi (dotfiles); fora do tarball."
    continue
  fi
  KEEP+=("$r")
done
EXISTING=("${KEEP[@]}")

for m in "${!MANAGED_SET[@]}"; do
  root=""
  for r in "${EXISTING[@]}"; do
    case "$m" in "$r"/*) root="$r"; break ;; esac
  done
  [ -n "$root" ] || continue
  # Só o caminho gerenciado mais alto: excluir `.claude/skills` já leva os 291
  # arquivos dentro dele, e uma lista de 291 --exclude não ajuda ninguém.
  parent="${m%/*}"; skip=0
  while [ "$parent" != "$root" ] && [ "$parent" != "$m" ]; do
    if [ -n "${MANAGED_SET[$parent]:-}" ]; then skip=1; break; fi
    next="${parent%/*}"
    [ "$next" = "$parent" ] && break
    parent="$next"
  done
  [ "$skip" -eq 0 ] && MANAGED_EXCLUDES+=("$m")
done

TAR_ARGS=()
# Os plugins do herdr são 323 MB de clone regenerável (o 70 religa o collie; os
# do GitHub não voltam de propósito, ninguém os usa mais),
# menos o config/, que são 12 KB que ninguém repõe: é lá que o collie guarda o
# .env com o host do tailnet que ele serve. Excluir a pasta inteira levava isso
# junto, e só se descobriu quando o serviço não subiu na máquina nova.
#
# O tar não tem "exclua tudo menos X", então a lista é montada aqui: cada filho
# direto de plugins/ vira um --exclude, exceto config. Assim um plugin novo
# continua sendo excluído sozinho, sem ninguém precisar lembrar de listá-lo.
if [ -d "$HOME/.config/herdr/plugins" ]; then
  for entry in "$HOME"/.config/herdr/plugins/*; do
    [ -e "$entry" ] || continue
    name="$(basename -- "$entry")"
    [ "$name" = config ] && continue
    EXCLUDE_PATTERNS+=(".config/herdr/plugins/$name")
  done
fi

# O agy grava o transcript de cada conversa em brain/<id>/.system_generated/logs,
# e o '*/logs' genérico levava a pasta junto: no tarball de 12/12/2026 ficou de
# fora 1 GB, os transcripts das 427 conversas. O tar só aplica um --exclude aos
# caminhos que vêm DEPOIS dele na linha de comando, então estas pastas são
# passadas antes do '*/logs'. Só dele: as outras exclusões, as do chezmoi
# inclusive, vêm antes e continuam valendo dentro delas. Mais abaixo, dentro de
# .gemini, o '*/logs' as pula, e nada entra duas vezes.
#
# Vale para qualquer raiz que contenha as pastas: .gemini inteiro ou um
# subcaminho dele vindo do EZOMAR_BACKUP_ONLY (.gemini/antigravity-cli). Com o
# teste preso ao literal .gemini, o subcaminho perdia os transcripts calado.
AGY_LOGS_EXCLUDE='*/logs'
AGY_ROOTS=()
for r in "${EXISTING[@]}"; do
  case "$r" in .gemini|.gemini/*) AGY_ROOTS+=("$r") ;; esac
done
UNFILTERED=()
if [ ${#AGY_ROOTS[@]} -gt 0 ]; then
  for entry in "$HOME"/.gemini/antigravity-cli/brain/*/.system_generated/logs; do
    [ -d "$entry" ] || continue
    rel="${entry#"$HOME"/}"
    for r in "${AGY_ROOTS[@]}"; do
      # O break evita a pasta duas vezes quando duas raízes a contêm.
      case "$rel" in "$r"|"$r"/*) UNFILTERED+=("$rel"); break ;; esac
    done
  done
fi

LATE_ARGS=()
for x in "${EXCLUDE_PATTERNS[@]}"; do
  if [ "$x" = "$AGY_LOGS_EXCLUDE" ]; then
    LATE_ARGS+=(--exclude="$x")
  else
    TAR_ARGS+=(--exclude="$x")
  fi
done
if [ ${#MANAGED_EXCLUDES[@]} -gt 0 ]; then
  while IFS= read -r x; do TAR_ARGS+=(--exclude="$x"); done < <(printf '%s\n' "${MANAGED_EXCLUDES[@]}" | sort)
fi

say "Incluindo (${#EXISTING[@]}): ${EXISTING[*]}"
[ ${#ABSENT[@]} -gt 0 ] && say "Não existem nesta máquina: ${ABSENT[*]}"
say "Excluído por já estar no chezmoi: ${#MANAGED_EXCLUDES[@]} caminho(s)"
[ ${#UNFILTERED[@]} -gt 0 ] && say "Transcripts do agy, a salvo do '*/logs' genérico: ${#UNFILTERED[@]} conversa(s)"

# O manifesto do que entrou vai como primeiro membro, no diretório temporário,
# para não deixar rastro em $HOME. O restore lê ele com --occurrence=1 e para
# de ler o stream aí, sem descompactar dezenas de gigas para descobrir a lista.
printf '%s\n' "${EXISTING[@]}" >"$TMP_DIR/$PATHS_MEMBER"

HOME_EXISTING=()
for p in "${EXISTING[@]}"; do
  [ "$p" = "$MANIFEST_REL" ] || HOME_EXISTING+=("$p")
done
STAGED_MEMBERS=("$PATHS_MEMBER")
[ -s "$TMP_DIR/$MANIFEST_REL" ] && STAGED_MEMBERS+=("$MANIFEST_REL")

mkdir -p "$DEST_DIR"
say "Gerando $OUT ..."

# tar sai com 1 quando um arquivo muda enquanto é lido, o que é garantido aqui:
# a sessão do Claude que roda o backup está escrevendo em ~/.claude/projects.
# Sob pipefail isso abortaria e deixaria um tarball pela metade, então o status
# é lido à mão: 1 é aviso, acima disso é falha de verdade.
#
# A ordem dos argumentos importa: TAR_ARGS (as exclusões, menos o '*/logs'),
# UNFILTERED, LATE_ARGS (o '*/logs') e só então HOME_EXISTING.
set +e
tar --ignore-failed-read -cf - \
  -C "$TMP_DIR" "${STAGED_MEMBERS[@]}" \
  -C "$HOME" "${TAR_ARGS[@]}" "${UNFILTERED[@]}" "${LATE_ARGS[@]}" "${HOME_EXISTING[@]}" \
  | zstd -T0 -8 -q -o "$OUT"
STATUS=("${PIPESTATUS[@]}")
set -e

[ "${STATUS[1]}" -eq 0 ] || die "zstd falhou (status ${STATUS[1]}); $OUT está incompleto."
case "${STATUS[0]}" in
  0) ;;
  1) say "Aviso: arquivos mudaram durante a leitura (esperado com sessões abertas)." ;;
  *) die "tar falhou (status ${STATUS[0]}); $OUT está incompleto." ;;
esac

# O checksum guarda o nome curto, senão `sha256sum -c` só funciona a partir do
# diretório em que o backup foi gerado.
BASE="$(basename "$OUT")"
(cd "$DEST_DIR" && sha256sum "$BASE" >"$BASE.sha256")

say "OK: $OUT ($(du -h "$OUT" | cut -f1))"
say "Checksum: $OUT.sha256"
say "Copiar para fora da máquina antes de formatar, por exemplo:"
say "  rsync -P $OUT $OUT.sha256 <host>:~/"
