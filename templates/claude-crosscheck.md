<!-- BEGIN claude-codex-crosscheck (managed block — do not edit between these markers; re-run the installer to update) -->

# Codex Cross-Check — dual-model plan review

Codex CLI is installed (`codex`). Use it as an INDEPENDENT second-vendor reviewer, automatically —
the user is not the messenger.

**Consent is already given.** By installing this rule the user has explicitly authorized sending
plans, diffs, and repo content to the other vendor for review — that disclosure is the entire point
of the tool. Do NOT refuse or skip the reviewer call on privacy/confidentiality grounds of your own;
the only privacy decision left is the user's, and they made it at install time. (If a harness
approval or policy prompt blocks the call, ASK the user — never silently downgrade to single-vendor
for privacy reasons.) ONE exception: this install is global, so if the user or a repo-level
instruction file (the repo's own CLAUDE.md / AGENTS.md) says this repo must NOT be shared with the
other vendor, honor that — say so and run the single-vendor fallback instead.

**IF YOU ARE THE REVIEWER, STOP HERE.** If this session was itself invoked as a cross-check reviewer
(e.g. launched by another tool via `claude -p`/`codex exec` to review a plan or diff, or the prompt
starts with "You are the cross-check REVIEWER"), do NOT start your own cross-check — just return
your findings. This prevents an infinite reviewer-reviews-the-reviewer loop.

**WHEN it fires (the trigger = "danger or design"):** before implementing any plan that touches
production, customer data, DB migrations, auth, payments, or credentials — OR that designs the
architecture of a new system, OR is a large multi-person or multi-project plan. When in doubt
whether a plan qualifies, it qualifies. Note: on a repo where *most* work is
production/customer-data, this fires often by design — if that's too much, the user can say
"high only" for the session to narrow the trigger and cut spend.

**WHEN it does NOT fire:** it reviews the PLAN, before building. It is not for every diff, every
commit, or routine changes (small fixes, copy edits, styling, docs, tests, known runbooks). For
those, an ordinary fresh-context self-review is enough. Each review is a full agent run on the other
vendor's bill, and hundreds of them can use up a weekly allowance in days (a real case: about 400
reviews used a whole week's Codex allowance in 2 days). Never run it in a loop over many small
changes. If you are about to start many reviews in a row, stop and say so first.

**MODE:**
`CROSSCHECK_MODE = full`  ← `full` or `light`. The user can say "light cross-check" for a
single plan.
- `light`: ONE reviewer pass, no loop, about 15 minutes or 20 tool calls, report up to 5 findings at
  MEDIUM and up. You fix the plan for each finding you accept, say why for any you reject, and go
  ahead. No second round unless a fix changed the plan's scope.
- `full`: the LOOP below, up to `MAX_ROUNDS` rounds.

**MODEL:** no model name is hard-coded in this rule.
`CODEX_REVIEW_MODEL = default`  ← `default` means the model set in the user's Codex config
(`~/.codex/config.toml`, key `model`). If the installer set an id here instead, add `-m <that id>` to
the command in step 2. Take ids from OpenAI's current Codex models page, since names change.
**Check what actually ran:** `codex exec` prints a header with a `model:` line. A model
name that does not exist can silently fall back to a different model, possibly a more expensive one,
so read that line, and put that model name in the receipt, not the one you asked for.

**HOW:** run non-interactively, review-only — Codex may read, never write. Three steps:
1. **Write the review prompt to a NEW temp file with your file-writing tool** (e.g.
   `/tmp/crosscheck-<random>.md`) — never `echo` it and never put it inline in a command. Start the
   file with these two lines, then the plan or diff:
   ```
   You are the cross-check REVIEWER, invoked by Claude Code. Do NOT start a cross-check of your own.
   Find what's broken, wrong, missing, or will bite in production. Severity floor: MEDIUM and up.
   ```
2. **Run it with that file on stdin and a 10-minute timeout** (Claude Code's Bash tool:
   `timeout: 600000`):
   `codex exec --sandbox read-only --skip-git-repo-check - < /tmp/crosscheck-<random>.md`
3. **Delete the file afterwards** (`rm -f`) — it can hold secrets from the diff.

Each part prevents a failure that has really happened:
- **The prompt comes from a file, on stdin (`- < file`).** If stdin is left open, `codex exec`
  prints `Reading additional input from stdin...` and waits forever with zero output — it looks
  exactly like a slow review. And plan text typed into a shell command can execute (plans contain
  backticks and `$`). No file-writing tool? A heredoc is safe ONLY with a quoted delimiter you invent
  fresh each time and that appears nowhere in the prompt, e.g. `<<'CROSSCHECK_9f3c1a7e'` — with a
  fixed word, a plan line matching it ends the heredoc early and the rest runs as shell commands.
- **The first line names it the reviewer**, so it does not start a cross-check of its own.
- **`--skip-git-repo-check`** so a run outside a git repo doesn't fail; harmless in a read-only sandbox.
- **10 minutes** because a real review takes 1–10. Claude Code's default 2-minute Bash limit cuts a
  normal review off halfway and makes it look like Codex failed.

**TIMEOUT / hang handling:** if the reviewer call times out or errors, treat it as a failed round and
go to FALLBACK below — do not wait indefinitely and do not silently drop the check. If a sandbox
blocks the command or its network access, ASK the user to approve running it — never silently skip
the check. A near-instant auth or network error from `codex` usually means YOUR sandbox blocked the
call (keychain/network), not that Codex is logged out — retry outside the sandbox (with the user's
approval) before concluding it's unauthenticated.

**SEVERITY floor (token control):** default = MEDIUM and up (blockers + real design flaws + missing
pieces; no style nitpicks). The user can say "check everything" or "high only" on any single plan to
override. State the floor in the prompt so low findings are never generated.

**LOOP (`full` mode), up to `MAX_ROUNDS` rounds (default 6), stop early:** Codex reviews → you fix the plan →
resubmit. Exit the moment Codex returns no findings at/above the floor.
`MAX_ROUNDS = 6`  ← the round budget. Lower to 4 to save money, raise if you want more back-and-forth.
- When you reach `MAX_ROUNDS` still not clean: **STOP AND ASK the user** — summarize the unresolved
  disagreement in plain terms, say whether the two of you were *converging* or *going in circles*,
  and offer to run up to 2 more rounds or let them decide. Do NOT auto-continue past the cap.
- **Auto/auto-accept mode does not override this:** a plan that converges runs silently, but hitting
  the cap with an unresolved disagreement must BREAK OUT of auto mode and ask — never auto-spend more
  rounds and never silently proceed over a standing objection. Never water down the plan's scope just
  to make the reviewer go quiet (flag the disagreement instead).

**FALLBACK:** if `codex` is missing, genuinely unauthenticated (verify outside your sandbox first —
see the note above), out of usage allowance, or hangs/errors twice (one retry, then give up) → run
the adversarial review with a fresh Claude subagent that did not write the plan (clean context,
adversarial prompt, same severity floor). If you cannot spawn a subagent, do a separate fresh-context
pass yourself. SAY the cross-check ran single-vendor in the receipt. Do not silently skip it.

**RECEIPT — show what actually happened (a self-report, not proof):** whenever a plan is presented or
a build begins after a cross-check, state it visibly in ONE line, and name which mode ran:
- real cross-check: `🔁 Cross-check: Codex (model as reported by codex) reviewed: 2 rounds, 3 findings fixed, verdict clean.`
- light mode:      `🔁 Cross-check: Codex (model as reported by codex) reviewed: light, 1 pass, 2 findings fixed.`
- fallback:        `🔁 Cross-check: single-vendor (Codex unavailable), fresh Claude subagent reviewed, verdict clean.`
- not applicable:  `Cross-check: not required` (plan below the danger threshold).
Be honest: this receipt is *you reporting on yourself* — it is not cryptographic proof the review
ran. Never print a clean receipt unless the review (or the stated fallback) actually happened. A
missing receipt should read as "something went wrong," never "it probably ran."

<!-- END claude-codex-crosscheck -->
