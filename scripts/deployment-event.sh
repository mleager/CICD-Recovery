#!/usr/bin/env bash
# deployment-event.sh record|revert handles one deploy/production commit status
# that Argo CD posted (ADR-0010; the deployment-events workflow). It reads:
#   SHA          the commit the status is on
#   STATE        pending, success, failure or error
#   DESCRIPTION  the status description
#   ENVIRONMENT  the GitHub Environment for the Deployment (record only)
#
# record  mirrors the status into a GitHub Deployment for the commit (FR-032):
#         one Deployment per commit, one deployment status per commit status.
# revert  after a failure, opens a revert PR of the commit (FR-026, FR-027) when
#         all of these hold, and otherwise explains why not and exits 0:
#           - the commit is on main and changed the production values (an image
#             or a configuration; anything else has nothing to revert)
#           - the production values haven't changed on main since
#           - no revert/<short sha> branch exists yet
#
# Outside Actions both are dry runs: nothing is pushed and GitHub is not called.
# revert still makes the revert in a temporary worktree and writes the PR body to
# .cache/deployment-event/.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

action=${1:-}
[[ $action == record || $action == revert ]] || fail 'usage: deployment-event.sh record|revert'
: "${SHA:?}" "${STATE:?}" "${DESCRIPTION:=}"
[[ $SHA =~ ^[0-9a-f]{40}$ ]] || fail "SHA is not a commit: $SHA"
[[ $STATE =~ ^(pending|success|failure|error)$ ]] || fail "unknown state: $STATE"
dry_run=true
[[ ${GITHUB_ACTIONS:-} != true ]] || dry_run=false
repo=${GITHUB_REPOSITORY:-mleager/CICD-Recovery}
values=deploy/envs/production/values.yaml
out=$ROOT/.cache/deployment-event
mkdir -p "$out"

git -C "$ROOT" fetch --quiet origin main
git -C "$ROOT" merge-base --is-ancestor "$SHA" origin/main 2>/dev/null \
  || { info "${SHA:0:12} is not on main: nothing to do"; exit 0; }

if [[ $action == record ]]; then
  : "${ENVIRONMENT:?}"
  # A commit status's state, as a deployment status's state.
  case $STATE in
    pending) deployment_state=in_progress ;;
    *) deployment_state=$STATE ;;
  esac
  if $dry_run; then
    info "dry run: would record ${SHA:0:12} as $deployment_state in the $ENVIRONMENT Deployment"
    exit 0
  fi
  gh=$(fetch_gh)
  id=$("$gh" api "repos/$repo/deployments?sha=$SHA&environment=$ENVIRONMENT" --jq '.[0].id // empty')
  if [[ -z $id ]]; then
    id=$(jq -n --arg sha "$SHA" --arg env "$ENVIRONMENT" --arg d "$(git -C "$ROOT" log -1 --format=%s "$SHA")" \
      '{ref: $sha, environment: $env, description: $d, auto_merge: false, required_contexts: [],
        production_environment: true, transient_environment: false}' \
      | "$gh" api "repos/$repo/deployments" --method POST --input - --jq .id)
    info "created Deployment $id for ${SHA:0:12}"
  fi
  jq -n --arg s "$deployment_state" --arg d "${DESCRIPTION:0:140}" \
    --arg log "$GITHUB_SERVER_URL/$repo/commit/$SHA" \
    '{state: $s, description: $d, log_url: $log, auto_inactive: true}' \
    | "$gh" api "repos/$repo/deployments/$id/statuses" --method POST --input - >/dev/null
  info "Deployment $id: $deployment_state ($DESCRIPTION)"
  exit 0
fi

# --- revert ------------------------------------------------------------------
[[ $STATE == failure ]] || { info "the status is $STATE, not failure: nothing to revert"; exit 0; }
# A merge commit is reverted against its first parent: main before the merge.
parents=$(git -C "$ROOT" rev-list --parents -n 1 "$SHA" | wc -w)
mainline=()
((parents <= 2)) || mainline=(-m 1)
if git -C "$ROOT" diff --quiet "$SHA^1" "$SHA" -- "$values"; then
  info "${SHA:0:12} didn't change $values: nothing to revert (the cause is elsewhere, see ROLLBACK_PLAN.md)"
  exit 0
fi
if ! git -C "$ROOT" diff --quiet "$SHA" origin/main -- "$values"; then
  info "$values has changed on main since ${SHA:0:12}: not reverting automatically"
  exit 0
fi
short=${SHA:0:12}
branch=revert/$short
if git -C "$ROOT" ls-remote --exit-code origin "refs/heads/$branch" >/dev/null; then
  info "$branch already exists: the revert PR was opened before"
  exit 0
fi

# For a PR's merge commit, the PR number and title (the merge commit's body).
subject=$(git -C "$ROOT" log -1 --format=%s "$SHA")
pr=$(sed -n 's/^Merge pull request #\([0-9]*\) .*/\1/p' <<<"$subject")
[[ -z $pr ]] || subject=$(git -C "$ROOT" log -1 --format=%b "$SHA" | head -n 1)
title="Revert ${pr:+#$pr }\"$subject\": deploy/production failed"
run_url=${GITHUB_SERVER_URL:-https://github.com}/$repo/actions/runs/${GITHUB_RUN_ID:-dry-run}

tree=$ROOT/.cache/revert-worktree
git -C "$ROOT" worktree remove --force "$tree" 2>/dev/null || rm -rf "$tree"
git -C "$ROOT" worktree add --quiet --detach "$tree" origin/main
trap 'git -C "$ROOT" worktree remove --force "$tree" 2>/dev/null || true' EXIT
git -C "$tree" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  revert --no-edit "${mainline[@]}" "$SHA" >/dev/null
git -C "$tree" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit --quiet --amend -m "$title" -m "Reverts $SHA ($subject).

Argo CD reported deploy/production failure on it: $DESCRIPTION
Opened by $run_url"
# Only the production values may change, and only back to what they were.
[[ $(git -C "$tree" diff --name-only HEAD^ HEAD) == "$values" ]] \
  || fail "the revert of ${short} changes more than $values: revert it by hand"
git -C "$tree" diff --quiet "$SHA^1" HEAD -- "$values" || fail "the revert doesn't restore $values as it was before ${short}"

cat >"$out/pr-body.md" <<EOF
Automatic revert: Argo CD reported **\`deploy/production\` failure** on ${short}${pr:+ (#$pr)}, so this puts the production values back to what they were before it ([ADR-0010](https://github.com/$repo/blob/main/docs/adr/0010-deployment-events-via-commit-statuses.md), FR-027). Opened by the [deployment-events run]($run_url).

| | |
|---|---|
| Failing commit | $SHA: $subject |
| Status | failure: $DESCRIPTION |
| Changes | \`$values\` only, back to ${SHA:0:7}^1 |

\`\`\`diff
$(git -C "$tree" diff HEAD^ HEAD -- "$values" | sed -n '/^@@/,$p')
\`\`\`

The rollout has already aborted and stable is serving: this restores what Git says should run. Before merging, follow the runbook in [ROLLBACK_PLAN.md](https://github.com/$repo/blob/main/docs/ROLLBACK_PLAN.md).

> [!IMPORTANT]
> This PR was opened with the workflow's token, so its \`ci\` run is held. Click **Approve workflows to run** below, then merge once the checks pass.
EOF

if $dry_run; then
  git -C "$tree" show --stat --format='%s%n%n%b' HEAD
  info "dry run: would push $branch and open \"$title\"; the body is in .cache/deployment-event/pr-body.md"
  exit 0
fi
gh=$(fetch_gh)
git -C "$tree" push --quiet origin "HEAD:refs/heads/$branch"
"$gh" pr create --repo "$repo" --base main --head "$branch" --title "$title" --body-file "$out/pr-body.md"
