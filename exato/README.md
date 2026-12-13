# Omarchy by Exato / Ubuntu + Hyprland by Exato

Perfis corporativos para um notebook **formatado do zero**, separados da instalação
pessoal de ezomar. Nenhum script desta árvore chama `install.sh` ou `install/apps.sh`.
A única integração é a biblioteca de edição de TRIM compartilhada com o módulo 77.

## Pré-requisitos e resultado

Instale **Omarchy 4.0.x** ou **Ubuntu Desktop 26.04 LTS amd64**, com criptografia LUKS
no instalador e uma conta local de trabalho inicialmente autorizada a usar sudo.
Ubuntu 24.04 não atende este perfil: Hyprland é instalado pelo archive universe do
26.04. No Ubuntu, o GDM permanece como display manager; escolha Hyprland no seletor
de sessão. Não é necessário trocar o GNOME instalado.

Tenha acesso físico ao console, alimentação, rede para os repositórios oficiais,
um backup e acesso ao cofre **Employee** no 1Password. Para o agente Arch, reserve
espaço para `base-devel` e o build, e use o kernel Omarchy com BPF LSM e BTF. O
reempacotamento Arch é mantido pela Exato, sem suporte oficial do fornecedor.

Os dois perfis:

- Criam `exato-admin`, separado do funcionário, com grupo `wheel`/`sudo` e senha
  definida **somente pelo `passwd` interativo**. Reexecuções preservam a senha.
- Ativam UFW com entrada negada e saída permitida, sem resetar regras: a regra DNS
  do Docker do Omarchy continua presente. Regras locais anteriores também ficam.
- Desabilitam e param `sshd.service` no Omarchy, `ssh.service` e `ssh.socket` no Ubuntu.
- Bloqueiam a sessão do funcionário após cinco minutos sem atividade.
- Permitem TRIM através de LUKS quando o disco suporta, configurando o próximo boot
  e habilitando `fstrim.timer`. Discard revela quais blocos estão livres no volume.
- Reportam Secure Boot, sem cadastrar chaves, e orientam recuperação LUKS no 1Password.
- Instalam Teramind quando o admin fornece o `.deb` privado e a instância.
- Verificam o resultado em `90-verify.sh`; só depois `99-drop-sudo.sh` pode tirar
  o funcionário de `wheel`/`sudo`. Falhas anteriores preservam sudo.

O Omarchy usa a shell Quickshell: `idle.lock=300` no override do usuário em
`~/.config/omarchy/shell.json`, confirmado nos fontes instalados
`/usr/share/omarchy/config/omarchy/shell.json` e
`/usr/share/omarchy/shell/plugins/services/idle/Service.qml`. Não se altera o pacote.
O override recarrega automaticamente; `omarchy-shell idle enable` desfaz Stay Awake
na sessão atual. Confira `omarchy-shell lock status` e `omarchy-shell idle status`.

O Ubuntu recebe Hyprland, hyprlock, hypridle, portal, Waybar, Foot e Wofi. Os defaults
ficam no home do funcionário em `~/.config/hypr/`, pois o Hyprland os carrega
diretamente e a conta administrativa pode manter o GNOME. `hyprland.conf` carrega
`exato.conf`, sem substituir configurações preexistentes. No perfil novo, Super+Enter
abre terminal, Super+D abre menu, Super+L bloqueia e Super+Shift+E encerra a sessão.
Entre novamente para iniciar hypridle/Waybar; teste o bloqueio e desbloqueio antes
de entregar o notebook. Ubuntu habilita `unattended-upgrades` e timers do apt;
Omarchy orienta manutenção com **`omarchy update`** pela conta administrativa.

## Execução no notebook

A partir da raiz do clone, **na conta de trabalho**, execute uma das entradas:

```bash
sudo bash exato/install-omarchy.sh
# Ou, exclusivamente no Ubuntu 26.04:
sudo bash exato/install-ubuntu.sh
```

Para ensaiar mantendo sudo na conta de trabalho:

```bash
sudo env EXATO_DROP_SUDO=false bash exato/install-omarchy.sh
```

As entradas leem `/etc/os-release` e recusam distribuição incorreta, root direto e
sudo sem `SUDO_USER`. `EXATO_USER` permite selecionar explicitamente a conta do
instalador; o padrão é `SUDO_USER`. Nunca escolha a mesma conta para admin e trabalho.
Os módulos rodam em ordem de nome, continuam após falha, listam falhas no final e
retornam status diferente de zero se houver alguma. Reexecute após corrigir.
Não execute módulos diretamente: eles dependem do contexto exportado pelo runner.

Em uma execução sem terminal, o módulo de contas cria o admin, mas **não define sua
senha**. Vá ao console e rode `sudo passwd exato-admin`. A retirada de sudo exige
conta separada existente, UID diferente de zero, status de senha `P`/`PS` em
`passwd -S`, conta e senha sem expiração vencida em `chage -l` e participação no
grupo administrativo. Contas bloqueadas ou sem expiração verificável são recusadas.
Se algo faltar, a retirada é
pulada com a razão. Faça logout para renovar grupos e confirme login/sudo como
admin antes de entregar. A retirada analisa `/etc/sudoers` e os fragmentos ativos
de `/etc/sudoers.d`, ignorando nomes com ponto e `90-exato-admin`. Somente arquivos
cujas regras são todas exclusivas do funcionário podem ser movidos inteiros para
`/etc/sudoers.d/.disabled/<nome>.exato.*`, por renomeação, preservando conteúdo,
dono e permissões. `/etc/sudoers` nunca é alterado. Referências ao funcionário no
arquivo principal, em listas compartilhadas, aliases, regras continuadas ou outros
arquivos mistos exigem correção manual; o diagnóstico informa arquivo e linha e
nenhum arquivo é movido nessa recusa.

Após mover os fragmentos e antes de retirar grupos, `sudo -l -U <admin>` precisa
confirmar uma concessão integral `(ALL) ALL` ou `(ALL:ALL) ALL`. Depois da retirada,
`sudo -l -U <funcionário>` não pode listar concessões `(ALL` e `visudo -c` precisa
aprovar a configuração. Falhas restauram os arquivos por renomeação e repõem os
grupos retirados; erros de restauração são reportados para correção manual.
`EXATO_SUDO`, `EXATO_VISUDO`, `EXATO_GPASSWD` e `EXATO_USERMOD` permitem substituir
os executáveis nos testes. Audite outros grupos com poderes equivalentes a root
(por exemplo Docker) na entrega.

## Teramind e privacidade do repositório

O repositório é público: **não inclua tenant, router interno, credenciais ou `.deb`**.
O admin obtém o pacote Ubuntu24 amd64 no fornecedor, fora do clone. Não existe URL
pública genérica do pacote do tenant. Forneça um caminho absoluto:

```bash
export EXATO_TERAMIND_DEB="$HOME/Downloads/agente-oficial.deb"
sudo --preserve-env=EXATO_TERAMIND_DEB bash exato/install-omarchy.sh
# No Ubuntu, use install-ubuntu.sh com o mesmo --preserve-env.
```

A instância será solicitada com entrada oculta em um TTY. Para automação, forneça
`EXATO_TERAMIND_INSTANCE` e opcionalmente `EXATO_TERAMIND_ROUTER` por ambiente seguro,
preservando essas variáveis no sudo. Não ponha valores em scripts versionados,
argumentos da linha de comando, histórico ou transcrições. Sem TTY e sem instância,
o módulo falha. Sem `.deb`, informa a pendência e pula; isso permite o ensaio da
base, mas a estação corporativa ainda precisa do agente antes da entrega.

Apenas o sistema alvo recebe `/etc/tmagent/install.env` (root, diretório **700**,
arquivo **600**), com `TMINSTANCE` e `TMROUTER`. O instalador confirma que a instância
está definida sem imprimi-la. O arquivo só é confirmado após deploy bem-sucedido;
falhas preservam o anterior. O no-op exige versão instalada e `instance`/`router`
efetivos em `[server_connection]` de `/etc/teramind.conf` iguais ao solicitado.
A saída do fornecedor fica exclusivamente em `/var/log/tmagent-install.log`, root,
modo **600**, criado com `umask 077`; nunca é impressa no console. O log de terminal
do apt é desligado, pois o `postinst` também imprime esses parâmetros. Logs já
existentes também recebem modo **600** e dono **root:root**, inclusive quando o
módulo é dispensado, já está configurado ou termina com erro.

No Omarchy, `arch/tmagent-bin/PKGBUILD` preserva o reempacotamento validado
**26.30.496, pkgrel=2**, eBPF forçado, libselinux1 **3.5-2ubuntu2** do Ubuntu com SHA256
fixo e auto-updater dpkg removido. O `.deb` é copiado para um build temporário com
o nome esperado; seu SHA256 precisa coincidir **antes** do build. Pacote diferente
falha pedindo atualização de `pkgver`/`sha256sums`; revise a origem e o conteúdo antes
de atualizar esses metadados. `makepkg` roda como funcionário e `pacman` instala o
resultado. O hook executa o deploy uma vez; o módulo só o chama diretamente quando
o hook não conseguiu configurar ou quando o pacote já está nesta versão e o tenant
efetivo difere. A única outra fonte baixada é a libselinux pública, com hash fixo.
Atualizações do agente Arch exigem novo build; não use o atualizador dpkg.

A conferência da CA compara o fingerprint **SHA256** do certificado com as
âncoras exportadas pelo trust store. Um CN igual não comprova a identidade. O
módulo importa a CA nova e remove âncoras antigas do mesmo assunto, inclusive no
caminho já configurado; outras CAs são preservadas.

Os hooks `post_install`/`post_upgrade` adicionam com `trust anchor --store` a CA
**`/var/lib/tmagent/certs/quick-web-proxy.cer`**, nome confirmado por `CERT_DIR` e
pelos caminhos `quick-web-proxy.crt` de Debian/RHEL no `deploy.sh` extraído.
`pre_remove` retira com `trust anchor --remove` antes da
limpeza do fornecedor; o bundle é regenerado com `update-ca-trust extract`.
Se o agente ainda não gerou a CA, o hook informa isso: após login gráfico, confira
o arquivo e reexecute o módulo para aplicar a âncora. A verificação consulta
`trust list --filter=ca-anchors`; CA ausente fica pendente, sem aprovação.
As chaves `quick-web-proxy.key` e `kek.pem` nunca são instaladas como certificado.
Não publique certificados ou configuração do
agente ao depurar.

No Ubuntu, o pacote oficial é instalado por `apt install ./agent.deb` com
`TMINSTANCE`/`TMROUTER` no ambiente e backend **auto**, conforme o `postinst` do
fornecedor. Use o pacote normal de implantação, **não a variante popup/revealed**:
a variante popup ignora o ambiente. A compatibilidade declarada pelo fornecedor é
Ubuntu 24.04+; confirme o comportamento no Ubuntu 26.04 durante o piloto.

**Limitação conhecida:** gravação de tela precisa de GNOME Mutter ScreenCast.
No Hyprland o processo `sessrec` tenta novamente e falha; apps, sites, arquivos e
DLP funcionam. Isso vale para ambos os perfis e não é corrigido por trocar portal.
Após login gráfico, confirme `tmagent` e `tmengine` ativos e o registro da máquina
na console. **Entra ID/Azure AD/AD join e Himmelblau estão fora do escopo.**

## LUKS, TRIM e Secure Boot

Omarchy edita `cryptdevice=...:<mapper>` em `/etc/default/limine` usando a mesma
biblioteca `install/lib/luks-trim.sh` do módulo pessoal 77 e executa `limine-update`.
Um terceiro campo já existente no `cryptdevice` fica intocado, como no módulo 77
original. A biblioteca renomeia um temporário no mesmo diretório, preservando modo
e dono, para nunca truncar a configuração em uma falha de escrita.
Ubuntu acrescenta `discard` na linha do root em `/etc/crypttab`, preserva chave e
opções e executa `update-initramfs -u`. Há backup `.bak-exato` antes da edição.
Com TTY, `cryptsetup --allow-discards --persistent refresh <mapper>` pede a senha
do disco para aplicar ao vivo; sem TTY, reinicie. Root sem LUKS ou disco sem TRIM
são dispensados. Não se força refresh nem se pede senha em execução remota.

O módulo pessoal 77 passou a ler também o `/proc/cmdline`; o módulo da Exato,
não. Quando `/etc/default/limine` não existe, ou não tem a entrada do mapper, o
77 aceita como prova o cmdline do boot (`cryptdevice=...:<mapper>:allow-discards`
ou `rd.luks.options=[<uuid>=]discard`, com o UUID casado ao mapper pelo
`rd.luks.name`), confirma e sai sem editar nada. É o caso do Omarchy 4.6.1, que
não tem `/etc/default/limine` e já sobe com discard. Sem o arquivo e sem discard
no cmdline ele não edita o boot: avisa quando o TRIM já está ativo e falha com o
comando do `cryptsetup` quando não está. Com a entrada do mapper no arquivo e sem
`allow-discards`, o 77 edita como antes, porque o cmdline conta o boot que já
aconteceu e o arquivo decide o próximo. O `exato/modules/40-trim.sh` continua
lendo só `/etc/default/limine`, e ainda não foi ensaiado numa instalação sem esse
arquivo.

O módulo de recuperação apenas orienta `cryptsetup luksAddKey <partição-LUKS>` e
teste da nova senha. Guarde a recuperação no cofre **Employee** do 1Password como
**`Exato <hostname> LUKS recovery`**. Não há geração, gravação ou automação de senha.

Ubuntu reporta `mokutil --sb-state` e lembra o shim-signed padrão. Omarchy reporta
`sbctl status` ou `bootctl status`, com guia manual de sbctl, matrícula, assinatura
do EFI/UKIs e checksum da configuração Limine. Os comandos do guia são **impressos**,
nunca executados. Confira ESP, fallback e hooks do limine-entry-tool no notebook
antes de segui-los; o guia presume o ESP padrão `/boot`. Só habilite Secure Boot
após verificar todas as assinaturas e ter recuperação LUKS disponível.

## Botões de controle

Todos os módulos descrevem os próprios botões no cabeçalho. Valores são literais,
`true` ou `false`, e devem atravessar o sudo explicitamente.

| Variável | Padrão / efeito |
| --- | --- |
| `EXATO_USER` | `SUDO_USER`, conta de trabalho criada pelo instalador |
| `EXATO_ADMIN` | `exato-admin`, conta administrativa separada |
| `EXATO_DROP_SUDO=false` | Preserva sudo do funcionário; padrão retira no final se seguro |
| `EXATO_ACCOUNTS=false` | Não cria/configura admin; guardas finais continuam valendo |
| `EXATO_PACKAGES=false` | Não instala dependências |
| `EXATO_FIREWALL=false` | Preserva política UFW atual |
| `EXATO_SSH=true` | Preserva SSH para ensaio remoto; padrão desliga |
| `EXATO_LOCK=false` | Não configura bloqueio nem sessão Ubuntu |
| `EXATO_LUKS_TRIM=false` | Não altera discard, boot nem timer |
| `EXATO_SECURE_BOOT=false` | Pula relatório e guia Secure Boot |
| `EXATO_LUKS_RECOVERY=false` | Pula instruções de recuperação |
| `EXATO_TERAMIND=false` | Não instala agente |
| `EXATO_TERAMIND_DEB` | Caminho privado do `.deb`; ausente pula agente com aviso |
| `EXATO_TERAMIND_INSTANCE` | Tenant, ou prompt oculto no TTY; nunca mostrado |
| `EXATO_TERAMIND_ROUTER` | Router opcional, nunca mostrado |
| `EXATO_UPDATES=false` | Preserva política de atualizações |
| `EXATO_VERIFY=false` | Pula conferência; apenas diagnóstico, não entrega |
| `EXATO_INSTALL_ONLY` | Nomes completos separados por espaços; seleciona módulos |
| `EXATO_INSTALL_SKIP` | Nomes completos separados por espaços; exclusão vence seleção |
| `EXATO_ROOT` | Somente funções de teste; entradas reais recusam o override |

Exemplo de diagnóstico (não aplica o restante da base):

```bash
sudo env EXATO_INSTALL_ONLY='40-trim.sh 90-verify.sh' EXATO_DROP_SUDO=false \
  bash exato/install-omarchy.sh
```

## Ensaio no rig existente

Prepare o Omarchy descartável com `vm/autoinstall.sh` e `vm/up.sh` conforme o README
do rig. A chave SSH no autoinstall habilita o servidor da VM. O transporte segue
`vm-test.sh`: cópia da árvore local, sem commit/push. Nada em `vm/` é alterado.

```bash
bash exato/vm-test.sh
```

O script usa `127.0.0.1:2223`, `VM_USER` igual ao usuário local e `VM_DEST=ezomar-exato`
relativo ao home remoto. Ajuste `VM_HOST`, `VM_PORT`, `VM_USER`, `VM_DEST` ou
`VM_SSH_OPTS` conforme necessário. A verificação de host key fica desativada para o
loopback descartável, como no rig original; não use esses defaults em produção.

Rsync envia só `exato/` e as duas bibliotecas, excluindo pacotes e builds. O comando
remoto usa `sudo -n`, **sem TTY**, `EXATO_DROP_SUDO=false` e por padrão
`EXATO_SSH=true`: o canal precisa continuar disponível para repetir o ensaio.
É preciso sudo sem prompt já configurado **dentro da VM**. Nenhum sudo roda no host.
Filtros e botões comuns atravessam, mas tenant, router e `.deb` **não são enviados**:
prepare-os separadamente no guest para ensaiar o agente. Senha administrativa e
refresh LUKS são pulados sem TTY com aviso. Para testar SSH desligado, rode pelo
console ou use `EXATO_SSH=false` aceitando perder o transporte de inspeção.
Reexecute e confira as mensagens de estado já configurado.

### Ubuntu 26.04 manual

Use uma VM descartável/armazenamento separado do ensaio Omarchy, sem reaproveitar
um disco que queira manter. Inicie com o ISO Ubuntu 26.04:

```bash
bash vm/up.sh /caminho/ubuntu-26.04-desktop-amd64.iso
```

Instale pelo console do rig, escolhendo LUKS e conta local com sudo; não há
autoinstall Ubuntu nesta tarefa. Copie `exato/` e `install/lib/{exato,luks-trim}.sh`
para a mesma estrutura de diretórios no guest (clone ou rsync; use console para
habilitar SSH temporariamente se precisar). No terminal **da VM**:

```bash
sudo env EXATO_DROP_SUDO=false bash exato/install-ubuntu.sh
```

Defina a senha administrativa, reinicie, selecione Hyprland no GDM e confira menu,
terminal, Waybar, bloqueio/desbloqueio após cinco minutos e suspensão. Confirme UFW,
SSH parado, `fstrim.timer`, boot com discard, Secure Boot e atualizações. Forneça o
`.deb` e instância dentro do guest; valide registro e DLP após login gráfico.
Reexecute para testar idempotência. Por último ensaie sem `EXATO_DROP_SUDO=false`,
confira que o funcionário perde os grupos e que o admin mantém sudo com senha.

## Verificação local sem root/rede

Os testes usam diretórios temporários e comandos de contas simulados; não instalam
nada. Cobrem edição Limine/crypttab, permissões/conteúdo privado, guardas de sudo e
ordem/filtros/continuidade do runner. Execute da raiz:

```bash
shellcheck exato/*.sh exato/modules/*.sh install/apps/77-luks-trim.sh install/lib/*.sh tests/exato-*.sh
bash -n exato/arch/tmagent-bin/tmagent.install
for t in tests/exato-*.sh; do bash "$t" || echo "FAIL $t"; done
bash install/apps/77-luks-trim.sh </dev/null
(cd exato/arch/tmagent-bin && makepkg --printsrcinfo >/dev/null)
```

O `tests/exato-legacy-trim.sh`, que o laço acima já roda, executa o módulo 77 em
dez cenários com `findmnt`, `lsblk` e `sudo` simulados, trocando
`/etc/default/limine` e `/proc/cmdline` por arquivos temporários: limine com a
flag; sem limine e com discard no cmdline, nos dois formatos; sem limine e sem
discard, com o TRIM ativo (aviso) e desligado (falha); limine sem a flag com o
boot atual já em discard, que tem de chegar à edição; e limine que só tem a
entrada de outro mapper. O `sudo` simulado só registra a chamada.

A linha `bash install/apps/77-luks-trim.sh </dev/null` roda o módulo de verdade,
contra a máquina. Essa checagem depende de acesso de leitura aos dispositivos reais em
`/dev/mapper`; um sandbox que exponha findmnt/sysfs mas esconda o device node não
consegue executar o caminho de detecção. Não use sudo para contornar esse caso.
O PKGBUILD é uma definição carregada pelo makepkg: flags estritas ficam em
`prepare`/`package`, evitando alterar o shell do makepkg durante `--printsrcinfo`.
