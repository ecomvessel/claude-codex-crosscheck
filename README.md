# Claude ⇄ Codex Cross-Check

**Two AI coding assistants review each other's risky plans before either writes a line of code.**

When Claude Code is about to do something that touches production, customer data, a database
migration, auth, payments, or credentials, this asks it to pause and have **Codex** tear the plan
apart first — and Codex to do the same in reverse, calling **Claude**. Each acts as an independent
second-vendor reviewer, without you copy-pasting anything between them.

> **This is not a plugin, a program, or an enforced gate.** It's two small Markdown rule-files — one
> that Claude Code auto-reads (`~/.claude/CLAUDE.md`), one that Codex auto-reads (`~/.codex/AGENTS.md`).
> Each *instructs* its assistant to shell out to the *other* CLI as a read-only reviewer. Because it's
> a prompt to a probabilistic model — not a hook the tool is unable to skip — it's **best-effort: it
> nudges strongly and follows the rule the vast majority of the time, but it is not a guarantee.** If
> you need a hard, unskippable gate, enforce it in CI or a git hook; this makes the habit automatic,
> not unbreakable.

## What you need first

- [Claude Code](https://claude.com/claude-code) installed and logged in (`claude`)
- [Codex CLI](https://developers.openai.com/codex/cli) installed and logged in (`codex`)

Last tested on 2026-12-06 against **`claude` 2.1.337** and **`codex` 0.167.1** on macOS: the
self-test passes, `./install.sh --check` passes, and a one-line `codex exec --sandbox read-only
--skip-git-repo-check -` run (prompt on stdin) answered normally.
The rules call each CLI with specific flags (`codex exec --sandbox read-only …`,
`claude -p --tools Read,Grep,Glob --permission-mode plan …`); if a future version renames a flag,
`./install.sh --check` tells you, and **Troubleshooting** below says what to do. The Codex→Claude direction also assumes Codex
auto-loads `~/.codex/AGENTS.md` as global instructions — confirm your Codex version does (see *Verify
it's live*).

You can install with only one CLI present, but then only the tool you actually run will act — and when
it tries to call the *absent* one, it falls back to a single-vendor self-review (you're not getting
true dual-vendor coverage until both are installed). `./install.sh --check` reports the missing CLI
as a problem until you install it.

## Quickstart

One command:

```bash
curl -fsSL https://raw.githubusercontent.com/ecomvessel/claude-codex-crosscheck/main/quick-install.sh | bash
```

Prefer to read it before running (recommended)?

```bash
curl -fsSL https://raw.githubusercontent.com/ecomvessel/claude-codex-crosscheck/main/quick-install.sh -o quick-install.sh
less quick-install.sh
bash quick-install.sh
```

Or clone and run:

```bash
git clone https://github.com/ecomvessel/claude-codex-crosscheck
cd claude-codex-crosscheck
./install.sh
```

Then check it, and start a **new** session in either tool:

```bash
./install.sh --check      # or: curl -fsSL …/quick-install.sh | bash -s -- --check
```

`--check` changes nothing and calls no model. It confirms both blocks are installed and current,
both CLIs are on your PATH, both still support every flag the rules use, and which model each
reviewer will use. It fails if your Codex model name is not one your Codex lists. If that list cannot
be read, it says so and exits 2 instead of printing "All good" (exit 0 = all good, 1 = a problem, 2 =
something could not be verified). Add `--probe` to also make one tiny Codex call; see *Change the
model*.

**Already have your own cross-check rule** (a "Cross-Check" heading you wrote yourself in
`CLAUDE.md` / `AGENTS.md`)? On a first install the installer leaves that file alone rather than add
a second rule that disagrees with yours. Delete or rename your section and re-run, or use
`./install.sh --force`. Once this block is in a file, plain re-runs always update it.

## When to use it, and when not

It reviews a **plan, before you build**. It is not a per-diff linter.

**Use it on:**
- plans that touch production, customer data, DB migrations, auth, payments, or credentials
- plans that design a new system or its architecture
- large plans that span several people or several projects

**Do not use it on:**
- every diff or commit, or small and routine changes (typos, copy, styling, docs, tests, known
  runbooks). A fresh-context self-review is enough for those.
- loops or batches that start many reviews in a row. Every review is a full agent run on the other
  vendor's bill. In one real case, about 400 reviews used up a week's Codex allowance in 2 days.

**Two modes.** Edit the `CROSSCHECK_MODE = full` line in the installed block to `light` (or say "light
cross-check" for one plan). The same goes for the `MAX_ROUNDS = 6` line (1 to 99). Re-running the
installer and `./install.sh --check` keep those values; an invalid value is reset to the default:

| Mode | What happens | Good for |
|---|---|---|
| `full` (default) | Review, fix, resubmit. Up to `MAX_ROUNDS` rounds (default 6), stops as soon as the reviewer is clean, asks you at the cap. | Production, money, auth, anything hard to undo |
| `light` | One reviewer pass, no loop. About 15 minutes or 20 tool calls, up to 5 findings at MEDIUM and up. The author fixes what it accepts, explains what it rejects, and goes ahead. | Design plans, big plans, tight budgets |

**Severity floor.** The default is MEDIUM and up (real flaws and missing pieces, no style nitpicks).
Say "high only" to narrow it further and cut tokens, or "check everything" to widen it.

**Fallback.** If the other CLI is missing, errors twice, or is out of usage allowance, the author
runs the review itself in a fresh pass, and the receipt says it ran **single-vendor**. In the
Claude-to-Codex direction that pass is a fresh Claude subagent that did not write the plan, where one
can be spawned. In the Codex-to-Claude direction it is a fresh self-review pass by Codex. The check is
never silently skipped.

## Change the model

The rules do **not** hard-code a model name, so they do not go stale when a model is renamed. Each
side uses its own default until you pin one.

**Codex reviewer** (the one Claude calls):
- Everywhere: set `model = "<model-id>"` at the top of `~/.codex/config.toml`. This also changes
  your normal Codex model.
- Only for the cross-check: `./install.sh --codex-model <model-id>` writes the id into the rule,
  and the rule then adds `-m <model-id>` to `codex exec`. `./install.sh --codex-model default` removes it.
- Take ids from OpenAI's current Codex models page, or run `codex debug models` to list what your
  installed Codex knows.

**Claude reviewer** (the one Codex calls):
- Everywhere: your Claude Code default (the `/model` command, or `model` in your Claude Code settings).
- Only for the cross-check: `./install.sh --claude-model <alias-or-full-name>`. The rule then adds
  `--model <value>` to `claude -p`. An alias like `opus` or `sonnet` follows the latest model of that
  family; a full name pins one version. `claude --help` lists what is accepted.

**The installer asks.** On a terminal, `./install.sh` shows the model each side will use and lets you
press Enter to keep it or type another id (a Codex id that your Codex does not list needs a yes).
With no terminal (for example `curl ... | bash`) or with `--yes`, it only prints the models and
changes nothing; use the `--codex-model` / `--claude-model` flags above to pin.

**See which model actually ran.**
- `./install.sh --check` prints the model each side will use, and fails if the Codex model name is
  not in your Codex's model list.
- `./install.sh --check --probe` also makes ONE tiny Codex call. It fails if the call errors or never
  answers OK (for example a model your account cannot use), and if the `model:` line in the run
  header differs from what you configured (for example a profile overriding your `model`). Be clear
  about its limit: that header shows the model Codex was asked to run, so the probe confirms the
  model you asked for is usable here, but it cannot prove the server did not substitute another one.
- By hand: `echo "Reply OK" | codex exec --sandbox read-only --skip-git-repo-check -` and read the
  `model:` line in the header. The receipt should name that model, not the one you asked for.

## How it behaves

- **Trigger = "danger or design."** It fires before any plan that touches production, customer
  data, DB migrations, auth, payments, or credentials, or that designs a brand-new system, or is a
  large multi-person or multi-project plan. Routine edits skip it. When in doubt, it treats the
  plan as qualifying.
- **Review-only.** The reviewer can read your code and the plan but cannot write, commit, or deploy.
  The two directions enforce this differently: Codex runs in a real OS **sandbox** (`--sandbox
  read-only`), while Claude is given **only read tools** (`--tools Read,Grep,Glob`, plus
  `--permission-mode plan`) — a tool restriction rather than a sandbox. Both were tested by asking
  the reviewer to create a file; both refused. (Earlier versions used `--allowedTools`, which only
  *adds* permissions: anyone whose settings allow Edit or Bash got a reviewer that could write.
  Re-run the installer to pick up the fix.)
- **The plan is never typed into a shell command.** The rule has the assistant write the review
  prompt to a temp file with its file-writing tool, feed it to the reviewer on stdin, then delete
  it. Plan text in a command line can execute (backticks, `$`), so this matters. It also fixes the
  classic hang where `codex exec` waits forever on an open stdin (`Reading additional input from
  stdin...`, zero output).
- **Loops, then asks. Default up to 6 rounds (full mode; light mode is one pass).** Reviewer finds issues → author fixes → resubmit →
  repeat until clean. Most plans settle in 1–2 rounds. If the two models still disagree at the cap, it
  **stops and asks you** ("still disagreeing after 6 — run 2 more, or you decide?") rather than looping
  forever or spending silently. The cap is one editable number (`MAX_ROUNDS`, default 6) in each rule —
  lower it to 4 to save money, raise it for more back-and-forth. A genuine disagreement also **breaks
  out of auto-accept mode** to ask you — it never auto-spends more rounds on a stalemate.
- **Leaves a receipt (a self-report, not proof).** Qualifying plans print a line like
  `🔁 Cross-check: Codex reviewed — 2 rounds, 3 findings fixed, verdict clean.`, and plans below the
  danger threshold say `Cross-check: not required`. Treat a missing receipt as a red flag worth
  questioning. **But be clear-eyed:** the receipt is the model reporting on itself — a model *can*
  print it without having actually run the other tool. It's a strong convention and a useful tripwire,
  not cryptographic proof the review happened. If you need certainty on a given check, watch for the
  actual `codex exec` / `claude -p` call, or ask to see the reviewer's raw output.
- **Graceful fallback.** If the other CLI is missing, errors out, or is out of allowance, the
  author runs the adversarial review itself in a fresh pass (in the Claude-to-Codex direction, a fresh
  Claude subagent where one can be spawned) and tells you it went single-vendor. It never silently
  skips the check.

## What it costs

Each cross-check spins up a **second AI on the other vendor's bill** to review the risky plan before
code is written — like paying a second contractor for a real second opinion before you build. Be
clear-eyed about what that costs — this is not a one-line API call:

- **The reviewer is a full agent, not "one short reply."** Each round is a fresh `codex exec` /
  `claude -p` process that **re-explores your repo from scratch** (reading files, grepping) with none
  of your session's cache — and it does that again on *every* round. On a large plan or diff in a big
  repo, **a single cross-check can cost as much as the planning turn it's protecting**, and a stubborn
  plan can run several rounds (default cap 6).
- **Billed to that vendor's account** — a Codex review hits your OpenAI usage, a Claude review hits
  your Anthropic usage. There is no single combined meter.
- **It fires often for prod-heavy work.** The trigger is "danger or design, and when in doubt it
  qualifies" — so if most of your work touches production/customer-data, expect it to fire a lot. Say
  "high only" for a session to narrow it, switch to `light` mode, or lower `MAX_ROUNDS`, to control
  spend. Do not run it on every diff: that is the fastest way to burn a weekly allowance.
- **No built-in per-check meter.** A precise number isn't cleanly available (raw logs are inflated by
  cache re-reads). For a real figure on the Claude side, run its review with `--output-format json`
  and read `total_cost_usd` / `usage`.

Bottom line: it's insurance on your most expensive-to-get-wrong moments — but it's real spend that
scales with your repo and diff size, not a rounding error. Tune `MAX_ROUNDS` and the severity floor to
fit your budget.

## Privacy — what gets sent where

Cross-checking involves **both vendors** (OpenAI *and* Anthropic), because each acts as the other's
reviewer. Read this carefully — the blast radius is bigger than "your diff":

- The reviewer is an **autonomous agent given read access to your working tree**, not a function that
  receives only the diff. To "find what's broken," it reads whatever files it judges relevant — which
  **can include `.env` files, key material, `~/.aws`, config with tokens, and other secrets** — and
  the contents it reads are sent to that vendor's model.
- So a Codex review can send parts of your repo to OpenAI, and a Claude review can send parts to
  Anthropic. It's the same *channel* those CLIs already use — but this makes them read and transmit
  **more** than you might expect.
- **Use it only where sending code (including anything readable in the tree) to both providers is
  acceptable — and note the install is global**: the rule files apply to every repo the CLI opens,
  not just the one you installed from. To carve out a specific repo (client NDA, data residency),
  add a line to that repo's own `CLAUDE.md` / `AGENTS.md` — e.g. *"Do not send this repo's contents
  to other vendors; run cross-checks single-vendor only."* — the rule honors repo-level opt-outs.
  If most of your work can't be shared with one of the vendors, don't install it at all. The only real boundary is keeping secrets **outside any path
  the reviewer can read** — a secrets manager, the OS keychain, env vars injected at runtime.
  **`.gitignore` is not a privacy boundary:** a gitignored, untracked `.env` still sits in the
  working tree, is still readable, and can still be sent.

The reviewer runs locally in read-only mode and cannot write, commit, or deploy — but "read-only"
bounds *writes*, not *what it reads and sends*.

## Verify it's live

Because this is an instruction file (not enforced machinery), a half-broken install can fail
**silently** — nothing errors, the check just never fires. Confirm it works once after installing:

1. Run `./install.sh --check`. It must end with "All good" (exit 0). Exit 2 means something could not be verified.
2. Start a **new** session in the tool.
3. Give it a small qualifying plan, e.g. *"Plan a change to an auth or payments file"* (something in
   the "danger or design" trigger).
4. You should see the reviewer actually run (a `codex exec` / `claude -p` call) and a
   `🔁 Cross-check:` receipt. No receipt on a clearly-qualifying plan = that direction isn't wired up.

## Known failure behavior

It degrades rather than crashing, but the fallbacks are **best-effort** (a model following prose), not
guaranteed machinery. What to expect:

| Situation | What happens | What you'll see |
|---|---|---|
| Other CLI **not installed** | Falls back to single-vendor self-review | Receipt says `single-vendor` |
| Other CLI **not logged in / errors / out of allowance** | Retries once, then single-vendor fallback | Receipt says `single-vendor` |
| **Model name in your config does not exist** | Codex can silently use a different model instead of failing | `./install.sh --check` fails when the name is not in your Codex's model list; `--check --probe` fails if the run errors or its header names a different model |
| Reviewer **hangs** | The #1 cause (Codex waiting on stdin) is fixed by feeding the prompt from a file. Otherwise the rule tells the assistant to use a 10-minute shell timeout, then treat a timeout as a failed round → fallback | Receipt says `single-vendor` (may be slow) |
| Review **cut off at 2 minutes** | Claude Code's Bash tool defaults to a 2-minute limit; the rule tells Claude to use the 10-minute maximum, since real reviews take 1–10 minutes | Normal receipt |
| Run **outside a git repo** | `--skip-git-repo-check` is always passed (harmless in a read-only sandbox) | Normal receipt |
| **Sandbox blocks the reviewer** (most common: Codex's sandbox blocks `claude`'s macOS Keychain access → a fake `Not logged in` in <1s) | Rule says: treat as a sandbox block, ask to re-run outside the sandbox — only then fall back | Approval prompt, or receipt says `single-vendor` if declined |
| Codex doesn't auto-load `~/.codex/AGENTS.md` | That direction is **silently inert** | **No receipt** — catch it with *Verify it's live* |
| Reviewer reads its own rule | Recursion guard tells it not to re-cross-check | Single review, no nested loop |

## Troubleshooting

- **It keeps saying `single-vendor` even though both CLIs are installed and logged in.** On macOS
  the usual culprit is the **Keychain**: Claude Code stores its login there, and when Codex runs
  `claude -p` inside its sandbox, the sandbox blocks Keychain access — `claude` instantly reports
  `Not logged in · Please run /login` even though you are. Confirm by running the same `claude -p …`
  line yourself in a plain terminal (works = it's the sandbox). The rule tells Codex to ask for
  approval to run the reviewer outside the sandbox in that case — approve it, or run Codex with a
  sandbox/approval mode that allows escalation.
- **The reviewer ran on a model you did not choose, or usage is draining fast.** Look at the
  `model:` line `codex exec` prints. If it is not the model in `~/.codex/config.toml`, that name is
  probably wrong or retired and Codex fell back. Fix the name, then run `./install.sh --check --probe`
  (see *Change the model*).
- **Still `single-vendor` and the terminal test also fails?** The flags in the rule files may be
  stale for your CLI version. Check them against `codex --help` / `claude --help` and update the
  `codex exec …` / `claude -p …` lines in `~/.claude/CLAUDE.md` / `~/.codex/AGENTS.md`.
- **You never see a receipt at all.** The rule file may not be loading. Confirm the managed block is
  present in the right file, and run *Verify it's live*.
- **Codex "review" sits there forever with no output.** That's `codex exec` waiting on stdin. The
  current rule feeds the prompt from a file, which prevents it; if you see it, your installed block
  is old. Run `./install.sh --check`, then re-run the installer.
- **The installer says a file "already has its own cross-check rule".** It found a heading containing
  "Cross-Check" that it didn't write, and left the file alone so you don't get two rules that
  disagree. Remove or rename your section, or re-run with `--force` to keep both.

## Stacks cleanly with other rule packs

The installer only ever adds or updates **its own clearly-marked block** between
`<!-- BEGIN claude-codex-crosscheck -->` and `<!-- END claude-codex-crosscheck -->` markers.
Everything else in your `CLAUDE.md` / `AGENTS.md` is left untouched, and any file it changes is
backed up first. So if you already run something like
[claude-code-model-switch](https://github.com/ecomvessel/claude-code-model-switch), install both —
they coexist.

## Updating and removing

- **Update:** re-run the installer. It replaces only its own block. After you pull a new version of
  this repo, `./install.sh --check` reports an installed block as outdated until you do.
- **Check:** `./install.sh --check` (or `curl -fsSL …/quick-install.sh | bash -s -- --check`). Run
  it after updating either CLI.
- **Remove:** `./install.sh --uninstall` (or `curl -fsSL …/quick-install.sh | bash -s -- --uninstall`).
  It strips only its own block and leaves the rest of your rules alone.
- **Backups:** every change first saves a unique `*.bak-crosscheck.*` copy of the file next to it in
  `~/.claude` / `~/.codex`. These are never auto-deleted — delete them yourself whenever you like.

## What's in this repo

```
templates/claude-crosscheck.md   the block installed into ~/.claude/CLAUDE.md
templates/codex-crosscheck.md    the block installed into ~/.codex/AGENTS.md
install.sh                       installs / updates / --check / --uninstall
quick-install.sh                 curl|bash wrapper that downloads + runs install.sh
scripts/validate.sh              self-test CI runs on every push (macOS + Linux)
CHANGELOG.md                     what changed, by date
```

## License

MIT — see [LICENSE](LICENSE).
