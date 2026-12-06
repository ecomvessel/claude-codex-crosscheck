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
- Fallback also covers running out of allowance. When Codex is unavailable the review is done by a
  fresh Claude subagent where one can be spawned; when Claude is unavailable, by a fresh Codex
  self-review pass. The receipt says it ran single-vendor.
- Re-checked on `claude` 2.1.337 and `codex` 0.167.1: every flag the rules use still exists
  (`--sandbox read-only`, `--skip-git-repo-check`, prompt from stdin with `-`, `--print`, `--tools`,
  `--permission-mode`, `--strict-mcp-config`). The self-test and `--check` pass.
- The installer now shows the model each reviewer will use and, on a terminal, asks you to keep it
  or pick another. With no terminal or `--yes` it only prints. New flags: `--codex-model`,
  `--claude-model`, `--yes`. A pin is stored in the installed block and survives re-runs.
- `--check` now lists the models and fails when the Codex model name is not in your Codex's model
  list (`codex debug models`). If that list cannot be read, it warns and exits 2 instead of "All good".
  The model of an active Codex `profile` is used when the config sets one.
- New `--check --probe` makes one tiny Codex call. It fails if the call errors or never answers OK,
  or if the run header names a different model than configured. The header shows the model Codex was
  asked to run, so this confirms the model is usable here but cannot prove the server did not
  substitute another one.
- `CROSSCHECK_MODE` and `MAX_ROUNDS` edited in the installed block are now kept by re-runs and by
  `--check`; an invalid value is reset to the default.
- Time limits on the model-list read and the probe, using `timeout`, `gtimeout` or perl (macOS has
  none of the first two by default).
- Installed blocks are now outdated: re-run `./install.sh` to pick up this version.
