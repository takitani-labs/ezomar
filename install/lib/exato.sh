#!/usr/bin/env bash
set -euo pipefail

# EXATO_ROOT existe só para testes de arquivos em diretório temporário.
# Módulos reais são chamados exclusivamente pelo runner, que recusa esse override.
say() { printf '[exato][%s] %s\n' "${EXATO_MODULE:-instalação}" "$*"; }
exato_off() {
  if [ "${!1:-true}" = false ]; then say "Desligado por $1."; return 0; fi
  return 1
}
exato_write() {
  local file=$1 mode=$2 tmp
  mkdir -p -- "$(dirname -- "$file")"
  tmp="$(mktemp "${file}.XXXXXX")"
  cat >"$tmp"
  chmod "$mode" "$tmp"
  if [ -f "$file" ] && cmp -s "$file" "$tmp" && [ "$(stat -c %a "$file")" = "$mode" ]; then
    rm -f -- "$tmp"
    say "$file já está configurado."
  else
    mv -f -- "$tmp" "$file"
    say "$file configurado."
  fi
}
exato_teramind_validate() {
  [ -n "${EXATO_TERAMIND_INSTANCE:-}" ] || { say 'Instância ausente.'; return 1; }
  # O fornecedor divide argumentos por espaços; não aceita valores com espaços.
  [[ "$EXATO_TERAMIND_INSTANCE" =~ ^[a-zA-Z0-9._:-]+$ ]] || { say 'Formato de instância inválido; use apenas letras, números, ponto, hífen, sublinhado e dois-pontos.'; return 1; }
  [[ "${EXATO_TERAMIND_ROUTER:-}" =~ ^[a-zA-Z0-9._:-]*$ ]] || { say 'Formato de router inválido; não use espaços nem metacaracteres.'; return 1; }
}
exato_teramind_router() {
  # Mesmos defaults de compute_router() no deploy.sh do pacote validado.
  if [ -n "${EXATO_TERAMIND_ROUTER:-}" ]; then printf '%s\n' "$EXATO_TERAMIND_ROUTER"
  elif [ "${EXATO_TERAMIND_INSTANCE:-}" = onsite ]; then printf '192.168.1.100\n'
  else printf 'rt.teramind.co\n'; fi
}
exato_teramind_configured() {
  local file="${1:-${EXATO_ROOT:-}/etc/teramind.conf}"
  [ -s "$file" ] || return 1
  awk -v instance="${EXATO_TERAMIND_INSTANCE:-}" -v router="$(exato_teramind_router)" '
    {sub(/\r$/, ""); line=$0; gsub(/^[ \t]+|[ \t]+$/, "", line)}
    line ~ /^[#;]/ {next}
    line ~ /^\[/ {section=(line=="[server_connection]"); next}
    section && line ~ /=/ {
      key=line; sub(/[ \t]*=.*/, "", key)
      value=line; sub(/^[^=]*=[ \t]*/, "", value)
      if(key=="instance") {instances++; actual_instance=value}
      if(key=="router") {routers++; actual_router=value}
    }
    END {exit !(instances==1 && routers==1 && actual_instance==instance && actual_router==router)}
  ' "$file"
}
exato_teramind_ca() {
  local action=$1 cert=${2:-${EXATO_ROOT:-}/var/lib/tmagent/certs/quick-web-proxy.cer}
  local fingerprint subject dir anchor actual found=false changed=false result=0
  local stale=()
  [ -s "$cert" ] || return 1
  fingerprint="$(openssl x509 -in "$cert" -noout -fingerprint -sha256)" || return 1
  subject="$(openssl x509 -in "$cert" -noout -subject -nameopt RFC2253)" || return 1
  dir="$(mktemp -d)" || return 1
  # Exporta somente âncoras confiáveis. O assunto identifica possíveis versões
  # antigas; apenas o SHA256 do certificado comprova que a CA atual está instalada.
  if ! trust extract --filter=ca-anchors --format=pem-directory --purpose=server-auth --overwrite "$dir"; then
    chmod u+w "$dir"
    rm -rf -- "$dir"; return 1
  fi
  # p11-kit fecha o diretório exportado com modo 555; reabre apenas o temporário
  # privado para permitir limpeza também nos testes executados sem root.
  chmod u+w "$dir"
  for anchor in "$dir"/*; do
    [ -f "$anchor" ] || continue
    if ! actual="$(openssl x509 -in "$anchor" -noout -fingerprint -sha256)"; then
      rm -rf -- "$dir"; return 1
    fi
    if [ "$actual" = "$fingerprint" ]; then
      found=true
    elif [ "$(openssl x509 -in "$anchor" -noout -subject -nameopt RFC2253)" = "$subject" ]; then
      stale+=("$anchor")
    fi
  done
  if [ "$action" = ready ]; then
    [ "$found" = true ] || result=1
  else
    # Instala a nova CA antes de retirar as versões antigas do mesmo assunto.
    if [ "$found" = false ]; then
      if trust anchor --store "$cert"; then changed=true; else result=1; fi
    fi
    if [ "$result" -eq 0 ]; then
      for anchor in "${stale[@]}"; do
        if trust anchor --remove "$anchor"; then changed=true; else result=1; fi
      done
    fi
    if [ "$changed" = true ]; then update-ca-trust extract || result=1; fi
  fi
  rm -rf -- "$dir"
  return "$result"
}
exato_teramind_ca_ready() { exato_teramind_ca ready "$@"; }
exato_teramind_ca_repair() { exato_teramind_ca repair "$@"; }
exato_install_env() {
  local dir="${EXATO_ROOT:-}/etc/tmagent"
  exato_teramind_validate || return 1
  mkdir -p -- "$dir"
  chmod 700 "$dir"
  # printf %q impede execução de conteúdo quando o hook faz source do arquivo.
  {
    printf 'TMINSTANCE=%q\n' "$EXATO_TERAMIND_INSTANCE"
    printf 'TMROUTER=%q\n' "${EXATO_TERAMIND_ROUTER:-}"
  } | exato_write "$dir/install.env" 600
  if [ "$EUID" -eq 0 ]; then chown root:root "$dir" "$dir/install.env"; fi
  say 'Instância definida; valor omitido para não expor o tenant.'
}
exato_admin_ready() {
  local admin=$1 work=$2 group=$3 entry state aging field expiry deadline now
  [ "$admin" != "$work" ] || { say 'Admin e usuário de trabalho são iguais; preservando sudo.'; return 1; }
  entry="$(getent passwd "$admin")" || { say 'Admin ausente; preservando sudo.'; return 1; }
  [ "$(cut -d: -f3 <<<"$entry")" != 0 ] || { say 'Admin deve ser uma conta separada do root.'; return 1; }
  case "${entry##*:}" in
    */nologin|*/false) say 'Admin sem shell de login; preservando sudo.'; return 1 ;;
  esac
  state="$(passwd -S "$admin" 2>/dev/null | awk '{print $2}')" || return 1
  [ "$state" = P ] || [ "$state" = PS ] || { say 'Admin bloqueado ou sem senha utilizável; preservando sudo.'; return 1; }
  # A senha pode existir e mesmo assim não permitir login por expiração.
  # LC_ALL=C estabiliza os nomes e datas sem depender do idioma da estação.
  aging="$(LC_ALL=C chage -l "$admin" 2>/dev/null)" || {
    say 'Não foi possível conferir expiração do admin; preservando sudo.'; return 1;
  }
  now="$(date +%s)"
  for field in 'Account expires' 'Password expires' 'Password inactive'; do
    expiry="$(awk -F: -v field="$field" '{key=$1; gsub(/^[ \t]+|[ \t]+$/, "", key); if(key==field) {sub(/^[^:]*:[ \t]*/, ""); print; exit}}' <<<"$aging")"
    [ "$expiry" != never ] || continue
    if [ -z "$expiry" ] || ! deadline="$(LC_ALL=C date -d "$expiry" +%s 2>/dev/null)" || [ "$deadline" -le "$now" ]; then
      say 'Conta ou senha do admin expirada, ou expiração não verificável; preservando sudo.'; return 1
    fi
  done
  [[ " $(id -nG "$admin") " == *" $group "* ]] || { say 'Admin fora do grupo administrativo; preservando sudo.'; return 1; }
}
exato_sudoers_inspect() {
  # Junta linhas físicas antes da análise e conserva a linha inicial para o
  # diagnóstico. Regras continuadas com o usuário exigem revisão manual.
  awk -v user="$EXATO_USER" -v main="${EXATO_ROOT:-}/etc/sudoers" '
    function named(line, pos, before, after) {
      while ((pos=index(line,user))) {
        before=(pos==1 ? "" : substr(line,pos-1,1))
        after=substr(line,pos+length(user),1)
        if (before !~ /[[:alnum:]_.%$-]/ && after !~ /[[:alnum:]_.$-]/) return 1
        line=substr(line,pos+length(user))
      }
      return 0
    }
    function uncomment(line, i, char, escaped) {
      for (i=1;i<=length(line);i++) {
        char=substr(line,i,1)
        if (char=="#" && !escaped && substr(line,i+1,1) !~ /[0-9]/) {
          if (i==1 && line ~ /^#include(dir)?[ \t]/) continue
          return substr(line,1,i-1)
        }
        if (char=="\\") escaped=!escaped; else escaped=0
      }
      return line
    }
    function refuse(number) {
      printf "[exato] %s:%d: referência a %s exige correção manual; preservando sudo.\n", FILENAME,number,user
      unsafe=1
    }
    function inspect(line, number, continued, rest) {
      sub(/^[ \t]+/,"",line)
      line=uncomment(line)
      sub(/[ \t]+$/,"",line)
      if (line=="") return
      if (named(line)) {
        rest=substr(line,length(user)+1)
        if (FILENAME==main || continued || substr(line,1,length(user))!=user ||
            rest !~ /^[ \t]+[^=]+=/ || rest ~ /^[ \t]*,/ || named(rest)) {refuse(number); return}
        candidate=number
      } else if (line !~ /^Defaults([ \t:@>!]|$)/ && !other) other=number
    }
    {
      line=$0; sub(/\r$/,"",line)
      if (logical=="") start=NR
      logical=logical line
      tail=line; slashes=0
      while (sub(/\\$/,"",tail)) slashes++
      if (slashes%2) {sub(/\\$/,"",logical); logical=logical " "; continued=1; next}
      inspect(logical,start,continued); logical=""; continued=0
    }
    END {
      if (logical!="") inspect(logical,start,1)
      if (candidate && other && !unsafe) refuse(other)
      if (unsafe) exit 2
      if (!candidate) exit 1
    }
  ' "$1"
}
# Extrai diretivas após juntar continuações, mantendo a linha do diagnóstico.
exato_sudoers_directives() {
  awk '
    function inspect(s, n) {
      sub(/^[ \t]+/, "", s)
      if (s ~ /^[@#]include(dir)?[ \t]/) {
        kind=s; sub(/[ \t].*/, "", kind)
        sub(/^[^ \t]+[ \t]+/, "", s)
        if (s ~ /^"/ && substr(s,2) !~ /"/) {
          printf "%d\tinvalid\t%s\n", n, s
          return
        }
        if (s ~ /^"/) {sub(/^"/, "", s); sub(/".*/, "", s)}
        else sub(/[ \t#].*/, "", s)
        if (index(s, "\\") || index(s, "\"")) kind="invalid"
        printf "%d\t%s\t%s\n", n, kind, s
      }
    }
    {
      s=$0; sub(/\r$/, "", s)
      if (logical=="") start=NR
      logical=logical s
      tail=s; slashes=0
      while (sub(/\\$/, "", tail)) slashes++
      if (slashes%2) {sub(/\\$/, "", logical); logical=logical " "; next}
      inspect(logical,start); logical=""
    }
    END {if (logical!="") inspect(logical,start)}
  ' "$1"
}
exato_sudoers_policy_safe() {
  local base="${EXATO_ROOT:-}/etc" file name number kind target resolved candidate identity json index
  local files=()
  local queue=("${EXATO_ROOT:-}/etc/sudoers")
  local -A seen=()
  for file in "$base"/sudoers.d/*; do
    name=${file##*/}
    case "$name" in *.*|*~) continue ;; esac
    [ ! -f "$file" ] || queue+=("$file")
  done
  while [ "${#queue[@]}" -gt 0 ]; do
    file=${queue[0]}; queue=("${queue[@]:1}")
    identity=$(realpath -m -- "$file") || return 1
    [ -z "${seen[$identity]:-}" ] || continue
    seen[$identity]=1
    [ -f "$file" ] || continue
    files+=("$file")
    while IFS=$'\t' read -r number kind target; do
      if [ "$kind" = invalid ]; then
        say "$file:$number: include com escape ou aspas inválidas exige correção manual; preservando sudo."
        return 1
      fi
      if [[ "$target" == *%h* ]]; then
        say "$file:$number: include com %h exige correção manual; preservando sudo."
        return 1
      fi
      if [[ "$target" = /* ]]; then resolved=$target
      else resolved="${file%/*}/$target"; fi
      identity=$(realpath -m -- "$resolved") || return 1
      case "$kind" in
        *includedir)
          if [ "$identity" != "$(realpath -m -- "$base/sudoers.d")" ]; then
            say "$file:$number: includedir externo exige correção manual; preservando sudo."
            return 1
          fi ;;
        *)
          for candidate in "$@"; do
            if [ "$identity" = "$(realpath -m -- "$candidate")" ] || [ "${target##*/}" = "${candidate##*/}" ]; then
              say "$file:$number: include do arquivo $candidate exige correção manual; preservando sudo."
              return 1
            fi
          done
          queue+=("$resolved") ;;
      esac
    done < <(exato_sudoers_directives "$file")
  done
  # O parser do sudo interpreta Defaults. Cada fragmento é lido separadamente,
  # pois includedir pode ser ignorado quando seu dono não é root nos testes.
  # Visita os alvos antes dos pais para identificar o arquivo da diretiva.
  for ((index=${#files[@]}-1; index>=0; index--)); do
    file=${files[index]}
    if ! json=$("${EXATO_CVTSUDOERS:-cvtsudoers}" -f json "$file" 2>/dev/null); then
      say "$file: falha ao analisar com cvtsudoers; preservando sudo."
      return 1
    fi
    if grep -Eq '(^|[^\\])"(rootpw|targetpw|runaspw)"[[:space:]]*:[[:space:]]*true' <<<"$json"; then
      say "$file: Defaults exige senha de outra conta; preservando sudo."
      return 1
    fi
  done
}
exato_admin_policy_ready() {
  local listing command visudo
  visudo=$(PATH=/usr/sbin:/usr/bin:/sbin:/bin command -v visudo) || {
    say 'visudo ausente; retirada recusada.'; return 1;
  }
  listing=$(LC_ALL=C "${EXATO_SUDO:-sudo}" -l -U "$EXATO_ADMIN" 2>&1) || return 1
  grep -Eq '^[[:space:]]*\(ALL([[:space:]]*:[[:space:]]*ALL)?\)[[:space:]]+([A-Z_]+:[[:space:]]*)*ALL[[:space:]]*$' <<<"$listing" || return 1
  if ! awk '
    /^Matching Defaults entries/ {defaults=1; next}
    /^Runas and Command-specific defaults for / {defaults=1; next}
    /^User .* may run/ {defaults=0}
    defaults {
      line=$0
      sub(/^[ \t]*Defaults[^ \t]*[ \t]+/, "", line)
      n=split(line,opts,",")
      for(i=1;i<=n;i++) {
        gsub(/^[ \t]+|[ \t]+$/, "", opts[i])
        negations=0
        while (sub(/^!/, "", opts[i])) negations++
        if(negations%2==0 && opts[i] ~ /^(rootpw|targetpw|runaspw)$/) exit 1
      }
    }
  ' <<<"$listing"; then
    say 'Defaults do admin exige senha de outra conta; retirada recusada.'
    return 1
  fi
  for command in /usr/bin/true /usr/bin/bash "$visudo"; do
    LC_ALL=C "${EXATO_SUDO:-sudo}" -l -U "$EXATO_ADMIN" "$command" >/dev/null 2>&1 || return 1
  done
}
exato_restore_sudoers() {
  local index result=0
  for index in "${!EXATO_SUDOERS_ORIGINALS[@]}"; do
    # Se a renomeação ainda não ocorreu, o backup é só um placeholder.
    if [ -e "${EXATO_SUDOERS_ORIGINALS[$index]}" ]; then
      rm -f -- "${EXATO_SUDOERS_BACKUPS[$index]}" || result=1
    elif ! mv -T -- "${EXATO_SUDOERS_BACKUPS[$index]}" "${EXATO_SUDOERS_ORIGINALS[$index]}"; then
      say "Falha ao restaurar ${EXATO_SUDOERS_ORIGINALS[$index]}; recupere ${EXATO_SUDOERS_BACKUPS[$index]} manualmente."
      result=1
    fi
  done
  return "$result"
}
exato_neutralize_sudoers() {
  local base="${EXATO_ROOT:-}/etc" file status index
  local candidates=()
  EXATO_SUDOERS_ORIGINALS=() EXATO_SUDOERS_BACKUPS=()
  if ! "${EXATO_VISUDO:-visudo}" -c -f "$base/sudoers" >/dev/null 2>&1; then
    say 'Sudoers inválido antes da alteração; preservando sudo.'; return 1
  fi
  # Analisa tudo antes da primeira alteração. Nunca edita /etc/sudoers.
  for file in "$base/sudoers" "$base"/sudoers.d/*; do
    [ -f "$file" ] || continue
    if [ "$file" != "$base/sudoers" ]; then
      case "${file##*/}" in *.*|*~|90-exato-admin) continue ;; esac
    fi
    if exato_sudoers_inspect "$file"; then candidates+=("$file")
    else
      status=$?
      [ "$status" -eq 1 ] || return 1
    fi
  done
  exato_sudoers_policy_safe "${candidates[@]}" || return 1
  for file in "${candidates[@]}"; do
    # O ponto e o subdiretório excluem os backups de @includedir. Cada arquivo
    # sai inteiro por uma única renomeação, preservando inode, dono e permissões.
    mkdir -p "$base/sudoers.d/.disabled" && chmod 700 "$base/sudoers.d/.disabled" || return 1
    index=${#EXATO_SUDOERS_ORIGINALS[@]}
    EXATO_SUDOERS_ORIGINALS+=("$file") EXATO_SUDOERS_BACKUPS+=("")
    # A atribuição termina antes de Bash atender um sinal recebido no mktemp.
    EXATO_SUDOERS_BACKUPS[index]="$(mktemp "$base/sudoers.d/.disabled/${file##*/}.exato.XXXXXX")" || return 1
    mv -T -- "$file" "${EXATO_SUDOERS_BACKUPS[$index]}" || return 1
  done
}
exato_work_sudo_revoked() {
  local listing status=0
  listing="$(LC_ALL=C "${EXATO_SUDO:-sudo}" -l -U "$EXATO_USER" 2>&1)" || status=$?
  if grep -Eq '\([[:space:]]*ALL' <<<"$listing"; then return 1; fi
  # sudo retorna 1 também para a recusa esperada. Outros erros não comprovam
  # ausência de concessões e precisam provocar restauração.
  [ "$status" -eq 0 ] || { [ "$status" -eq 1 ] && \
    grep -Fq "User $EXATO_USER is not allowed to run sudo on " <<<"$listing"; }
}
exato_sudo_traps_restore() {
  trap - INT TERM HUP EXIT
  eval "$saved_traps"
}
exato_sudo_rollback() {
  trap '' INT TERM HUP
  local group
  [ "$EXATO_SUDO_ROLLED_BACK" = false ] || return 0
  EXATO_SUDO_ROLLED_BACK=true
  exato_restore_sudoers || EXATO_SUDO_ROLLBACK_RESULT=1
  for group in "${EXATO_SUDO_REMOVED_GROUPS[@]}"; do
    if ! "${EXATO_USERMOD:-usermod}" -aG "$group" "$EXATO_USER"; then
      say "Falha ao restaurar o grupo $group; corrija a associação manualmente."; EXATO_SUDO_ROLLBACK_RESULT=1
    fi
  done
}
exato_sudo_interrupted() {
  trap - EXIT
  exato_sudo_rollback
  exit 1
}
exato_drop_sudo() {
  exato_admin_ready "$EXATO_ADMIN" "$EXATO_USER" "$EXATO_ADMIN_GROUP" || return 0
  local group memberships failed=false result=0 saved_traps
  # EXIT por errexit pode executar depois de Bash desfazer os escopos locais.
  # O diário precisa continuar acessível até a conclusão da transação.
  EXATO_SUDO_REMOVED_GROUPS=() EXATO_SUDO_ROLLED_BACK=false EXATO_SUDO_ROLLBACK_RESULT=0
  EXATO_SUDOERS_ORIGINALS=() EXATO_SUDOERS_BACKUPS=()
  saved_traps=$(trap -p INT TERM HUP EXIT)
  trap exato_sudo_interrupted INT TERM HUP EXIT
  if ! exato_neutralize_sudoers; then
    failed=true
  elif ! exato_admin_policy_ready; then
    say 'Admin sem concessão integral confirmada por sudo -l; retirada recusada.'
    failed=true
  elif ! memberships="$(id -nG "$EXATO_USER")"; then
    say 'Não foi possível consultar os grupos; retirada recusada.'
    failed=true
  else
    # Esta é a única remoção de privilégio da árvore inteira, chamada por 99.
    for group in wheel sudo; do
      if getent group "$group" >/dev/null && [[ " $memberships " == *" $group "* ]]; then
        # Registra antes da chamada para restaurar inclusive uma falha parcial.
        EXATO_SUDO_REMOVED_GROUPS+=("$group")
        if ! "${EXATO_GPASSWD:-gpasswd}" -d "$EXATO_USER" "$group"; then failed=true; break; fi
      fi
    done
    if ! exato_work_sudo_revoked; then
      say 'sudo -l não confirmou a retirada das concessões (ALL) do funcionário.'; failed=true
    fi
    if ! "${EXATO_VISUDO:-visudo}" -c -f "${EXATO_ROOT:-}/etc/sudoers" >/dev/null 2>&1; then
      say 'Sudoers inválido após retirar os grupos.'; failed=true
    fi
  fi
  if [ "$failed" = true ]; then
    exato_sudo_rollback
    result=$EXATO_SUDO_ROLLBACK_RESULT
    "${EXATO_VISUDO:-visudo}" -c -f "${EXATO_ROOT:-}/etc/sudoers" >/dev/null 2>&1 || result=1
    if [ "$result" -eq 0 ]; then say 'Retirada recusada; arquivos e grupos originais preservados ou restaurados.'
    else say 'Restauração incompleta; revisão administrativa manual obrigatória.'; fi
    exato_sudo_traps_restore
    return 1
  fi
  say 'Concessões conferidas por sudo -l e visudo; faça logout para renovar os grupos.'
  exato_sudo_traps_restore
}
exato_user_command() {
  local uid runtime socket signature omarchy_path
  local session_env=()
  uid="$(id -u "$EXATO_USER")"
  runtime="${EXATO_ROOT:-}/run/user/$uid"
  omarchy_path="${OMARCHY_PATH:-}"
  if [ -z "$omarchy_path" ] && [ -d /usr/share/omarchy ]; then omarchy_path=/usr/share/omarchy; fi
  if [ -n "$omarchy_path" ]; then session_env+=("OMARCHY_PATH=$omarchy_path"); fi
  for socket in "$runtime"/wayland-[0-9]*; do
    if [ -S "$socket" ] && [[ "${socket##*/}" =~ ^wayland-[0-9]+$ ]]; then
      session_env+=("WAYLAND_DISPLAY=${socket##*/}"); break
    fi
  done
  if [ -d "$runtime/hypr" ]; then
    signature="$(find "$runtime/hypr" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' | sort -nr | sed -n '1s/^[^ ]* //p')"
    if [ -n "$signature" ]; then session_env+=("HYPRLAND_INSTANCE_SIGNATURE=$signature"); fi
  fi
  # O sudo pode descartar o ambiente gráfico; recupera a sessão do funcionário,
  # sem herdar display ou instância de outra conta que iniciou a manutenção.
  runuser -u "$EXATO_USER" -- env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
    XDG_RUNTIME_DIR="$runtime" DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" "${session_env[@]}" "$@"
}
exato_service_off() {
  local unit=$1 state
  state="$(systemctl show -p LoadState --value "$unit")"
  [ "$state" != not-found ] || return 0
  if systemctl is-active --quiet "$unit" || systemctl is-enabled --quiet "$unit"; then
    systemctl disable --now "$unit"
    say "$unit desativado para fechar o acesso remoto."
  else
    say "$unit já está desativado."
  fi
}
# Detecta o mapper LUKS mesmo quando o root passa antes por LVM.
exato_trim_probe() {
  local src disk
  src="$(findmnt -no SOURCE / | sed 's/\[.*//')"
  EXATO_LUKS_NAME="$(lsblk -snro NAME,TYPE "$src" | awk '$2=="crypt" {print $1; exit}')"
  [ -n "$EXATO_LUKS_NAME" ] || { say 'Root fora de LUKS; TRIM criptografado não se aplica.'; return 1; }
  export EXATO_LUKS_SOURCE="/dev/mapper/$EXATO_LUKS_NAME"
  disk="$(lsblk -snro NAME,TYPE "$src" | awk '$2=="disk" {d=$1} END {print d}')"
  if [ -z "$disk" ] || [ "$(lsblk -dno DISC-MAX "/dev/$disk" | tr -d ' ')" = 0B ]; then
    say 'Disco sem TRIM; nada a fazer.'; return 1
  fi
}
