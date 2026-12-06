#!/usr/bin/env bash
# validate.sh — repo self-test. Run from anywhere: bash scripts/validate.sh
# Checks repo structure, template integrity, and install.sh's actual safety behaviors
# in a throwaway HOME. Exits non-zero on any failure.
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
unset CODEX_HOME CLAUDE_CONFIG_DIR ANTHROPIC_MODEL   # the tests use a throwaway HOME, never yours
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); echo "  ok   $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  FAIL $1"; }
check() { # <description> <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$desc"; else bad "$desc"; fi
}

# ---------- structure ----------
check "install.sh exists and is executable"      test -x "$REPO/install.sh"
check "quick-install.sh exists"                  test -f "$REPO/quick-install.sh"
check "README.md exists"                         test -s "$REPO/README.md"
check "LICENSE exists"                           test -s "$REPO/LICENSE"
check "claude template exists"                   test -s "$REPO/templates/claude-crosscheck.md"
check "codex template exists"                    test -s "$REPO/templates/codex-crosscheck.md"

# ---------- template integrity ----------
for t in claude-crosscheck.md codex-crosscheck.md; do
  f="$REPO/templates/$t"
  b=$(grep -c '^<!-- BEGIN claude-codex-crosscheck' "$f")
  e=$(grep -c '^<!-- END claude-codex-crosscheck -->' "$f")
  if [ "$b" = 1 ] && [ "$e" = 1 ]; then ok "[$t] exactly one BEGIN/END marker pair"; else bad "[$t] marker pairs (BEGIN=$b END=$e)"; fi
  if grep -qiE 'TODO|FIXME|PLACEHOLDER|<your-' "$f"; then bad "[$t] contains placeholder text"; else ok "[$t] no placeholder text"; fi
done
# the codex template must teach the sandbox/Keychain handling and must not reference tooling that
# does not ship with this repo
check "[codex tmpl] documents the Keychain false 'Not logged in'"  grep -q 'Keychain' "$REPO/templates/codex-crosscheck.md"
check "[codex tmpl] no reference to a claude-review wrapper"       bash -c "! grep -q 'claude-review' '$REPO/templates/codex-crosscheck.md'"
check "[both tmpl] receipt rule present"  bash -c "grep -ql 'Cross-check:' '$REPO/templates/claude-crosscheck.md' && grep -ql 'Cross-check:' '$REPO/templates/codex-crosscheck.md'"
# regression guards for failures seen in real use
CT="$REPO/templates/claude-crosscheck.md"; XT="$REPO/templates/codex-crosscheck.md"
check "[claude tmpl] codex reads the prompt from a file on stdin (no stdin hang)"  grep -qF 'codex exec --sandbox read-only --skip-git-repo-check - < /tmp/crosscheck-' "$CT"
check "[claude tmpl] tells Claude to use the 10-minute shell timeout"            grep -qF 'timeout: 600000' "$CT"
check "[codex tmpl] claude reviewer is truly read-only (--tools + plan mode)"     grep -qF 'claude -p --tools Read,Grep,Glob --permission-mode plan --strict-mcp-config < /tmp/crosscheck-' "$XT"
check "[codex tmpl] no claude -p command uses --allowedTools"                     bash -c "! grep -E 'claude -p[^\`]*--allowedTools' '$XT'"
check "[both tmpl] prompt opens with the reviewer line (recursion guard)"         bash -c "grep -q 'You are the cross-check REVIEWER' '$CT' && grep -q 'You are the cross-check REVIEWER' '$XT'"
check "[both tmpl] heredoc fallback demands a fresh, unique delimiter"           bash -c "grep -q 'appears nowhere in the prompt' '$CT' && grep -q 'appears nowhere in the prompt' '$XT'"
check "[both tmpl] no fixed heredoc delimiter left in the commands"               bash -c "! grep -qF \"<<'CROSSCHECK_EOF'\" '$CT' && ! grep -qF \"<<'CROSSCHECK_EOF'\" '$XT'"
check "[both tmpl] says when NOT to run it (not every diff)"                      bash -c "grep -q 'WHEN it does NOT fire' '$CT' && grep -q 'WHEN it does NOT fire' '$XT'"
check "[both tmpl] has light and full modes"                                      bash -c "grep -q 'CROSSCHECK_MODE' '$CT' && grep -q 'CROSSCHECK_MODE' '$XT'"
check "[claude tmpl] tells Claude to check which model codex actually ran"        grep -q 'model:' "$CT"
check "[both tmpl] no hard-coded model names"                                     bash -c "! grep -qiE 'gpt-[0-9]|claude-(opus|sonnet|haiku|fable)-[0-9]' '$CT' '$XT'"
check "[both tmpl] says to delete the prompt file afterwards"                     bash -c "grep -q 'Delete the file afterwards' '$CT' && grep -q 'Delete the file afterwards' '$XT'"

# ---------- install.sh behavior in a sandbox HOME ----------
SB="$(mktemp -d)"
trap 'rm -rf "$SB"' EXIT
# run the installer with the SAME bash running this test (CI runs it under macOS /bin/bash 3.2)
run_install() { HOME="$SB/home" "$BASH" "$REPO/install.sh" "$@" 2>&1; }

# fresh install creates both files identical to the templates
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"
out="$(run_install)"; rc=$?
[ $rc -eq 0 ] && ok "[fresh] install exits 0" || bad "[fresh] install exits 0 (rc=$rc)"
check "[fresh] Claude file created equal to template"  cmp -s "$SB/home/.claude/CLAUDE.md" "$REPO/templates/claude-crosscheck.md"
check "[fresh] Codex file created equal to template"   cmp -s "$SB/home/.codex/AGENTS.md"  "$REPO/templates/codex-crosscheck.md"

# re-run is a no-op (idempotent) and leaves no backups behind
out="$(run_install)"
echo "$out" | grep -q "already up to date" && ok "[rerun] reports already up to date" || bad "[rerun] reports already up to date"
n=$(find "$SB/home" -name '*.bak-crosscheck.*' | wc -l | tr -d ' ')
[ "$n" = 0 ] && ok "[rerun] no backup files created on a no-op" || bad "[rerun] no backup files created on a no-op ($n found)"

# appending to an existing file preserves the user's own rules and makes a backup
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude" "$SB/home/.codex"
printf '# My own rules\nnever delete prod\n' > "$SB/home/.claude/CLAUDE.md"
run_install >/dev/null
check "[append] user's own rules preserved"  grep -q 'never delete prod' "$SB/home/.claude/CLAUDE.md"
check "[append] block appended"              grep -q '^<!-- BEGIN claude-codex-crosscheck' "$SB/home/.claude/CLAUDE.md"
n=$(find "$SB/home/.claude" -name '*.bak-crosscheck.*' | wc -l | tr -d ' ')
[ "$n" = 1 ] && ok "[append] exactly one backup written" || bad "[append] exactly one backup written ($n found)"

# updating replaces ONLY the managed block, still preserving the user's rules
sed -i.orig 's/adversarial/ADVERSARIAL-STALE/' "$SB/home/.claude/CLAUDE.md" 2>/dev/null || true
run_install >/dev/null
check "[update] stale block content replaced"  bash -c "! grep -q 'ADVERSARIAL-STALE' '$SB/home/.claude/CLAUDE.md'"
check "[update] user's own rules preserved"    grep -q 'never delete prod' "$SB/home/.claude/CLAUDE.md"

# a broken (unterminated) marker aborts that file untouched and exits non-zero
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude"
printf '<!-- BEGIN claude-codex-crosscheck v1 -->\nno end marker here\n' > "$SB/home/.claude/CLAUDE.md"
cp "$SB/home/.claude/CLAUDE.md" "$SB/broken.orig"
out="$(run_install)"; rc=$?
[ $rc -ne 0 ] && ok "[broken-marker] install exits non-zero" || bad "[broken-marker] install exits non-zero"
check "[broken-marker] file left byte-identical"  cmp -s "$SB/home/.claude/CLAUDE.md" "$SB/broken.orig"

# a prose MENTION of the marker (not at line start) must not be treated as a marker
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude"
printf '# notes\n  the <!-- BEGIN claude-codex-crosscheck marker is discussed here\n' > "$SB/home/.claude/CLAUDE.md"
run_install >/dev/null
check "[prose-mention] prose line preserved"  grep -q 'is discussed here' "$SB/home/.claude/CLAUDE.md"

# uninstall removes only the managed block and keeps the user's rules
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude"
printf '# My own rules\nnever delete prod\n' > "$SB/home/.claude/CLAUDE.md"
run_install >/dev/null
run_install --uninstall >/dev/null
check "[uninstall] managed block removed"     bash -c "! grep -q '^<!-- BEGIN claude-codex-crosscheck' '$SB/home/.claude/CLAUDE.md'"
check "[uninstall] user's own rules survive"  grep -q 'never delete prod' "$SB/home/.claude/CLAUDE.md"

# a symlinked target is written THROUGH (link preserved, referent updated)
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude" "$SB/real"
printf '# real file\n' > "$SB/real/CLAUDE.md"
ln -s "$SB/real/CLAUDE.md" "$SB/home/.claude/CLAUDE.md"
run_install >/dev/null
check "[symlink] link preserved"          test -L "$SB/home/.claude/CLAUDE.md"
check "[symlink] referent got the block"  grep -q '^<!-- BEGIN claude-codex-crosscheck' "$SB/real/CLAUDE.md"

# a directory in the target's place is refused with a clear failure
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude/CLAUDE.md"   # directory, not a file
out="$(run_install)"; rc=$?
[ $rc -ne 0 ] && ok "[dir-target] install exits non-zero" || bad "[dir-target] install exits non-zero"
echo "$out" | grep -q "not a readable regular file" && ok "[dir-target] clear error message" || bad "[dir-target] clear error message"

# an existing HAND-WRITTEN cross-check rule is not duplicated (file untouched, non-zero exit) ...
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude"
printf '# My rules\n\n## Codex Cross-Check (my own version)\nalways review\n' > "$SB/home/.claude/CLAUDE.md"
cp "$SB/home/.claude/CLAUDE.md" "$SB/own.orig"
out="$(run_install)"; rc=$?
[ $rc -ne 0 ] && ok "[own-rule] install exits non-zero" || bad "[own-rule] install exits non-zero"
check "[own-rule] file left byte-identical"  cmp -s "$SB/home/.claude/CLAUDE.md" "$SB/own.orig"
echo "$out" | grep -q "already has its own cross-check rule" && ok "[own-rule] clear message" || bad "[own-rule] clear message"
# ... unless --force
run_install --force >/dev/null
check "[own-rule --force] block added"        grep -q '^<!-- BEGIN claude-codex-crosscheck' "$SB/home/.claude/CLAUDE.md"
check "[own-rule --force] own rule preserved" grep -q 'always review' "$SB/home/.claude/CLAUDE.md"
# once our block is in, a PLAIN re-run must still update it (never strand someone on an old block)
sed -i.orig 's/adversarial/ADVERSARIAL-STALE/' "$SB/home/.claude/CLAUDE.md"
out="$(run_install)"; rc=$?
[ $rc -eq 0 ] && ok "[own-rule update] plain re-run exits 0" || bad "[own-rule update] plain re-run exits 0 (rc=$rc)"
check "[own-rule update] stale block refreshed"  bash -c "! grep -q 'ADVERSARIAL-STALE' '$SB/home/.claude/CLAUDE.md'"
check "[own-rule update] own rule still there"   grep -q 'always review' "$SB/home/.claude/CLAUDE.md"
# and a normal re-run after install is still fine (the managed block's own heading doesn't count)
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"
run_install >/dev/null; out="$(run_install)"; rc=$?
[ $rc -eq 0 ] && ok "[rerun] managed heading is not mistaken for a hand-written rule" || bad "[rerun] managed heading is not mistaken for a hand-written rule (rc=$rc)"

# --check : uses stub CLIs so it never calls a real model
mkdir -p "$SB/bin"
printf '#!/bin/sh\necho "-p, --print --tools --permission-mode --strict-mcp-config"\n' > "$SB/bin/claude"
# the codex stub also answers `codex debug models` (a tiny catalog) and a probe run (`... -` on stdin)
cat > "$SB/bin/codex" <<'STUB'
#!/bin/sh
case " $* " in
  *" debug models "*)
    [ -n "${STUB_SLOW:-}" ] && exec sleep 10
    [ -n "${STUB_NOCAT:-}" ] && exit 1
    printf '{"models":[{"slug":"model-a"},{"slug":"model-b"}]}\n' ;;
  *" --help "*) echo "--sandbox --skip-git-repo-check" ;;
  *" - "*)
    cat >/dev/null
    echo "model: ${STUB_REPORTED-model-a}"
    if [ -n "${STUB_FAIL:-}" ]; then echo "403 model not available for your plan" >&2; exit 1; fi
    echo "${STUB_REPLY-OK}" ;;
esac
STUB
chmod +x "$SB/bin/claude" "$SB/bin/codex"
run_check() { HOME="$SB/home" PATH="$SB/bin:$PATH" "$BASH" "$REPO/install.sh" --check 2>&1; }
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && ok "[check] not installed -> non-zero" || bad "[check] not installed -> non-zero"
run_install >/dev/null
out="$(run_check)"; rc=$?
[ $rc -eq 0 ] && ok "[check] fresh install -> all good" || bad "[check] fresh install -> all good (rc=$rc): $out"
sed -i.orig 's/adversarial/ADVERSARIAL-STALE/' "$SB/home/.codex/AGENTS.md"
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "outdated" && ok "[check] stale block detected" || bad "[check] stale block detected"
run_install >/dev/null
printf '#!/bin/sh\necho "--sandbox"\n' > "$SB/bin/codex"
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "skip-git-repo-check" && ok "[check] renamed CLI flag detected" || bad "[check] renamed CLI flag detected"
before="$(find "$SB/home" -type f | sort | xargs cat | cksum)"
run_check >/dev/null
after="$(find "$SB/home" -type f | sort | xargs cat | cksum)"
[ "$before" = "$after" ] && ok "[check] writes nothing" || bad "[check] writes nothing"

# ---------- reviewer models: pin, show, ask, and the silent-fallback check ----------
# (the stubs above were rewritten by earlier tests; put the full codex stub and a good claude stub back)
cat > "$SB/bin/codex" <<'STUB'
#!/bin/sh
case " $* " in
  *" debug models "*)
    [ -n "${STUB_SLOW:-}" ] && exec sleep 10
    [ -n "${STUB_NOCAT:-}" ] && exit 1
    printf '{"models":[{"slug":"model-a"},{"slug":"model-b"}]}\n' ;;
  *" --help "*) echo "--sandbox --skip-git-repo-check" ;;
  *" - "*)
    cat >/dev/null
    echo "model: ${STUB_REPORTED-model-a}"
    if [ -n "${STUB_FAIL:-}" ]; then echo "403 model not available for your plan" >&2; exit 1; fi
    echo "${STUB_REPLY-OK}" ;;
esac
STUB
printf '#!/bin/sh\necho "-p, --print --tools --permission-mode --strict-mcp-config"\n' > "$SB/bin/claude"
chmod +x "$SB/bin/claude" "$SB/bin/codex"
run_check_p() { HOME="$SB/home" PATH="$SB/bin:$PATH" "$@" "$BASH" "$REPO/install.sh" --check --probe 2>&1; }
codex_cfg() { mkdir -p "$SB/home/.codex"; printf 'model = "%s"\nmodel_reasoning_effort = "high"\n[profiles.x]\nmodel = "ignored"\n' "$1" > "$SB/home/.codex/config.toml"; }
run_install_p() { HOME="$SB/home" PATH="$SB/bin:$PATH" "$BASH" "$REPO/install.sh" "$@" 2>&1; }

# non-interactive install prints the models and does not ask
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; codex_cfg model-a
out="$(run_install_p)"
echo "$out" | grep -q "Codex reviewer  : model-a" && ok "[models] install shows the Codex model from config" || bad "[models] install shows the Codex model from config"
echo "$out" | grep -q "Not asking" && ok "[models] non-interactive install does not ask" || bad "[models] non-interactive install does not ask"
check "[models] default block has no pin"  grep -q '^`CODEX_REVIEW_MODEL = default`' "$SB/home/.claude/CLAUDE.md"

# --codex-model / --claude-model pin, survive a plain re-run, and --check does not call them outdated
out="$(run_install_p --codex-model model-b --claude-model opus)"
check "[models] --codex-model written into the Claude rule"  grep -q '^`CODEX_REVIEW_MODEL = model-b`' "$SB/home/.claude/CLAUDE.md"
check "[models] --claude-model written into the Codex rule"  grep -q '^`CLAUDE_REVIEW_MODEL = opus`' "$SB/home/.codex/AGENTS.md"
run_install_p >/dev/null
check "[models] a plain re-run keeps the pin"  grep -q '^`CODEX_REVIEW_MODEL = model-b`' "$SB/home/.claude/CLAUDE.md"
out="$(run_check)"; rc=$?
[ $rc -eq 0 ] && ok "[models] --check accepts a pinned block as current" || bad "[models] --check accepts a pinned block as current (rc=$rc): $out"
echo "$out" | grep -q "Codex reviewer  : model-b  (pinned in the rule)" && ok "[models] --check shows the pinned model" || bad "[models] --check shows the pinned model"
run_install_p --codex-model default >/dev/null
check "[models] --codex-model default removes the pin"  grep -q '^`CODEX_REVIEW_MODEL = default`' "$SB/home/.claude/CLAUDE.md"

# unusable ids are refused and nothing is written
before="$(cat "$SB/home/.claude/CLAUDE.md")"
for bad_id in 'a b' '-x' 'x;rm' '$(id)'; do
  out="$(run_install_p --codex-model "$bad_id")"; rc=$?
  [ $rc -ne 0 ] && ok "[models] refuses model id '$bad_id'" || bad "[models] refuses model id '$bad_id'"
done
[ "$before" = "$(cat "$SB/home/.claude/CLAUDE.md")" ] && ok "[models] refused ids change nothing" || bad "[models] refused ids change nothing"
out="$(run_install_p --codex-model)"; rc=$?
[ $rc -ne 0 ] && ok "[models] --codex-model without a value refused" || bad "[models] --codex-model without a value refused"
out="$(run_install_p --check --codex-model model-a)"; rc=$?
[ $rc -ne 0 ] && ok "[models] model flags refused with --check" || bad "[models] model flags refused with --check"
out="$(run_install_p --probe)"; rc=$?
[ $rc -ne 0 ] && ok "[models] --probe refused without --check" || bad "[models] --probe refused without --check"

# interactive install asks, Enter keeps, a typed id pins, an unknown Codex id needs a yes
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; codex_cfg model-a
out="$(printf 'model-b\nsonnet\n' | CCX_ASSUME_TTY=1 run_install_p)"
check "[ask] typed Codex id pinned"   grep -q '^`CODEX_REVIEW_MODEL = model-b`' "$SB/home/.claude/CLAUDE.md"
check "[ask] typed Claude id pinned"  grep -q '^`CLAUDE_REVIEW_MODEL = sonnet`' "$SB/home/.codex/AGENTS.md"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; codex_cfg model-a
out="$(printf '\n\n' | CCX_ASSUME_TTY=1 run_install_p)"
check "[ask] Enter keeps the default (Codex)"   grep -q '^`CODEX_REVIEW_MODEL = default`' "$SB/home/.claude/CLAUDE.md"
check "[ask] Enter keeps the default (Claude)"  grep -q '^`CLAUDE_REVIEW_MODEL = default`' "$SB/home/.codex/AGENTS.md"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; codex_cfg model-a
out="$(printf 'nope-9\nn\n\n' | CCX_ASSUME_TTY=1 run_install_p)"
echo "$out" | grep -q "not in this Codex's model list" && ok "[ask] warns about a Codex id Codex does not list" || bad "[ask] warns about a Codex id Codex does not list"
check "[ask] declining the unknown id keeps the old value"  grep -q '^`CODEX_REVIEW_MODEL = default`' "$SB/home/.claude/CLAUDE.md"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; codex_cfg model-a
out="$(printf 'nope-9\ny\n\n' | CCX_ASSUME_TTY=1 run_install_p)"
check "[ask] confirming the unknown id pins it"  grep -q '^`CODEX_REVIEW_MODEL = nope-9`' "$SB/home/.claude/CLAUDE.md"
out="$(printf 'model-b\n\n' | CCX_ASSUME_TTY=1 run_install_p --yes)"
echo "$out" | grep -q "Not asking" && ok "[ask] --yes never asks" || bad "[ask] --yes never asks"

# --check: a configured Codex model Codex does not list is a problem (the silent-fallback gotcha)
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; run_install_p >/dev/null
codex_cfg model-a
out="$(run_check)"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q "is in this Codex's model list" && ok "[check] known Codex model passes" || bad "[check] known Codex model passes (rc=$rc)"
codex_cfg gpt-typo
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "not in this Codex's model list" && ok "[check] unknown Codex model is flagged" || bad "[check] unknown Codex model is flagged (rc=$rc)"
# --probe: a run that reports a different model than configured is a problem; a match passes
codex_cfg model-a
out="$(STUB_REPORTED=model-a run_check_p env)"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q "Probe run: Codex answered, and its header named model 'model-a'" && ok "[probe] matching model passes" || bad "[probe] matching model passes (rc=$rc): $out"
out="$(STUB_REPORTED=model-b run_check_p env)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "header named 'model-b'" && ok "[probe] a different reported model is flagged" || bad "[probe] a different reported model is flagged (rc=$rc)"
out="$(STUB_REPORTED='' run_check_p env)"; rc=$?
[ $rc -ne 0 ] && ok "[probe] a run reporting no model is flagged" || bad "[probe] a run reporting no model is flagged"
# without --probe no model is ever called
out="$(STUB_REPORTED=model-b run_check)"; echo "$out" | grep -q "Probe run" && bad "[check] no probe without --probe" || ok "[check] no probe without --probe"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; run_install_p >/dev/null

# [finding 1] a probe whose Codex call FAILED (or never answered) must not be green
out="$(STUB_FAIL=1 run_check_p env)"; rc=$?
[ $rc -ne 0 ] && ! echo "$out" | grep -q "✓ Probe run" && ! echo "$out" | grep -q "^All good" && echo "$out" | grep -q "403 model not available" \
  && ok "[probe] a failed Codex run is a problem and shows the error" || bad "[probe] a failed Codex run is a problem and shows the error (rc=$rc): $out"
out="$(STUB_REPLY='something else' run_check_p env)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "never answered OK" && ok "[probe] a run with no OK reply is a problem" || bad "[probe] a run with no OK reply is a problem (rc=$rc)"

# [finding 2] a configured Codex model that could not be verified is never "All good"
codex_cfg model-a
out="$(STUB_NOCAT=1 run_check)"; rc=$?
[ $rc -eq 2 ] && ! echo "$out" | grep -q "^All good" && echo "$out" | grep -q "NOT verified" \
  && ok "[check] unreadable model list -> warning, exit 2, not All good" || bad "[check] unreadable model list -> warning, exit 2, not All good (rc=$rc): $out"
rm -f "$SB/home/.codex/config.toml"
out="$(STUB_NOCAT=1 run_check)"; rc=$?
[ $rc -eq 0 ] && ok "[check] no model configured, nothing to verify -> still All good" || bad "[check] no model configured, nothing to verify -> still All good (rc=$rc)"
codex_cfg model-a
# a stuck model list is cut off instead of hanging (works with timeout, gtimeout or perl)
start=$(date +%s)
out="$(STUB_SLOW=1 CCX_TIMEOUT=1 run_check)"; rc=$?
elapsed=$(( $(date +%s) - start ))
[ $rc -eq 2 ] && [ "$elapsed" -lt 8 ] && ok "[check] a stuck model list is cut off by the time limit" || bad "[check] a stuck model list is cut off by the time limit (rc=$rc, ${elapsed}s)"

# [finding 3] CROSSCHECK_MODE and MAX_ROUNDS set in the installed block are valid settings
CL="$SB/home/.claude/CLAUDE.md"; CX="$SB/home/.codex/AGENTS.md"
sed -i.orig 's/^`CROSSCHECK_MODE = full`/`CROSSCHECK_MODE = light`/; s/^`MAX_ROUNDS = 6`/`MAX_ROUNDS = 4`/' "$CL"
sed -i.orig 's/^`CROSSCHECK_MODE = full`/`CROSSCHECK_MODE = light`/' "$CX"
grep -q '^`CROSSCHECK_MODE = light`' "$CL" && grep -q '^`MAX_ROUNDS = 4`' "$CL" && ok "[settings] test edit applied" || bad "[settings] test edit applied"
out="$(run_check)"; rc=$?
[ $rc -eq 0 ] && ok "[settings] --check accepts a hand-set mode and round budget" || bad "[settings] --check accepts a hand-set mode and round budget (rc=$rc): $out"
run_install_p --yes >/dev/null
check "[settings] a re-run keeps CROSSCHECK_MODE (Claude rule)"  grep -q '^`CROSSCHECK_MODE = light`' "$CL"
check "[settings] a re-run keeps MAX_ROUNDS"                     grep -q '^`MAX_ROUNDS = 4`' "$CL"
check "[settings] a re-run keeps CROSSCHECK_MODE (Codex rule)"   grep -q '^`CROSSCHECK_MODE = light`' "$CX"
# an invalid value is not carried over: --check calls it hand-edited and a re-run restores the default
sed -i.orig 's/^`CROSSCHECK_MODE = light`/`CROSSCHECK_MODE = bogus`/; s/^`MAX_ROUNDS = 4`/`MAX_ROUNDS = 0`/' "$CL"
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "outdated or was hand-edited" && ok "[settings] an invalid mode or round budget is flagged" || bad "[settings] an invalid mode or round budget is flagged (rc=$rc)"
run_install_p --yes >/dev/null
check "[settings] a re-run replaces an invalid mode with the default"  grep -q '^`CROSSCHECK_MODE = full`' "$CL"
check "[settings] a re-run replaces an invalid round budget"           grep -q '^`MAX_ROUNDS = 6`' "$CL"
# any other edit inside the block still counts as hand-edited
sed -i.orig 's/adversarial/ADVERSARIAL-STALE/' "$CL"
out="$(run_check)"; rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "outdated or was hand-edited" && ok "[settings] other edits are still flagged" || bad "[settings] other edits are still flagged (rc=$rc)"
run_install_p --yes >/dev/null

# the model comes from the active Codex profile when the config names one
printf 'model = "model-a"\nprofile = "p"\n[profiles.p]\nmodel = "model-b"\n' > "$SB/home/.codex/config.toml"
out="$(run_check)"
echo "$out" | grep -q "Codex reviewer  : model-b" && ok "[models] the active Codex profile's model is the one shown" || bad "[models] the active Codex profile's model is the one shown"
codex_cfg model-a
check "[codex tmpl] receipt examples have a model slot"  grep -q 'Claude (model used) reviewed' "$XT"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; run_install_p >/dev/null

# someone running their OWN hand-written rule is told so, not told to "run ./install.sh"
printf '#!/bin/sh\necho "--sandbox --skip-git-repo-check"\n' > "$SB/bin/codex"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home/.claude" "$SB/home/.codex"
printf '# Codex Cross-Check (mine)\n' > "$SB/home/.claude/CLAUDE.md"
printf '## Claude Cross-Check (mine)\n' > "$SB/home/.codex/AGENTS.md"
out="$(run_check)"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q "own hand-written cross-check rule" && ok "[check] own hand-written rule reported, not a failure" || bad "[check] own hand-written rule reported, not a failure (rc=$rc)"

# a missing CLI is a problem, never "All good"
rm -rf "${SB:?}/home"; mkdir -p "$SB/home"; run_install >/dev/null
out="$(HOME="$SB/home" PATH="/usr/bin:/bin" "$BASH" "$REPO/install.sh" --check 2>&1)"; rc=$?
[ $rc -ne 0 ] && ! echo "$out" | grep -q "All good" && ok "[check] missing CLIs -> non-zero, no 'All good'" || bad "[check] missing CLIs -> non-zero, no 'All good' (rc=$rc)"

# two modes at once are refused, and nothing is uninstalled
out="$(run_install --check --uninstall)"; rc=$?
[ $rc -ne 0 ] && ok "[args] --check + --uninstall refused" || bad "[args] --check + --uninstall refused"
check "[args] block still installed after refused combo"  grep -q '^<!-- BEGIN claude-codex-crosscheck' "$SB/home/.claude/CLAUDE.md"

# unknown options are refused
out="$(run_install --bogus)"; rc=$?
[ $rc -ne 0 ] && ok "[args] unknown option refused" || bad "[args] unknown option refused"

echo
echo "passed: $PASS   failed: $FAIL"
if [ "$FAIL" -gt 0 ]; then echo "FAIL"; exit 1; fi
echo "PASS"
