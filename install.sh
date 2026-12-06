#!/usr/bin/env bash
# install.sh — install the Claude ⇄ Codex cross-check rules.
#
# What it does:
#   • Appends a clearly-marked block to  ~/.claude/CLAUDE.md   (Claude → review with Codex)
#   • Appends a clearly-marked block to  ~/.codex/AGENTS.md    (Codex  → review with Claude)
#   • Creates either file if it does not exist; otherwise leaves everything else untouched.
#   • Re-running REPLACES only its own block (a well-formed BEGIN…END pair). Safe to run again.
#   • Backs up any file it CHANGES to a unique <file>.bak-crosscheck.<random>.
#
# Safety design (hardened after adversarial review):
#   • Markers are matched ONLY as whole lines starting with the sentinel — a file that merely
#     *mentions* the marker text in prose is never touched.
#   • Only a COMPLETE, well-formed BEGIN…END pair is ever removed. A stray/unterminated or nested
#     marker makes the script ABORT that file with a clear message instead of deleting content.
#   • Symlinked targets are written through (the link is preserved); file mode is preserved.
#   • If the resulting content is identical to what's already there, nothing is written at all.
#   • On a FIRST install, a file that already has its OWN cross-check rule (a "Cross-Check" heading)
#     is left untouched so you never end up with two conflicting rules. Once the managed block is
#     in a file, re-runs always update it.
#
# Usage:
#   ./install.sh              # install / update
#   ./install.sh --force      # install even if a hand-written cross-check rule is already there
#   ./install.sh --check      # read-only health check: blocks current? CLIs present? flags still valid?
#                             # models: which one each reviewer uses, is the Codex name recognised?
#   ./install.sh --check --probe   # also runs ONE tiny Codex call: it must answer, and its model must match
#                             # --check exits 0 all good, 1 a problem, 2 something could not be verified
#   ./install.sh --codex-model ID --claude-model ID   # pin the reviewer models ("default" = no pin)
#   ./install.sh --yes        # never ask questions (also the behavior when there is no terminal)
#   ./install.sh --uninstall  # remove only the managed block from both files
#
# This stacks cleanly on top of other instruction packs (e.g. claude-code-model-switch):
# it never overwrites your existing rules, it only adds/updates its own marked section.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CLAUDE_FILE="${HOME}/.claude/CLAUDE.md"
CODEX_FILE="${HOME}/.codex/AGENTS.md"
CLAUDE_TMPL="${SCRIPT_DIR}/templates/claude-crosscheck.md"
CODEX_TMPL="${SCRIPT_DIR}/templates/codex-crosscheck.md"

# strip_block <file> : print <file> with any well-formed managed block(s) removed.
# Exit 0 = clean (block removed, or none present). Exit 2 = unterminated BEGIN (no END).
# Exit 3 = nested BEGIN. On 2/3 the printed output equals the input (nothing dropped) so the
# caller can safely abort without having altered anything.
strip_block() {
  awk '
    BEGIN { inside = 0; nested = 0 }
    /^<!-- BEGIN claude-codex-crosscheck/ {
      if (inside) { nested = 1; buf = buf $0 ORS; next }
      inside = 1; buf = $0 ORS; next
    }
    inside && /^<!-- END claude-codex-crosscheck -->/ {
      inside = 0; buf = ""; next        # complete pair -> drop the whole block
    }
    { if (inside) buf = buf $0 ORS; else print }
    END {
      if (inside) { printf "%s", buf; exit 2 }   # unterminated: emit untouched, signal abort
      if (nested) { exit 3 }
    }
  ' "$1"
}

# trim_trailing_blanks : stdin -> stdout with trailing blank lines removed
trim_trailing_blanks() {
  awk 'NF { last = NR } { line[NR] = $0 } END { for (i = 1; i <= last; i++) print line[i] }'
}

# backup <file> : make a guaranteed-unique backup, print its path.
# Runs inside $(), where errexit is off — every step must check its own failure,
# or a failed cp would hand back an empty backup and let the caller truncate the real file.
backup() {
  local b
  b="$(mktemp "${1}.bak-crosscheck.XXXXXX")" || return 1
  cp "$1" "$b" || { rm -f "$b"; return 1; }
  printf '%s' "$b"
}

# write_through <src> <target> : replace target's CONTENT from src, preserving a symlink target
# and the existing file mode (redirection truncates in place rather than swapping the inode).
write_through() { cat "$1" > "$2"; }

# run strip_block capturing output + exit code without tripping `set -e`
strip_to() {  # <target> <out_file> ; returns strip_block's exit code
  local rc=0
  set +e
  strip_block "$1" > "$2"
  rc=$?
  set -e
  return "$rc"
}

FAILED=0
abort_marker() {  # <rc> <target> <label>
  FAILED=1
  case "$1" in
    2) echo "✗ ${3}: ${2} has a BEGIN marker with no matching END — left UNTOUCHED. Fix it by hand, then re-run." ;;
    3) echo "✗ ${3}: ${2} has nested/overlapping markers — left UNTOUCHED. Fix it by hand, then re-run." ;;
    *) echo "✗ ${3}: could not read ${2} — left UNTOUCHED." ;;
  esac
}

# guard_regular <target> <label> : succeed only if target is absent or a readable regular file.
# Catches directories and broken symlinks up front, with a real message instead of a mid-run crash.
guard_regular() {
  local target="$1" label="$2"
  if [ -e "$target" ] || [ -L "$target" ]; then
    if [ ! -f "$target" ] || [ ! -r "$target" ]; then
      FAILED=1
      echo "✗ ${label}: ${target} is not a readable regular file (directory or broken symlink?) — left UNTOUCHED."
      return 1
    fi
  fi
  return 0
}

# own_rule_heading <file> : print the first "Cross-Check" heading in <file> (run it on the STRIPPED
# copy, so the managed block's own heading never counts). Exit 1 if there is none.
own_rule_heading() {
  grep -m1 -iE '^#+[[:space:]].*cross-check' "$1"
}

# upsert <target_file> <template_file> <label>
upsert() {
  local target="$1" tmpl="$2" label="$3"   # tmpl = the rendered template (model pin filled in)
  mkdir -p "$(dirname "$target")"
  guard_regular "$target" "$label" || return 0

  if [ ! -e "$target" ] && [ ! -L "$target" ]; then
    cp "$tmpl" "$target"
    echo "✓ ${label}: created ${target} with the cross-check block."
    return
  fi

  local stripped rc=0
  stripped="$(mktemp)"
  strip_to "$target" "$stripped" || rc=$?
  if [ "$rc" -ne 0 ]; then abort_marker "$rc" "$target" "$label"; rm -f "$stripped"; return; fi

  # was a block present? (stripped == target means nothing was removed -> this is an append)
  local appending=0
  cmp -s "$stripped" "$target" && appending=1

  # Only a FIRST install is held back by a hand-written rule. Once our block is in the file, updates
  # always go through — otherwise a user could be stranded on an old, broken block.
  local own
  if [ "$appending" -eq 1 ] && [ "$FORCE" -eq 0 ] && own="$(own_rule_heading "$stripped")"; then
    FAILED=1
    echo "✗ ${label}: ${target} already has its own cross-check rule (\"${own}\") — left UNTOUCHED,"
    echo "    so you don't end up with two rules that disagree. Delete or rename that section and"
    echo "    re-run, or re-run with --force to add this one alongside it."
    rm -f "$stripped"; return
  fi

  local newf; newf="$(mktemp)"
  if [ -s "$stripped" ]; then trim_trailing_blanks < "$stripped"; printf '\n'; fi > "$newf"
  cat "$tmpl" >> "$newf"

  if cmp -s "$newf" "$target"; then
    echo "• ${label}: already up to date in ${target} — no change."
    rm -f "$stripped" "$newf"; return
  fi

  local bak
  if ! bak="$(backup "$target")"; then
    FAILED=1
    echo "✗ ${label}: could not create a backup of ${target} — left UNTOUCHED."
    rm -f "$stripped" "$newf"; return
  fi
  write_through "$newf" "$target"
  if [ "$appending" -eq 1 ]; then
    echo "✓ ${label}: appended the cross-check block to ${target}  (backup: ${bak##*/})."
  else
    echo "✓ ${label}: updated the cross-check block in ${target}  (backup: ${bak##*/})."
  fi
  rm -f "$stripped" "$newf"
}

# remove <target_file> <label>
remove() {
  local target="$1" label="$2"
  if [ ! -e "$target" ] && [ ! -L "$target" ]; then echo "• ${label}: nothing to remove (${target} does not exist)."; return; fi
  guard_regular "$target" "$label" || return 0

  local stripped rc=0
  stripped="$(mktemp)"
  strip_to "$target" "$stripped" || rc=$?
  if [ "$rc" -ne 0 ]; then abort_marker "$rc" "$target" "$label"; rm -f "$stripped"; return; fi

  if cmp -s "$stripped" "$target"; then
    echo "• ${label}: nothing to remove in ${target}."
    rm -f "$stripped"; return
  fi

  local finalf; finalf="$(mktemp)"
  trim_trailing_blanks < "$stripped" > "$finalf"

  local bak
  if ! bak="$(backup "$target")"; then
    FAILED=1
    echo "✗ ${label}: could not create a backup of ${target} — left UNTOUCHED."
    rm -f "$stripped" "$finalf"; return
  fi
  write_through "$finalf" "$target"
  echo "✓ ${label}: removed the cross-check block from ${target}  (backup: ${bak##*/})."
  rm -f "$stripped" "$finalf"
}

# ---------- --check : read-only health check (no API calls, writes nothing) ----------
PROBLEMS=0
WARNINGS=0
problem() { PROBLEMS=$((PROBLEMS+1)); echo "✗ $1"; }
warn() { WARNINGS=$((WARNINGS+1)); echo "⚠ $1"; }

# extract_block <file> : print the first managed block (BEGIN..END lines included)
extract_block() {
  awk '/^<!-- BEGIN claude-codex-crosscheck/ { p = 1 }
       p { print }
       p && /^<!-- END claude-codex-crosscheck -->/ { exit }' "$1"
}

check_file() {  # <target> <template> <label> <pin variable>
  local target="$1" tmpl="$2" label="$3" var="$4"
  if [ ! -e "$target" ] && [ ! -L "$target" ]; then
    problem "${label}: ${target} does not exist — not installed. Run ./install.sh"; return
  fi
  if [ ! -f "$target" ] || [ ! -r "$target" ]; then
    problem "${label}: ${target} is not a readable regular file."; return
  fi
  local stripped rc=0 blk
  stripped="$(mktemp)"
  strip_to "$target" "$stripped" || rc=$?
  if [ "$rc" -ne 0 ]; then
    problem "${label}: ${target} has broken BEGIN/END markers — fix by hand, then re-run ./install.sh"
    rm -f "$stripped"; return
  fi
  blk="$(mktemp)"
  extract_block "$target" > "$blk"
  # a model pin chosen at install time is part of the block, not a sign it is outdated
  local pin exp
  pin="$(sanitize_pin "$(block_pin "$target" "$var")")"
  exp="$(mktemp)"
  render_block "$tmpl" "$target" "$var" "$pin" > "$exp"
  local own="" has_own=0
  own="$(own_rule_heading "$stripped")" && has_own=1
  if [ ! -s "$blk" ] && [ "$has_own" -eq 1 ]; then
    echo "• ${label}: ${target} uses its own hand-written cross-check rule (\"${own}\"), not this"
    echo "    installer's block. Fine if that's on purpose; this tool won't check or change it."
  elif [ ! -s "$blk" ]; then
    problem "${label}: no cross-check block in ${target} — not installed. Run ./install.sh"
  elif cmp -s "$blk" "$exp"; then
    echo "✓ ${label}: cross-check block in ${target} is current."
  else
    problem "${label}: the block in ${target} is outdated or was hand-edited. Re-run ./install.sh to refresh it."
  fi
  if [ -s "$blk" ] && [ "$has_own" -eq 1 ]; then
    echo "⚠ ${label}: ${target} ALSO has a hand-written cross-check rule (\"${own}\") — two rules may disagree."
  fi
  rm -f "$stripped" "$blk" "$exp"
}

check_cli() {  # <name> <help-command...> -- <required flag...>
  local name="$1"; shift
  local cmd=() flags=() seen=0 a h f missing=""
  for a in "$@"; do
    if [ "$seen" -eq 0 ] && [ "$a" = "--" ]; then seen=1; continue; fi
    if [ "$seen" -eq 0 ]; then cmd+=("$a"); else flags+=("$a"); fi
  done
  if ! command -v "$name" >/dev/null 2>&1; then
    problem "'${name}' is not on PATH — reviews that should go to ${name} will only be self-reviews (single-vendor)."
    return
  fi
  h="$("${cmd[@]}" 2>&1 || true)"
  for f in "${flags[@]}"; do
    [[ "$h" == *"$f"* ]] || missing="${missing} ${f}"
  done
  if [ -n "$missing" ]; then
    problem "'${name}' no longer lists:${missing} — this CLI version renamed flags the rules depend on. See Troubleshooting in the README."
  else
    echo "✓ '${name}' found ($(command -v "$name")) and supports every flag the rules use."
  fi
}

# ---------- reviewer models: read, show, pin ----------
CODEX_CONFIG="${CODEX_HOME:-${HOME}/.codex}/config.toml"
CLAUDE_SETTINGS="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}/settings.json"

# valid_model_id <id> : letters, digits and . _ : / - only; never empty, never starting with "-"
# (the id ends up inside a rule file and a shell command, so keep it boring)
valid_model_id() {
  case "$1" in
    ""|-*|*[!A-Za-z0-9._:/-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# sanitize_pin <id-or-empty> : print the id if usable, else "default"
sanitize_pin() {
  if [ -z "$1" ] || [ "$1" = default ] || ! valid_model_id "$1"; then printf 'default'; else printf '%s' "$1"; fi
}

# render_template <template or -> <NAME> <value> : print the template with the line
# "`NAME = something`" set to "`NAME = value`". An empty value leaves the template as it is.
render_template() {
  awk -v var="$2" -v val="$3" '
    BEGIN { needle = "`" var " = " }
    val != "" && !done && index($0, needle) == 1 {
      rest = substr($0, length(needle) + 1); i = index(rest, "`")
      if (i > 0) { print needle val substr(rest, i); done = 1; next }
    }
    { print }' "$1"
}

# Settings a user may change inside the installed block, and that every re-run and --check carry over:
# the reviewer model pin, CROSSCHECK_MODE (full|light) and MAX_ROUNDS (1-99). Anything else in the
# block that differs from the template still counts as outdated or hand-edited.
valid_mode() { case "$1" in full|light) return 0 ;; *) return 1 ;; esac; }
valid_rounds() { case "$1" in [1-9]|[1-9][0-9]) return 0 ;; *) return 1 ;; esac; }

# carried_setting <target file> <NAME> <validator> : the installed value if it is valid, else nothing
carried_setting() {
  local v; v="$(block_pin "$1" "$2")"
  if [ -n "$v" ] && "$3" "$v"; then printf '%s' "$v"; fi
}

# render_block <template> <target file> <model variable> <model pin> : the template with the model
# pin and the carried-over mode and round budget filled in
render_block() {
  local mode rounds
  mode="$(carried_setting "$2" CROSSCHECK_MODE valid_mode)"
  rounds="$(carried_setting "$2" MAX_ROUNDS valid_rounds)"
  render_template "$1" "$3" "$4" | render_template - CROSSCHECK_MODE "$mode" | render_template - MAX_ROUNDS "$rounds"
}

# run_limited <seconds> <command...> : run with a time limit where one is available
# (timeout or gtimeout, else perl's alarm; macOS has none of the first two by default)
run_limited() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"
  elif command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$@"
  else "$@"; fi
}

# block_pin <file> <VAR> : print the value of "`VAR = value`" inside the installed block (or nothing)
block_pin() {
  [ -f "$1" ] || return 0
  extract_block "$1" | sed -n "s/^\`$2 = \([^\`]*\)\`.*/\1/p" | head -1 || true
}

# the model Codex will use per ~/.codex/config.toml: the model of the active `profile` if the file
# sets one and that profile has a model, else the top-level `model`; nothing if unset
read_codex_config_model() {
  [ -f "$CODEX_CONFIG" ] || return 0
  awk -v sq="'" '
    function val(l,   v) {
      v = l; sub(/^[^=]*=[[:space:]]*/, "", v)
      if (match(v, /^"[^"]*"/) || match(v, "^" sq "[^" sq "]*" sq)) return substr(v, 2, RLENGTH - 2)
      return ""
    }
    /^[[:space:]]*\[/ { sec = $0; gsub(/[[:space:]]/, "", sec); next }
    /^[[:space:]]*profile[[:space:]]*=/ && sec == "" { prof = val($0); next }
    /^[[:space:]]*model[[:space:]]*=/ { if (sec == "") top = val($0); else pm[sec] = val($0); next }
    END { key = "[profiles." prof "]"; if (prof != "" && pm[key] != "") print pm[key]; else print top }
  ' "$CODEX_CONFIG"
}

# the model Claude Code is set to use, if settings or the environment name one (best effort)
read_claude_model() {
  if [ -n "${ANTHROPIC_MODEL:-}" ]; then printf '%s' "$ANTHROPIC_MODEL"; return 0; fi
  [ -f "$CLAUDE_SETTINGS" ] || return 0
  grep -m1 -o '"model"[[:space:]]*:[[:space:]]*"[^"]*"' "$CLAUDE_SETTINGS" 2>/dev/null \
    | sed 's/.*:[[:space:]]*"//; s/"$//' || true
}

# codex_model_known <id> : 0 = in this Codex's model catalog, 1 = not in it, 2 = could not read it
codex_model_known() {
  command -v codex >/dev/null 2>&1 || return 2
  local cat
  cat="$(run_limited "${CCX_TIMEOUT:-30}" codex debug models 2>/dev/null | grep -o '"slug"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*:[[:space:]]*"//; s/"$//' || true)"
  [ -n "$cat" ] || return 2
  printf '%s\n' "$cat" | grep -qxF -- "$1"
}

# show_models <codex pin> <claude pin> : print the model each side will use
show_models() {
  local cpin="$1" lpin="$2" cfg eff src cl
  echo "Models the reviewers will use:"
  cfg="$(read_codex_config_model)"
  if [ "$cpin" != default ]; then eff="$cpin"; src="pinned in the rule"
  elif [ -n "$cfg" ]; then eff="$cfg"; src="from ${CODEX_CONFIG}"
  else eff="Codex's own default"; src="no model set in ${CODEX_CONFIG}"; fi
  echo "  Codex reviewer  : ${eff}  (${src})"
  cl="$(read_claude_model)"
  if [ "$lpin" != default ]; then eff="$lpin"; src="pinned in the rule"
  elif [ -n "$cl" ]; then eff="$cl"; src="from your Claude Code settings"
  else eff="Claude Code's own default"; src="no model set in your settings"; fi
  echo "  Claude reviewer : ${eff}  (${src})"
}

# interactive : true when we may ask questions (a terminal, and not --yes)
interactive() {
  [ "$YES" -eq 0 ] || return 1
  { [ -t 0 ] && [ -t 1 ]; } || [ -n "${CCX_ASSUME_TTY:-}" ]
}

# ask_model <label> <current> <is codex 0/1> : print the chosen pin (Enter keeps the current one)
ask_model() {
  local label="$1" cur="$2" is_codex="$3" ans="" ok=""
  printf '%s [Enter = keep "%s", "default" = no pin]: ' "$label" "$cur" >&2
  IFS= read -r ans || ans=""
  if [ -z "$ans" ]; then printf '%s' "$cur"; return 0; fi
  if [ "$ans" = default ]; then printf 'default'; return 0; fi
  if ! valid_model_id "$ans"; then
    echo "  '${ans}' is not a usable model id (letters, digits and . _ : / - only). Keeping \"${cur}\"." >&2
    printf '%s' "$cur"; return 0
  fi
  if [ "$is_codex" -eq 1 ]; then
    local rc=0
    codex_model_known "$ans" || rc=$?
    if [ "$rc" -eq 1 ]; then
      printf "  '%s' is not in this Codex's model list. Codex may silently use a different model. Use it anyway? [y/N]: " "$ans" >&2
      IFS= read -r ok || ok=""
      case "$ok" in y|Y|yes|YES) ;; *) printf '%s' "$cur"; return 0 ;; esac
    fi
  fi
  printf '%s' "$ans"
}

# check_models : show the model each side will use; flag a Codex model name Codex does not list,
# warn when that could not be checked, and (with --probe) fail on a failed or mismatching run.
check_models() {
  local cpin lpin cfg eff="" rc=0
  cpin="$(sanitize_pin "$(block_pin "$CLAUDE_FILE" CODEX_REVIEW_MODEL)")"
  lpin="$(sanitize_pin "$(block_pin "$CODEX_FILE" CLAUDE_REVIEW_MODEL)")"
  show_models "$cpin" "$lpin"
  command -v codex >/dev/null 2>&1 || return 0
  cfg="$(read_codex_config_model)"
  if [ "$cpin" != default ]; then eff="$cpin"; else eff="$cfg"; fi
  if [ -n "$eff" ]; then
    codex_model_known "$eff" || rc=$?
    case "$rc" in
      0) echo "✓ Codex model '${eff}' is in this Codex's model list." ;;
      1) problem "Codex model '${eff}' is not in this Codex's model list. Codex may silently run a different (possibly pricier) model. Fix the name in ${CODEX_CONFIG} (or re-run ./install.sh --codex-model ID), then run ./install.sh --check --probe." ;;
      *) warn "Could not read this Codex's model list (codex debug models failed, timed out or was empty), so '${eff}' was NOT verified. Run ./install.sh --check --probe to try it for real." ;;
    esac
  fi
  if [ "$PROBE" -eq 1 ]; then
    local out="" prc=0 ran tail3 margs=()
    [ -n "$eff" ] && [ "$cpin" != default ] && margs=(-m "$eff")
    out="$(printf 'Reply with the single word OK.\n' \
      | run_limited "${CCX_TIMEOUT:-120}" codex exec ${margs[@]+"${margs[@]}"} --sandbox read-only --skip-git-repo-check - 2>&1)" || prc=$?
    ran="$(printf '%s\n' "$out" | sed -n 's/^model:[[:space:]]*//p' | head -1)"
    tail3="$(printf '%s\n' "$out" | tail -3 | tr '\n' ' ' | cut -c1-300)"
    if [ "$prc" -ne 0 ]; then
      problem "The probe run failed (exit ${prc}), so that model is not usable here yet. Last output: ${tail3}"
    elif ! printf '%s\n' "$out" | grep -qE '^[[:space:]]*OK[[:space:]]*$'; then
      problem "The probe run exited cleanly but never answered OK. Last output: ${tail3}"
    elif [ -z "$ran" ]; then
      problem "The probe run answered but printed no 'model:' line, so which model ran is unknown."
    elif [ -n "$eff" ] && [ "$ran" != "$eff" ]; then
      problem "Codex is set to '${eff}' but its run header named '${ran}'. Something (a profile, a flag, an override) is changing the model: fix it."
    else
      echo "✓ Probe run: Codex answered, and its header named model '${ran}'. (The header shows the model Codex was asked to run; it cannot prove the server did not substitute another one.)"
    fi
  else
    echo "• Add --probe to run one tiny Codex call and confirm the model answers."
  fi
}

usage() {
  echo "Usage: ./install.sh [--force] [--codex-model ID] [--claude-model ID] [--yes]"
  echo "       ./install.sh --check [--probe]"
  echo "       ./install.sh --uninstall"
  echo "  (no option)      install or update the cross-check blocks, show the reviewer models"
  echo "  --force          install even if a hand-written cross-check rule is already there"
  echo "  --codex-model    pin the model the Codex reviewer uses (\"default\" = use the Codex config)"
  echo "  --claude-model   pin the model the Claude reviewer uses (\"default\" = Claude Code default)"
  echo "  --yes            never ask questions (also the behavior when there is no terminal)"
  echo "  --check          read-only health check; changes nothing, calls no model (exit 2 = could not verify)"
  echo "  --probe          with --check: run ONE tiny Codex call; it must answer, and its model must match"
  echo "  --uninstall      remove only this installer's blocks"
}

MODE=install
FORCE=0
YES=0
PROBE=0
CODEX_FLAG=""
CLAUDE_FLAG=""
need_value() { if [ "$2" -lt 2 ]; then echo "$1 needs a value." >&2; usage >&2; exit 1; fi; }
set_mode() {
  if [ "$MODE" != install ]; then echo "Pick one of --check / --uninstall, not both." >&2; usage >&2; exit 1; fi
  MODE="$1"
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --uninstall) set_mode uninstall ;;
    --check)     set_mode check ;;
    --force)     FORCE=1 ;;
    --yes|-y)    YES=1 ;;
    --probe)     PROBE=1 ;;
    --codex-model)    need_value "$1" "$#"; CODEX_FLAG="$2"; shift ;;
    --codex-model=*)  CODEX_FLAG="${1#*=}" ;;
    --claude-model)   need_value "$1" "$#"; CLAUDE_FLAG="$2"; shift ;;
    --claude-model=*) CLAUDE_FLAG="${1#*=}" ;;
    -h|--help)   usage; exit 0 ;;
    *) echo "Unknown option: ${1}" >&2; usage >&2; exit 1 ;;
  esac
  shift
done
for f in "$CODEX_FLAG" "$CLAUDE_FLAG"; do
  if [ -n "$f" ] && [ "$f" != default ] && ! valid_model_id "$f"; then
    echo "'${f}' is not a usable model id (letters, digits and . _ : / - only, not starting with '-')." >&2; exit 1
  fi
done
if [ "$PROBE" -eq 1 ] && [ "$MODE" != check ]; then echo "--probe only works with --check." >&2; exit 1; fi
if { [ -n "$CODEX_FLAG" ] || [ -n "$CLAUDE_FLAG" ]; } && [ "$MODE" != install ]; then
  echo "--codex-model and --claude-model only work when installing." >&2; exit 1
fi

echo "Claude ⇄ Codex Cross-Check"
echo

if [ "$MODE" = "check" ]; then
  check_file "$CLAUDE_FILE" "$CLAUDE_TMPL" "Claude" CODEX_REVIEW_MODEL
  check_file "$CODEX_FILE"  "$CODEX_TMPL"  "Codex"  CLAUDE_REVIEW_MODEL
  check_cli claude claude --help -- --print --tools --permission-mode --strict-mcp-config
  check_cli codex  codex exec --help -- --sandbox --skip-git-repo-check
  check_models
  echo
  if [ "$PROBLEMS" -eq 0 ] && [ "$WARNINGS" -eq 0 ]; then
    echo "All good. Last step only you can do: start a NEW session and ask for a plan that touches auth"
    echo "or payments — you should see the other CLI actually run and a '🔁 Cross-check:' receipt."
    exit 0
  fi
  if [ "$PROBLEMS" -gt 0 ]; then
    echo "${PROBLEMS} problem(s) found (see ✗ above)."
    exit 1
  fi
  echo "Nothing is broken, but ${WARNINGS} thing(s) could not be verified (see ⚠ above), so this is not 'All good'."
  exit 2
fi

if [ "$MODE" = "uninstall" ]; then
  remove "$CLAUDE_FILE" "Claude"
  remove "$CODEX_FILE"  "Codex"
  echo
  if [ "$FAILED" -eq 1 ]; then
    echo "Partially uninstalled — one file was left untouched (see ✗ above). Fix it and re-run."
  else
    echo "Uninstalled. Your other rules were left untouched."
  fi
  echo "(Backups named *.bak-crosscheck.* remain in ~/.claude and ~/.codex — delete them whenever.)"
  exit "$FAILED"
fi

# --- which models will the reviewers use? (pins live in the installed block) ---
codex_pin="$(sanitize_pin "$(block_pin "$CLAUDE_FILE" CODEX_REVIEW_MODEL)")"
claude_pin="$(sanitize_pin "$(block_pin "$CODEX_FILE" CLAUDE_REVIEW_MODEL)")"
[ -n "$CODEX_FLAG" ] && codex_pin="$(sanitize_pin "$CODEX_FLAG")"
[ -n "$CLAUDE_FLAG" ] && claude_pin="$(sanitize_pin "$CLAUDE_FLAG")"
show_models "$codex_pin" "$claude_pin"
if [ -z "$CODEX_FLAG" ] && [ -z "$CLAUDE_FLAG" ]; then
  if interactive; then
    echo "Press Enter to keep a model, or type a model id to pin one."
    codex_pin="$(ask_model "Codex reviewer model" "$codex_pin" 1)"
    claude_pin="$(ask_model "Claude reviewer model (alias like opus, or a full name)" "$claude_pin" 0)"
    show_models "$codex_pin" "$claude_pin"
  else
    echo "  (Not asking: no terminal or --yes. To pin one: ./install.sh --codex-model ID --claude-model ID)"
  fi
fi
effective_codex="$codex_pin"
[ "$effective_codex" = default ] && effective_codex="$(read_codex_config_model)"
if [ -n "$effective_codex" ]; then
  kc=0; codex_model_known "$effective_codex" || kc=$?
  if [ "$kc" -eq 1 ]; then
    echo "⚠  Codex model '${effective_codex}' is not in this Codex's model list. Codex may silently run a different model."
  fi
fi
echo

CLAUDE_RENDERED="$(mktemp)"; CODEX_RENDERED="$(mktemp)"
trap 'rm -f "$CLAUDE_RENDERED" "$CODEX_RENDERED"' EXIT
render_block "$CLAUDE_TMPL" "$CLAUDE_FILE" CODEX_REVIEW_MODEL "$codex_pin" > "$CLAUDE_RENDERED"
render_block "$CODEX_TMPL" "$CODEX_FILE" CLAUDE_REVIEW_MODEL "$claude_pin" > "$CODEX_RENDERED"
upsert "$CLAUDE_FILE" "$CLAUDE_RENDERED" "Claude"
upsert "$CODEX_FILE"  "$CODEX_RENDERED"  "Codex"

if [ "$FAILED" -eq 1 ]; then
  echo
  echo "One file was left untouched (see ✗ above). Fix it and re-run."
  exit 1
fi

echo
# Presence checks — warn but don't fail; a CLI may be installed later.
have_claude=0; have_codex=0
command -v claude >/dev/null 2>&1 && have_claude=1
command -v codex  >/dev/null 2>&1 && have_codex=1
[ "$have_claude" -eq 1 ] || echo "⚠  'claude' not found on PATH — install Claude Code for the Codex→Claude direction to work."
[ "$have_codex"  -eq 1 ] || echo "⚠  'codex' not found on PATH — install Codex CLI for the Claude→Codex direction to work."
if [ "$have_claude" -eq 1 ] && [ "$have_codex" -eq 1 ]; then
  echo "Both CLIs detected. The cross-check is live in both directions."
fi
echo
echo "Done. Start a new session in either tool and it will cross-check danger/design plans automatically."
echo "Health check any time:  ./install.sh --check"
echo "To remove later:        ./install.sh --uninstall   (backups are named *.bak-crosscheck.*)"
