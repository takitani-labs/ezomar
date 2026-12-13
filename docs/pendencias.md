# Pendências

Trabalho aberto na sessão longa de outubro e novembro de 2026, que foi encerrada
porque redesenhar a conversa inteira a cada redimensionamento de janela já
levava uns 30 segundos. Cada item diz onde parou e o que falta.

## Omarchy by Exato (`exato/`)

O perfil de estação de trabalho da Exato (`exato/`, `install/lib/exato.sh`,
`install/lib/luks-trim.sh`, `tests/exato-*.sh`) entrou na master em 30/11.

As quatro falhas do sudoers que a revisão de outubro achou foram corrigidas em
29/11, com o triad (Codex executou, Codex e Claude revisaram): rollback por
trap em INT, TERM, HUP e saída inesperada; admin conferido com
`sudo -l -U <admin> <comando>` para `true`, `bash` e `visudo`; recusa de
`rootpw`, `targetpw` e `runaspw`, lidos pelo `cvtsudoers`; e recusa de
`@include` do arquivo movido, de `@includedir` fora do `sudoers.d` e de
caminhos com escape. A segunda revisão deixou dois pontos menores na checagem
de reforço que lê a saída do `sudo -l` do admin: uma string de `Defaults` com
", rootpw," dentro gera recusa desnecessária, e `Defaults>root, nobody runaspw`
passa por ela (a varredura dos arquivos, que roda antes, pega esse caso).

Falta rodar `exato/vm-test.sh` na VM de ensaio. O disco da VM está guardado em
`vm/storage`, que fica fora do git e do backup.

Falta também ensaiar o TRIM do perfil no Omarchy 4.6.1. Essa versão não tem
`/etc/default/limine`, e o `exato/modules/40-trim.sh` lê só esse arquivo. O
módulo pessoal 77 ganhou em dezembro o caminho pelo `/proc/cmdline`; o da Exato
não.

Sobrou um desencontro no módulo 77, onde o arquivo do limine existe: com um
terceiro campo já presente no `cryptdevice` (`:root:no-read-workqueue`), a
biblioteca `install/lib/luks-trim.sh` deixa o arquivo como está, e o módulo
imprime "Boot: allow-discards no cryptdevice=" mesmo assim. O conserto é a
biblioteca acrescentar `,allow-discards` à lista que já existe, ou o 77
comparar o arquivo antes e depois.

A especificação do triad estava no scratchpad da sessão e se perdeu num reboot.
O `exato/README.md` descreve o que foi feito.

Ainda sem resposta para o login com Entra ID (Himmelblau): a Exato usa Intune? O
Conditional Access se aplica? Quem é admin do Entra?

O tenant do Teramind e o `.deb` do agente nunca entram no repositório, que é
público.

## Desvios entre a máquina e o chezmoi

Em novembro o `~/.gitconfig` e o `~/.config/mise/config.toml` em uso tinham
perdido entradas em relação ao chezmoi, e a ideia era restaurar a partir dele.
Aconteceu o contrário: o commit `5ad71c6` dos dotfiles ("Capture the live
machine before the format", 12/12) gravou a máquina por cima do chezmoi e tirou
do `config.toml` do mise claude, codex, crush, gemini, gh, node, o grok e o
playwright via npm e o opencode.

O `gh` fez falta no format (o `.gitconfig` usa o shim dele como credential
helper) e voltou: `gh = "latest"` está no arquivo em uso e na fonte do chezmoi,
ainda sem commit. O `~/.gitconfig` em uso está igual ao do chezmoi. As outras
ferramentas ficam para decidir. Se codex ou grok voltarem ao mise, rever o
comentário de ordem do `59-mise-tools.sh`, que hoje diz que nada ali depende do
58.

O `~/.npmrc` não está no chezmoi e voltou do backup com `ignore-scripts=true`.
Por isso o 58 se comporta de dois jeitos: antes do restore o npm 12 bloqueia os
install scripts e avisa; depois, pula calado. Se a intenção é manter, versionar
o arquivo nos dotfiles.

## Gaze (desbloqueio pelo rosto)

O patch local do plugin de bloqueio acabou no format de dezembro. Em 13/12 a
máquina está com o `gaze-bin` 0.6.2, e
`~/.config/omarchy/plugins/com.gundulabs.gaze.lock` é o link que o pacote cria,
para `/usr/share/gaze/omarchy`. O restore tinha trazido a pasta do plugin antigo
para esse caminho; o módulo 51 agora detecta isso, move a pasta para
`...gaze.lock.antigo-<data>` e roda `gaze-omarchy enable`.

Duas coisas continuam abertas. O cadastro de rosto mora em `/var/lib/gaze`, com
dono root, e não entra em backup nenhum (`docs/backup.md` lista os caminhos de
root). E o `backup-ai.sh` ainda leva `~/.local/bin/gaze-omarchy-local`, a
variante local da época do patch; falta decidir se ela sai da lista.

Se der problema no bloqueio, `~/.config/omarchy/shell.json.sem-gaze` volta o
bloqueio de fábrica, só com senha.

O 1Password com o rosto (pelo polkit) funcionou em 07/11. Em 09/11 o 1Password
não pedia autenticação do sistema; falta testar com o log ligado.

## herdr

O `~/.local/bin/herdr` é, desde 28/11, a 0.9.5 com o patch local
`background_tab_resize` (commit `446a50b7`, branch `lazy-background-resize` em
`~/work/repos/references/herdr`). A 0.9.5 original está guardada em
`~/.local/bin/herdr-0.9.5-upstream`. O modo está ligado com
`background_tab_resize = "on_show"` em `[advanced]` no
`~/.config/herdr/config.toml`, e o servidor foi reiniciado com
`systemctl --user restart herdr` em 28/11; depois disso o resize ficou
instantâneo. Não usar `herdr server live-handoff` aqui: o servidor roda como
unit do systemd (`Type=simple`), e o handoff encerra o processo principal
depois de passar tudo para um filho; pela leitura da unit, o systemd
derrubaria o filho e os panes junto. Um
`herdr update` para a próxima versão sobrescreve o patch: refazer o rebase e o
build antes. A cópia em `~/.local/bin` foi feita para o `herdr update`
funcionar sem sudo. Ela tem prioridade sobre o `/usr/bin/herdr` do pacote do
Omarchy. Quando o pacote alcançar ou passar dessa versão, voltar a usá-lo com
`ln -sf /usr/bin/herdr ~/.local/bin/herdr`.

A lentidão no resize não vem do tamanho de uma sessão. Medido em 28/11 com 177
panes abertos (105 com claude, 102 deles parados): o herdr entrega o resize de
um pane isolado em 3 a 10 ms, e um claude novo redesenha em 150 a 280 ms. Mas
quando a janela muda de tamanho, o herdr redimensiona todos os panes, inclusive
os de abas escondidas, e todos os agentes redesenham juntos. Num resize de
200 px, um pane de outra aba só recebeu o SIGWINCH 2,4 s depois, os claude
gastaram 38 s de CPU somados em 4 s, e o servidor do herdr gastou 5,7 s de CPU
(o normal é uns 0,9 s). O herdr 0.9.5 não tem opção para adiar o resize de abas
escondidas; o patch acima acrescenta essa opção. Limites conhecidos do patch: a
aba escondida fica com a largura antiga até ser mostrada (leituras de pane pela
API refletem isso), e o client continua sem debounce. O issue para o upstream
está redigido, mas não foi aberto: o CONTRIBUTING do herdr fecha PRs de contas
fora da lista de aprovados.

## kage (aposentado)

Nada usa mais o kage: o ditado e o Ollama rodam na RX 7600 do takidesk. Falta
tirar a entrada `Host kage` do `~/.ssh/config` e marcar a máquina como
aposentada no inventário do repositório home-infra.

## Skills do Claude

Os skills do Matt Pocock saíram. Candidatos a sair também:

- `synced`: pasta vazia em `~/.claude/skills`.
- `implement-with-triad`: foi feito para os tickets do fluxo do Matt.
- `frontend-design`, `impeccable` e `taste` fazem coisas parecidas.
- `writing-rules`: só serve com o hookify.

## Miudezas

- home-infra: a pasta `.playwright-mcp/` sobrou de uma sessão antiga; apagar ou
  pôr no `.gitignore`.
- ezdora: `ep.html` e `page.html` estão soltos na raiz, sem commit.
- Teclado 8BitDo: guardado. O perfil `takidesk` ficou gravado nele, com o botão
  grande como F9. Segurar os três botões redondos juntos zera tudo.
- O job de dedup do Tatuazul (`dedup-ml-delta`) fica com o agente do Tatuazul.
  Aqui ele só ganhou peso mínimo de CPU e disco, num drop-in em
  `~/.config/systemd/user/dedup-ml-delta.service.d/`.

## Format: o que ainda não volta sozinho

O primeiro format de verdade foi em 12/12/2026. O que falhou e onde cada coisa
foi corrigida está em `~/backups/format-day-notas.md`, fora do repositório. O
que ficou aberto depois das correções:

- Nenhum módulo instala o Claude Code. A imagem do Omarchy 4.6.1 não o traz: é
  instalação sob demanda (`omarchy install ai cli claude`, pacote `claude-code`
  do repositório do Omarchy), e no format de 12/12 ele entrou à mão. Sem ele o
  `40-claude-plugins.sh` diz "claude não encontrado (o Omarchy normalmente
  traz)", sai com 0 e não entra na lista de falhas, e a etapa `login-agents` do
  `format-day.sh` pede para rodar um `claude` que não existe. O conserto é pôr
  o `claude-code` no `00-packages.sh` ou fazer o 40 falhar sem o `claude`.
- `/mnt/zeus-backup` não é criado por nenhuma etapa do `format-day.sh`. O
  módulo 91 liga o timer assim mesmo, a `release-backups` e o `90-verify.sh`
  avisam, e o `setup-zeus-cifs.sh` continua manual (`docs/backup.md`).
- O `format-day.sh` não roda o `restore-repos` de novo depois do `restore-wip`.
  As entradas que o resumo lista como "Adiados" (dentro de um repo sem remote)
  pedem essa segunda passada à mão.
- Com `EZOMAR_ALLOW_REPO_FAILURES=true` e entradas em "CHECKOUT INCOMPLETO", o
  roteiro segue para o `restore-wip` com repos sem os arquivos no disco.
- A etapa `restore-wip` aceita qualquer status de saída quando
  `EZOMAR_ALLOW_WIP_PARTIALS=true`, inclusive o de um `restore-wip` morto por
  sinal. A `restore-repos` já separa interrupção de falha; esta não.
- A confirmação `REFAZER` não fica gravada: um replay confirmado que morra
  antes de concluir a primeira etapa pergunta de novo.
- `GIT_TERMINAL_PROMPT=0` no install-rest não segura um askpass gráfico. Com
  `GIT_ASKPASS` ou `SSH_ASKPASS` na sessão, o git ainda pode abrir uma janela.
- O script pessoal do 50 que clona o ezdora (`10-cli-proxy-api.sh`, nos
  dotfiles) esconde o erro do git e sai com 1. No format-day ele falha na
  primeira passada, até o chaveiro voltar. Adiar sem login do `gh`, como o 72
  faz, tiraria essa falha esperada.
- `backup/rebind.sh`, `rebind-conversations.sh`, `rebind-zoxide.sh` e
  `preformat.sh` ainda filtram os caminhos com `--worktrees`, que o
  `repos-manifest.sh` deixou de pular.
- Um repo clonado dentro de outro faz o `restore-wip` acusar "conflito(s) de
  tipo/conteúdo em não rastreados" no de fora, porque o arquivo de não
  rastreados do de fora inclui o de dentro, que o `restore-repos` já clonou.
- O `restore-wip` só pendura um worktree no dono se o dono já estiver no disco.
  No fluxo normal o `restore-repos` garante isso; sem ele, um worktree limpo de
  fora das raízes volta como clone independente.
- O `~/.codex.bak-ezomar-<data>` que o módulo 64 deixa não tem `.nobackup`, e o
  borg o leva inteiro, com o `auth.json`.
- O config do borgmatic não exclui `~/.local/state/ezomar-format-day`: os logs
  do format-day vão para os dois repositórios (encriptados).
- O `90-verify.sh` morre no meio, sem imprimir o resto, num home sem
  `~/.claude/skills`.
- O `vm-test.sh` não cobre os casos novos do 64 (mescla, symlink de destino,
  retomada de cópia cortada).
- A unit `ezomar-tmp-guard.timer` ainda se descreve como verificação do `/tmp`
  de dez em dez minutos; o serviço já fala do disco e dos worktrees.

Duas lacunas da auditoria de dezembro ficaram para depois.

A chave local do CLIProxyAPI (bug 8 da auditoria). Numa instalação sem
restore-ai, o 60 gera uma chave aleatória nova em `~/.cli-proxy-api/config.yaml`,
e os perfis do codex e do gemini que voltam pelo chezmoi continuam com a antiga:
dá 401. O 62-cliproxyapi-exato ainda reescreve o `codex-exato/settings.json`, que
é do chezmoi, e cria desvio. O caminho é o 60 e o 62 reaproveitarem a chave que
os perfis do chezmoi já carregam, em vez de sortear outra. Com o restore-ai o
`config.yaml` antigo volta e o problema não aparece.

Ferramentas pequenas que nenhum módulo reinstala: `js-beautify` (npm global) e
o `tpff`, que é um `npm link` para `~/work/repos/takitani-labs/tpff/packages/cli`.
Depois do format, reinstalar à mão ou levar para o mise. O
`session-manager-plugin` e o `crane`, binários soltos em `~/.local/bin`, saíram
desta lista: desde 13/12 viajam no tarball do `backup-ai.sh`, uma linha por
binário.

O estado em caminhos de root (`/var/lib/gaze`, `/var/lib/bluetooth`,
`/var/lib/docker/volumes`, `/etc/NetworkManager/system-connections`) não entra
em backup nenhum, e o ezomar não tem script para copiá-lo, de propósito. A
tabela com o que custa refazer cada um está em `docs/backup.md`.

## Restos da revisão do format de 12/12/2026

Achados menores que ficaram abertos depois de quatro rodadas de revisão. Nenhum
perde dado nem trava o dia do format.

- `restore-wip.sh`: arquivo com edição sem `git add` que sumiu de um worktree
  vivo volta do index e o patch sai como conflito. Falta aplicar o patch só
  nesse arquivo (`git apply --include`).
- `restore-wip.sh`: a contagem de rastreados sumidos só roda para entrada
  aplicada no caminho de origem. Worktree dentro das raízes que perdeu o `.git`
  e foi religado com `git worktree repair` sai como completo sem os arquivos.
- `64-codex-profiles.sh`: se o perfil tem uma pasta chamada `<banco>-wal`,
  `-shm` ou `-journal` e o banco falta, o módulo para no `rm` a cada execução.
- `restore-ai.sh`: tarball antigo gravado com uma raiz dentro de outra
  (`.gemini .gemini/antigravity-cli`) continua recusado.
- `format-day.sh`: uma repetição morta por sinal dentro de `start-herdr` recebe
  a pergunta `REFAZER` mais uma vez.
- `tests/backup-recovery.sh` não cobre a marca de checkout pendente, o registro
  com index preparado nem a volta de rastreados sumidos. Os roteiros usados na
  revisão ficaram no scratchpad da sessão e não foram trazidos para o repo.
- `56-herdr.sh` troca `~/.local/bin/herdr` por um link para o pacote mesmo
  quando ali está um binário compilado à mão (o patch `background_tab_resize`).
  Falta o módulo deixar binário próprio no lugar e o README dizer como compilar.
