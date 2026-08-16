#!/usr/bin/env zsh

# ws.sh — the workspace layer for a skill installed INSIDE the repo it develops.
#
# Three jobs:
#   ws.sh --install            one-time repo scaffolding: .gitignore entries,
#                              .swe/config.json, .swe/archive/, the issue-label vocabulary.
#   ws.sh -i <ISSUE>           create or refresh the ticket's git worktree and print a JSON
#                              line with every path and name the pipeline needs.
#   ws.sh --remove -i <ISSUE>  tear the worktree down after `swe done` archived it.
#                              [--force] to discard uncommitted work.
#
# The developer's own checkout is never switched, stashed or otherwise touched: each
# ticket gets its own worktree, so an autonomous run and a human can work at the same
# time, and two tickets can run in parallel.
#
# Idempotent: an existing worktree already on the ticket branch is a no-op, so resumes
# and mid-run re-entries cost nothing.
#
# herdr: when one is running, the ticket worktree is registered as its own herdr
# workspace labelled with the ticket, so the operator can see and enter each in-flight
# ticket. Every herdr call is best-effort — outside herdr this script behaves identically.
#
# Config (.swe/config.json, all optional):
#   base_branch     branch to fork from and PR into      (default: the repo's default branch)
#   worktree_root   where worktrees live                 (default: <repo>/.swe-worktrees)
#   commit_prefix   ticket-name scheme                   (default: "issue-")
#
# Exit codes: 0 ok, 1 usage/precondition, 2 git/gh failure.

set -euo pipefail

SCRIPT_PATH="$0"
SCRIPT_NAME=$(basename "$SCRIPT_PATH")
HERE=$(cd "$(dirname "$SCRIPT_PATH")" && pwd)
source "$HERE/lib.sh"

usage() {
    echo "Usage: $SCRIPT_NAME --install" >&2
    echo "       $SCRIPT_NAME -i <ISSUE> [-b BASE_BRANCH]" >&2
    echo "       $SCRIPT_NAME --remove -i <ISSUE> [--force]" >&2
    exit 1
}

# Register the ticket worktree as its OWN herdr workspace, labelled with the ticket, so
# every in-flight ticket is visible and enterable from the workspace list. --no-focus so
# it never steals focus from a run in progress; idempotent (herdr reports already_open).
herdr_register() {
    herdr_up || return 0
    herdr worktree open --path "$WORKSPACE" --label "$TICKET" --no-focus --cwd "$ROOT" >/dev/null 2>&1 || true

    # If the CALLER is itself sitting in this worktree, that pane's workspace IS the
    # ticket's — label it too. When the caller is in the repo root (the usual case) its
    # workspace keeps its own name: it outlives any single ticket and may drive several.
    local here
    here=$(git rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n "$here" ]]; then here=$(cd "$here" && pwd -P) || here=""; fi
    if [[ -n "${HERDR_WORKSPACE_ID:-}" && -n "$here" && "$here" == "$(cd "$WORKSPACE" && pwd -P)" ]]; then
        herdr workspace rename "$HERDR_WORKSPACE_ID" "$TICKET" >/dev/null 2>&1 || true
    fi
}

# --- --install -------------------------------------------------------------
if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$ROOT/.swe/archive"

    GI="$ROOT/.gitignore"
    touch "$GI"
    ignore() {  # ignore <pattern> <comment>
        if grep -qxE "${1%/}/?" "$GI"; then
            echo "· .gitignore already ignores $1"
        else
            printf '\n# %s\n%s\n' "$2" "$1" >> "$GI"
            echo "✓ added $1 to .gitignore"
        fi
    }
    ignore ".swe/"            "SWE pipeline artifacts (plans, reviews, archives) — local only"
    ignore ".swe-worktrees/"  "SWE per-ticket git worktrees — local only"

    if [[ ! -f "$CONFIG" ]]; then
        cat > "$CONFIG" <<EOF
{
  "base_branch": "$(default_branch)",
  "worktree_root": "$ROOT/.swe-worktrees",
  "commit_prefix": "issue-"
}
EOF
        echo "✓ wrote .swe/config.json"
    else
        echo "· .swe/config.json already exists"
    fi

    if command -v gh >/dev/null 2>&1; then
        echo "Ensuring issue labels:"
        add() { gh label create "$1" --color "$2" --description "$3" --force >/dev/null 2>&1 \
                && echo "  $1" || echo "  ! could not create $1"; }
        add status:plan-in-progress "1d76db" "Exploring and planning"
        add status:plan-review      "d29922" "Plan ready — waiting on the developer"
        add status:pr-in-progress   "8250df" "Plan approved — building, reviewing, smoking"
        add status:pr-review        "5319e7" "PR open, awaiting review"
        add status:blocked           "b60205" "Blocked — needs a human decision"
        add priority:p1        "b60205" "Highest priority"
        add priority:p2        "d93f0b" "High priority"
        add priority:p3        "fbca04" "Normal priority"
        add priority:p4        "c2e0c6" "Low priority"
        add epic               "5319e7" "Ships whole; not run as a single ticket"
    else
        echo "! gh not on PATH — skipped label creation (run --install again once authenticated)"
    fi

    echo "✓ SWE workspace installed in $ROOT"

    # --- the board ---------------------------------------------------------
    # The labels above ARE the columns; the board is a Project, which lives on the account
    # rather than in the repo. One project per repo, named after it: the pet-project shape,
    # where the person installing this is the whole team. Every failure here is reported and
    # skipped — a board is a view, and losing it must not fail an otherwise good install.
    NWO=$(repo_nwo)          # resolved here: the -i path computes its own copy further down
    OWNER="${NWO%%/*}"
    PROJECT="${NWO##*/}"

    # An exported GITHUB_TOKEN/GH_TOKEN outranks gh's stored login, and a PAT's scopes are
    # fixed at creation — so try the environment's token first, then explicitly without it.
    # Whichever can list projects has the `project` scope and is the one to keep using.
    GH_P=()
    if gh project list --owner "$OWNER" --limit 1 >/dev/null 2>&1; then
        GH_P=(gh)
    elif env -u GITHUB_TOKEN -u GH_TOKEN gh project list --owner "$OWNER" --limit 1 >/dev/null 2>&1; then
        GH_P=(env -u GITHUB_TOKEN -u GH_TOKEN gh)
    fi

    if [[ -z "$OWNER" || -z "$PROJECT" ]]; then
        echo "· Could not resolve owner/repo — skipping the board. Create a Project by hand if you want one."
    elif [[ ${#GH_P[@]} -eq 0 ]]; then
        cat <<TOKEN
· No board created: gh cannot read Projects, which needs the 'project' token scope.
  Grant it and re-run this installer — it is idempotent and will pick up from here:

      gh auth refresh -s project
TOKEN
        [[ -n "${GITHUB_TOKEN:-}${GH_TOKEN:-}" ]] && cat <<TOKEN
  Your shell exports GITHUB_TOKEN/GH_TOKEN, which outranks gh's stored login and whose
  scopes cannot be refreshed. Either add the 'project' scope to that PAT at
  https://github.com/settings/tokens, or run the refresh (and this installer) as:

      env -u GITHUB_TOKEN -u GH_TOKEN gh auth refresh -s project
TOKEN
    else
        NUM=$("${GH_P[@]}" project list --owner "$OWNER" --limit 100 --format json 2>/dev/null \
              | jq -r --arg t "$PROJECT" '[(.projects // [])[] | select(.title == $t) | .number] | first // empty' 2>/dev/null || true)
        CREATED_PROJECT=0
        if [[ -n "$NUM" ]]; then
            echo "· Project \"$PROJECT\" (#$NUM) already exists — reusing it."
        else
            OUT=$("${GH_P[@]}" project create --owner "$OWNER" --title "$PROJECT" --format json 2>&1) \
                && NUM=$(printf '%s' "$OUT" | jq -r '.number // empty' 2>/dev/null || true)
            if [[ -n "$NUM" ]]; then
                CREATED_PROJECT=1
                echo "✓ created project \"$PROJECT\" (#$NUM)"
            else
                echo "· Could not create the project — make one by hand, or skip the board entirely:"
                echo "  ${OUT}" | head -3
            fi
        fi
        if [[ -n "$NUM" ]]; then
            if "${GH_P[@]}" project link "$NUM" --owner "$OWNER" >/dev/null 2>&1; then
                echo "✓ linked it to this repository"
            else
                echo "· Already linked to this repository (or linking was refused)."
            fi

            # A board's columns come from a single-select field — "Column by: Status" is the
            # default view — so the pipeline's states have to BE that field's options. The
            # built-in Status field can only be EDITED, never replaced: deleting it returns
            # "Only custom fields can be deleted" and re-creating it "Name cannot have a
            # reserved value". So rewrite its options in place, which gh has no command for
            # — hence the raw GraphQL. Only on a project we just created: replacing the
            # options on a board already in use would strip the value off every card.
            PIPELINE_COLUMNS="Backlog,Plan In Progress,Plan Review,PR In Progress,PR Review,Blocked,Done"
            FIELDS=$("${GH_P[@]}" project field-list "$NUM" --owner "$OWNER" --limit 50 --format json 2>/dev/null || true)
            STATUS_ID=$(printf '%s' "$FIELDS" | jq -r '[(.fields // [])[] | select(.name == "Status") | .id] | first // empty' 2>/dev/null || true)
            HAVE=$(printf '%s' "$FIELDS" | jq -r '[(.fields // [])[] | select(.name == "Status") | (.options // [])[].name] | join(",")' 2>/dev/null || true)

            if [[ "$HAVE" == "$PIPELINE_COLUMNS" ]]; then
                echo "· Status field already carries the pipeline's columns."
            elif [[ "$CREATED_PROJECT" -eq 1 && -n "$STATUS_ID" ]]; then
                MUT=$(mktemp)
                jq -n --arg fid "$STATUS_ID" '{
                  query: "mutation($fid:ID!, $opts:[ProjectV2SingleSelectFieldOptionInput!]!) { updateProjectV2Field(input:{fieldId:$fid, singleSelectOptions:$opts}) { projectV2Field { ... on ProjectV2SingleSelectField { name } } } }",
                  variables: {fid: $fid, opts: [
                    {name:"Backlog",          color:"GRAY",   description:""},
                    {name:"Plan In Progress", color:"BLUE",   description:""},
                    {name:"Plan Review",      color:"YELLOW", description:""},
                    {name:"PR In Progress",   color:"PURPLE", description:""},
                    {name:"PR Review",        color:"ORANGE", description:""},
                    {name:"Blocked",          color:"RED",    description:""},
                    {name:"Done",             color:"GREEN",  description:""}]}}' > "$MUT"
                OUT=$("${GH_P[@]}" api graphql --input "$MUT" 2>&1) || true
                rm -f "$MUT"
                if printf '%s' "$OUT" | grep -q '"updateProjectV2Field"'; then
                    echo "✓ Status field set to the pipeline's columns"
                else
                    echo "· Could not set the Status options — set them by hand, in this order:"
                    echo "  $PIPELINE_COLUMNS"
                    printf '  %s\n' "$(printf '%s' "$OUT" | head -c 200)"
                fi
            else
                echo "· Reusing an existing project, so its Status field was left alone. For the"
                echo "  columns to line up, its options need to be exactly:"
                echo "  $PIPELINE_COLUMNS"
            fi

            PROJECT_URL=$("${GH_P[@]}" project view "$NUM" --owner "$OWNER" --format json 2>/dev/null \
                          | jq -r '.url // empty' 2>/dev/null || true)
            # Runtime needs to find the board without searching for it again.
            if [[ -f "$CONFIG" ]] && have_jq; then
                TMP=$(mktemp) && jq --arg o "$OWNER" --argjson n "$NUM" \
                    '.project = {owner: $o, number: $n}' "$CONFIG" > "$TMP" && mv "$TMP" "$CONFIG" \
                    && echo "✓ recorded the project in .swe/config.json"
            fi

            cat <<BOARD

    ${PROJECT_URL:-open the project on github.com}

Open it once and check the board reads "Column by: Status" — that is the default, and the
columns are then exactly:

    Backlog -> Plan In Progress -> Plan Review -> PR In Progress -> PR Review -> Done,
    plus Blocked

From here the pipeline moves cards itself: it sets the status label and mirrors it onto
that field on every transition.
BOARD
        fi
    fi
    exit 0
fi

# --- -i <ISSUE> ------------------------------------------------------------
ISSUE=""
BASE_BRANCH=""
MODE="create"
FORCE=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        -i) ISSUE="${2:-}"; shift 2 ;;
        -b) BASE_BRANCH="${2:-}"; shift 2 ;;
        --remove) MODE="remove"; shift ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage ;;
        *) echo "Unknown argument: $1" >&2; usage ;;
    esac
done
[[ -n "$ISSUE" ]] || usage
[[ "$ISSUE" == <-> ]] || die "issue must be a number, got '$ISSUE'" 1

PREFIX=$(cfg commit_prefix "issue-")
TICKET="${PREFIX}${ISSUE}"
[[ -n "$BASE_BRANCH" ]] || BASE_BRANCH=$(cfg base_branch "$(default_branch)")
WT_ROOT=$(cfg worktree_root "$ROOT/.swe-worktrees")
WORKSPACE="$WT_ROOT/$TICKET"
SWE_DIR="$WORKSPACE/.swe"
ARCHIVE_DIR="$ROOT/.swe/archive"
REPO_NWO=$(repo_nwo)

# One JSON line carries every path and name a run needs — the pipeline never has to parse
# config.json itself.
emit() {
    if have_jq; then
        jq -nc --arg ticket "$TICKET" --argjson issue "$ISSUE" --arg workspace "$WORKSPACE" \
              --arg swe_dir "$SWE_DIR" --arg archive_dir "$ARCHIVE_DIR" --arg base_branch "$BASE_BRANCH" \
              --arg repo "$REPO_NWO" --argjson created "$1" \
              '{ticket:$ticket,issue:$issue,workspace:$workspace,swe_dir:$swe_dir,archive_dir:$archive_dir,base_branch:$base_branch,repo:$repo,created:$created}'
    else
        printf '{"ticket":"%s","issue":%s,"workspace":"%s","swe_dir":"%s","archive_dir":"%s","base_branch":"%s","repo":"%s","created":%s}\n' \
            "$TICKET" "$ISSUE" "$WORKSPACE" "$SWE_DIR" "$ARCHIVE_DIR" "$BASE_BRANCH" "$REPO_NWO" "$1"
    fi
}

mkdir -p "$ARCHIVE_DIR"

# --- --remove --------------------------------------------------------------
if [[ "$MODE" == "remove" ]]; then
    if [[ ! -d "$WORKSPACE" ]]; then
        echo "· No worktree at $WORKSPACE — nothing to remove." >&2
        git -C "$ROOT" worktree prune
        exit 0
    fi
    # `swe done` archives the ticket before calling this. Once it has, .swe/ is spent
    # scratch and must not be the thing that makes the worktree look dirty — it only
    # disappears from `git status` if the repo actually committed the .gitignore this
    # skill installs, and a fresh repo often hasn't yet. With NO archive on disk, leave
    # it: a removal that would silently drop unarchived notes should hit the dirty check
    # rather than sail through.
    if [[ -f "$ARCHIVE_DIR/$TICKET.md" || "$FORCE" -eq 1 ]]; then
        rm -rf "$SWE_DIR"
    fi

    # Prefer herdr when it holds this worktree: one call closes its workspace AND
    # removes the checkout. Both it and plain git refuse a dirty worktree without
    # --force, which is the behavior we want — `swe done` must not discard work.
    WSID=$(herdr_workspace_for "$WORKSPACE")
    if [[ -n "$WSID" ]]; then
        OUT=$(herdr worktree remove --workspace "$WSID" $([[ "$FORCE" -eq 1 ]] && echo --force) 2>&1) || {
            echo "$OUT" >&2
            die "herdr refused to remove the worktree (uncommitted work? re-run with --force)" 1
        }
        echo "✓ removed worktree + herdr workspace $WSID" >&2
    else
        git -C "$ROOT" worktree remove $([[ "$FORCE" -eq 1 ]] && echo --force) "$WORKSPACE" \
            || die "git refused to remove the worktree (uncommitted work? re-run with --force)" 1
        echo "✓ removed worktree $WORKSPACE" >&2
    fi
    git -C "$ROOT" worktree prune
    echo "· Branch '$TICKET' is left in place." >&2
    exit 0
fi

# Already there and on the right branch → no-op.
if [[ -d "$WORKSPACE" && -e "$WORKSPACE/.git" ]]; then
    CURRENT=$(git -C "$WORKSPACE" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
    [[ "$CURRENT" == "$TICKET" ]] || die "$WORKSPACE exists but is on branch '$CURRENT', not '$TICKET'"
    mkdir -p "$SWE_DIR"
    echo "››› Worktree already at $WORKSPACE on branch '$TICKET' (no-op)." >&2
    herdr_register
    emit false
    exit 0
elif [[ -d "$WORKSPACE" ]]; then
    die "$WORKSPACE exists and is not a worktree — remove it or pick another issue"
fi

echo "››› Fetching origin..." >&2
git -C "$ROOT" fetch origin --prune >/dev/null 2>&1 || echo "! fetch failed — continuing with local refs" >&2
git -C "$ROOT" worktree prune

mkdir -p "$(dirname "$WORKSPACE")" || die "cannot create worktree root $WT_ROOT (set worktree_root in .swe/config.json)"

if git -C "$ROOT" rev-parse --verify --quiet "$TICKET" >/dev/null 2>&1; then
    echo "››› Local branch '$TICKET' exists — creating worktree from it..." >&2
    git -C "$ROOT" worktree add "$WORKSPACE" "$TICKET" >&2 || die "worktree add failed"
    git -C "$ROOT" rev-parse --verify --quiet "origin/$TICKET" >/dev/null 2>&1 \
        && git -C "$WORKSPACE" pull --ff-only >&2 || true
elif git -C "$ROOT" rev-parse --verify --quiet "origin/$TICKET" >/dev/null 2>&1; then
    # Remote branch but no local one: TRACK it. Forking fresh off the base here would
    # silently drop work already pushed to origin/$TICKET — the property that lets a
    # second machine rebuild this workspace from git alone.
    echo "››› Remote branch 'origin/$TICKET' exists — tracking it locally..." >&2
    git -C "$ROOT" worktree add -b "$TICKET" "$WORKSPACE" "origin/$TICKET" >&2 || die "worktree add failed"
    git -C "$WORKSPACE" branch --set-upstream-to="origin/$TICKET" "$TICKET" >/dev/null 2>&1 || true
else
    BASE_REF="origin/$BASE_BRANCH"
    git -C "$ROOT" rev-parse --verify --quiet "$BASE_REF" >/dev/null 2>&1 || BASE_REF="$BASE_BRANCH"
    git -C "$ROOT" rev-parse --verify --quiet "$BASE_REF" >/dev/null 2>&1 || die "base branch '$BASE_BRANCH' not found"
    echo "››› Creating branch '$TICKET' off $BASE_REF..." >&2
    git -C "$ROOT" worktree add -b "$TICKET" "$WORKSPACE" "$BASE_REF" >&2 || die "worktree add failed"
    # Branching off a remote-tracking ref makes git set upstream to the BASE branch.
    # Drop it: this branch's upstream is origin/$TICKET, set on the first `push -u`.
    # Leaving it pointed at the base invites a stray push into it.
    git -C "$WORKSPACE" branch --unset-upstream >/dev/null 2>&1 || true
fi

# Stale-base check — a pre-existing branch may be weeks behind; surface it now, so the
# rebase decision happens before PR time rather than at it.
if git -C "$ROOT" rev-parse --verify --quiet "origin/$BASE_BRANCH" >/dev/null 2>&1; then
    BEHIND=$(git -C "$WORKSPACE" rev-list --count "HEAD..origin/$BASE_BRANCH" 2>/dev/null || echo 0)
    [[ "$BEHIND" -gt 0 ]] && {
        echo "⚠  '$TICKET' is $BEHIND commit(s) behind origin/$BASE_BRANCH — rebase before opening a PR:" >&2
        echo "     git -C '$WORKSPACE' fetch origin && git -C '$WORKSPACE' rebase origin/$BASE_BRANCH" >&2
    }
fi

mkdir -p "$SWE_DIR"
NOTES="$SWE_DIR/notes.md"
if [[ ! -f "$NOTES" ]]; then
    TITLE=""
    command -v gh >/dev/null 2>&1 && TITLE=$(gh issue view "$ISSUE" --json title --jq .title 2>/dev/null || true)
    {
        if [[ -n "$REPO_NWO" ]]; then
            echo "# [#$ISSUE](https://github.com/$REPO_NWO/issues/$ISSUE)${TITLE:+ — $TITLE}"
        else
            echo "# #$ISSUE${TITLE:+ — $TITLE}"
        fi
        echo ""
        echo "## Notes"
        echo ""
    } > "$NOTES"
fi

echo "✓✓✓ Workspace ready: $WORKSPACE (branch $TICKET, base $BASE_BRANCH)" >&2
herdr_register
emit true
