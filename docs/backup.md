# Backup do home

Dois repositórios borg, o mesmo conteúdo nos dois:

| Destino | Caminho | Para quê |
|---|---|---|
| Hetzner storage box | `ssh://u548875@u548875.your-storagebox.de:23/./backups/takidesk-home` | offsite |
| NAS ZEUS | `/mnt/zeus-backup/backups/borg/takidesk-home` | restauração rápida |

O Hetzner roda **borg do lado servidor** (a box lista `borg` entre os backends
suportados no `help` do shell dela), então só os chunks novos atravessam a rede.

Rodam por `ezomar-borgmatic.timer`, todo dia às 3h com uma hora de folga
aleatória, `Persistent=true` para o dia em que a máquina passou a noite
desligada.

## A senha

A passphrase vem de duas fontes, nesta ordem: o **chaveiro do sistema**, que está
destrancado desde o login, e o **1Password** (vault Private, item **Borg
takidesk-home**), que é a cópia durável.

A ordem é o ponto. Antes só existia o 1Password, e isso amarrava um backup
noturno a um login interativo: na noite de 11/09 a sessão tinha vencido três dias
antes e o backup não rodou (`You are not currently signed in`). Backup que
depende de alguém ter digitado uma senha naquele dia não é automático.

O chaveiro não substitui o 1Password, fica na frente dele. Cofre não sobrevive a
formatação nem viaja entre máquinas, e foi assim que as senhas do hachi se
perderam. Por isso, quando a passphrase vem do 1Password, ela é semeada no
chaveiro na mesma hora: a primeira execução depois de um format conserta o resto
sozinha.

O export da chave repokey está no item **Borg takidesk-home key export**, para o
caso de o blob dentro do repositório corromper. Ele sozinho não abre nada: só
serve junto com a passphrase.

Perder a passphrase é perder os dois backups. O borg não tem recuperação.

## O mount do ZEUS precisa de root uma vez

O `ezomar-borgmatic.timer` não espera o `/mnt/zeus-backup`. O módulo 91 liga o
timer com ou sem o mount, porque o Hetzner não depende do NAS. Sem o mount, o
Hetzner grava normalmente e o repositório do ZEUS falha toda noite, com aviso
na tela (veja "Quando falha"), até o comando abaixo rodar. O módulo termina
com um aviso no stderr e esse mesmo comando. Deixar o timer desligado à espera
do mount seria pior: nenhum backup, e nada na tela.

Numa máquina nova ou recém-formatada, o que sobra para fazer à mão é:

1. Montar o `/mnt/zeus-backup` (o comando abaixo, com root).
2. Criar o repositório, só se ele ainda não existir no NAS. Depois de um format
   ele já está lá: pule este passo.

Não precisa rodar o módulo 91 de novo. O timer já está ligado, e o backup
seguinte passa a gravar no ZEUS.

No format-day o caminho é este. O módulo 91 roda na etapa `install-rest`, e
num disco recém-formatado o mount ainda não existe ali: nenhuma etapa cria o
`/mnt/zeus-backup`, e a senha do NAS está no chaveiro, que só volta na etapa
`restore-ai` e só abre depois de entrar de novo na sessão. O módulo liga o
timer e avisa do mount. O tarball do `backup-ai.sh` também traz o timer
habilitado, em `~/.config/systemd/user`. Enquanto a restauração corre, o
serviço fica travado (a seção seguinte). Da etapa `release-backups` em diante o
Hetzner roda toda noite e o ZEUS falha com aviso, até alguém rodar o comando
abaixo à mão, com o chaveiro já aberto.

O módulo 89 e a etapa `zeus-mount` do format-day não fazem o passo 1. Eles
montam os cinco shares em `/mnt/zeus/<share>`, com outro arquivo de credencial
(`/etc/samba/credentials/zeus-shares`). O `/mnt/zeus-backup` é um ponto de
montagem separado, e só o script abaixo o cria.

O mount gvfs de `~/mnt/zeus` não serve para repositório borg: é FUSE sobre SMB,
lento para muitos arquivos pequenos, e o lock do borg em filesystem de rede via
FUSE não é confiável. O repositório fica sobre um mount cifs de kernel.

```bash
secret-tool lookup server 192.168.1.3 protocol smb user admin service zeus-mount \
  | sudo bash install/templates/borg-backup/setup-zeus-cifs.sh
```

A senha vai por stdin de propósito: não passa por argumento (que aparece na
lista de processos) nem por arquivo escrito antes. O script grava
`/etc/samba/credentials/zeus` com 0600 e põe a linha no `/etc/fstab` com
`nofail` e `x-systemd.automount`, para o NAS desligado não segurar o boot.

Criar o repositório, uma vez na vida do NAS e não a cada máquina:

```bash
BORG_PASSPHRASE="$(borg-passphrase)" \
  borg init --encryption=repokey-blake2 /mnt/zeus-backup/backups/borg/takidesk-home
```

## Durante um format, os backups ficam travados

O primeiro format de verdade foi em 12/12/2026. Em 13/12, com a restauração
ainda pela metade, o `ezomar-borgmatic.timer` restaurado disparou às 07:38,
quando a máquina voltou da suspensão. O serviço criou no Hetzner um arquivo às
09:20 e outro às 10:58, os dois de um home restaurado pela metade, e só parou à
mão, por volta das 12:30. O journal registra um prune depois de cada arquivo,
às 10:20 e às 12:24, e cada prune tirou um arquivo do repositório. O
repositório do ZEUS não aparece no journal: a execução foi interrompida ainda
no Hetzner. O arquivo das 10:58 foi apagado do Hetzner depois, a pedido do
Andre, e o das 09:20 já não aparecia na lista.

O `backup/format-day.sh` agora trava, antes de restaurar, os dois serviços de
backup que voltam do tarball com o timer ligado: `ezomar-borgmatic.service` e
`mail-backup.service`. A trava é um drop-in por serviço, em
`~/.config/systemd/user.control/<serviço>.d/ezomar-format-day-hold.conf`, com
uma condição falsa. Não é máscara: os timers seguem com a vida normal, os
módulos 73 e 91 conseguem ligá-los no meio da restauração, e só o disparo é
pulado.

A etapa `release-backups` apaga os drop-ins logo depois de o herdr subir
(`start-herdr`), quando o home já está inteiro. Ela vem antes da `zeus-mount`
de propósito: a `zeus-mount` costuma parar na primeira passada, à espera da
senha do NAS, e com a trava depois dela os backups ficariam pulados sem aviso
numa máquina que já parece restaurada.

Um disparo pulado não é reposto, então depois do format vale rodar o backup à
mão uma vez. Se o format-day parar antes da `release-backups`, a trava
continua lá. Ele avisa isso ao sair, e o conserto à mão é apagar os dois
arquivos e rodar `systemctl --user daemon-reload`.

O módulo 91 convive com as duas formas. Com a trava do format-day ele liga o
timer normalmente. Com o timer mascarado (`systemctl --user mask`), ele não
copia a unit por cima da máscara, avisa que nenhum backup diário está rodando e
termina sem erro.

## O que fica de fora

Medido em 2026-09-09, depois da limpeza dos worktrees do mantis (265 para 5, que
sozinha tirou 241 GB do home): **90,1 GB e 840.881 arquivos entram**, 137 GB ficam
de fora.

Ficam de fora os `.venv`, `node_modules`, `__pycache__`, os caches de linguagem
(`.rustup`, `.cargo/registry`, `.nuget/packages`, `.npm`, `go/pkg`), o `~/.cache`
e a lixeira. Os `target/` do cargo saem por `exclude_caches`, porque o próprio
cargo escreve `CACHEDIR.TAG` lá dentro: são 55 GB, a maior linha da lista.

Saída de build do .NET sai por `**/bin/Debug`, `**/bin/Release`, `**/obj/Debug` e
`**/obj/Release`. É o segmento `Debug`/`Release` que torna isso seguro: exclui
sem tocar num `bin/` qualquer que guarde script de verdade.

`~/.local/share/mise` e `~/.local/share/NuGet` saem porque são runtime e pacote
baixado (7,4 GB). O `~/.local/share/opencode` FICA: os 9,8 GB de `opencode.db`
são o histórico das sessões, o equivalente ao que `.claude-profiles` guarda.

`work/repos/references` sai inteiro. São clones de repositório dos outros, e na
medição 38 dos 42 estavam idênticos ao remoto: o que se perde é um `git clone`,
e o que se ganha são 20 GB e 206 mil arquivos em toda execução. **O que essa
exclusão não cobre é alteração local.** Na hora de excluir, quatro tinham
trabalho só ali (`react-doctor`, `ServiceStack` e `tweakcc` sujos, `omarchy` com
um commit não enviado). Trabalho local em `references` só sobrevive se for
commitado e enviado.

`~/mnt` fica de fora porque é onde moram os mounts: sem essa linha o backup
tentaria engolir os 27 TB do NAS e o espelho do kage, passando por si mesmo no
caminho. `one_file_system: true` é a segunda barreira para a mesma coisa.

`dist`, `build` e os `bin/` genéricos **não** estão excluídos, de propósito: esses
nomes, sozinhos, aparecem em repositório onde guardam conteúdo real, e o dia da
restauração é o pior lugar para descobrir a exclusão errada. Só a saída do .NET
sai, e sai pelo caminho `Debug`/`Release`, não pelo nome da pasta.

`~/backups` fica de fora porque é onde moram os tarballs do ezomar. O
`ezomar-ai-*.tar.zst` não é encriptado e não deve sair da máquina por este
caminho, e as sobras de uma restauração também vão parar lá.

Para não gravar um diretório específico, largue um arquivo `.nobackup` dentro
dele.

## No próximo format: o que o tarball do backup-ai não leva

Depois do format de 12/12/2026, uma auditoria comparou o home velho com o
restaurado (`~/backups/auditoria-home-so-no-velho.tsv`): 161 GB em 222 grupos
só existiam no disco velho. Os grupos que pesam tiveram um de três destinos.
Sobram cerca de 100 grupos pequenos, uns 20 MB somados, que não entraram em
lugar nenhum: eles são a última linha da segunda tabela.

O que é pequeno e ninguém repõe entrou na lista `INCLUDE` do
`backup/backup-ai.sh`, que é a fonte de verdade: credenciais de nuvem
(`.config/gcloud`, `.azure`, `.gsutil`), segredos e certificados do .NET
(`.microsoft`, `.aspnet`, a loja x509 em `.dotnet`), `.pki`, `.psql_history`,
`.config/voxtype`, o estado do hachi e do collie, os binários postos à mão em
`~/.local/bin`, entre outros, e os transcripts do agy, que o `*/logs` genérico
excluía sem querer. O resto está nas duas tabelas abaixo. Os tamanhos são de
13/12/2026.

### Copiar do borg ou do disco velho

Grande demais para um tarball que viaja por ssh. A coluna do borg diz se o
`borgmatic extract` resolve ou se a única cópia é o disco velho, montado
somente leitura.

| Caminho em `~` | Tamanho | O que é | Está no borg? |
|---|---|---|---|
| `.local/share/mantis-lanes` | 100 GB | lanes de scraping do mantis; 97 GB são o banco do opencode de cada lane, que o config do borg trata como descartável | só os 3 GB restantes (alvos, logs); os `*/*/opencode` só no disco velho |
| `.local/share/dd-models` | 4,7 GB | cache dos modelos de ML da dd-intelligence, endereçado por sha256; sem a cópia, o `ddmodels-fetch` baixa do S3 | sim |
| `.grok/sessions` | 4,2 GB | transcrições do grok, fora do tarball de propósito | sim |
| `.config/miau/data` | 2,1 GB | banco local do miau (`miau.db`); o config e os tokens vão no tarball | sim |
| `.local/share/opencode/opencode.db` | 1,8 GB | histórico do opencode; só entra no tarball com `EZOMAR_SKIP_OPENCODE_DB=false` | sim |
| `.gemini/antigravity-cli/brain/*/.system_generated/tasks` | 0,9 GB | saída das tarefas do agy (`*.log`); conversas e transcripts vão no tarball | sim |
| `.config/chromium`, `.config/microsoft-edge` | 0,9 GB | perfis dos navegadores secundários | sim |
| `.local/state/tropa`, `.local/state/triad` | 137 MB | specs, reviews e resultados das execuções; só importam com execução aberta | sim |
| `.config/Grok Bot`, `.grokbot` | 52 MB | perfil do app do Grok e a credencial local do daemon dele | sim |
| `.prefect`, `.config/qBittorrent`, `.local/share/qBittorrent`, `.config/libreoffice`, `.config/xournalpp`, `.config/localsend-cli`, `.config/caddy`, `.copilot`, `.pi`, `.hermes`, `.cursor`, `.local/share/applications` | 30 MB | preferências e estado pequeno de aplicativo; copie o que fizer falta | sim |

As pastas comuns (`Documents`, `Pictures`, `Projects`, `datasets`, `models`,
`mail-backup`, `.ollama`, `Games`, `Downloads`) e a `~/work` não aparecem na
auditoria porque já tinham sido copiadas antes dela. Continuam sendo cópia à
mão, e `Games` e `Downloads` não estão no borg.

### Deixar refazer

Cache e instalação que um comando ou um módulo recria. Ficam fora do tarball de
propósito, e copiar do disco velho só economiza download.

| Caminho em `~` | Tamanho | Quem refaz |
|---|---|---|
| `.nuget`, `.local/share/NuGet` | 28,7 GB | `dotnet restore` |
| `.npm`, `.npm-global`, `.bun`, `.local/share/pnpm`, `.local/share/aube` | 5,0 GB | npm e bun; os CLIs globais voltam pelo módulo 58 |
| `.cargo`, `.rustup` | 3,5 GB | módulo 54 e o primeiro `cargo build` |
| `.config/google-chrome` (`Service Worker`, `IndexedDB/http*`, caches), `.mozilla/firefox/*/storage/default/*/cache` | 3,4 GB | o navegador; o resto de cada perfil vai no tarball |
| `.local/share/voxtype`, `.local/share/ollama-app` | 1,3 GB | módulos 49 e 53 baixam modelo e binário |
| `.vscode`, `.config/Code`, `.config/obsidian` | 1,7 GB | extensões e cache do VS Code (o `settings.json` tem 1 KB) e o pacote que o Obsidian baixa |
| `.dotnet-sdk`, `.local/share/dotnet`, `.templateengine`, `.local/share/uv`, `.venvs`, `.local/share/google-cloud-sdk`, `.local/share/nvim`, `.duckdb`, `.local/share/nsz` | 1,5 GB | mise, módulo 59, o gerenciador de plugins do nvim, `INSTALL` do duckdb, clone e venv do nsz |
| `.local/share/opencode/snapshot`, `.local/share/terraform-state/*/.terraform` | 2,0 GB | o opencode e o `terraform init` |
| `.claude/plugins`, `.claude-profiles/*/plugins`, `.grok/{bin,bundled,vendor,marketplace-cache}`, `.kimi-code/bin`, `.opencode`, `.config/opencode/node_modules`, `.local/share/gogcli`, `.impeccable/bin` | 1,0 GB | módulos 40 e 58 e o próprio CLI na primeira execução |
| `.local/bin/muse-bin-*`, `.local/bin/uv`, `.local/bin/uvx`, `.local/bin/gog.v0.41.0.bak`, `.local/bin/herdr-0.9.5-upstream` | 0,6 GB | o launcher do muse e o mise; o `.bak` é cópia antiga e o herdr upstream é um release que se baixa de novo |
| `.config/gcloud/logs`, `.azure/logs`, logs e `shell-snapshots` dos CLIs de agente | 0,2 GB | ninguém: são logs |
| `.local/state/omarchy`, `.local/share/omarchy`, `.config/hypr`, `.config/omarchy`, `.local/share/chezmoi` | 0,4 GB | o Omarchy e o chezmoi (módulo 30) |
| `.config/Claude`, `.config/1Password`, `.config/Signal`, `.config/filezilla`, `.config/meeting-rig`, `.jd`, `.local/state/flea` | 0,6 GB | ninguém: aplicativos que não voltam de propósito |
| `.ezomar-pre-restore`, `*.bak*`, `deploy-*.log`, `.mantis_probe`, `.op-session-token`, `.bw_session_personal` | 0,2 GB | ninguém: sobras e tokens de sessão que nascem mortos |
| O resto da auditoria: cerca de 100 grupos, nenhum acima de 10 MB (`.local/state/Omarchy`, `.config/google-chrome-for-testing`, `.agents`, `.local/share/opentui`, `.config/borg`, `.config/tailscale`, `.config/cursor`, `.local/share/crush`, `.local/state/herdr-core`, `.local/state/tpff` e afins) | 20 MB | ninguém: estado de aplicativo, telemetria e cache. A revisão de 13/12/2026 conferiu uns 30 deles por nome e tamanho e não achou nada para copiar |

Um binário novo instalado à mão em `~/.local/bin` não viaja sozinho: precisa
ganhar uma linha no `INCLUDE`. A pasta inteira fica de fora porque o resto dela
é dos módulos, e a cópia velha restaurada com `--force` cairia por cima da
nova.

Duas coisas ficam fora do tarball por desenho, e não por tamanho. O
`~/.local/state/ezomar/format-day.done` é o checkpoint do format-day e só vale
na máquina em que foi escrito. O `~/.local/state/ezomar-format-day` guarda os
logs do format-day, que podem trazer URL de login e resposta digitada com eco,
e o tarball viaja em claro.

## Estado em caminhos de root, fora de qualquer backup

O borg grava `/home/opik` e o tarball do `backup-ai.sh` só enxerga o `$HOME`.
O que mora em caminho de sistema, com dono root, não está em backup nenhum.
Depois do format de 12/12/2026, em 13/12, a restauração achou quatro casos:

| Caminho | O que é | O que custa refazer |
|---|---|---|
| `/var/lib/gaze` | cadastro de rosto do Gaze | cadastrar o rosto de novo na frente da câmera (`gaze add-face "$USER"`). Copiar a pasta inteira do disco velho funcionou: mesma placa, mesmo TPM, gaze 0.6.0 para 0.6.2 |
| `/var/lib/bluetooth/<adaptador>/<dispositivo>` | pareamentos Bluetooth | parear cada aparelho de novo, um por um. A pasta leva o endereço do adaptador no nome, então a cópia só serve com o mesmo adaptador |
| `/var/lib/docker/volumes` | volumes do Docker, cerca de 85 GB | depende do volume. Imagem se baixa de novo; o dado de um volume (um banco de desenvolvimento, por exemplo) só volta se o projeto souber recriá-lo. É o caso a conferir volume por volume |
| `/etc/NetworkManager/system-connections` | redes salvas (Wi-Fi com senha, VPN, bridge) | digitar cada senha de novo e refazer à mão cada conexão configurada |

Copiar qualquer um deles pede `sudo` e o disco velho montado. Depois que o
disco velho for apagado, só resta refazer, e para os volumes do Docker pode
não haver como. Por isso a decisão sobre estes quatro caminhos vem antes de
apagar o disco velho. O ezomar não tem script para essa cópia, de propósito: é
escrita de root em `/var/lib` e `/etc`, feita à mão e conferida caso a caso.

## Uso

```bash
systemctl --user start ezomar-borgmatic.service   # roda agora
journalctl --user -u ezomar-borgmatic -f          # acompanha
borgmatic list                                    # arquivos existentes
borgmatic info                                    # tamanho, dedup
borgmatic --repository zeus create                # só um dos destinos
```

Restaurar um arquivo:

```bash
borgmatic list --archive latest --find 'nome-do-arquivo'
borgmatic extract --archive latest --path home/opik/caminho/do/arquivo
```

## Quando falha

`OnFailure` dispara `ezomar-borgmatic-failure@`, que manda uma notificação de
tela com as últimas linhas de erro do journal e o comando para ver o resto.
Backup que falha em silêncio é pior que backup nenhum: o silêncio se parece com
sucesso, noite após noite, até o dia da restauração.

As falhas prováveis, e o que a notificação vai dizer:

| Sintoma no aviso | Causa | Conserto |
|---|---|---|
| passphrase / `op` | chaveiro vazio E sessão do 1Password vencida | rodar `ops` uma vez; ela semeia o chaveiro |
| repositório do ZEUS recusado | NAS desligado ou fora da rede | ligar; o mount é automount |
| repositório do ZEUS recusado, toda noite desde um format | `/mnt/zeus-backup` ainda sem o setup | rodar o `setup-zeus-cifs.sh` (seção do mount do ZEUS) |
| Hetzner inacessível | rede ou a box fora | tentar de novo na noite seguinte |

A unidade fica em `failed` até a próxima execução dar certo, e isso é de
propósito: `systemctl --user status ezomar-borgmatic` responde "o último backup
deu certo?" sem precisar caçar log.

Para conferir sem esperar aviso nenhum, `borgmatic list` mostra a data do
arquivo mais recente em cada repositório.

Retenção: 7 diários, 4 semanais, 6 mensais. Verificação do repositório de duas
em duas semanas, dos arquivos de quatro em quatro.
