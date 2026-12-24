#!/usr/bin/env bash
# SC2015: o padrão `teste && ok || bad` é seguro aqui porque ok() nunca falha.
# SC2012: o ls só conta entradas, nome estranho não muda a contagem.
# shellcheck disable=SC2015,SC2012
set -euo pipefail

# Verify the result instead of trusting that the modules above printed "ok".
#
# The failure this guards against is the one that actually happened while this
# machine was set up by hand: every step reported success, and the breakage only
# surfaced later, one command at a time, because nothing checked the end state.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/config.sh
. "$SCRIPT_DIR/../lib/config.sh"

export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$HOME/.npm-global/bin:$HOME/.cargo/bin:$PATH"

FAIL=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; FAIL=1; }
skip() { printf '  \033[33m-\033[0m %s\n' "$1"; }
# Pendência que pede uma ação à mão mas não reprova a máquina.
warn() { printf '  \033[33m!\033[0m %s\n' "$1"; }

echo "[ezomar][verify] Ferramentas"
for t in zsh node atuin bw chezmoi claude git jq uv; do
  command -v "$t" >/dev/null 2>&1 && ok "$t" || bad "$t ausente"
done

echo "[ezomar][verify] Shell"
[ "$(getent passwd "$USER" | cut -d: -f7)" = "$(command -v zsh)" ] \
  && ok "shell de login é zsh" || bad "shell de login não é zsh"
[ -s "$HOME/.config/antigen/antigen.zsh" ] \
  && ok "antigen presente" || bad "antigen ausente (.zshrc vai falhar no source)"

echo "[ezomar][verify] Dotfiles"
[ -s "$HOME/.config/age/keys.txt" ] && ok "chave age" || bad "chave age ausente"
# Decryption is the real test: an encrypted file that still looks encrypted
# means the identity is wrong, which chezmoi reports as success.
if grep -q "^Host " "$HOME/.ssh/config" 2>/dev/null; then
  ok "arquivos encriptados decriptaram (.ssh/config legível)"
else
  bad ".ssh/config ausente ou não decriptado"
fi
[ -s "$HOME/.config/agents/AGENTS.md" ] && ok "AGENTS.md único dos agentes" || bad ".config/agents/AGENTS.md ausente ou vazio"
for d in "$HOME/.claude" "$HOME"/.claude-profiles/*; do
  [ -d "$d" ] || continue
  [ "$d/rules/agents.md" -ef "$HOME/.config/agents/AGENTS.md" ] || bad "${d/#$HOME/\~}: rules/agents.md não aponta para o AGENTS.md único"
  [ ! -e "$d/CLAUDE.md" ] || bad "${d/#$HOME/\~}: ainda tem CLAUDE.md (as instruções ficam só no AGENTS.md)"
done

echo "[ezomar][verify] Claude"
N=$(ls -1 "$HOME/.claude/skills" 2>/dev/null | wc -l)
[ "$N" -gt 0 ] && ok "$N skills" || bad "nenhuma skill"
P=$(ls -1 "$HOME/.claude-profiles" 2>/dev/null | wc -l)
[ "$P" -gt 0 ] && ok "$P perfis" || bad "nenhum perfil"
[ -L "$HOME/.claude-profiles/team/skills" ] \
  && ok "symlinks de perfil intactos" || bad "symlinks de perfil quebrados"
# Every profile must share one projects/ dir, or a session cannot be resumed
# from another profile. The symlink comes from the dotfiles; check it landed.
BROKEN=0
for d in "$HOME"/.claude-profiles/*/; do
  [ -d "$d" ] || continue
  [ -L "$d/projects" ] || BROKEN=$((BROKEN + 1))
done
[ "$BROKEN" -eq 0 ] && ok "projects/ compartilhado em todos os perfis" \
  || bad "$BROKEN perfil(is) sem symlink projects/ -> ~/.claude/projects (dotfiles)"

# Plugins iguais em todos os perfis de conta.
#
# Ao contrário de skills/ e projects/, o plugins/ de cada perfil é um diretório
# próprio, então nada os mantém juntos sozinho. Medido em 19/09/2026: quatro
# perfis estavam sem feature-dev e playwright, e um só tinha typesafe, porque o
# módulo 40 instalava no perfil que estivesse ativo. Um comando que some sem
# erro, só num perfil, não se denuncia: tem que ser conferido.
#
# Os perfis de proxy (codex, gemini, kimi, minimax) têm ANTHROPIC_BASE_URL e
# nunca tiveram plugins, então ficam de fora, igual ao módulo 40.
REF="$HOME/.claude/plugins/installed_plugins.json"
if [ -f "$REF" ] && command -v jq >/dev/null 2>&1; then
  WANT="$(jq -r '.plugins | keys[]' "$REF" 2>/dev/null | sort)"
  DRIFT=""
  for d in "$HOME"/.claude-profiles/*/; do
    [ -d "$d" ] || continue
    d="${d%/}"
    [ -f "$d/settings.json" ] || continue
    [ -n "$(jq -r '.env.ANTHROPIC_BASE_URL // empty' "$d/settings.json" 2>/dev/null)" ] && continue
    HAVE="$(jq -r '.plugins | keys[]' "$d/plugins/installed_plugins.json" 2>/dev/null | sort)"
    MISSING="$(comm -23 <(printf '%s\n' "$WANT") <(printf '%s\n' "$HAVE") | tr '\n' ' ')"
    [ -n "${MISSING// /}" ] && DRIFT="$DRIFT$(basename "$d"): ${MISSING}; "
  done
  if [ -z "$DRIFT" ]; then
    ok "plugins iguais em todos os perfis de conta"
  else
    bad "plugins faltando -> $DRIFT(rode install/apps/40-claude-plugins.sh)"
  fi
fi

echo "[ezomar][verify] Agentes"
# pidbox é opt-in (68); só entra na conta quando foi pedido.
TOOLS=(herdr codex gemini grok ai-usagebar pw-keepalive cli-proxy-api)
[ "${EZOMAR_INSTALL_PIDBOX:-}" = true ] && TOOLS+=(pidbox)
for t in "${TOOLS[@]}"; do
  command -v "$t" >/dev/null 2>&1 && ok "$t" || bad "$t ausente"
done
if [ -x "$HOME/.kimi-code/bin/kimi" ]; then
  ok "kimi"
elif [ "${EZOMAR_INSTALL_KIMI:-true}" = false ]; then
  skip "kimi desligado por EZOMAR_INSTALL_KIMI"
else
  bad "kimi ausente (módulo 59)"
fi
# Cada conta Kimi além da padrão precisa do próprio login, e o config.toml dela
# tem de ser arquivo: o kimi troca um symlink por arquivo comum na primeira
# escrita, e aí as duas contas passam a divergir sem aviso.
for home in "$HOME"/.kimi-code-profiles/*/; do
  [ -d "$home" ] || continue
  name="$(basename "$home")"
  if compgen -G "$home/credentials/*.json" >/dev/null; then
    ok "kimi $name: autenticado"
  else
    bad "kimi $name: sem login (KIMI_CODE_HOME=$home kimi login --region global)"
  fi
  [ -L "$home/config.toml" ] && bad "kimi $name: config.toml é symlink"
  grep -q 'herdr-agent-state.sh' "$home/config.toml" 2>/dev/null \
    || bad "kimi $name: sem hooks do herdr, a aba não volta no restart (módulo 67)"
done
[ -x "$HOME/.local/bin/herdr-switch-agent-profile" ] \
  && ok "seletor de profile Codex/Claude do herdr" \
  || bad "herdr-switch-agent-profile ausente"
[ -x "$HOME/.local/bin/ezomar-sync-skills" ] && ok "ezomar-sync-skills (espelho de skills)" || bad "ezomar-sync-skills ausente (módulo 65)"
[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/ezomar/agents-skills.list" ] \
  && ok "lista de skills compartilhados" || bad "agents-skills.list ausente (módulo 65)"
[ -x "$HOME/.local/bin/tropa" ] && ok "tropa (skill tropadobolsonaro)" || bad "tropa ausente (módulo 71)"
[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/tropa/roster.json" ] \
  && ok "elenco da tropa" || bad "roster da tropa ausente (módulo 71)"
grep -q '^# >>> herdr agent profile switch (ezdora/ezomar) >>>$' \
  "$HOME/.config/herdr/config.toml" 2>/dev/null \
  && ok "atalho Ctrl+B, A do herdr" || bad "keybinding de troca de profile ausente"
if systemctl --user cat herdr.service >/dev/null 2>&1; then
  systemctl --user is-enabled herdr.service >/dev/null 2>&1 \
    && ok "herdr.service habilitado" || bad "herdr.service existe mas não está habilitado"
else
  bad "herdr.service ausente (vem do repo de dotfiles)"
fi
if [ -n "${EZOMAR_TOOLS_REPO:-}" ]; then
  DIR="$(ezomar_tools_dir)"
  [ -d "$DIR/.git" ] && ok "repo de ferramentas em $DIR" || bad "repo de ferramentas não clonado em $DIR"
  systemctl --user is-enabled claude-auth-preflight.service >/dev/null 2>&1 \
    && ok "claude-auth-preflight.service habilitado" || bad "claude-auth-preflight.service não habilitado"
else
  skip "EZOMAR_TOOLS_REPO não definido: preflight não conferido"
fi

echo "[ezomar][verify] Resiliência"
# O teto de inodes do /tmp é o limite que ninguém olha até ele parar a máquina:
# num tmpfs cheio de arquivo pequeno o espaço sobra e o inode acaba, e aí nada
# consegue criar arquivo, nem o mount.cifs de um NAS. Medido aqui em 2026-08-29.
if IT="$(df -i /tmp 2>/dev/null | awk 'NR==2{print $2}')" && [ -n "$IT" ]; then
  IP="$(df -i /tmp 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5}')"
  if [ "$IT" -gt 1048576 ]; then
    ok "teto de inodes do /tmp: $IT (uso ${IP}%)"
  elif [ "${IP:-0}" -ge 60 ]; then
    bad "/tmp em ${IP}% dos inodes, com teto padrão de $IT (rode install/apps/84-tmp-inodes.sh)"
  else
    ok "inodes do /tmp em ${IP}% (teto padrão $IT)"
  fi
fi
# sysrq, os drop-ins de memória e o watchdog são opt-in (módulos 80 e 82): o
# padrão é não mexer em /etc nem no kernel. Cobrar o que ninguém pediu fazia
# toda instalação padrão terminar com este módulo falhado, então só se confere
# o que a flag ligou, aqui ou em ~/.config/ezomar/config.sh.
if [ "${EZOMAR_OOM_SYSCTL:-}" = "true" ]; then
  [ "$(cat /proc/sys/kernel/sysrq)" = "1" ] && ok "kernel.sysrq=1" || bad "kernel.sysrq=$(cat /proc/sys/kernel/sysrq) (Alt+SysRq+F indisponível)"
  # O módulo 80 só chega nos cgroups com as duas flags ligadas.
  if [ "${EZOMAR_OOM_CGROUPS:-}" = "true" ]; then
    [ -f "$HOME/.config/systemd/user/session.slice.d/ezomar-oom-guard.conf" ] \
      && ok "session.slice MemoryMin" || bad "drop-in do session.slice ausente"
    if systemctl --user cat herdr.service >/dev/null 2>&1; then
      [ -f "$HOME/.config/systemd/user/herdr.service.d/ezomar-oom-guard.conf" ] \
        && ok "herdr.service MemoryMax" || bad "drop-in de memória do herdr ausente"
    fi
  else
    skip "limites de memória desligados (EZOMAR_OOM_CGROUPS)"
  fi
else
  skip "sysrq e limites de memória desligados (EZOMAR_OOM_SYSCTL)"
fi
if [ "${EZOMAR_INSTALL_WATCHDOG:-}" != "true" ]; then
  skip "watchdog de hardware desligado (EZOMAR_INSTALL_WATCHDOG)"
elif [ -e /dev/watchdog ]; then
  RT="$(systemctl show -p RuntimeWatchdogUSec --value 2>/dev/null || echo 0)"
  [ -n "$RT" ] && [ "$RT" != "0" ] && ok "watchdog de hardware armado ($RT)" || bad "watchdog de hardware desarmado"
else
  skip "sem /dev/watchdog nesta máquina"
fi

echo "[ezomar][verify] Backup"
# O format-day trava os serviços de backup com um drop-in de condição falsa e o
# apaga na etapa release-backups. Se a execução parar antes e ninguém a
# retomar, o drop-in fica: o serviço é pulado a cada disparo, o que não conta
# como falha, e nada mais avisa que a máquina está sem backup.
HOLDS="$(compgen -G "$HOME/.config/systemd/user.control/*.d/ezomar-format-day-hold.conf" || true)"
if [ -z "$HOLDS" ]; then
  ok "sem trava do format-day nos backups"
else
  while IFS= read -r hold; do
    bad "trava do format-day ainda em $hold: o backup não roda"
  done <<<"$HOLDS"
  warn "termine o format-day, ou libere à mão: rm $HOME/.config/systemd/user.control/*.d/ezomar-format-day-hold.conf && systemctl --user daemon-reload"
fi
# O módulo 91 liga o timer com ou sem o mount do ZEUS. Ele só fica desligado em
# dois casos, e nos dois o 91 termina sem erro: timer mascarado, ou o
# `enable --now` falhou. Então é aqui que um backup diário desligado aparece.
BORG_CFG="$HOME/.config/borgmatic/config.yaml"
ZEUS_BACKUP=/mnt/zeus-backup
if [ -f "$BORG_CFG" ]; then
  systemctl --user is-enabled --quiet ezomar-borgmatic.timer 2>/dev/null \
    && ok "ezomar-borgmatic.timer habilitado" \
    || bad "ezomar-borgmatic.timer não está habilitado: sem backup diário (rode install/apps/91-borg-backup.sh: ele liga o timer, ou mostra o unmask se estiver mascarado)"
  # Só aviso: o Hetzner não depende do NAS e roda sem o mount. Linha comentada
  # no config não conta.
  if grep -qE "^[^#]*$ZEUS_BACKUP(/|[[:space:]]|\$)" "$BORG_CFG"; then
    if mountpoint -q "$ZEUS_BACKUP" 2>/dev/null; then
      ok "$ZEUS_BACKUP montado"
    else
      warn "$ZEUS_BACKUP não está montado: o repositório do ZEUS falha até rodar, uma vez, com root:"
      warn "  secret-tool lookup server ${ZEUS_HOST:-192.168.1.3} protocol smb user ${ZEUS_USER:-admin} service zeus-mount | sudo bash $SCRIPT_DIR/../templates/borg-backup/setup-zeus-cifs.sh"
    fi
  fi
else
  skip "sem $BORG_CFG: backup diário não conferido (módulo 91)"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "[ezomar][verify] Tudo certo."
else
  echo "[ezomar][verify] Há pendências acima."
fi

echo
echo "[ezomar] Falta fazer à mão (exigem browser):"
echo "  claude            login do Claude Code (um por perfil; claude-login.sh guia)"
echo "  ops               1Password"
echo "  bws personal      Bitwarden"
echo "  codex login       uma vez por CODEX_HOME; gemini e grok login no primeiro uso"
echo "  kimi login        um por conta, no navegador logado nela (módulo 64 mostra o comando)"
echo "  chezmoi apply     depois do 1Password, para rodar os run_once_after_*"

exit "$FAIL"
