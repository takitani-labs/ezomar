# Chrome: a barra de endereço perde o foco ao clicar

Estudo de 14/12/2026, no takidesk recém-formatado. Nada foi alterado por causa
dele: fica aqui até decidir o teste.

## Sintoma

Clicando na barra de endereço do Chrome, ela recebe o contorno azul, mas o
endereço some e o cursor desaparece. Não dá para selecionar nem copiar a URL.
É intermitente: em 13/12 voltou a funcionar sozinho e em 14/12 o problema
reapareceu.

Na hora do print, a faixa "Chrome is being controlled by automated test
software" estava aberta: havia agentes conectados pelo chrome-devtools na
porta 9222.

## Ambiente

- Hyprland 0.57.2, google-chrome 159.0.8154.58 em Wayland nativo
  (`--ozone-platform=wayland`).
- fcitx5 5.1.24 rodando, só com keyboard-us e inativo por padrão.
- O módulo `install/apps/86-chrome-wayland-ime.sh` põe
  `--enable-wayland-ime --wayland-text-input-version=1` no
  `~/.config/chrome-flags.conf` e no `~/.config/chromium-flags.conf`, para
  contornar o crash silencioso do Hyprland #16645.
- Cerca de dez processos `chrome-devtools-mcp@latest --autoConnect` (versão
  1.16.0), com três conexões abertas na 9222 no momento da checagem.

## O que ficou descartado

- **Não é o crash #16645.** O Chrome estava de pé desde 13/12 16:40 sem erro de
  protocolo no journal, e o `hyprland.log` não tinha erro de marshalling.
- **As flags de text-input-v1, sozinhas, não tiram o foco.** No Chromium,
  `ZwpTextInputV1Impl::OnEnter` e `OnLeave` só chamam
  `NOTIMPLEMENTED_LOG_ONCE()`, e o código v1 do Hyprland 0.57.2 não mexe no
  foco do `wl_keyboard`. No pior caso, um v1 quebrado deixa o IME inativo.
- **Extensões do Omarchy** (copy-url, yt-dlp, whatsapp-slim) e `chrome://flags`
  não aparecem envolvidas.

## Suspeitos, do mais forte para o mais fraco

1. **Bug do Hyprland com popup.** A lista de sugestões da barra é um
   `xdg_popup`. O Hyprland 0.57.2 tem bugs abertos de foco ao mapear popup e
   ao tratar o grab:
   - discussão #14785, cliques na lista de sugestões do Chrome com atraso, ainda
     aberta em 14/10/2026;
   - issue #16359, issue #17169 (reproduz no 0.57.2) e discussão #16360, todas
     sobre o `CSeatManager::refocusGrab()` mandando o foco para a janela-mãe
     quando o grab chega antes do mapeamento.

   O commit eb7ead956 ("input: hit-test subsurfaces in popups", 27/11/2026)
   está só na main e deve entrar no 0.58. Por ser corrida entre o clique e o
   popup, explica o problema ir e voltar.
2. **As flags de IME piorando a corrida.** A ativação v1 do Chromium depende
   do `window_focused_`, e o repasse de input-method do fcitx5 no Hyprland
   0.57 tem bugs de estado (discussão #17224, de 12/12/2026). A wiki do fcitx
   diz que o suporte v1 do Chromium é instável.
3. **Agentes conectados pelo CDP.** O chrome-devtools-mcp tem
   `bringToFront()` na troca de aba e um modo de emulação de foco
   (`Emulation.setFocusEmulationEnabled`). Isso só roubaria o foco com algum
   agente mexendo no navegador naquela hora. Ninguém testou essa hipótese.
4. Mais fracos, sem indício: os ciclos de lock e unlock do gaze.lock, a camada
   de notificações do omarchy-shell na borda direita do DP-2, e algum programa
   pedindo xdg-activation com `focus_on_activate=true`.

## Testes, em ordem

1. **Ver se depende dos agentes.** Anotar se a faixa amarela está aberta quando
   o problema acontece. Se só acontece com ela, fechar as sessões de agente que
   não usam o navegador e ver se para.
2. **Observar o foco sem mexer em nada.** Num terminal em outro monitor, rodar
   `socat -U - UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock`,
   clicar na barra até o cursor sumir e logo depois rodar
   `hyprctl activewindow -j` e `hyprctl layers -j`.
   - Se aparecer evento de `activewindow` ou `activelayer` logo depois do
     clique, outra janela ou camada pegou o foco (suspeito 4).
   - Se não aparecer nada, o Hyprland ainda acha que o Chrome está focado
     (suspeitos 1 e 2).
3. **Chrome de teste, sem tocar no principal.** Rodar `/opt/google/chrome/chrome`
   direto, para ele não ler o `chrome-flags.conf`, com
   `--user-data-dir=<pasta temporária> --ozone-platform=wayland`, sem nenhum
   agente conectado e com `WAYLAND_DEBUG=1 2>wl.log`.
   - Variante A, a de hoje: `--enable-wayland-ime --wayland-text-input-version=1`.
   - Variante B: `--disable-features=WaylandTextInputV3`, sem as flags de IME.
     Não liga text-input nenhum, não corre o risco do #16645 e tira o fcitx5
     do caminho do Chrome.

   Procurar `wl_keyboard.leave` e `xdg_toplevel.configure` sem o estado
   activated no `wl.log`. Não testar o v3 padrão: o crash do #16645 só
   atrapalharia.

## O que fazer com o resultado

- **A variante B não tem o problema:** trocar o módulo 86 para escrever
  `--disable-features=WaylandTextInputV3` no lugar das duas flags de v1,
  mantendo a checagem de versão e a remoção automática. Conferir antes se o
  `~/.XCompose` (' + c vira ç no us-intl) continua funcionando sem o fcitx5 no
  Chrome.
- **As duas variantes têm o problema:** o bug é do Hyprland. Manter as flags,
  que ainda protegem do #16645, e conferir de novo no Hyprland 0.58. Dá para
  anexar o trecho do `WAYLAND_DEBUG` e um log de debug do Hyprland
  (`debug:disable_logs=false` por uma sessão) à discussão #14785 ou #16360.
- **Só acontece com agente conectado:** investigar qual chamada do
  chrome-devtools-mcp coincide com o clique.

Nunca apagar só as duas linhas de v1 do `chrome-flags.conf`. O Chrome volta
para o v3 padrão e o crash do #16645 volta junto, porque ele segue sem
correção no Hyprland 0.57.2 e na main até 13/12/2026.

## Correções para o módulo 86

- O comentário diz que o v3 virou padrão no Chrome 157/158. Pelo código atual
  do Chromium, ele é padrão bem antes, por volta do M135. Então
  `CHROMIUM_MIN_AFFECTED=157` não serve como limite inferior.
- O #16645 é uma discussão, não uma issue, e não tem resposta. O
  `HYPRLAND_FIXED_FROM=0.58.0` é palpite: nenhuma release tem a correção ainda.

## Enquanto isso

Para copiar a URL sem clicar na barra, use Ctrl+L e depois Ctrl+C, ou o atalho
do Omarchy Alt+Shift+L.

## Fontes

- https://github.com/hyprwm/Hyprland/discussions/16645
- https://github.com/hyprwm/Hyprland/discussions/14785
- https://github.com/hyprwm/Hyprland/discussions/16360
- https://github.com/hyprwm/Hyprland/issues/16359
- https://github.com/hyprwm/Hyprland/issues/17169
- https://github.com/hyprwm/Hyprland/discussions/17224
- https://github.com/hyprwm/Hyprland/commit/eb7ead956
- https://fcitx-im.org/wiki/Translations:Using_Fcitx_5_on_Wayland/44/en
- https://chromium.googlesource.com/chromium/src/+/e48954bdc391fcba2fd20a5a40a8a16332cf1638
