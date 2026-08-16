# Opening the PR

The end of a dev run. The last-chance loop converged (or capped), and nothing stands
between that and an open pull request: **this stage asks the user nothing.** Draft, push,
open, move the card, report.

**What the reviewer is getting.** Tests and three cold review passes are this pipeline's
entire assurance. Nothing was deployed, nothing was exercised against a running system, and
no human looked at the diff before the PR existed. Everything unresolved therefore has to
reach them *in the PR body* — the gate that used to carry it in chat is gone.

---

## 1. Draft the PR

Launch `swe-pr-author` with `PR_DRAFT=${SWE_DIR}/pr-draft.md`. It reads the issue, the diff,
the plan and the whole review record, fills in the repo's PR template when one exists, and
writes `TITLE: …` + `---` + body.

Its `## Open items for the reviewer` section is now the only place a capped loop, a
fixer-vs-refuter standoff or an unproven acceptance criterion is surfaced. If the draft
omits something the record contains, that is a defect worth fixing in the agent, not
patching by hand here.

## 2. Push and open

1. `git -C ${WORKSPACE} push -u origin ${TICKET}` — the first push of the ticket: authored
   tests, implementation, refactors and all three loops' fixes go up as one piece. A push
   failure stops here; nothing half-pushed opens a PR.
2. ```bash
   gh pr create --base "$BASE_BRANCH" --head "$TICKET" \
     --title "<TITLE from the draft>" --body-file <body part of the draft>
   ```
3. `scripts/issue.sh status <ISSUE> pr-review` — the card moves to **PR Review**, now that
   there is something to review. Until this moment it sat in **PR In Progress**.

## 3. Report

Print in chat, after the fact — this is a report, not a request:

- the PR URL;
- branch and commits, with the TDD arc visible: authored tests → implementation → refactor
  → per-loop fixes. Tests added, diffstat;
- per loop: Clean or Capped, with any remaining Blockers quoted in full;
- dismissal-refute outcomes per loop — upheld vs REINSTATED — and **every fixer-vs-refuter
  standoff named individually**. A reinstated *security* Blocker that a fixer re-dismissed
  gets its own line, never folded into a count;
- test disputes and how they were adjudicated;
- ADRs — title + one-line rationale each;
- acceptance: every `### Acceptance` item with what verifies it in the code. An item only a
  running system could prove is stated as **not verified**. Any criterion revised mid-run:
  was / now / why, plus confirmation the issue comment went out;
- confirmation that each of the above also appears in the PR body, since that is what the
  reviewer will actually read.

Signal per SKILL.md rule 9.

## 4. When it fails

`gh pr create` failed → **stop**. Do not move the label: the tracker must reflect what
happened, not what was attempted. Report what succeeded, what didn't, and the error.

A run that reached this stage has already produced the work; a failure here is a delivery
problem, not a reason to unwind anything.
