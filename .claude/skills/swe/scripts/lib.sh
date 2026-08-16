#!/usr/bin/env zsh

# lib.sh — what every script in this directory needs. Sourced, never executed:
#
#   HERE=$(cd "$(dirname "$0")" && pwd)
#   source "$HERE/lib.sh"
#
# (compute HERE in the caller — inside a sourced file $0 is the file being sourced.)

die() { echo "Error: $1" >&2; exit "${2:-2}"; }
say() { echo "››› $*" >&2; }
ok()  { echo "✓ $*" >&2; }

command -v git >/dev/null 2>&1 || die "git is not on PATH" 1
git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git repository" 1

# ROOT is always the MAIN checkout, even when a script runs from inside a ticket
# worktree (--show-toplevel would return the worktree there, and we would nest
# worktrees inside worktrees). --git-common-dir points at the main repo's .git from
# every worktree.
GIT_COMMON=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
[[ -n "$GIT_COMMON" ]] || GIT_COMMON=$(cd "$(git rev-parse --git-common-dir)" && pwd)
ROOT=$(dirname "$GIT_COMMON")
CONFIG="$ROOT/.swe/config.json"

have_jq() { command -v jq >/dev/null 2>&1; }

# cfg <key> <default> — read a top-level key from .swe/config.json.
cfg() {
    local v=""
    if [[ -f "$CONFIG" ]] && have_jq; then
        v=$(jq -r --arg k "$1" '.[$k] // empty' "$CONFIG" 2>/dev/null || true)
    fi
    printf '%s' "${v:-$2}"
}

# The repo's default branch, resolved the way git itself does, so master-based repos
# are never force-based off a nonexistent origin/main.
default_branch() {
    # Every step is `|| d=""`: under `set -e` a failing command substitution aborts the
    # function, and a caller doing base_branch=$(default_branch) would silently get an
    # empty string — which then reads as `origin/` in every diff downstream.
    local d=""
    d=$(git -C "$ROOT" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||') || d=""
    if [[ -z "$d" ]]; then
        d=$(git -C "$ROOT" remote show origin 2>/dev/null | sed -n 's/.*HEAD branch: //p') || d=""
    fi
    if [[ -z "$d" ]]; then
        if git -C "$ROOT" rev-parse --verify --quiet main >/dev/null 2>&1; then d="main"; else d="master"; fi
    fi
    printf '%s' "$d"
}

# owner/name, for issue and raw-content links. gh is authoritative; the remote-URL
# parse is the offline fallback. Anything that doesn't look like owner/name is dropped
# rather than guessed — a wrong link is worse than no link.
repo_nwo() {
    local n=""
    command -v gh >/dev/null 2>&1 && n=$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)
    if [[ -z "$n" ]]; then
        n=$(git -C "$ROOT" remote get-url origin 2>/dev/null \
            | sed -E 's#(git@[^:]+:|ssh://git@[^/]+/|https?://[^/]+/)##; s/\.git$//' || true)
    fi
    [[ "$n" =~ '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ]] || n=""
    printf '%s' "$n"
}

# ticket_slug <issue> — issue-142, honoring commit_prefix.
ticket_slug() { printf '%s%s' "$(cfg commit_prefix 'issue-')" "$1"; }

# workspace_path <ticket> — where that ticket's worktree lives.
workspace_path() { printf '%s/%s' "$(cfg worktree_root "$ROOT/.swe-worktrees")" "$1"; }

# --- herdr (all best-effort; no-ops when herdr isn't running) ---------------
herdr_up() { [[ "${HERDR_ENV:-}" == "1" ]] && command -v herdr >/dev/null 2>&1; }

# The workspace id herdr has open for a checkout path, or "" if it has none.
herdr_workspace_for() {
    herdr_up || return 0
    have_jq || return 0
    local real; real=$(cd "$1" 2>/dev/null && pwd -P) || return 0
    herdr worktree list --cwd "$ROOT" 2>/dev/null \
        | jq -r --arg p "$real" '.result.worktrees[]? | select(.path == $p) | .open_workspace_id // empty' 2>/dev/null \
        | head -1
}
