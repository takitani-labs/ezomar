# Multi-account Codex CLI, the same shape as _claude_profile and the Kimi snippet.
# chezmoi installs this file; ezomar module 64 prepares the directories and the
# ~/.codex link it relies on.
#
# CODEX_HOME is to Codex what CLAUDE_CONFIG_DIR is to Claude Code: point it at a
# directory and auth, sessions, history and logs all move with it. That is what
# separates accounts.
#
# Note that `codex --profile <name>` is NOT this. That flag only layers an extra
# config.toml on top of the base one and keeps sharing a single auth.json, so it
# switches settings, never accounts.
#
# Layout:
#   ~/.codex-profiles/shared/     config.toml, hooks.json, plugins, memories
#   ~/.codex-profiles/exato/      auth.json, sessions, logs, history  (+ symlinks to shared)
#   ~/.codex-profiles/personal/   idem
#   ~/.codex -> ~/.codex-profiles/exato   (default, and keeps old paths working)
#
# Commands follow Kimi's: no suffix is the Exato account, a trailing p is the
# personal one.
#   codex    Exato, or the account a resumed session belongs to (see codex())
#   codexp   personal
#   cdxe, cdxp   the old names, still working
#
# config.toml is shared on purpose: trust a repo once and both accounts honour
# it. Verified that Codex writes through the symlink instead of replacing it,
# so `codex mcp add` and trust prompts land in the shared file.
_codex_profile() {
  local profile="$1"
  shift
  local profile_dir="$HOME/.codex-profiles/$profile"
  local shared="$HOME/.codex-profiles/shared"

  if [[ ! -d "$profile_dir" ]]; then
    echo "Codex profile '$profile' não encontrado em $profile_dir" >&2
    echo "Existentes: ${$(ls -1 "$HOME/.codex-profiles" 2>/dev/null | grep -v '^shared$' | tr '\n' ' ')}" >&2
    return 1
  fi

  # Reconcilia os symlinks do compartilhado, para um profile criado na mão
  # ainda assim herdar config, hooks, plugins e memories.
  local item
  for item in config.toml hooks.json plugins memories; do
    [[ -e "$profile_dir/$item" || ! -e "$shared/$item" ]] || ln -s "$shared/$item" "$profile_dir/$item"
  done

  # stderr, para não sujar a saída de `codexp exec ... | jq`.
  echo "🔹 Codex profile: $profile" >&2
  # Through codex(), so the session owner gets recorded here too.
  CODEX_HOME="$profile_dir" codex "$@"
}

# herdr keeps only {agent, session id} per pane, so on restore it types a bare
# `codex resume <id>` into a fresh shell and every pane would come back on the
# default account. A session started with codexp, or a tropa lane on the
# personal account, would then be looked up where it does not exist. This finds
# the account that holds the rollout for that id and passes CODEX_HOME to the
# child only, as kimi() and claude() do. An explicit CODEX_HOME always wins, and
# an `export` here would leak the account into the next codex in the same pane.
codex() {
  # -R as well: Claude Code's shell snapshot turns BARE_GLOB_QUAL off, which
  # would make the (N) and (#c8) below literal text, and a caller's MARK_DIRS
  # would add a slash to the globbed directories.
  emulate -LR zsh
  setopt extended_glob

  local home="${CODEX_HOME:-}" profiles="$HOME/.codex-profiles"
  local default_home="$HOME/.codex"
  default_home="${default_home:A}"

  local sid="" arg seen=""
  local uuid='[[:xdigit:]](#c8)-[[:xdigit:]](#c4)-[[:xdigit:]](#c4)-[[:xdigit:]](#c4)-[[:xdigit:]](#c12)'
  # The first session id after a subcommand that takes one: `resume <id>`
  # (also `resume --all <id>` and `exec resume <id>`), `fork`, `archive`,
  # `unarchive`, `delete`, and `queue --thread <id>`.
  for arg in "$@"; do
    if [[ -n "$seen" && "$arg" == ${~uuid} ]]; then
      sid="$arg"
      break
    fi
    case "$arg" in
      resume|fork|archive|unarchive|delete|--thread) seen=1 ;;
      --thread=*)
        [[ "${arg#--thread=}" == ${~uuid} ]] && { sid="${arg#--thread=}"; break; } ;;
    esac
  done

  if [[ -z "$home" && -n "$sid" ]]; then
    local root owner="" first="" on_default=""
    local -a hits holders
    for root in "$profiles"/*(N/); do
      [[ "${root:t}" == shared ]] && continue
      hits=("$root"/sessions/*/*/*/rollout-*-"$sid".jsonl(N) "$root"/archived_sessions/**/rollout-*-"$sid".jsonl(N))
      (( $#hits )) && holders+=("$root")
    done
    # herdr-switch-agent-profile hard-links the rollout into the target
    # account, so after a switch both accounts hold it. Nothing inside Codex
    # says which one is current (session_index.jsonl only changes on a
    # rename), so .session-owner/<id> records it: the switch writes it, and so
    # does every run below that names a session.
    if [[ -r "$profiles/.session-owner/$sid" ]]; then
      owner="$(<"$profiles/.session-owner/$sid")"
      owner="$profiles/${owner//[^[:alnum:]_.-]/}"
      (( ${holders[(Ie)$owner]} )) || owner=""
    fi
    if [[ -n "$owner" ]]; then
      home="$owner"
    elif (( $#holders )); then
      # No record: one holder is the answer. Several (a switch made before
      # the record existed) fall back to the default account if it is one
      # of them, which is what a bare `codex resume` did before this.
      for root in "${holders[@]}"; do
        [[ -z "$first" ]] && first="$root"
        [[ "${root:A}" == "$default_home" ]] && on_default="$root"
      done
      if (( $#holders > 1 )) && [[ -n "$on_default" ]]; then
        home="$on_default"
      else
        home="$first"
      fi
    fi
  fi

  # Remember which account this session runs on, codexp and an explicit
  # CODEX_HOME included, so a later bare `codex resume <id>` (a herdr restore)
  # comes back to it. Best effort: a failure here must not stop Codex.
  if [[ -n "$sid" && -d "$profiles" ]]; then
    local run_home="${home:-$default_home}"
    run_home="${run_home:A}"
    if [[ "${run_home:h}" == "${profiles:A}" && "${run_home:t}" != shared ]]; then
      {
        mkdir -p "$profiles/.session-owner" &&
          print -r -- "${run_home:t}" >| "$profiles/.session-owner/$sid.tmp.$$" &&
          mv -f -- "$profiles/.session-owner/$sid.tmp.$$" "$profiles/.session-owner/$sid"
      } 2>/dev/null
    fi
  fi

  if [[ -n "$home" && "${home:A}" != "$default_home" ]]; then
    CODEX_HOME="$home" command codex "$@"
  else
    command codex "$@"
  fi
}

alias codexp='_codex_profile personal'
alias cdxe='_codex_profile exato'
alias cdxp='_codex_profile personal'
