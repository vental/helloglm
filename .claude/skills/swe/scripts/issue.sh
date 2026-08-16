#!/usr/bin/env zsh

# issue.sh — the GitHub Issues side of the SWE pipeline.
#
# The skill is installed in the repo it develops, so `gh` resolves the repository from
# the git remote: no -R flag, no org configuration, nothing to keep in sync.
#
# Usage:
#   issue.sh ticket <n>                  → issue-142 (honors commit_prefix)
#   issue.sh parent <n>                  → parent issue number, or the input
#   issue.sh view <n>                    → the issue + its comments
#   issue.sh state <n>                   → open|closed
#   issue.sh status <n>                  → the current status label, or "none"
#   issue.sh status <n> <state>          → move the status label (one call)
#                                          plan-in-progress · plan-review · pr-in-progress
#                                          pr-review · blocked
#   issue.sh assign <n>                  → assign to me if nobody owns it yet
#   issue.sh comment <n>                 → body on stdin
#   issue.sh board <status>              → cards in that column, ranked, TSV: n, priority, title
#
# Requires: gh (authenticated for this repo), jq.

set -euo pipefail

SCRIPT_PATH="$0"
SCRIPT_NAME=$(basename "$SCRIPT_PATH")

HERE=$(cd "$(dirname "$SCRIPT_PATH")" && pwd)
source "$HERE/lib.sh"

for c in gh jq; do
    command -v "$c" >/dev/null 2>&1 || { echo "Error: '$c' not on PATH" >&2; exit 1; }
done

STATUSES=(status:plan-in-progress status:plan-review status:pr-in-progress status:pr-review status:blocked)

usage() { sed -n '7,22p' "$SCRIPT_PATH" >&2; exit 1; }

cmd="${1:-}"; shift 2>/dev/null || true
[[ -n "$cmd" ]] || usage

case "$cmd" in

ticket)
    [[ $# -eq 1 ]] || usage
    ticket_slug "$1"; echo
    ;;

parent)
    # A sub-issue resolves to its parent: branch, worktree and status moves all target
    # the parent: a sub-issue is a slice of work, not a ticket of its own.
    [[ $# -eq 1 ]] || usage
    nwo=$(repo_nwo)
    p=$(gh api "repos/$nwo/issues/$1" --jq '.sub_issue_parent.number // empty' 2>/dev/null || true)
    printf '%s\n' "${p:-$1}"
    ;;

view)
    [[ $# -eq 1 ]] || usage
    gh issue view "$1" --comments
    ;;

state)
    [[ $# -eq 1 ]] || usage
    gh issue view "$1" --json state --jq '.state | ascii_downcase'
    ;;

status)
    # One argument reads the current status; two move it. The read form is what the plan
    # gate uses to see whether a human already moved the card on the board.
    [[ $# -ge 1 ]] || usage
    if [[ $# -eq 1 ]]; then
        cur=$(gh issue view "$1" --json labels --jq '.labels[].name' | grep '^status:' | head -1 || true)
        printf '%s\n' "${cur:-none}"
        exit 0
    fi
    [[ $# -eq 2 ]] || usage
    num="$1"; want="$2"
    [[ "$want" == status:* ]] || want="status:$want"
    printf '%s\n' "${STATUSES[@]}" | grep -qx "$want" || { echo "Error: unknown status '$want'" >&2; exit 1; }
    have=$(gh issue view "$num" --json labels --jq '.labels[].name' | grep '^status:' || true)
    args=(--add-label "$want")
    while IFS= read -r l; do
        [[ -n "$l" && "$l" != "$want" ]] && args+=(--remove-label "$l")
    done <<< "$have"
    gh issue edit "$num" "${args[@]}" >/dev/null
    echo "#$num → $want"

    # Mirror onto the board. The label is the source of truth — this is a view of it — so
    # every failure here is a warning, never a non-zero exit: a project that is missing,
    # unreachable or scopeless must not break a status move.
    if [[ -f "$ROOT/.swe/config.json" ]]; then
        powner=$(jq -r '.project.owner // empty' "$ROOT/.swe/config.json")
        pnum=$(jq -r '.project.number // empty' "$ROOT/.swe/config.json")
        if [[ -n "$powner" && -n "$pnum" ]]; then
            # Column names are the labels title-cased: status:pr-in-progress → PR In Progress.
            col=$(printf '%s' "${want#status:}" | sed 's/-/ /g' \
                  | awk '{for(i=1;i<=NF;i++) $i = ($i=="pr" ? "PR" : toupper(substr($i,1,1)) substr($i,2))}1')
            url=$(gh issue view "$num" --json url --jq .url)
            gh project item-add "$pnum" --owner "$powner" --url "$url" >/dev/null 2>&1 || true
            if gh project item-edit "$pnum" --owner "$powner" --url "$url" \
                   --field "Status" --value "$col" >/dev/null 2>&1; then
                echo "   board: $col"
            else
                echo "   board: could not set Status=$col (project #$pnum) — label is set regardless" >&2
            fi
        fi
    fi
    ;;

comment)
    [[ $# -eq 1 ]] || usage
    gh issue comment "$1" -F -
    ;;

assign)
    # A launch takes ownership: the board card needs a face on it. An issue somebody
    # else already owns is left alone — taking it from them is not ours to decide.
    [[ $# -eq 1 ]] || usage
    who=$(gh issue view "$1" --json assignees --jq '[.assignees[].login] | join(",")')
    if [[ -z "$who" ]]; then
        gh issue edit "$1" --add-assignee @me >/dev/null
        echo "#$1 assigned to $(gh api user --jq .login)"
    else
        echo "#$1 already assigned to $who — left alone"
    fi
    ;;

*)
    echo "Unknown command: $cmd" >&2
    usage
    ;;
esac
