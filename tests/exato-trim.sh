#!/usr/bin/env bash
set -euo pipefail

# Arquivos temporários exercitam as mesmas edições usadas pelos dois perfis.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=install/lib/luks-trim.sh
. "$ROOT/install/lib/luks-trim.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { echo "[exato][teste] FALHOU: $*" >&2; exit 1; }
cat >"$TMP/limine" <<'CONF'
KERNEL_CMDLINE[default]+="cryptdevice=UUID=abc:root root=/dev/mapper/root rw"
KERNEL_CMDLINE[extra]="cryptdevice=PARTUUID=def:other rw"
# cryptdevice=UUID=abc:root não deve mudar
KERNEL_CMDLINE[flags]="cryptdevice=UUID=abc:root:foo,bar rw"
CONF
cp "$TMP/limine" "$TMP/original"
ln "$TMP/limine" "$TMP/old-inode"
chmod 640 "$TMP/limine"
metadata="$(stat -c '%a:%u:%g' "$TMP/limine")"
luks_limine_edit "$TMP/limine" root || fail 'edição Limine'
cmp -s "$TMP/old-inode" "$TMP/original" || fail 'truncou inode original em vez de renomear'
[ "$(stat -c '%a:%u:%g' "$TMP/limine")" = "$metadata" ] || fail 'não preservou modo/dono'
grep -Fq 'cryptdevice=UUID=abc:root:allow-discards root=' "$TMP/limine" || fail 'não acrescentou flag'
grep -Fxq 'KERNEL_CMDLINE[flags]="cryptdevice=UUID=abc:root:foo,bar rw"' "$TMP/limine" || fail 'alterou terceiro campo preexistente'
grep -Fxq 'KERNEL_CMDLINE[extra]="cryptdevice=PARTUUID=def:other rw"' "$TMP/limine" || fail 'mudou outro mapper'
grep -Fxq '# cryptdevice=UUID=abc:root não deve mudar' "$TMP/limine" || fail 'mudou comentário'
cp "$TMP/limine" "$TMP/expected"
before="$(stat -c '%i:%Y' "$TMP/limine")"
luks_limine_edit "$TMP/limine" root
cmp -s "$TMP/limine" "$TMP/expected" || fail 'Limine não idempotente'
[ "$(stat -c '%i:%Y' "$TMP/limine")" = "$before" ] || fail 'reescreveu no-op Limine'
if luks_limine_edit "$TMP/limine" absent; then fail 'aceitou mapper ausente'; fi
cmp -s "$TMP/limine" "$TMP/expected" || fail 'alterou arquivo sem match'
cat >"$TMP/crypttab" <<'CONF'
# root UUID=ignorado none luks
root UUID=abc none luks,initramfs # manter comentário
keyroot UUID=def /etc/keys/root.key luks
plain UUID=ghi none
empty UUID=jkl none none
other UUID=mno none luks
CONF
for name in root keyroot plain empty; do luks_crypttab_edit "$TMP/crypttab" "$name" || fail "crypttab $name"; done
grep -Fxq 'root UUID=abc none luks,initramfs,discard # manter comentário' "$TMP/crypttab" || fail 'perdeu opções/comentário'
grep -Fxq 'keyroot UUID=def /etc/keys/root.key luks,discard' "$TMP/crypttab" || fail 'perdeu keyfile'
grep -Fxq 'plain UUID=ghi none discard' "$TMP/crypttab" || fail 'linha sem opções'
grep -Fxq 'empty UUID=jkl none discard' "$TMP/crypttab" || fail 'opção none'
grep -Fxq 'other UUID=mno none luks' "$TMP/crypttab" || fail 'mudou outro volume'
cp "$TMP/crypttab" "$TMP/expected"
for name in root keyroot plain empty; do luks_crypttab_edit "$TMP/crypttab" "$name"; done
cmp -s "$TMP/crypttab" "$TMP/expected" || fail 'crypttab não idempotente'
printf 'root\tUUID=abc\t/key\tluks\t# manter\n' >"$TMP/tabs"
luks_crypttab_edit "$TMP/tabs" root
printf 'root\tUUID=abc\t/key\tluks,discard\t# manter\n' >"$TMP/expected"
cmp -s "$TMP/tabs" "$TMP/expected" || fail 'perdeu tabulações'
# Campos opcionais e aspas simples não podem ser absorvidos pela opção.
printf "KERNEL_CMDLINE='cryptdevice=UUID=abc:root'\n" >"$TMP/quoted"
luks_limine_edit "$TMP/quoted" root
printf "KERNEL_CMDLINE='cryptdevice=UUID=abc:root:allow-discards'\n" >"$TMP/expected"
cmp -s "$TMP/quoted" "$TMP/expected" || fail 'aspas simples alteradas'
printf 'root UUID=abc none # comentário\n' >"$TMP/comment"
luks_crypttab_edit "$TMP/comment" root
grep -Fxq 'root UUID=abc none discard # comentário' "$TMP/comment" || fail 'comentário interpretado como opção'
# Uma falha de rename não pode apagar nem alterar a configuração de boot.
mkdir "$TMP/bin"
cat >"$TMP/bin/mv" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
exit 1
MOCK
chmod +x "$TMP/bin/mv"
printf 'root UUID=abc none luks\n' >"$TMP/failure"
cp "$TMP/failure" "$TMP/expected"
if PATH="$TMP/bin:$PATH" luks_crypttab_edit "$TMP/failure" root; then fail 'ignorou falha de rename'; fi
cmp -s "$TMP/failure" "$TMP/expected" || fail 'falha de rename alterou arquivo'
leftovers=("$TMP"/failure.exato.*)
[ ! -e "${leftovers[0]}" ] || fail 'deixou temporário após falha'
echo '[exato][teste] TRIM: ok'
