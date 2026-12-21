#!/usr/bin/env bash
# promote-verify.sh REPOSITORY VERSION DIGEST checks an Ecom-Base image before it
# may be promoted (FR-010, SEC-003, SEC-004; docs/PIPELINE_DESIGN.md, promote):
#   1. inputs: a plain version and a digest; tags alone and "latest" are refused
#   2. the tag ghcr.io/mleager/REPOSITORY:VERSION resolves to DIGEST
#   3. the labels name this version, variant and title, and the Ecom-Base source
#   4. contract guard (FR-015): its schema.breaks-below is not above the
#      schema.latest of the release deployed now (deploy/envs/production), and
#      its schema.latest is not below the deployed release's breaks-below (a
#      promotion that rolls back past a contract). Only the deployed release is
#      read: for a contract further back, make compat-check reads the history.
#   5. the provenance attestation was signed by Ecom-Base's release workflow
#   6. a Trivy rescan finds no CRITICAL vulnerability that has a fix
# It stops at the first failed check. Either way it writes a summary to
# .cache/promote/summary.md (and to the job summary in Actions); on success also
# .cache/promote/verified.json, which later steps read.
#
# The same script runs locally (make promote-verify) and in the promote workflow.
# Locally, gh uses your own "gh auth login"; in Actions, GH_TOKEN.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

(($# == 3)) || fail 'usage: promote-verify.sh REPOSITORY VERSION DIGEST (e.g. ecom-base 1.0.1 sha256:…)'
repository=$1 version=$2 digest=$3

# Test only: PROMOTE_REGISTRY=ocidir://… reads a local copy, so a deliberately
# mislabelled image can be checked without publishing one. Never in Actions.
registry=${PROMOTE_REGISTRY:-ghcr.io/mleager}
if [[ $registry != ghcr.io/mleager ]]; then
  [[ ${GITHUB_ACTIONS:-} != true ]] || fail 'PROMOTE_REGISTRY cannot be changed in Actions'
  [[ $registry == ocidir://.cache/* ]] || fail 'PROMOTE_REGISTRY may only name an ocidir:// copy under .cache/'
fi
source_repo=mleager/Ecom-Base
signer_workflow=$source_repo/.github/workflows/release.yml

out=$ROOT/.cache/promote
mkdir -p "$out"
rm -f "$out/verified.json"
summary=$out/summary.md
{
  printf '## Image verification\n\n'
  printf '\x60%s/%s:%s\x60 at \x60%s\x60\n\n' "$registry" "$repository" "$version" "$digest"
  printf '| Check | Result |\n|---|---|\n'
} >"$summary"

row() { printf '| %s | %s |\n' "$1" "$2" >>"$summary"; }
publish() {
  printf '\nTools: regctl %s, gh %s, Trivy %s.\n' "${REGCTL_IMAGE#*:}" "$GH_VERSION" "${TRIVY_IMAGE#*:}" \
    | sed 's/@sha256:[0-9a-f]*//g' >>"$summary"
  [[ -z ${GITHUB_STEP_SUMMARY:-} ]] || cat "$summary" >>"$GITHUB_STEP_SUMMARY"
}
# stop CHECK MESSAGE records the failed check and ends the run.
stop() {
  row "$1" "**Failed:** $2"
  publish
  fail "$1: $2"
}
pass() { row "$1" "$2"; info "$1: $2"; }

# regctl ARGS... runs the pinned regctl with network access; the repository is
# mounted read-only for the ocidir:// test copies.

# 1. Inputs.
[[ $repository =~ ^ecom-[a-z0-9-]+$ ]] || stop Inputs "repository must look like ecom-<variant>, got '$repository'"
[[ $version != latest ]] || stop Inputs "'latest' is never promoted; give the version and its digest"
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop Inputs "version must be <major>.<minor>.<patch>, got '$version'"
[[ -n $digest ]] || stop Inputs 'a digest is required: a tag alone is never promoted'
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || stop Inputs "digest must be sha256: and 64 hex characters, got '$digest'"
variant=${repository#ecom-}
pass Inputs "repository, version and digest are well formed; variant \`$variant\`"

# 2. The tag resolves to the digest.
tag_ref=$registry/$repository:$version
image_ref=$registry/$repository@$digest
if ! resolved=$(regctl image digest "$tag_ref" 2>&1); then
  # GHCR answers "unauthorized", not "not found", for a repository or tag that
  # doesn't exist or isn't public.
  grep -q unauthorized <<<"$resolved" && stop Digest "$tag_ref does not exist or is not public"
  stop Digest "could not read $tag_ref: $resolved"
fi
[[ $resolved == "$digest" ]] || stop Digest "the tag $version points to $resolved, not the digest given"
pass Digest "the tag \`$version\` resolves to the digest given"

# 3. Labels, from the linux/amd64 image the cluster runs.
labels=$(regctl image config --platform linux/amd64 "$image_ref" --format '{{json .Config.Labels}}' 2>&1) \
  || stop Labels "could not read the image's labels: $labels"
label() { jq -r --arg key "$1" '.[$key] // ""' <<<"$labels"; }
oci=org.opencontainers.image
[[ $(label "$oci.version") == "$version" ]] || stop Labels "version label is '$(label "$oci.version")', not '$version'"
[[ $(label io.github.mleager.ecom.variant) == "$variant" ]] \
  || stop Labels "variant label is '$(label io.github.mleager.ecom.variant)', but the repository is for '$variant'"
[[ $(label "$oci.title") == "$repository" ]] || stop Labels "title label is '$(label "$oci.title")', not '$repository'"
[[ $(label "$oci.source") == "https://github.com/$source_repo" ]] \
  || stop Labels "source label is '$(label "$oci.source")', not the Ecom-Base repository"
revision=$(label "$oci.revision")
[[ $revision =~ ^[0-9a-f]{40}$ ]] || stop Labels "revision label is '$revision', not a commit"
schema=$(image_schema "$labels" "$digest") || stop Labels "$schema"
read -r schema_latest schema_minimum breaks_below <<<"$schema"
pass Labels "version, variant \`$variant\`, title and source match; revision \`${revision:0:12}\`; schema latest \`$schema_latest\`, minimum \`$schema_minimum\`, breaks-below \`${breaks_below/#-/none}\`"

# 4. Contract guard: a release that removes what older releases need can only
# follow a deployed release that no longer needs it (docs/ROLLBACK_PLAN.md).
values=deploy/envs/production/values.yaml
deployed=$(run_tool "$YQ_IMAGE" -o json '.image' "$values") || stop Contract "could not read $values"
deployed_repo=$(jq -r '.repository' <<<"$deployed") deployed_version=$(jq -r '.version' <<<"$deployed")
deployed_digest=$(jq -r '.digest' <<<"$deployed")
deployed_name="${deployed_repo##*/} $deployed_version"
deployed_labels=$(regctl image config --platform linux/amd64 "$registry/${deployed_repo##*/}@$deployed_digest" \
  --format '{{json .Config.Labels}}' 2>&1) || stop Contract "could not read the deployed $deployed_name: $deployed_labels"
deployed_schema=$(image_schema "$deployed_labels" "$deployed_digest") || stop Contract "the deployed $deployed_name has $deployed_schema"
read -r deployed_latest _ deployed_breaks <<<"$deployed_schema"
if [[ $breaks_below != - ]] && ((deployed_latest < breaks_below)); then
  stop Contract "this release breaks releases whose schema is below $breaks_below, and the deployed $deployed_name has schema $deployed_latest. Deploy a release with schema $breaks_below or later first"
fi
if [[ $deployed_breaks != - ]] && ((schema_latest < deployed_breaks)); then
  stop Contract "the deployed $deployed_name broke releases whose schema is below $deployed_breaks, and this release has schema $schema_latest. Its migrations have run, so roll forward to a release with schema $deployed_breaks or later"
fi
if [[ $breaks_below == - ]]; then
  pass Contract "declares no breaking migration; the deployed $deployed_name has schema $deployed_latest"
else
  pass Contract "breaks releases below schema $breaks_below; the deployed $deployed_name has schema $deployed_latest"
fi

# 5. Provenance attestation.
gh=$(fetch_gh)
[[ $registry == ghcr.io/mleager ]] || stop Provenance 'a local test copy has no attestation'
if ! attestation=$("$gh" attestation verify "oci://$image_ref" --repo "$source_repo" \
  --signer-workflow "$signer_workflow" --deny-self-hosted-runners --format json 2>&1); then
  if grep -q 'HTTP 404' <<<"$attestation"; then
    stop Provenance "GitHub has no attestation for this digest, so it was not built by $signer_workflow"
  fi
  reason=$(grep -v '^\s*$' <<<"$attestation" | tail -n 3 | tr '\n' ' ')
  stop Provenance "no valid attestation from $signer_workflow: $reason"
fi
run_url=$(jq -r 'first(.[].verificationResult.signature.certificate.runInvocationURI) // ""' <<<"$attestation")
pass Provenance "signed by \`$signer_workflow\`${run_url:+, run $run_url}"

# 6. Trivy rescan. The vulnerability database is fetched fresh each time.
mkdir -p "$ROOT/.cache/trivy"
if ! docker run --rm --quiet --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$ROOT/.cache/trivy:/cache" -v "$out:/output" "$TRIVY_IMAGE" \
  image --cache-dir /cache --platform linux/amd64 --scanners vuln --no-progress --timeout 10m \
  --skip-version-check --disable-telemetry --format json --output /output/trivy.json "${image_ref#*://}" >&2; then
  stop Scan 'Trivy could not scan the image'
fi
jq -e '(.Results // []) | length > 0' "$out/trivy.json" >/dev/null || stop Scan 'Trivy found nothing to scan'
findings='[.Results[].Vulnerabilities[]?]'
counts=$(jq -r "$findings | group_by(.Severity) | map(\"\(.[0].Severity) \(length)\") | join(\", \")" "$out/trivy.json")
blocking=$(jq -r "$findings | map(select(.Severity == \"CRITICAL\" and (.FixedVersion // \"\") != \"\"))
  | unique_by([.VulnerabilityID, .PkgName]) | map(\"\(.VulnerabilityID) in \(.PkgName)\") | join(\", \")" "$out/trivy.json")
[[ -z $blocking ]] || stop Scan "fixable CRITICAL vulnerabilities: $blocking"
pass Scan "no fixable CRITICAL vulnerability (${counts:-no findings})"

jq -n --arg repository "$repository" --arg version "$version" --arg digest "$digest" --arg variant "$variant" \
  --arg revision "$revision" --arg latest "$schema_latest" --arg minimum "$schema_minimum" \
  --arg breaks_below "$breaks_below" --arg attestation_run "$run_url" \
  --arg deployed_repo "$deployed_repo" --arg deployed_version "$deployed_version" --arg deployed_digest "$deployed_digest" \
  '{repository: ("ghcr.io/mleager/" + $repository), $version, $digest, $variant, $revision,
    schema: {latest: ($latest | tonumber), minimum: ($minimum | tonumber),
      breaks_below: (if $breaks_below == "-" then null else ($breaks_below | tonumber) end)},
    deployed: {repository: $deployed_repo, version: $deployed_version, digest: $deployed_digest}, $attestation_run}' >"$out/verified.json"
publish
printf 'PASS: %s verified\n' "$image_ref" >&2
