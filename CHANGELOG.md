# Changelog

## 2026-12-06

- Rules no longer name any model. They use the model in your Codex or Claude Code setup, and the
  README shows how to pin one (`-m` for `codex exec`, `--model` for `claude -p`).
- Documented a real gotcha: a model name that does not exist can silently fall back to a different,
  possibly more expensive model. The rule now says to read the `model:` line that `codex exec` prints
  and to put that model in the receipt.
- New "When to use it, and when not" section in the README and both rules: use it on plans that are
  dangerous, that design a system, or that are large; do not run it on every diff, because hundreds of
  reviews can use up a weekly allowance in days.
- New `CROSSCHECK_MODE` setting: `full` (the loop, default) or `light` (one pass, about 15 minutes,
  up to 5 findings at MEDIUM and up).
- Fallback is now a fresh Claude subagent when Codex is missing, errors twice, or is out of allowance,
  and the receipt says it ran single-vendor.
- Re-checked on `claude` 2.1.337 and `codex` 0.167.1: every flag the rules use still exists
  (`--sandbox read-only`, `--skip-git-repo-check`, prompt from stdin with `-`, `--print`, `--tools`,
  `--permission-mode`, `--strict-mcp-config`). The self-test and `--check` pass.
- Installed blocks are now outdated: re-run `./install.sh` to pick up this version.
