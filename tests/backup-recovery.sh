#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
cleanup() { rm -rf -- "$TMP"; }
trap cleanup EXIT

# The fixtures must not depend on this machine's git config: tag.gpgsign makes
# "git tag" demand a message, and a global hooksPath runs hooks on every push.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

git_identity() {
  git -C "$1" config user.name "Ezomar recovery test"
  git -C "$1" config user.email "recovery-test@example.invalid"
}

# AI restore: the source archive intentionally contains managed files, as old
# ezarch archives can. The destination's real chezmoi source owns only leaves.
old_home="$TMP/ai-old"
new_home="$TMP/ai-new"
backup_dir="$TMP/ai-backups"
mkdir -p "$old_home/.claude/projects/demo" \
  "$old_home/.claude-profiles/exato" "$old_home/.ssh" \
  "$old_home/.config/herdr" "$old_home/.local/state/herdr"
printf 'archived conversation\n' >"$old_home/.claude/projects/demo/session.jsonl"
printf 'archived settings\n' >"$old_home/.claude/settings.json"
printf 'archived credential\n' >"$old_home/.claude-profiles/exato/.credentials.json"
printf 'archived profile settings\n' >"$old_home/.claude-profiles/exato/settings.json"
printf '%s\n' '-----BEGIN OPENSSH PRIVATE KEY-----' 'test-only' \
  '-----END OPENSSH PRIVATE KEY-----' >"$old_home/.ssh/id_test"
printf 'archived ssh config\n' >"$old_home/.ssh/config"
printf 'archived config state\n' >"$old_home/.config/herdr/x"
printf 'archived local state\n' >"$old_home/.local/state/herdr/x"

HOME="$old_home" EZOMAR_BACKUP_ONLY='.claude .claude-profiles .ssh .config/herdr .local/state/herdr' \
  bash "$ROOT/backup/backup-ai.sh" "$backup_dir" >/dev/null
ai_backup="$(find "$backup_dir" -maxdepth 1 -name 'ezomar-ai-*.tar.zst' -print -quit)"

chezmoi_source="$new_home/.local/share/chezmoi"
mkdir -p "$chezmoi_source/dot_claude" \
  "$chezmoi_source/dot_claude-profiles/exato" "$chezmoi_source/dot_ssh"
printf 'destination managed settings\n' >"$chezmoi_source/dot_claude/settings.json"
printf 'destination managed profile settings\n' \
  >"$chezmoi_source/dot_claude-profiles/exato/settings.json"
printf 'destination managed ssh config\n' >"$chezmoi_source/dot_ssh/config"
HOME="$new_home" chezmoi apply
mkdir -p "$new_home/.config/herdr" "$new_home/.local/state/herdr"
printf 'destination config state\n' >"$new_home/.config/herdr/x"
printf 'destination local state\n' >"$new_home/.local/state/herdr/x"

printf '%s\n' 'AI managed roots (unfiltered):'
HOME="$new_home" chezmoi managed --path-style absolute \
  | grep -xE "$new_home/(\.claude|\.claude-profiles|\.ssh)"
printf '%s\n' 'AI managed leaves:'
HOME="$new_home" chezmoi managed --include=files,symlinks --path-style absolute \
  | grep -xE "$new_home/(\.claude/settings\.json|\.claude-profiles/exato/settings\.json|\.ssh/config)"

HOME="$new_home" bash "$ROOT/backup/restore-ai.sh" "$ai_backup" --force

grep -Fxq 'archived conversation' "$new_home/.claude/projects/demo/session.jsonl"
grep -Fxq 'archived credential' "$new_home/.claude-profiles/exato/.credentials.json"
grep -Fxq -- '-----BEGIN OPENSSH PRIVATE KEY-----' "$new_home/.ssh/id_test"
grep -Fxq 'destination managed settings' "$new_home/.claude/settings.json"
grep -Fxq 'destination managed profile settings' \
  "$new_home/.claude-profiles/exato/settings.json"
grep -Fxq 'destination managed ssh config' "$new_home/.ssh/config"
grep -Fxq 'archived config state' "$new_home/.config/herdr/x"
grep -Fxq 'archived local state' "$new_home/.local/state/herdr/x"
pre_restore="$(find "$new_home/.ezomar-pre-restore" -mindepth 1 -maxdepth 1 -type d -print -quit)"
grep -Fxq 'destination config state' "$pre_restore/.config/herdr/x"
grep -Fxq 'destination local state' "$pre_restore/.local/state/herdr/x"
printf '%s\n' \
  "RESTORED conversation: $(<"$new_home/.claude/projects/demo/session.jsonl")" \
  "RESTORED credential: $(<"$new_home/.claude-profiles/exato/.credentials.json")" \
  "PRESERVED Claude settings: $(<"$new_home/.claude/settings.json")" \
  "PRESERVED SSH config: $(<"$new_home/.ssh/config")" \
  "DISTINCT force backups: $(<"$pre_restore/.config/herdr/x") / $(<"$pre_restore/.local/state/herdr/x")"

# WIP restore: unpushed branch, detached HEAD, unborn staged+unstaged content,
# a deep bare tag-only repo, and an untracked directory/type collision.
wip_old="$TMP/wip-old"
wip_new="$TMP/wip-new"
remotes="$TMP/remotes"
wip_backups="$TMP/wip-backups"
mkdir -p "$wip_old/work/repos/deep/nested" "$remotes"

git init --bare --quiet "$remotes/branch.git"
git clone --quiet "$remotes/branch.git" "$wip_old/work/repos/branch"
git_identity "$wip_old/work/repos/branch"
printf 'base\n' >"$wip_old/work/repos/branch/file"
git -C "$wip_old/work/repos/branch" add file
git -C "$wip_old/work/repos/branch" commit --quiet -m base
git -C "$wip_old/work/repos/branch" push --quiet -u origin HEAD:main
git --git-dir="$remotes/branch.git" symbolic-ref HEAD refs/heads/main
git -C "$wip_old/work/repos/branch" switch --quiet -c feature
printf 'feature commit\n' >"$wip_old/work/repos/branch/file"
git -C "$wip_old/work/repos/branch" commit --quiet -am feature
printf 'feature worktree\n' >>"$wip_old/work/repos/branch/file"

git init --bare --quiet "$remotes/detached.git"
git clone --quiet "$remotes/detached.git" "$wip_old/work/repos/detached"
git_identity "$wip_old/work/repos/detached"
printf 'base\n' >"$wip_old/work/repos/detached/file"
git -C "$wip_old/work/repos/detached" add file
git -C "$wip_old/work/repos/detached" commit --quiet -m base
git -C "$wip_old/work/repos/detached" push --quiet -u origin HEAD:main
git --git-dir="$remotes/detached.git" symbolic-ref HEAD refs/heads/main
git -C "$wip_old/work/repos/detached" checkout --quiet --detach
printf 'detached commit\n' >"$wip_old/work/repos/detached/file"
git -C "$wip_old/work/repos/detached" commit --quiet -am detached
detached_head="$(git -C "$wip_old/work/repos/detached" rev-parse HEAD)"

git init --quiet --initial-branch=planned "$wip_old/work/repos/unborn"
git_identity "$wip_old/work/repos/unborn"
printf 'staged\n' >"$wip_old/work/repos/unborn/file"
git -C "$wip_old/work/repos/unborn" add file
printf 'unstaged\n' >>"$wip_old/work/repos/unborn/file"

git init --bare --quiet "$remotes/conflict.git"
git clone --quiet "$remotes/conflict.git" "$wip_old/work/repos/conflict"
git_identity "$wip_old/work/repos/conflict"
printf 'base\n' >"$wip_old/work/repos/conflict/base"
git -C "$wip_old/work/repos/conflict" add base
git -C "$wip_old/work/repos/conflict" commit --quiet -m base
git -C "$wip_old/work/repos/conflict" branch -M main
git -C "$wip_old/work/repos/conflict" push --quiet -u origin HEAD:main
git --git-dir="$remotes/conflict.git" symbolic-ref HEAD refs/heads/main
mkdir -p "$wip_old/work/repos/conflict/cache"
printf 'untracked\n' >"$wip_old/work/repos/conflict/cache/item"

git init --bare --quiet "$remotes/conflict-file.git"
git clone --quiet "$remotes/conflict-file.git" "$wip_old/work/repos/conflict-file"
git_identity "$wip_old/work/repos/conflict-file"
printf 'base\n' >"$wip_old/work/repos/conflict-file/base"
git -C "$wip_old/work/repos/conflict-file" add base
git -C "$wip_old/work/repos/conflict-file" commit --quiet -m base
git -C "$wip_old/work/repos/conflict-file" branch -M main
git -C "$wip_old/work/repos/conflict-file" push --quiet -u origin HEAD:main
git --git-dir="$remotes/conflict-file.git" symbolic-ref HEAD refs/heads/main
mkdir -p "$wip_old/work/repos/conflict-file/cache"
printf 'untracked\n' >"$wip_old/work/repos/conflict-file/cache/item"

tag_seed="$TMP/tag-seed"
git init --quiet "$tag_seed"
git_identity "$tag_seed"
printf 'tag only\n' >"$tag_seed/file"
git -C "$tag_seed" add file
git -C "$tag_seed" commit --quiet -m tagged
git -C "$tag_seed" tag only-tag
git init --bare --quiet "$wip_old/work/repos/deep/nested/archive.git"
git -C "$tag_seed" push --quiet \
  "$wip_old/work/repos/deep/nested/archive.git" refs/tags/only-tag

HOME="$wip_old" EZOMAR_REPO_ROOTS="$wip_old/work/repos" \
  bash "$ROOT/backup/backup-wip.sh" "$wip_backups"
wip_backup="$(find "$wip_backups" -maxdepth 1 -name 'ezomar-wip-*.tar.zst' -print -quit)"

# The destination clone gained a tracked symlink after the snapshot. Restoring
# cache/item must report the type conflict and leave the symlink untouched.
git -C "$wip_old/work/repos/conflict" clean -fdq
ln -s base "$wip_old/work/repos/conflict/cache"
git -C "$wip_old/work/repos/conflict" add cache
git -C "$wip_old/work/repos/conflict" commit --quiet -m 'tracked cache symlink'
git -C "$wip_old/work/repos/conflict" push --quiet origin HEAD:main
git -C "$wip_old/work/repos/conflict-file" clean -fdq
printf 'tracked regular cache\n' >"$wip_old/work/repos/conflict-file/cache"
git -C "$wip_old/work/repos/conflict-file" add cache
git -C "$wip_old/work/repos/conflict-file" commit --quiet -m 'tracked cache file'
git -C "$wip_old/work/repos/conflict-file" push --quiet origin HEAD:main

mkdir -p "$wip_new"
set +e
restore_output="$(HOME="$wip_new" bash "$ROOT/backup/restore-wip.sh" "$wip_backup" 2>&1)"
restore_status=$?
set -e
printf '%s\n' "$restore_output"
[ "$restore_status" -eq 1 ]

[ "$(git -C "$wip_new/work/repos/branch" branch --show-current)" = feature ]
grep -Fxq 'feature worktree' "$wip_new/work/repos/branch/file"
[ "$(git -C "$wip_new/work/repos/detached" rev-parse HEAD)" = "$detached_head" ]
grep -Fxq 'detached commit' "$wip_new/work/repos/detached/file"
[ "$(git -C "$wip_new/work/repos/unborn" branch --show-current)" = planned ]
printf 'staged\nunstaged\n' | cmp - "$wip_new/work/repos/unborn/file"
git --git-dir="$wip_new/work/repos/deep/nested/archive.git" \
  rev-parse --verify refs/tags/only-tag >/dev/null
[ -L "$wip_new/work/repos/conflict/cache" ]
[ "$(readlink "$wip_new/work/repos/conflict/cache")" = base ]
[ -f "$wip_new/work/repos/conflict-file/cache" ]
grep -Fxq 'tracked regular cache' "$wip_new/work/repos/conflict-file/cache"
grep -Fq 'conflito(s) de tipo/conteúdo em não rastreados' <<<"$restore_output"

# WIP worktrees outside the scan roots. The home is kept and only the outside
# folders vanish (a wiped /tmp), so both owners still carry the stale records
# that used to hold the branches. Covered: a find that cannot read everything,
# an owner with stale records, a bare owner, a clean worktree, and two entries
# that would land on the same restore path.
wt_home="$TMP/wt-home"
wt_out="$TMP/wt-outside"
wt_backups="$TMP/wt-backups"
wt_rel="work/repos/_fora-das-raizes/${wt_out#/}"
wt_own="$wt_home/work/repos/own"
wt_bare="$wt_home/work/repos/bare-own.git"
mkdir -p "$wt_home/work/repos" "$wt_out"

git init --bare --quiet "$remotes/own.git"
git clone --quiet "$remotes/own.git" "$wt_own"
git_identity "$wt_own"
printf 'base\n' >"$wt_own/file"
git -C "$wt_own" add file
git -C "$wt_own" commit --quiet -m base
git -C "$wt_own" branch -M main
git -C "$wt_own" push --quiet -u origin HEAD:main
git --git-dir="$remotes/own.git" symbolic-ref HEAD refs/heads/main
git -C "$wt_own" worktree add --quiet -b feat "$wt_out/feat"
printf 'feat commit\n' >"$wt_out/feat/file"
git -C "$wt_out/feat" commit --quiet -am feat
printf 'feat dirty\n' >>"$wt_out/feat/file"
printf 'untracked\n' >"$wt_out/feat/new"

# Nothing unpushed here, so no shared bundle keeps the clean worktree's entry
# alive: only its own record does.
wt_plain="$wt_home/work/repos/plain"
git clone --quiet "$remotes/own.git" "$wt_plain"
git -C "$wt_plain" worktree add --quiet -b tidy "$wt_out/clean"

git clone --quiet --bare "$remotes/own.git" "$wt_bare"
git --git-dir="$wt_bare" worktree add --quiet -b side "$wt_out/of-bare"
printf 'untracked\n' >"$wt_out/of-bare/new"

wip_rels() {
  local rel64
  zstd -dc "$1" | tar -xOf - manifest.tsv | cut -f2 | while IFS= read -r rel64; do
    printf '%s\n' "$(printf '%s' "$rel64" | base64 -d)"
  done
}
wip_tarball() { find "$1" -maxdepth 1 -name 'ezomar-wip-*.tar.zst' -print -quit 2>/dev/null; }

# A scan that dies, or finds nothing, must fail instead of writing an "OK"
# tarball with an empty manifest.
mkdir -p "$TMP/wt-stub" "$TMP/wt-empty/work/repos"
printf '%s\n' '#!/bin/sh' 'exit 2' >"$TMP/wt-stub/find"
chmod +x "$TMP/wt-stub/find"
if PATH="$TMP/wt-stub:$PATH" HOME="$wt_home" EZOMAR_REPO_ROOTS="$wt_home/work/repos" \
     bash "$ROOT/backup/backup-wip.sh" "$TMP/wt-dead-backups" >/dev/null 2>&1; then
  printf '%s\n' 'backup-wip reported success after a dead scan' >&2
  exit 1
fi
[ -z "$(wip_tarball "$TMP/wt-dead-backups")" ]
if HOME="$TMP/wt-empty" EZOMAR_REPO_ROOTS="$TMP/wt-empty/work/repos" \
     bash "$ROOT/backup/backup-wip.sh" "$TMP/wt-empty-backups" >/dev/null 2>&1; then
  printf '%s\n' 'backup-wip reported success with no repo at all' >&2
  exit 1
fi
[ -z "$(wip_tarball "$TMP/wt-empty-backups")" ]

# An unreadable folder inside the roots makes find exit 1. Every repo it did
# read is still captured, and the gap is reported.
mkdir -p "$wt_home/work/repos/volume/pgdata"
chmod 000 "$wt_home/work/repos/volume/pgdata"
set +e
wt_output="$(HOME="$wt_home" EZOMAR_REPO_ROOTS="$wt_home/work/repos" \
  bash "$ROOT/backup/backup-wip.sh" "$wt_backups" 2>&1)"
wt_status=$?
set -e
chmod 700 "$wt_home/work/repos/volume/pgdata"
printf '%s\n' "$wt_output"
[ "$wt_status" -eq 0 ]
wt_backup="$(wip_tarball "$wt_backups")"
[ "$(wip_rels "$wt_backup" | wc -l)" -eq 6 ]
# root reads the folder anyway, so find has nothing to complain about.
[ "$(id -u)" -eq 0 ] || grep -Fq 'o find não leu tudo' <<<"$wt_output"

# Restoring on the source machine, with the outside worktrees still alive, must
# not hang a second copy of each one under _fora-das-raizes. Each entry is
# checked against the live worktree instead of being skipped.
wt_live_output="$(HOME="$wt_home" bash "$ROOT/backup/restore-wip.sh" "$wt_backup")"
printf '%s\n' "$wt_live_output"
[ ! -e "$wt_home/work/repos/_fora-das-raizes" ]
[ "$(grep -c 'conferido no worktree vivo' <<<"$wt_live_output")" -eq 3 ]
grep -Fq 'worktree.patch já estava aplicado' <<<"$wt_live_output"

rm -rf -- "$wt_out"
wt_stale_output="$(HOME="$wt_home" bash "$ROOT/backup/restore-wip.sh" "$wt_backup")"
printf '%s\n' "$wt_stale_output"
# The stale records held the branches. They are named and left in place.
grep -Fq "registro velho do worktree $wt_out/feat" <<<"$wt_stale_output"
[ "$(git -C "$wt_own" worktree list --porcelain | grep -c '^prunable')" -eq 1 ]
[ "$(git --git-dir="$wt_bare" worktree list --porcelain | grep -c '^prunable')" -eq 1 ]

[ "$(git -C "$wt_home/$wt_rel/feat" branch --show-current)" = feat ]
printf 'feat commit\nfeat dirty\n' | cmp - "$wt_home/$wt_rel/feat/file"
grep -Fxq 'untracked' "$wt_home/$wt_rel/feat/new"
[ "$(git -C "$wt_home/$wt_rel/clean" branch --show-current)" = tidy ]
[ "$(git -C "$wt_home/$wt_rel/clean" rev-parse --path-format=absolute --git-common-dir)" = "$wt_plain/.git" ]
[ -f "$wt_home/$wt_rel/of-bare/.git" ]
[ "$(git -C "$wt_home/$wt_rel/of-bare" rev-parse --path-format=absolute --git-common-dir)" = "$wt_bare" ]
[ "$(git -C "$wt_home/$wt_rel/of-bare" branch --show-current)" = side ]
grep -Fxq 'untracked' "$wt_home/$wt_rel/of-bare/new"

# The restored folder is now a repo inside the roots. A new worktree at the
# original outside path maps to the same restore path and has to be renamed.
# Git refuses that path while the stale record exists; dropping it is the
# user's call, never restore-wip's.
git -C "$wt_own" worktree prune
git -C "$wt_own" worktree add --quiet -b other "$wt_out/feat"
printf 'other untracked\n' >"$wt_out/feat/other"
HOME="$wt_home" EZOMAR_REPO_ROOTS="$wt_home/work/repos" \
  bash "$ROOT/backup/backup-wip.sh" "$TMP/wt-backups-2"
wt_backup_2="$(wip_tarball "$TMP/wt-backups-2")"
wt_rels_2="$(wip_rels "$wt_backup_2")"
[ "$(wc -l <<<"$wt_rels_2")" -eq 7 ]
[ -z "$(sort <<<"$wt_rels_2" | uniq -d)" ]
grep -Fxq "$wt_rel/feat.dup1" <<<"$wt_rels_2"

rm -rf -- "$wt_out"
HOME="$wt_home" bash "$ROOT/backup/restore-wip.sh" "$wt_backup_2"
[ "$(git -C "$wt_home/$wt_rel/feat" branch --show-current)" = feat ]
printf 'feat commit\nfeat dirty\n' | cmp - "$wt_home/$wt_rel/feat/file"
[ ! -e "$wt_home/$wt_rel/feat/other" ]
[ "$(git -C "$wt_home/$wt_rel/feat.dup1" branch --show-current)" = other ]
grep -Fxq 'other untracked' "$wt_home/$wt_rel/feat.dup1/other"

# Source machine after an age-based /tmp cleanup. A .git file at the original
# path proves nothing about the WIP: the files may be gone, or the path may
# hold another branch now. And the owner's stale records are the only thing
# keeping a hollow worktree's detached HEAD and index reachable.
lv_home="$TMP/lv-home"
lv_out="$TMP/lv-outside"
lv_rel="work/repos/_fora-das-raizes/${lv_out#/}"
lv_own="$lv_home/work/repos/own"
mkdir -p "$lv_home/work/repos" "$lv_out"
git clone --quiet "$remotes/own.git" "$lv_own"
git_identity "$lv_own"

git -C "$lv_own" worktree add --quiet --detach "$lv_out/half"
printf 'half dirty\n' >>"$lv_out/half/file"
mkdir "$lv_out/half/notes"
printf 'todo\n' >"$lv_out/half/notes/todo.md"

git -C "$lv_own" worktree add --quiet -b fx "$lv_out/fix"
printf 'fx dirty\n' >>"$lv_out/fix/file"
printf 'untracked\n' >"$lv_out/fix/new"

git -C "$lv_own" worktree add --quiet -b fg "$lv_out/gone"
printf 'fg dirty\n' >>"$lv_out/gone/file"

git -C "$lv_own" worktree add --quiet -b fl "$lv_out/locked"
printf 'fl dirty\n' >>"$lv_out/locked/file"

git -C "$lv_own" worktree add --quiet --detach "$lv_out/hollow"
printf 'hollow commit\n' >"$lv_out/hollow/file"
git -C "$lv_out/hollow" commit --quiet -am hollow
lv_hollow_head="$(git -C "$lv_out/hollow" rev-parse HEAD)"
printf 'staged\n' >"$lv_out/hollow/staged"
git -C "$lv_out/hollow" add staged
find "$lv_out/hollow" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +

# In $HOME but outside the roots, so it is restored at its own path.
git -C "$lv_own" worktree add --quiet -b fs "$lv_home/elsewhere/same"
printf 'fs dirty\n' >>"$lv_home/elsewhere/same/file"

HOME="$lv_home" EZOMAR_REPO_ROOTS="$lv_home/work/repos" \
  bash "$ROOT/backup/backup-wip.sh" "$TMP/lv-backups"
lv_backup="$(wip_tarball "$TMP/lv-backups")"

find "$lv_out/half" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf -- {} +
git -C "$lv_own" worktree remove --force "$lv_out/fix"
git -C "$lv_own" worktree add --quiet -b other "$lv_out/fix"
git -C "$lv_own" worktree lock "$lv_out/locked"
rm -rf -- "$lv_out/gone" "$lv_out/locked" "$lv_home/elsewhere"

set +e
lv_output="$(HOME="$lv_home" bash "$ROOT/backup/restore-wip.sh" "$lv_backup" 2>&1)"
lv_status=$?
set -e
printf '%s\n' "$lv_output"

# Half-cleaned: the untracked file is back at the original path and the patch
# that cannot land on deleted files is reported, so the run is not a success.
[ "$lv_status" -eq 1 ]
grep -Fq 'repos completos: 2 | parciais: 2 | ausentes: 1' <<<"$lv_output"
grep -Fxq 'todo' "$lv_out/half/notes/todo.md"
grep -Fq 'worktree.patch conflita' <<<"$lv_output"
[ ! -e "$lv_home/$lv_rel/half" ]

# Reused path: the saved branch comes back as a copy, the live one is left alone.
[ "$(git -C "$lv_home/$lv_rel/fix" branch --show-current)" = fx ]
printf 'base\nfx dirty\n' | cmp - "$lv_home/$lv_rel/fix/file"
grep -Fxq 'untracked' "$lv_home/$lv_rel/fix/new"
[ "$(git -C "$lv_out/fix" branch --show-current)" = other ]
[ -z "$(git -C "$lv_out/fix" status --porcelain)" ]

# Stale records: the branch one of them holds is selected anyway, and both
# records survive with the hollow worktree's HEAD, index and commit.
[ "$(git -C "$lv_home/$lv_rel/gone" branch --show-current)" = fg ]
printf 'base\nfg dirty\n' | cmp - "$lv_home/$lv_rel/gone/file"
grep -Fq "registro velho do worktree $lv_out/gone" <<<"$lv_output"
[ -f "$lv_own/.git/worktrees/gone/HEAD" ]
[ "$(<"$lv_own/.git/worktrees/hollow/HEAD")" = "$lv_hollow_head" ]
[ -f "$lv_own/.git/worktrees/hollow/index" ]
if git -C "$lv_own" fsck --unreachable --no-reflogs 2>/dev/null | grep -Fq "$lv_hollow_head"; then
  printf '%s\n' 'restore-wip left the hollow worktree commit unreachable' >&2
  exit 1
fi

# A locked record says its worktree lives on a disk that is away: the branch
# stays with it.
grep -Fq 'branch fl não pôde ser selecionada' <<<"$lv_output"
[ -z "$(git -C "$lv_home/$lv_rel/locked" branch --show-current)" ]

# A stale record at the very path being restored: git refuses the add, and a
# clone on top would leave that record pointing at an unrelated repository.
grep -Fq 'elsewhere/same: work/repos/own ainda guarda o registro' <<<"$lv_output"
[ ! -e "$lv_home/elsewhere/same" ]
[ -f "$lv_own/.git/worktrees/same/HEAD" ]

printf '%s\n' \
  'WIP CAPTURED repos despite an unreadable folder; dead and empty scans fail' \
  'WIP RESTORED outside worktree on an owner with stale records' \
  'WIP RESTORED worktree of a bare owner as a worktree' \
  'WIP RECREATED clean outside worktree' \
  'WIP CHECKED live outside worktrees in place, without a second copy' \
  'WIP KEPT two entries with the same restore path apart' \
  'WIP REFILLED a half-cleaned live worktree and reported its patch' \
  'WIP RESTORED a copy when another branch reused the original path' \
  'WIP KEPT stale worktree records, a hollow detached HEAD included' \
  'WIP LEFT a branch with the locked worktree that holds it' \
  'WIP REPORTED a stale record at the restore path instead of cloning over it'

printf '%s\n' \
  'WIP RESTORED unpushed branch + worktree patch' \
  'WIP RESTORED detached HEAD' \
  'WIP RESTORED unborn staged + later unstaged edits' \
  'WIP RESTORED deep bare tag-only commit' \
  'WIP PRESERVED tracked cache symlink on untracked-directory conflict' \
  'WIP REPORTED tracked regular-file conflict without aborting the repo loop' \
  'backup recovery: ok'
