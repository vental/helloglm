# The dev pipeline (build phases)

Applies to `swe start <ISSUE>` (pauses once, at the plan gate) and `swe auto <ISSUE>`
(no pauses at all). That pause is the only difference; the phase sequence is identical, and
both end with a pull request opened without asking.

Ordering is not negotiable: **explore → plan → author tests → implement → refactor →
critical review → security review → last-chance → open the PR**. The three review loops run in
that order for a reason: security audits code that critical review already settled, and
last-chance ratchets the state that the security fixes left behind — so the human at the PR
gate is the first person to see it, not the first reviewer of it.

Bindings every phase agent gets:

```
TICKET, ISSUE, WORKSPACE, SWE_DIR, BASE_BRANCH
```

plus `ARCHIVE_DIR` for the explorer, the loop's own iteration variable for reviewers, and
the `FIX_*` / `REFUTE_*` set for fixers and refuters. Bind every variable the agent names;
an unbound `${VAR}` reaching an agent is a bug in the launch.

---

## 0. Workspace

1. Resolve the argument to `ISSUE`. A sub-issue resolves to its parent
   (`scripts/issue.sh parent`); a closed issue is refused.
2. `scripts/ws.sh -i <ISSUE>` → the JSON line with `TICKET`, `WORKSPACE`, `SWE_DIR`,
   `ARCHIVE_DIR`, `BASE_BRANCH`. Every later binding comes from here.
3. If `${SWE_DIR}/state.json` exists, **resume**: read `phase` and jump to it. Re-deriving
   finished phases wastes a run and rewrites artifacts later agents already read.
   Exception — an existing workspace with an **open PR** is a post-PR-gate re-entry
   (review rework): restart from the plan instead, so the rework is re-derived cold rather
   than anchored on the reasoning that produced the defect.
4. **Claim the card**: `scripts/issue.sh assign <ISSUE>` (no-op when someone already owns
   it), then **`scripts/issue.sh status <ISSUE> plan-in-progress`** whenever the issue is
   not already there — from Backlog (no label) and equally **from `status:blocked`**. The
   status labels are mutually exclusive, so going BLOCKED overwrote whatever the issue was;
   a resume that left the label alone would park the card in Blocked for the whole run
   while the pipeline is demonstrably working. The one state to leave untouched is
   `status:pr-review` — that ticket is past this stage and being reworked, not re-planned.
   **The board moves with the run**: every phase below names the column the card belongs in,
   and moving it is yours alone (agents never touch the tracker).
5. Write `state.json` with `phase: "explore"` (or keep the resumed phase).

---

## 1. Exploration — `swe-explore`

A fresh explorer maps the territory; you only file the map. It **describes, never
designs**, so the planner stays unanchored.

- One subagent, working directory `WORKSPACE`. Artifact: `${SWE_DIR}/exploration.md`.
- An `## Open questions` entry prefixed `BLOCKING:` → the BLOCKED path. Non-blocking
  questions ride along for the planner.

## 2. Planning — `swe-plan`

- One subagent. Artifact: `${SWE_DIR}/plan-draft.md` (the agent also writes
  `${SWE_DIR}/notes-model.md` for structurally complex work and any
  `${SWE_DIR}/decisions/NNN-*.md` ADRs itself).
- Mechanical filing, in this order:
  1. `DEPENDENCY APPROVAL REQUIRED:` lines → the dependency gate.
  2. Verify the five subheadings exist: `### Approach`, `### Steps`, `### Test strategy`,
     `### Risks`, `### Acceptance`. A malformed plan gets **one** planner relaunch, then BLOCKED.
  3. Append `plan-draft.md` to `${SWE_DIR}/notes.md` under a `## Plan` heading, delete the draft.
  4. **Post the plan as an issue comment the moment it is filed** — in both modes, before
     any gate. `notes.md` lives in a worktree only this machine has; the issue is where the
     plan is readable from the board, from a phone, by anyone who did not start the run.
     Use the mode's signature line.

### Plan gate — `swe start` only

1. **`scripts/issue.sh status <ISSUE> plan-review`** — do this BEFORE you ask, so the card
   is in **Plan Review** for exactly as long as someone is actually waiting on you.
2. Summarize in chat (approach, steps, test strategy, risks, acceptance, ADRs with their
   alternatives table, dependency asks, open questions), signal per SKILL.md rule 9, then
   `AskUserQuestion`: approve / revise / block. The plan is already on the issue by now, so
   this asks about a plan the reviewer can read in full wherever they are.
3. On **approve**: post `> 🤖 *Plan approved by the developer; implementation started.*` —
   one line, not the plan again — then **`scripts/issue.sh status <ISSUE> pr-in-progress`**:
   the card enters **PR In Progress** and stays there until the PR is opened.
   On **revise**: relaunch the planner, post the revised plan as a new comment, and leave
   the card in Plan Review. The superseded comment stays — the issue is a record of what was
   proposed, not only of what was agreed.

`swe auto` skips this pause entirely — the plan is filed, commented, and the run goes
straight to test authoring. It therefore never uses **Plan Review**: move the card from
Plan In Progress to **PR In Progress** as soon as the plan is filed.

## 3. Test authoring — `swe-test-author`

- One subagent. Artifact: `${SWE_DIR}/impl/tests.md`.
- Verdicts: `## Result: TESTS RED — N authored` or `## Result: NOTHING TO AUTHOR — …`;
  both proceed.
- The author reads only the plan + exploration and never sees implementation code — that
  independence is what catches an implementer who misread the plan.

## 4. Implementation — `swe-implement`

- One subagent. Artifact: `${SWE_DIR}/impl/implementation.md`.
- The authored tests are the contract: the implementer may not modify them. A genuinely
  wrong test goes to `${SWE_DIR}/tests-disputed.md`.
- From the report: `## Dependency needed` → dependency gate;
  `## Acceptance-criteria changes proposed` → the round-trip (notes.md + issue comment).
- **Dispute adjudication** (only when `tests-disputed.md` has entries): relaunch
  `swe-test-author` (its adjudication mode handles it, artifact
  `${SWE_DIR}/impl/tests-adjudication.md`), then relaunch `swe-implement`
  (artifact `${SWE_DIR}/impl/implementation-iter2.md`). **One round only** — still not
  `ALL GREEN` → BLOCKED.
- Confirm the latest implementation report says `## Result: ALL GREEN` before moving on.

## 5. Refactor — `swe-refactor`

- One subagent. Artifact: `${SWE_DIR}/impl/refactor.md`.
- Behavior-preserving only, scoped to this ticket's diff, tests green after each refactor,
  separate `<TICKET>: refactor:` commits. `ABORTED` is surfaced in the PR body, never
  blocking — refactors are optional.
- Print the mid-flight summary in chat: branch, commits (authored-test / implementation /
  refactor arcs visible), tests added, refactors, diffstat, ADRs, disputes and their
  adjudications. **No push, no PR yet.** This is a summary, not a gate — both modes
  continue straight into the review loops.

---

## 6–8. The three review loops

All three run the shared **REVIEW-LOOP PATTERN** — read `references/review-loop.md` before
the first one, and apply it with each row below. They run in this fixed order, one loop
converging (or capping) before the next begins:

| # | PHASE | Agent | DIR | CAP | DROP-WHEN | FIX_SCOPE |
|---|---|---|---|---|---|---|
| 6 | `critical review` | `swe-critical-review` | `${SWE_DIR}/reviews` | 3 | `VERDICT: CLEAN`, or blockers **and** concerns both 0 | every Blocker and every Concern |
| 7 | `security review` | `swe-security-review` | `${SWE_DIR}/security` | 3 | same | every Blocker and every Concern |
| 8 | `last-chance` | `swe-last-chance` | `${SWE_DIR}/last-chance` | 2 | **blockers 0** (concerns + nits ride into the PR body) | every Blocker |

Per-loop notes on top of the shared pattern:

**6. Critical review.** Checks the diff against `notes.md` + `decisions/` — plan drift,
acceptance gaps, unmitigated risks and ADR/code mismatches are explicit findings, not
stylistic remarks.

**7. Security review.** Runs BEFORE anything deploys, so a vulnerability never costs deploy
spend. The agent invokes the `/security-review` skill and rates severity itself. A
reinstated security Blocker that a fixer re-dismisses is called out in the PR body in its
own right — never folded into the general standoff line.

**8. Last-chance.** A static-state ratchet, not a deep audit — hence CAP 2 and the
blockers-only drop rule. Its point is the commits that landed *after* the earlier passes
cleared (security fixes, late critical-review fixes), which no holistic pass has seen. It is
also the **last review of any kind, and the last thing before a PR exists** — nobody is
asked anything after it. Append a `## Last-chance` summary to `notes.md` when the loop ends.
A capped last-chance does **not** block: the PR opens with its remaining findings written
into the body. No push yet.

## 9. Open the PR

Straight out of the last-chance loop, with no question asked: draft, push, `gh pr create`,
move the card to **PR Review**, report. Everything unresolved goes into the PR body, since
that is now the only place a human meets it — **`references/pr-open.md`**.

**This pipeline never runs the code against a live system.** Tests and three cold review
passes are the whole assurance; nothing is deployed and nothing is exercised. Say so in the
PR body rather than letting its density imply more coverage than there is.

---

## Design intent (why the shape is what it is)

The user is not asked to look at anything until every agent has converged or capped
explicitly. The human never sees buggy code if a pass can catch it first — and no finding,
dismissal, or blame survives on the judgment of the context that produced it.
