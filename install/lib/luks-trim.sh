#!/usr/bin/env bash
set -euo pipefail

# Edições de texto isoladas: não consultam discos nem exigem root, permitindo
# ensaiar boot e crypttab sem tocar no sistema. Mantém conteúdo e mtime no no-op.
luks_edit() {
  local kind=$1 file=$2 name=$3 tmp
  tmp="$(mktemp "${file}.exato.XXXXXX")" || return 1
  if ! awk -v kind="$kind" -v name="$name" '
    /^[[:space:]]*#/ { print; next }
    kind == "limine" {
      rest=$0; out=""
      while (match(rest, /cryptdevice=[^[:space:]"\047]+/)) {
        prefix=substr(rest,1,RSTART-1); token=substr(rest,RSTART,RLENGTH)
        rest=substr(rest,RSTART+RLENGTH)
        n=split(token,a,":")
        if (a[2]==name) {
          found=1
          if (n<3) token=token ":allow-discards"
          # O módulo 77 antigo só alterava o mapper sem terceiro campo.
          # Opções preexistentes pertencem ao operador e ficam intocadas.
        }
        out=out prefix token
      }
      print out rest; next
    }
    kind == "crypttab" && $1 == name {
      found=1
      if (NF<3) { invalid=1; print; next }
      if (NF==3) { print $0 " discard"; next }
      if (("," $4 ",") ~ /,discard,/) { print; next }
      # Substitui só o quarto campo; preserva chave, comentários e espaçamento.
      pos=1; rest=$0
      for(i=1;i<=4;i++) {
        match(rest,/[^[:space:]]+/)
        pos+=RSTART-1
        if(i==4) break
        pos+=RLENGTH; rest=substr($0,pos)
      }
      if ($4 ~ /^#/) {
        print substr($0,1,pos-1) "discard " substr($0,pos); next
      }
      option=($4=="none" || $4=="-" ? "discard" : $4 ",discard")
      print substr($0,1,pos-1) option substr($0,pos+RLENGTH); next
    }
    {print}
    END {if(!found || invalid) exit 1}
  ' "$file" >"$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f -- "$tmp"
  else
    # Renomeia no mesmo filesystem: uma falha nunca deixa o boot truncado.
    if ! chown --reference="$file" "$tmp" || ! chmod --reference="$file" "$tmp" || ! mv -f -- "$tmp" "$file"; then
      rm -f -- "$tmp"
      return 1
    fi
  fi
}
luks_limine_edit() { luks_edit limine "$1" "$2"; }
luks_crypttab_edit() { luks_edit crypttab "$1" "$2"; }
