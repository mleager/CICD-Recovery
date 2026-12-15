#!/usr/bin/env bash
# promote-pr.sh opens the promotion PR (FR-012; PIPELINE_DESIGN.md, promote).
# It is the open-pr job of the promote workflow, after verify and the
# production Environment's approval. It reads:
#   VERIFIED  verified.json from promote-verify.sh
#   SUMMARY   that run's verification summary (Markdown)
# It changes only image.* in deploy/envs/production/values.yaml, commits as
# github-actions[bot] on promote/<repository>-<version>-<short digest>, pushes,
# and opens a PR labelled "promotion" with the summary and the approver.
#
# Outside Actions it is a dry run: it writes the changed file and the PR body to
# .cache/promote/ and changes nothing in the repository or on GitHub.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

: "${VERIFIED:?VERIFIED must hold verified.json}" "${SUMMARY:?SUMMARY must hold the verification summary}"
dry_run=true
[[ ${GITHUB_ACTIONS:-} != true ]] || dry_run=false

field() { jq -er "$1" <<<"$VERIFIED"; }
repository=$(field .repository) version=$(field .version) digest=$(field .digest) variant=$(field .variant)
# Checked again here, because they are written into a file that Argo CD deploys.
[[ $repository =~ ^ghcr\.io/mleager/ecom-[a-z0-9-]+$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ \
  && $digest =~ ^sha256:[0-9a-f]{64}$ && "ghcr.io/mleager/ecom-$variant" == "$repository" ]] \
  || fail "verified.json is not a verified image: $VERIFIED"
name=${repository##*/}

values=deploy/envs/production/values.yaml
out=$ROOT/.cache/promote
mkdir -p "$out"

yq() { run_tool "$YQ_IMAGE" "$@"; }
old_image=$(yq -o json '.image' "$values")
[[ $(jq -r .digest <<<"$old_image") != "$digest" ]] || fail "$name $version ($digest) is already in $values"

# Replace the four lines under "image:" and keep the rest of the file as it is,
# comments and blank lines included. yq then checks the result.
awk -v repository="$repository" -v version="$version" -v digest="$digest" -v variant="$variant" '
  /^[^ #]/ { in_image = ($0 == "image:") }
  in_image && /^  repository: / { $0 = "  repository: " repository; n++ }
  in_image && /^  version: / { $0 = "  version: " version; n++ }
  in_image && /^  digest: / { $0 = "  digest: " digest; n++ }
  in_image && /^  variant: / { $0 = "  variant: " variant; n++ }
  { print }
  END { exit n != 4 }' "$ROOT/$values" >"$out/values.yaml" || fail "could not find the four image.* lines in $values"
changed=.cache/promote/values.yaml
[[ $(yq -o json 'del(.image)' "$values") == $(yq -o json 'del(.image)' "$changed") ]] \
  || fail 'the change would touch more than image.*'
[[ $(yq -o json '.image' "$changed" | jq -c .) == $(jq -nc --arg r "$repository" --arg v "$version" --arg d "$digest" \
  --arg a "$variant" '{repository: $r, version: $v, digest: $d, variant: $a}') ]] \
  || fail 'image.* does not hold exactly the verified repository, version, digest and variant'

from="$(jq -r '"\(.repository | split("/") | last) \(.version)"' <<<"$old_image")"
branch=promote/$name-$version-${digest:7:12}
title="Promote $name $version"

# The approver, from the run's Environment approvals (needs actions: read).
if $dry_run; then
  approver='(dry run: the production reviewer)' run_url='(dry run)'
else
  gh=$(fetch_gh)
  run_url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
  approver=$("$gh" api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/approvals" \
    --jq '[.[] | select(.state == "approved" and any(.environments[]; .name == "production")) | .user.login] | unique | join(", ")')
  [[ -n $approver ]] || fail 'no approval for the production Environment: does it have a required reviewer?'
fi

cat >"$out/pr-body.md" <<EOF
Promotes **$name $version** to production, replacing $from. Opened by the [promote run]($run_url) after verification and approval.

| | |
|---|---|
| Image | \`$repository@$digest\` |
| Approved by | $approver (\`production\` Environment) |
| Changes | \`image.*\` in \`$values\` only |

> [!IMPORTANT]
> This PR was opened with the workflow's token, so its \`ci\` run is held. Click **Approve workflows to run** below, then merge once \`lint\`, \`render\`, \`policy\` and \`analysis-queries\` pass. Merging deploys it through a canary.

$SUMMARY
EOF

if $dry_run; then
  diff -u "$ROOT/$values" "$out/values.yaml" || true
  info "dry run: would push $branch and open \"$title\"; the body is in .cache/promote/pr-body.md"
  exit 0
fi

git ls-remote --exit-code origin "refs/heads/$branch" >/dev/null && fail "branch $branch already exists"
cp "$out/values.yaml" "$values"
git switch --quiet --create "$branch"
git add "$values"
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit --quiet -m "$title" -m "Image $repository@$digest, approved by $approver in $run_url"
git push --quiet origin "HEAD:refs/heads/$branch"
"$gh" pr create --base main --head "$branch" --title "$title" --body-file "$out/pr-body.md" --label promotion
