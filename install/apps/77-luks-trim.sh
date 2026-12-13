#!/usr/bin/env bash
set -euo pipefail

# Deixa o TRIM atravessar a criptografia (LUKS) até o SSD.
#
# O instalador do Omarchy monta o disco com LUKS e btrfs, mas não põe
# `:allow-discards` no `cryptdevice=` do Limine. Sem isso o dm-crypt engole todo
# TRIM: o btrfs até monta com discard=async, mas o aviso de "bloco apagado"
# nunca chega ao SSD, e ele passa a tratar como ocupado tudo que já foi escrito
# um dia. O sintoma é gravação longa lenta e load alto em build pesado. A
# correção é a do PR omacom/omarchy#5332 (ainda aberto em 17/10/2026).
#
# Medido aqui em 17/10/2026 (WD_BLACK SN850X 2 TB, 76% cheio, dados aleatórios
# com O_DIRECT), antes e depois de ligar e rodar um fstrim (475 GiB avisados):
#
#   primeira gravação de 4 GB    418 MB/s  ->  1,0 GB/s
#   24 GB seguidos               681 MB/s  ->  1,5 GB/s
#
# Checa antes de mexer: se o Omarchy já tiver corrigido no instalador, o
# mapper do root já anuncia discard e o módulo só confirma e sai. É o caso do
# Omarchy 4.6.1: não existe /etc/default/limine e o cmdline do boot já vem com
# rd.luks.options=<uuid>=discard.
#
# O que ele faz quando falta:
#   1. acrescenta :allow-discards no cryptdevice= de /etc/default/limine e roda
#      limine-update. Isso vale a partir do próximo boot e não pede senha.
#   2. com terminal, liga na hora (`cryptsetup --persistent refresh`), o que
#      pede a senha do disco, a mesma da tela de boot; remonta o / com
#      discard=async e roda um fstrim inicial.
#
# Botão:
#   EZOMAR_LUKS_TRIM=false   não mexe

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

say() { echo "[ezomar][luks-trim] $*"; }

if [ "${EZOMAR_LUKS_TRIM:-true}" = false ]; then
  say "Desligado por EZOMAR_LUKS_TRIM."
  exit 0
fi

src="$(findmnt -no SOURCE / | sed 's/\[.*//')"
case "$src" in
  /dev/mapper/*) ;;
  *) say "O / não está em LUKS ($src). Nada a fazer."; exit 0 ;;
esac
name="${src#/dev/mapper/}"

# Disco por baixo sem TRIM (HD, disco virtual): não há o que repassar.
# (lsblk -s anda para baixo: mapper, partição, disco; a última linha é o disco.)
disk="$(lsblk -snro NAME,TYPE "$src" | awk '$2=="disk"{d=$1} END{print d}')"
if [ -z "$disk" ] || [ "$(lsblk -dno DISC-MAX "/dev/$disk" | tr -d ' ')" = 0B ]; then
  say "O disco físico não aceita TRIM. Nada a fazer."
  exit 0
fi

# O cmdline do boot atual já manda repassar TRIM para o mapper $1? Aceita os
# dois formatos: cryptdevice=...:nome:allow-discards (hook encrypt) e
# rd.luks.options=[<uuid>=]discard (sd-encrypt), com o UUID casado ao nome pelo
# rd.luks.name=<uuid>=nome. Opção sem UUID só vale para quem não tem uma própria.
cmdline_discard() {
  awk -v name="$1" '
    { for (i = 1; i <= NF; i++) {
        w = $i
        if (w ~ /^cryptdevice=/) {
          n = split(w, a, ":")
          if (n >= 3 && a[2] == name && ("," a[3] ",") ~ /,allow-discards,/) ok = 1
        } else if (w ~ /^(rd\.)?luks\.name=/) {
          sub(/^[^=]*=/, "", w); p = index(w, "=")
          if (p && substr(w, p + 1) == name) mine[tolower(substr(w, 1, p - 1))] = 1
        } else if (w ~ /^(rd\.)?luks\.options=/) {
          sub(/^[^=]*=/, "", w); opt[++k] = w
        }
      } }
    END {
      # Sem rd.luks.name o sd-encrypt chama o mapper de luks-<uuid>.
      if (name ~ /^luks-/) mine[tolower(substr(name, 6))] = 1
      for (j = 1; j <= k; j++) {
        o = opt[j]; p = index(o, "="); id = tolower(substr(o, 1, p - 1))
        if (p && id ~ /^[0-9a-f-]+$/ && length(id) >= 32) {
          if (id in mine) { own = 1; if (("," substr(o, p + 1) ",") ~ /,(discard|allow-discards),/) ok = 1 }
        } else if (("," o ",") ~ /,(discard|allow-discards),/) all = 1
      }
      if (all && !own) ok = 1
      exit !ok
    }' /proc/cmdline 2>/dev/null
}

conf=/etc/default/limine
live="$(lsblk -dno DISC-MAX "$src" | tr -d ' ')"
boot=no
# O status do grep separa "tem a entrada do mapper" (0) de "arquivo sem a
# entrada" (1) e de "arquivo ausente ou ilegível" (2). O último é o Omarchy
# 4.6+, que não usa $conf: a linha do kernel mora em outro lugar e este módulo
# não sabe editá-la.
found=0
grep -q "cryptdevice=[^ ]*:${name}\b" "$conf" 2>/dev/null || found=$?
if grep -q "cryptdevice=[^ ]*:${name}:[^ ]*allow-discards" "$conf" 2>/dev/null; then
  boot=yes
  why="o boot já tem allow-discards"
elif [ "$found" -ne 0 ] && cmdline_discard "$name"; then
  # /proc/cmdline conta o boot que já aconteceu; $conf decide o próximo. Por isso
  # o cmdline só serve de prova quando $conf não manda neste mapper. Com a
  # entrada lá e sem allow-discards, segue para a edição abaixo.
  boot=yes
  why="o cmdline do boot já pede discard"
fi

if [ "$live" != 0B ] && [ "$boot" = yes ]; then
  say "TRIM já atravessa o LUKS ($name, DISC-MAX $live) e $why."
  exit 0
fi

if [ "$boot" = no ]; then
  if [ "$found" -ge 2 ]; then
    if [ "$live" != 0B ]; then
      say "TRIM ativo agora ($name, DISC-MAX $live), mas $conf não existe e o cmdline do boot não pede discard." >&2
      say "Deve vir da flag persistente do LUKS2 ou do crypttab. Confira: sudo cryptsetup status $name | grep flags" >&2
      exit 0
    fi
    say "TRIM desligado no $name e $conf não existe: não sei editar o boot desta instalação; não mexo." >&2
    say "Para ligar à mão (LUKS2, vale também nos próximos boots): sudo cryptsetup --allow-discards --persistent refresh $name" >&2
    exit 1
  fi
  if [ "$found" -ne 0 ]; then
    say "Não achei cryptdevice=...:$name em $conf. Instalação diferente da do Omarchy; não mexo." >&2
    exit 1
  fi
  sudo cp "$conf" "$conf.bak-trim"
  sudo bash -c '. "$1"; luks_limine_edit "$2" "$3"' _ \
    "$SCRIPT_DIR/../lib/luks-trim.sh" "$conf" "$name"
  sudo limine-update
  say "Boot: allow-discards no cryptdevice= (backup em $conf.bak-trim)."
fi

if [ "$live" = 0B ]; then
  if [ ! -t 0 ]; then
    say "Vale a partir do próximo boot. Para ligar já, rode este módulo num terminal."
    exit 0
  fi
  say "Ligando agora: o cryptsetup vai pedir a senha do disco (a mesma do boot)."
  sudo cryptsetup --allow-discards --persistent refresh "$name"
  sudo mount -o remount,discard=async /
  sudo fstrim -v /
fi

say "Pronto: $(lsblk -dno DISC-MAX "$src" | tr -d ' ') de DISC-MAX no $name."
