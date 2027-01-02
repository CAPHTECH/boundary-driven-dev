#!/usr/bin/env bash
set -euo pipefail

# Pull-request gate for GitHub Actions: runs verify_boundary.sh against the branch being merged into.
# Run from the target project root, on the merge commit that actions/checkout checks out for
# `pull_request` events (fetch-depth: 2 or more). See assets/github-actions-bodd.yml.
#
# Usage:
#   <skill-dir>/scripts/ci_gate.sh [verify_boundary.sh arguments except --base]
#
# The approved baseline is the target branch: whatever a human already merged there.
#   - boundary unchanged: the gate must pass with --base <target branch>
#   - boundary changed (Phase A), or impl mixed with unrelated files: additionally needs an approving
#     GitHub review of exactly this PR head by someone listed in BODD_APPROVERS. Approve, then re-run
#     the failed job. A new push needs a new approval.
#
# Environment variables:
#   BODD_PR_NUMBER   github.event.pull_request.number
#   BODD_PR_HEAD     github.event.pull_request.head.sha
#   BODD_APPROVERS   GitHub logins separated by spaces or commas. Empty: nobody can approve.
#   GH_TOKEN         Token with pull-requests: read. Not passed on to the project's lint/test commands.
#   GITHUB_REPOSITORY  owner/name (set by GitHub Actions)

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VERIFY="${SCRIPT_DIR}/verify_boundary.sh"
TOKEN="${GH_TOKEN:-}"
unset GH_TOKEN GITHUB_TOKEN BODD_BASE

env_error() {
  echo "ERROR [ENV_ERROR]: $1" >&2
  exit 1
}

for arg in "$@"; do
  case "$arg" in
    --base | --base=*) env_error "ci_gate.sh chooses the baseline itself; remove ${arg%%=*}." ;;
  esac
done

[ -n "${BODD_PR_HEAD:-}" ] || env_error "BODD_PR_HEAD is not set."
BASE_ID=$(git rev-parse --verify --quiet 'HEAD^1^{commit}') || env_error "HEAD has no parent commit (use fetch-depth: 2)."
HEAD_ID=$(git rev-parse --verify --quiet 'HEAD^2^{commit}') || env_error "HEAD is not the pull request's merge commit."
# A PR branch can itself end in a merge commit, whose first parent the PR author controls.
[ "$HEAD_ID" = "$BODD_PR_HEAD" ] || env_error "HEAD does not merge the pull request head ${BODD_PR_HEAD}."

# Print the logins in BODD_APPROVERS whose latest decisive review approves exactly HEAD_ID.
list_approvals() {
  local reviews
  reviews=$(GH_TOKEN="$TOKEN" gh api --paginate \
    "repos/${GITHUB_REPOSITORY}/pulls/${BODD_PR_NUMBER}/reviews?per_page=100" \
    --jq '.[] | select(.user != null) | [.user.login, .state, .commit_id] | @tsv') || return 1
  printf '%s\n' "$reviews" | awk -F '\t' -v head="$HEAD_ID" -v approvers="${BODD_APPROVERS:-}" '
    BEGIN {
      n = split(tolower(approvers), names, /[ ,\t\r\n]+/)
      for (i = 1; i <= n; i++) if (names[i] != "") allowed[names[i]] = 1
    }
    $2 == "APPROVED" || $2 == "CHANGES_REQUESTED" || $2 == "DISMISSED" {
      latest[tolower($1)] = ($2 == "APPROVED" && $3 == head)
    }
    END { for (who in latest) if (latest[who] && (who in allowed)) print who }
  ' | sort
}

LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT

echo "==> CI gate: pull request head ${HEAD_ID}, baseline ${BASE_ID}"
set +e
"$VERIFY" --base "$BASE_ID" --allow-host-only "$@" 2>&1 | tee "$LOG"
RC="${PIPESTATUS[0]}"
set -e
if [ "$RC" -eq 0 ]; then
  exit 0
fi
# Only boundary findings can be approved. Lint and test failures cannot.
grep -qF 'ERROR [BOUNDARY_VIOLATION]' "$LOG" || exit "$RC"

if [ -z "${BODD_PR_NUMBER:-}" ] || [ -z "${GITHUB_REPOSITORY:-}" ]; then
  env_error "BODD_PR_NUMBER and GITHUB_REPOSITORY are needed to look up approvals."
fi
command -v gh >/dev/null 2>&1 || env_error "gh CLI not found in PATH. Cannot look up approvals."
APPROVED_BY=$(list_approvals) || env_error "Could not read the pull request's reviews."
if [ -z "$APPROVED_BY" ]; then
  echo "ERROR [APPROVAL_REQUIRED]: This pull request needs an approving review of ${HEAD_ID} by a boundary approver." >&2
  echo "       Approvers: ${BODD_APPROVERS:-none configured (BODD_APPROVERS is empty)}" >&2
  echo "       If the change is intended, approve this commit and re-run the job. Otherwise revert it." >&2
  exit 1
fi

APPROVED_BY="${APPROVED_BY//$'\n'/,}"
echo "==> Change approved by ${APPROVED_BY} for ${HEAD_ID}. Running the gate on the changed boundary..."
"$VERIFY" "$@"
echo "==> APPROVED: head=${HEAD_ID} base=${BASE_ID} by=${APPROVED_BY}"
