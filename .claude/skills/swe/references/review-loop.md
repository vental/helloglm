# The REVIEW-LOOP PATTERN

One pattern, three loops. Every review phase runs exactly the procedure below, parameterized
by five values. Nothing here is loop-specific — read it once, then apply it with each loop's
row from `pipeline-dev.md`.

| Parameter | Meaning |
|---|---|
| `PHASE` | human name, passed to fixers and refuters — `critical review`, `security review`, `last-chance` |
| `AGENT` | the reviewer subagent |
| `DIR` | artifact directory — `${SWE_DIR}/reviews`, `…/security`, `…/last-chance` |
| `CAP` | maximum iterations |
| `DROP-WHEN` | the condition that ends the loop |
| `FIX_SCOPE` | which severities the fix agent must address |

Each loop's reviewer names its iteration binding differently — bind the right one: `ITER`
(critical review), `SECURITY_ITER` (security), `LAST_CHANCE_ITER` (last-chance). All three
also need `BASE_BRANCH`.

## The procedure

**a. Set up.** `mkdir -p <DIR>`. `ITER=1`.

**b. Iterate** while DROP-WHEN is unmet **and** `ITER ≤ CAP`:

1. **Review.** Launch `AGENT` (working directory `WORKSPACE`). Artifact:
   `<DIR>/iter<ITER>.md`. It returns one line:
   - `VERDICT: CLEAN` — nothing at any severity, or
   - `VERDICT: FINDINGS — <B> blockers, <C> concerns, <N> nits`.
2. **Check DROP-WHEN.** Met → leave the loop and go to step **c**.
3. **Fix.** Launch `swe-fix` with `FIX_PHASE=<PHASE>`,
   `FIX_FINDINGS=<DIR>/iter<ITER>.md`, `FIX_DISMISSED=<DIR>/dismissed.md`,
   `FIX_REPORT=<DIR>/iter<ITER>-fixes.md`, plus this loop's `FIX_SCOPE` and
   `FIX_COMMIT="address <phase-slug> iter<ITER>"`. Parse `## Result`:
   - `FIXED — tests green` / `NOTHING TO FIX — all findings dismissed` → continue.
   - `BLOCKED — <why>` → the BLOCKED path. Do not keep looping around a blocked fixer.
4. `ITER = ITER + 1`.

**c. Dismissal refute** — if `<DIR>/dismissed.md` exists, launch `swe-dismissal-refute`
with `REFUTE_PHASE=<PHASE>`, `REFUTE_DISMISSED=<DIR>/dismissed.md`,
`REFUTE_FINDINGS_DIR=<DIR>`, `REFUTE_REPORT=<DIR>/dismissal-refute.md`. Parse
`## Reinstated count: N`.

- `N > 0` → **one** extra `swe-fix` round with
  `FIX_FINDINGS=<DIR>/dismissal-refute.md`,
  `FIX_SCOPE="every finding the refute agent REINSTATED"`,
  `FIX_REPORT=<DIR>/reinstated-fixes.md`.
- A fixer that dismisses a reinstated finding **again**: stop. Do not loop further. Record
  the **standoff** and put it in the PR body as an open conflict for the reviewer to
  decide. A fixer-vs-refuter standoff is never silently resolved by you.

**d. Record state** for the PR-gate summary, into `state.json` as you go so a compacted
context does not lose which loops converged:

- Clean — `"Clean after <N> iteration(s). Fix commits: <X>. Nits: <Y> (deferred)."`
- Capped — `"Hit iteration cap with <X> Blockers + <Y> Concerns remaining"`, plus the full
  Blocker text, the dismissals, and the refute outcomes. This is what the PR body has to
  carry: nobody is asked about it before the PR opens.

## Rules that hold across all three loops

- **Reviewers never fix; fixers never review.** Different agents by design: the fixer owes
  the reviewer's findings skepticism, not deference, and the reviewer never sees the
  fixer's rationale.
- **Each iteration is a clean look.** A reviewer may read prior iterations for orientation
  only, and must skip anything already in `dismissed.md` with a recorded rationale.
- **You never soften a verdict.** A Blocker stays a Blocker until a fix agent fixes it or a
  refute agent upholds its dismissal. Your job is control flow, not adjudication.
- **Capped is not blocked.** A loop that hits CAP hands its remaining findings to the PR
  body, where the reviewer meets them. The exception is a fixer reporting `BLOCKED`, which
  stops the run.
- **No pushes inside the loops.** The branch is pushed once, when the PR is opened, so everything
  all three loops fixed goes up as one piece and no half-reviewed state is ever on origin.
