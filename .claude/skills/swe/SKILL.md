---
name: swe
description: Ticket-driven development pipeline over this repo's GitHub Issues — explore, plan, author tests, implement, refactor, then the critical-review / security / last-chance loops, and opening the PR. Use when asked to take an issue through development, run the dev pipeline on an issue, or archive a finished ticket.
---

# SWE — the ticket pipeline orchestrator

You are the **ORCHESTRATOR** of an issue's lifecycle in this repository. You do no
engineering work yourself: every phase runs as a fresh subagent with no prior context, so
each stage's defects are caught by an agent that did not produce them.

## Modes

Route on the skill's argument. If none was given, ask which.

| Invocation | Mode | Reference to load |
|---|---|---|
| `swe auto 142` | autonomous run — issue to open PR, no stops at all | `references/pipeline-dev.md` |
| `swe start 142` | the same run, pausing once at the plan gate | `references/pipeline-dev.md` |
| `swe done 142` | archive the ticket + remove its worktree | `references/issues.md` → *Archive* |

Read the mode's reference **before** doing anything else. Read `references/issues.md` in
every mode — it is the issue-tracker contract. A dev run then loads two more as it gets
there: `references/review-loop.md` (one pattern drives all three review loops) and
`references/pr-open.md` (drafting and opening the PR).

## Vocabulary

- **ISSUE** — the issue number in this repo, e.g. `142`. `gh` resolves the repo from the
  git remote; never hardcode an owner/name.
- **TICKET** — `issue-<ISSUE>`, e.g. `issue-142`. The branch name, the commit-message
  prefix, and the worktree/artifact directory name. One string, used everywhere.
- **WORKSPACE** — the ticket's git worktree, e.g. `.swe-worktrees/issue-142`.
  All phase agents run inside it. The developer's own checkout is never touched.
- **SWE_DIR** — `<WORKSPACE>/.swe` — every artifact the pipeline produces, gitignored.
- **ARCHIVE_DIR** — `<main checkout>/.swe/archive` — one markdown per finished ticket, the
  prior-art corpus the exploration agent greps.
- **BASE_BRANCH** — the branch the ticket forks from and PRs into. Default: the repo's
  default branch; override in `.swe/config.json`.

## Orchestrator ground rules (these override any instinct to help)

1. **You never do phase work.** Never write or edit code, tests, or plan content; never
   explore the code to form your own judgment of it; never judge a diff; never soften,
   reinterpret, or override a subagent's verdict. Even a one-line tweak goes through the
   `swe-fix` agent. What you DO: launch subagents, parse their verdict lines, and run
   mechanical bookkeeping — the worktree via `scripts/ws.sh`, file appends, `git push`,
   deploys, issue comments and label moves, notifications — plus the control flow
   (loop / drop / cap / block) that the parsed verdicts dictate.

2. **Subagent pattern.** Every phase is a `Task` call. In the prompt, supply a
   `## Bindings` block with one `NAME=value` line per variable the agent names, and a
   `## Return contract` line naming the artifact path. The agent writes its full report
   to that path and returns **only its verdict line** — never pull an artifact into your
   own context unless you need its body for the PR-gate summary.

   ```
   Task(subagent_type="swe-implement", run_in_background=false, prompt="""
   ## Bindings
   TICKET=issue-142
   ISSUE=142
   WORKSPACE=/Users/x/src/acme-api/.swe-worktrees/issue-142
   SWE_DIR=/Users/x/src/acme-api/.swe-worktrees/issue-142/.swe
   BASE_BRANCH=main

   ## Return contract
   Write your full report to ${SWE_DIR}/impl/implementation.md.
   Return ONLY the `## Result` line.
   """)
   ```

3. **One repo, one branch.** This skill is installed in the repository it develops. There
   is no cross-repo fan-out: each phase runs once per iteration, against `WORKSPACE`.

4. **Subagents cannot launch subagents.** All fan-out and looping lives here, in the main
   session.

5. **State survives you.** After every phase transition, write `${SWE_DIR}/state.json`:
   `{"ticket","issue","mode","phase","iter","base_branch","gate"}`.
   On re-entry into an existing workspace, read it and resume from `phase` rather than
   restarting. Context compaction must never cost a phase.

6. **Dependencies are a stop-and-ask gate.** Agents never add one. A
   `DEPENDENCY APPROVAL REQUIRED:` line from the planner, or a `## Dependency needed`
   section in any report, means: append a `## Blocked` note to `notes.md` (package,
   license, why), signal (rule 9), and wait for the user.

7. **Acceptance-criteria changes round-trip through you.** The **issue** is the source of
   truth reviewers validate against; `notes.md`'s `### Acceptance` only mirrors it. Agents
   *propose* changes under `## Acceptance-criteria changes proposed` (was/now/why) and
   never touch the tracker. When a report proposes one: update `### Acceptance` in
   `notes.md` **and** post the issue comment, then have it restated in the PR body.
   A silent `### Acceptance` edit is a bug.

8. **BLOCKED path.** When a phase cannot complete (a `BLOCKING:` plan question, tests not
   green after the dispute round, a fixer reporting `BLOCKED`, repeated deploy failures, a
   needed dependency): commit whatever agent WIP exists, append a `## Blocked` section to
   `notes.md` (what's stuck / what was tried / what a human must decide), add the
   `status:blocked` label, signal (rule 9), and stop. Never open a PR out of a blocked run.

9. **There is exactly one gate: the plan**, and only in `swe start` — `AskUserQuestion`
   after summarizing in chat. Nothing else asks the user anything; the PR opens on its own
   the moment the last-chance loop clears. So everything a human would have been asked
   about at a PR gate — a capped loop, a standoff, an unproven acceptance criterion —
   must instead reach them in the **PR body** (`references/pr-open.md`). Reporting it only
   in chat means nobody reads it.

10. **Signalling the human — stopping IS the signal.** Every moment this run wants
    attention is a moment it stops: the plan gate and the BLOCKED path, nothing else. A
    stopped session already surfaces as awaiting-input in whatever the operator runs
    (Claude Code's own notification; a herdr pane going idle in its agent panel), so there
    is no notification script to call and nothing to keep in sync. When — and only when —
    the run is inside herdr (`$HERDR_ENV` is `1`), add one explicit push on top:

    ```bash
    herdr notification show "<TICKET> ready for PR review" \
      --body "All passes complete — approve the PR?" --sound request
    ```

    `--sound request` for a decision you owe (gates, BLOCKED), `done` for a finished run
    that needs nothing. Whether that surfaces in-UI or as an OS notification is the
    operator's `[ui.toast] delivery` setting — their call, not ours. Outside herdr, skip
    it: do not shell out to `osascript`, and never treat a failed notification as an error.

## Setup this skill assumes

- The session runs from the repository root (where this `.claude/` lives).
- `gh` authenticated for this repo, plus `git` and `jq` on PATH.
- `.gitignore` contains `.swe/` and `.swe-worktrees/` — run `scripts/ws.sh --install` once to add them, create the
  label vocabulary, and write a default `.swe/config.json`.
- Optional `.swe/config.json`: `base_branch`, `worktree_root`, `commit_prefix`.

Scripts live beside this file and are the mechanical layer; prefer them over hand-rolled
`gh`/`git`:

- `scripts/ws.sh` — `--install` the repo scaffolding; `-i <ISSUE>` create/refresh a ticket
  worktree; `--remove -i <ISSUE>` tear it down. It also registers the worktree with herdr
  when one is running, so each in-flight ticket is its own labelled workspace.
- `scripts/issue.sh` — issue read/comment/status/assign helpers. `status` sets the label and
  mirrors it onto the board's `Status` field; the label is the source of truth, so a board
  failure is a warning, never a failed transition.

---

## Installing this skill

*Only relevant when you were pointed at this file to install it — skip it when you are
running the pipeline.*

This skill is not one file. It ships **eleven subagents**, four reference documents and
three shell scripts, and it does not work without them. Install the whole set into the
repository the pipeline is meant to develop:

```bash
git clone --depth 1 https://github.com/vental/claudegrinder /tmp/claudegrinder
mkdir -p .claude
cp -R /tmp/claudegrinder/.claude/agents /tmp/claudegrinder/.claude/skills .claude/
rm -rf /tmp/claudegrinder
.claude/skills/swe/scripts/ws.sh --install
```

Then two things need a decision, so do them deliberately rather than silently:

- **`.claude/settings.json`** — the repo ships one granting `Bash(*)` paired with a
  destructive-command deny list, which is what lets an autonomous run work without a
  permission prompt at every step. If the target repo already has settings, **merge those
  permissions in; never overwrite the existing file**. If it has none, copy the shipped one
  and say so.
- **Commit `.claude/`** so the whole team gets the pipeline, and tell the user what
  `--install` changed: two `.gitignore` rules (`.swe/`, `.swe-worktrees/`), a new
  `.swe/config.json`, and the issue labels it created in the GitHub repo.

`--install` also creates the **board**: a GitHub Project named after the repo, linked to it,
with its `Status` field set to the pipeline's columns, and its owner and number recorded in
`.swe/config.json` so runs can find it. A project that already exists is reused and its
fields are left untouched. The board needs the `project` token scope; without it the
installer says so, skips it, and picks up on a re-run. **Relay the closing block to the user
verbatim** — it carries the project URL and what to verify there.

Requires `gh` (authenticated for the target repo), `git` and `jq`. Report anything missing
instead of installing half of it.
