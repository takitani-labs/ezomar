# Pendências

Trabalho aberto na sessão longa de outubro e novembro de 2026, que foi encerrada
porque redesenhar a conversa inteira a cada redimensionamento de janela já
levava uns 30 segundos. Cada item diz onde parou e o que falta.

## Omarchy by Exato (`exato/`, sem commit)

O perfil de estação de trabalho da Exato está no working tree e ainda não foi
commitado: `exato/` (instaladores para Omarchy e para Ubuntu 26.04 com
Hyprland, os módulos, o pacote `tmagent-bin` do Teramind e o `vm-test.sh`),
`install/lib/exato.sh`, `install/lib/luks-trim.sh`, os testes
`tests/exato-*.sh` e a mudança no `install/apps/77-luks-trim.sh`, que passa a
usar o `luks_limine_edit` da biblioteca.

Os sete testes passavam e o shellcheck estava limpo. A última revisão
adversarial achou quatro falhas no tratamento do sudoers, e a rodada de correção
não chegou a rodar:

1. Sem `trap` com rollback se a instalação for interrompida entre mover o
   `/etc/sudoers.d/04_<usuário>` e validar o novo admin. Pode deixar a máquina
   sem nenhum sudo.
2. A checagem do admin olha o texto da regra; uma regra de negação posterior
   anula o `ALL` e a checagem passa assim mesmo. Trocar por
   `sudo -l -U exato-admin /usr/bin/true`.
3. `Defaults rootpw`, `targetpw` ou `runaspw` com o root travado tornam o sudo
   inutilizável. Recusar quando algum deles estiver presente.
4. Um `@include` explícito apontando para o arquivo movido. Recusar quando
   houver.

Depois da correção: uma revisão final, o commit e rodar `exato/vm-test.sh` na VM
de ensaio. O disco da VM está guardado em `vm/storage`, que fica fora do git e
do backup.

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

O `~/.local/bin/herdr` é uma cópia da 0.9.5, feita para o `herdr update`
funcionar sem sudo. Ela tem prioridade sobre o `/usr/bin/herdr` do pacote do
Omarchy. Quando o pacote alcançar ou passar dessa versão, voltar a usá-lo com
`ln -sf /usr/bin/herdr ~/.local/bin/herdr`.

Sessões longas de agente demoram para redesenhar quando o pane muda de tamanho.
Vale encerrar as que terminaram o trabalho.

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
