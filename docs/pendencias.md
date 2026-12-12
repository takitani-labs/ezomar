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

A especificação do triad estava no scratchpad da sessão e se perdeu num reboot.
O `exato/README.md` descreve o que foi feito.

Ainda sem resposta para o login com Entra ID (Himmelblau): a Exato usa Intune? O
Conditional Access se aplica? Quem é admin do Entra?

O tenant do Teramind e o `.deb` do agente nunca entram no repositório, que é
público.

## Desvios entre a máquina e o chezmoi

O `~/.gitconfig` e o `~/.config/mise/config.toml` em uso perderam entradas em
relação ao chezmoi. O primeiro perdeu os helpers de credencial do `gh`; o
segundo perdeu claude, codex, gemini, gh, node e outras ferramentas. Parece
regressão; o mais provável é restaurar a partir do chezmoi
(`chezmoi diff` antes, `chezmoi apply` depois), e não gravar por cima dele.

## Gaze (desbloqueio pelo rosto)

O plugin de bloqueio usa um patch local para o Omarchy 4.5.0 em
`~/.config/omarchy/plugins/com.gundulabs.gaze.lock`, fora de qualquer
repositório. O Gaze oficial só aceita as versões 4.0.2 e 4.0.3 do Omarchy.
Quando o `gaze-bin` 0.5.2 instalar (ele depende do `opencv` 5.1, que entrou no
Arch em 20/11), conferir se o rosto continua funcionando; se quebrar, refazer o
merge de três vias contra o bloqueio de fábrica da versão nova.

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

Duas lacunas da auditoria de dezembro ficaram para depois.

A chave local do CLIProxyAPI (bug 8 da auditoria). Numa instalação sem
restore-ai, o 60 gera uma chave aleatória nova em `~/.cli-proxy-api/config.yaml`,
e os perfis do codex e do gemini que voltam pelo chezmoi continuam com a antiga:
dá 401. O 62-cliproxyapi-exato ainda reescreve o `codex-exato/settings.json`, que
é do chezmoi, e cria desvio. O caminho é o 60 e o 62 reaproveitarem a chave que
os perfis do chezmoi já carregam, em vez de sortear outra. Com o restore-ai o
`config.yaml` antigo volta e o problema não aparece.

Ferramentas pequenas que nenhum módulo reinstala: `session-manager-plugin` e
`crane` (binários soltos em `~/.local/bin`), `js-beautify` (npm global) e o
`tpff`, que é um `npm link` para `~/work/repos/takitani-labs/tpff/packages/cli`.
Depois do format, reinstalar à mão ou levar para o mise.
