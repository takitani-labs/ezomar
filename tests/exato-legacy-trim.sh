#!/usr/bin/env bash
set -euo pipefail

# Simula um root com discard já habilitado para provar que 77 não chega ao sudo.
# A execução real depende do device node que alguns sandboxes não expõem.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
# Exercita a mesma chamada de biblioteca que 77 passa ao bash privilegiado.
# O no-op abaixo, sozinho, nem chegaria a carregar a biblioteca compartilhada.
printf 'KERNEL_CMDLINE="cryptdevice=UUID=teste:root rw"\n' >"$TMP/edit-limine"
bash -c '. "$1"; luks_limine_edit "$2" "$3"' _ \
  "$ROOT/install/lib/luks-trim.sh" "$TMP/edit-limine" root || fail 'biblioteca usada por 77 falhou'
grep -Fq 'cryptdevice=UUID=teste:root:allow-discards rw' "$TMP/edit-limine" || fail 'biblioteca não editou o boot'
printf 'KERNEL_CMDLINE="cryptdevice=UUID=teste:root:outra-opcao rw"\n' >"$TMP/edit-limine"
cp "$TMP/edit-limine" "$TMP/expected"
bash -c '. "$1"; luks_limine_edit "$2" "$3"' _ \
  "$ROOT/install/lib/luks-trim.sh" "$TMP/edit-limine" root || fail 'terceiro campo recusado'
cmp -s "$TMP/edit-limine" "$TMP/expected" || fail 'mudou semântica antiga do terceiro campo'
mkdir "$TMP/bin"
# Tudo que 77 lê do sistema vem destes arquivos e variáveis, nunca da máquina
# que roda o teste: limine e cmdline por wrapper de grep e awk, discos por mock.
export EXATO_TEST_LIMINE="$TMP/limine" EXATO_TEST_CMDLINE="$TMP/cmdline"
export EXATO_TEST_SUDO_LOG="$TMP/sudo.log"
cat >"$TMP/bin/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '/dev/mapper/root[/@]\n'
MOCK
cat >"$TMP/bin/lsblk" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = -snro ]; then
  printf 'root crypt\nnvme0n1 disk\n'
elif [ "${*: -1}" = /dev/mapper/root ]; then
  printf '%s\n' "${EXATO_TEST_LIVE:-2T}"
else
  printf '2T\n'
fi
MOCK
cat >"$TMP/bin/grep" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
args=()
for arg in "$@"; do
  if [ "$arg" = /etc/default/limine ]; then args+=("$EXATO_TEST_LIMINE"); else args+=("$arg"); fi
done
exec /usr/bin/grep "${args[@]}"
MOCK
cat >"$TMP/bin/awk" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
args=()
for arg in "$@"; do
  if [ "$arg" = /proc/cmdline ]; then args+=("$EXATO_TEST_CMDLINE"); else args+=("$arg"); fi
done
exec /usr/bin/awk "${args[@]}"
MOCK
# O sudo nunca executa nada: os argumentos de 77 trazem o /etc/default/limine
# de verdade. Só registra; fora do caminho de edição, ainda derruba o módulo.
cat >"$TMP/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$EXATO_TEST_SUDO_LOG"
[ "${EXATO_TEST_SUDO:-deny}" = log ] && exit 0
printf '[exato][teste] Sudo inesperado no caminho sem alterações.\n' >&2
exit 99
MOCK
chmod +x "$TMP/bin/"*

# run77 <conteúdo do limine, ou - para arquivo ausente> <cmdline do boot>
#       <DISC-MAX do mapper> [deny|log para o sudo]
run77() {
  rm -f -- "$TMP/limine" "$TMP/sudo.log"
  [ "$1" = - ] || printf '%s\n' "$1" >"$TMP/limine"
  printf '%s\n' "$2" >"$TMP/cmdline"
  rc=0
  PATH="$TMP/bin:$PATH" EZOMAR_LUKS_TRIM=true EXATO_TEST_LIVE="$3" EXATO_TEST_SUDO="${4:-deny}" \
    bash "$ROOT/install/apps/77-luks-trim.sh" </dev/null >"$TMP/log" 2>"$TMP/err" || rc=$?
}
# want <caso> <status esperado> <texto esperado na saída>
want() {
  if [ "$rc" -ne "$2" ] || ! cat "$TMP/log" "$TMP/err" | grep -Fq -- "$3"; then
    cat "$TMP/log" "$TMP/err" >&2
    fail "$1: status $rc, esperado $2 com '$3'"
  fi
}
no_sudo() { [ ! -s "$TMP/sudo.log" ] || fail "$1: chamou sudo"; }

UUID=0a1b2c3d-4e5f-6789-abcd-ef0123456789
with_flag='KERNEL_CMDLINE="cryptdevice=UUID=teste:root:allow-discards rw"'
without_flag='KERNEL_CMDLINE="cryptdevice=UUID=teste:root rw"'
other_mapper='KERNEL_CMDLINE="cryptdevice=UUID=teste:outro rw"'
boot_encrypt='quiet cryptdevice=UUID=teste:root:allow-discards,no-read-workqueue rw'
boot_sd="quiet rd.luks.name=$UUID=root rd.luks.options=$UUID=discard,no-read-workqueue rw"
boot_plain='quiet cryptdevice=UUID=teste:root rw'

run77 "$with_flag" "$boot_plain" 2T
want 'limine já com a flag' 0 'o boot já tem allow-discards'
no_sudo 'limine já com a flag'
echo '[exato][teste] No-op do módulo 77 (simulado): ok'

# Omarchy 4.6+: sem /etc/default/limine, a prova é o cmdline do boot.
run77 - "$boot_sd" 2T
want 'sem limine, rd.luks.options' 0 'o cmdline do boot já pede discard'
no_sudo 'sem limine, rd.luks.options'
run77 - "$boot_encrypt" 2T
want 'sem limine, cryptdevice no cmdline' 0 'o cmdline do boot já pede discard'
no_sudo 'sem limine, cryptdevice no cmdline'
# Opção de outro volume não vale para o root.
run77 - "quiet rd.luks.name=$UUID=root rd.luks.options=${UUID/0a1b/ffff}=discard rw" 2T
want 'sem limine, discard de outro volume' 0 'o cmdline do boot não pede discard'
no_sudo 'sem limine, discard de outro volume'
run77 - "$boot_plain" 2T
want 'sem limine, TRIM ativo sem origem' 0 'flag persistente do LUKS2'
no_sudo 'sem limine, TRIM ativo sem origem'
run77 - "$boot_plain" 0B
want 'sem limine, TRIM desligado' 1 'cryptsetup --allow-discards --persistent refresh root'
no_sudo 'sem limine, TRIM desligado'
echo '[exato][teste] 77 sem /etc/default/limine (simulado): ok'

# O limine decide o próximo boot: com a entrada lá e sem a flag, o cmdline do
# boot atual não serve de prova e o módulo tem de chegar à edição.
run77 "$without_flag" "$boot_encrypt" 2T log
want 'limine sem a flag, boot atual com discard' 0 'Boot: allow-discards no cryptdevice='
if grep -q 'já atravessa' "$TMP/log"; then fail 'limine sem a flag: cmdline do boot atual escondeu a edição'; fi
for call in 'cp /etc/default/limine /etc/default/limine.bak-trim' 'luks_limine_edit' 'limine-update'; do
  grep -Fq -- "$call" "$TMP/sudo.log" || fail "limine sem a flag: faltou sudo $call"
done
run77 "$without_flag" "$boot_plain" 0B log
want 'limine sem a flag, TRIM desligado, sem terminal' 0 'Vale a partir do próximo boot'
grep -Fq 'limine-update' "$TMP/sudo.log" || fail 'limine sem a flag, TRIM desligado: não editou o boot'
if grep -q cryptsetup "$TMP/sudo.log"; then fail 'sem terminal não pode chamar cryptsetup'; fi
# Limine sem entrada deste mapper não manda nele: aí o cmdline volta a valer.
run77 "$other_mapper" "$boot_sd" 2T
want 'limine de outro mapper, boot com discard' 0 'o cmdline do boot já pede discard'
no_sudo 'limine de outro mapper, boot com discard'
run77 "$other_mapper" "$boot_plain" 2T
want 'limine de outro mapper, boot sem discard' 1 'Não achei cryptdevice'
no_sudo 'limine de outro mapper, boot sem discard'
echo '[exato][teste] 77 com /etc/default/limine sem a flag (simulado): ok'
