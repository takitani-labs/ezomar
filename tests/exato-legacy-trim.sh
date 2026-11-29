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
export EXATO_TEST_LIMINE="$TMP/limine"
printf 'KERNEL_CMDLINE="cryptdevice=UUID=teste:root:allow-discards rw"\n' >"$TMP/limine"
cat >"$TMP/bin/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '/dev/mapper/root[/@]\n'
MOCK
cat >"$TMP/bin/lsblk" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = -snro ]; then printf 'root crypt\nnvme0n1 disk\n'; else printf '2T\n'; fi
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
cat >"$TMP/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '[exato][teste] Sudo inesperado no caminho sem alterações.\n' >&2
exit 99
MOCK
chmod +x "$TMP/bin/"*
PATH="$TMP/bin:$PATH" EZOMAR_LUKS_TRIM=true bash "$ROOT/install/apps/77-luks-trim.sh" </dev/null >"$TMP/log" || fail '77 falhou no caminho já configurado'
grep -q 'já atravessa' "$TMP/log" || fail '77 não confirmou no-op'
echo '[exato][teste] No-op do módulo 77 (simulado): ok'
