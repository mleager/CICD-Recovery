# Shared helpers. Source from scripts in this repository.
# shellcheck shell=bash

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
export ROOT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*" >&2; }

# load_versions exports every KEY=value line of versions.env.
load_versions() {
  local line
  while IFS= read -r line; do
    [[ $line =~ ^[A-Z0-9_]+= ]] || continue
    export "${line?}"
  done < "$ROOT/versions.env"
}

# run_tool IMAGE ARGS... runs a pinned tool image over the repository, read-only.
run_tool() {
  local image=$1
  shift
  docker run --rm --quiet --interactive --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$ROOT:/repo:ro" -w /repo "$image" "$@"
}

# The lab's own kubeconfig; ~/.kube/config is never used.
LAB_KUBECONFIG=${LAB_KUBECONFIG:-$ROOT/.cache/kubeconfig}

LAB_CLUSTER=ecom-lab

# lab_nodes lists the cluster's node containers.
lab_nodes() {
  docker ps --all --filter "label=io.x-k8s.kind.cluster=$LAB_CLUSTER" --format '{{.Names}}' | sort
}

# run_lab_tool IMAGE ARGS... runs a pinned tool image against the lab cluster.
# Host network, because the API server listens on 127.0.0.1. The repository is
# mounted read-only.
run_lab_tool() {
  local image=$1 options=(--interactive)
  shift
  [[ -f $LAB_KUBECONFIG ]] || fail "no lab cluster: $LAB_KUBECONFIG is missing"
  [[ ! -t 0 || ! -t 1 ]] || options+=(--tty)
  docker run --rm --quiet --init "${options[@]}" --network host --user "$(id -u):$(id -g)" \
    -e HOME=/tmp -e KUBECONFIG=/kubeconfig -v "$LAB_KUBECONFIG:/kubeconfig:ro" \
    -v "$ROOT:/repo:ro" -w /repo "$image" "$@"
}
lab_kubectl() { run_lab_tool "$KUBECTL_IMAGE" "$@"; }
lab_helm() { run_lab_tool "$HELM_IMAGE" "$@"; }
lab_rollouts() { run_lab_tool "$ROLLOUTS_PLUGIN_IMAGE" "$@"; }

# require_kind checks the one tool that is installed locally.
require_kind() {
  local found
  command -v kind >/dev/null || fail "kind $KIND_VERSION is required (docs/TECHNICAL_DESIGN.md, Tools)"
  found=v$(kind version -q)
  [[ $found == "$KIND_VERSION" ]] || fail "kind $KIND_VERSION is required, found $found"
}

# fetch_chart NAME downloads the chart pinned as NAME_CHART, checks its checksum
# and prints its path inside the repository, which is also its path for lab_helm.
fetch_chart() {
  local url_key=$1_CHART sum_key=$1_CHART_SHA256 url sum path
  url=${!url_key:?} sum=${!sum_key:?}
  path=.cache/charts/${url##*/}
  if ! sha256sum --check --status <<<"$sum  $ROOT/$path" 2>/dev/null; then
    mkdir -p "$ROOT/.cache/charts"
    curl -fsSL --retry 3 --max-time 120 -o "$ROOT/$path.tmp" "$url" || fail "could not download $url"
    sha256sum --check --status <<<"$sum  $ROOT/$path.tmp" || { rm -f "$ROOT/$path.tmp"; fail "wrong checksum: $url"; }
    mv "$ROOT/$path.tmp" "$ROOT/$path"
  fi
  printf '%s\n' "$path"
}

# fetch_gh downloads the GitHub CLI pinned in versions.env into .cache/tools,
# checks its checksum and prints the binary's absolute path. Used locally and in
# Actions, so the runner's preinstalled gh is never what runs.
fetch_gh() {
  local name=gh_${GH_VERSION:?}_linux_amd64 dir=$ROOT/.cache/tools sum=${GH_LINUX_AMD64_SHA256:?}
  local bin=$dir/$name/bin/gh archive=$dir/$name.tar.gz
  if [[ ! -x $bin ]] || ! sha256sum --check --status <<<"$sum  $archive" 2>/dev/null; then
    mkdir -p "$dir"
    curl -fsSL --retry 3 --max-time 120 -o "$archive.tmp" \
      "https://github.com/cli/cli/releases/download/v$GH_VERSION/$name.tar.gz" \
      || fail "could not download gh $GH_VERSION"
    sha256sum --check --status <<<"$sum  $archive.tmp" || { rm -f "$archive.tmp"; fail "wrong checksum: gh $GH_VERSION"; }
    mv "$archive.tmp" "$archive"
    rm -rf "${dir:?}/$name"
    tar -xzf "$archive" -C "$dir" "$name/bin/gh"
  fi
  printf '%s\n' "$bin"
}

# image_schema LABELS_JSON DIGEST prints an image's schema labels as
# "latest minimum breaks_below" (breaks_below is "-" when not declared)
# (docs/PIPELINE_DESIGN.md, Schema labels). 1.0.0 predates the labels, so its
# values are fixed here, keyed by its digest. Any other image without them is
# refused: it prints the reason and returns 1.
SCHEMA_EXCEPTION_DIGEST=sha256:00fc40884c550acadb2c577ad57af0d06d74329a13946704fd8ef87ac46e3d57
image_schema() {
  local labels=$1 digest=$2 key=io.github.mleager.ecom.schema latest minimum breaks
  if [[ $digest == "$SCHEMA_EXCEPTION_DIGEST" ]]; then
    printf '16 16 -\n'
    return
  fi
  latest=$(jq -r --arg k "$key.latest" '.[$k] // ""' <<<"$labels")
  minimum=$(jq -r --arg k "$key.minimum" '.[$k] // ""' <<<"$labels")
  breaks=$(jq -r --arg k "$key.breaks-below" '.[$k] // "-"' <<<"$labels")
  if [[ ! $latest =~ ^[0-9]+$ || ! $minimum =~ ^[0-9]+$ ]]; then
    printf 'no schema.latest and schema.minimum labels, so its schema is unknown\n'
    return 1
  fi
  if [[ $breaks != - && ! $breaks =~ ^[0-9]+$ ]]; then
    printf 'schema.breaks-below is %s, not a migration number\n' "$breaks"
    return 1
  fi
  printf '%s %s %s\n' "$latest" "$minimum" "$breaks"
}

# regctl runs the pinned regctl, for image digests and labels.
regctl() {
  docker run --rm --quiet --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$ROOT:/repo:ro" -w /repo "$REGCTL_IMAGE" "$@"
}

# rerun_job NAMESPACE NAME SECONDS runs a completed Job again from its own spec
# (the seed and db-bootstrap hooks are kept after they run) and waits for it.
rerun_job() {
  lab_kubectl get job "$2" --namespace "$1" --output json </dev/null \
    | jq 'del(.metadata | .uid, .resourceVersion, .creationTimestamp, .managedFields, .labels["controller-uid", "batch.kubernetes.io/controller-uid"])
      | del(.status, .spec.selector)
      | .spec.template.metadata.labels |= del(.["controller-uid", "batch.kubernetes.io/controller-uid", "job-name", "batch.kubernetes.io/job-name"])' \
    | lab_kubectl replace --force --filename - >/dev/null
  lab_kubectl wait "job/$2" --namespace "$1" --for=condition=Complete --timeout="$3s" </dev/null >/dev/null
}

# lab_mode prints local or gitops, from where the Application reads Git.
lab_mode() {
  local url
  url=$(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.spec.source.repoURL}' </dev/null) \
    || fail 'no ecom Application: run make lab-up first'
  if [[ $url == git://git-mirror.* ]]; then echo local; else echo gitops; fi
}

# mirror_commit COMMIT makes COMMIT the main branch of the in-cluster mirror
# (local mode). A bundle through "kubectl exec" means the mirror accepts no pushes.
mirror_commit() {
  local ref=refs/lab/mirror status=0
  git -C "$ROOT" update-ref "$ref" "$1"
  git -C "$ROOT" bundle create --quiet - "$ref" \
    | lab_kubectl exec --stdin --namespace argocd git-mirror-0 -- sh -ec "
        cat > /tmp/bundle
        git --git-dir=/srv/git/lab.git fetch --quiet --force /tmp/bundle $ref:refs/heads/main
        rm /tmp/bundle" || status=$?
  git -C "$ROOT" update-ref -d "$ref"
  ((status == 0)) || fail 'could not copy the commit to the Git mirror'
}

# wait_for_app REVISION SECONDS waits until the cluster matches REVISION and the
# app is healthy. It stops early when the sync or rollout failed.
# A revert can match without a sync, when the reverted commit never got through.
# Right after a sync, Argo CD still shows the old health for a moment (ADR-0010),
# so a result counts when two checks in a row give it.
# A release goes through the canary steps, so it prints each new step. An
# inconclusive analysis pauses the rollout for a person: that stops the wait.
wait_for_app() {
  local deadline=$((SECONDS + $2)) app rollout state=waiting previous message step='' now
  lab_kubectl annotate application ecom --namespace argocd argocd.argoproj.io/refresh=hard --overwrite >/dev/null </dev/null
  while ((SECONDS < deadline)); do
    app=$(lab_kubectl get application ecom --namespace argocd --output json </dev/null)
    rollout=$(lab_kubectl get rollout ecom --namespace ecom --output json 2>/dev/null </dev/null || echo '{}')
    # Pods, not the step: an inconclusive pause can stop the rollout after its
    # step index has moved on.
    now=$(jq --raw-output 'select(.status.stableRS != .status.currentPodHash and .status.updatedReplicas > 0 and .status.abort != true)
      | "the canary has \(.status.updatedReplicas // 0) of \(.spec.replicas) pods"' <<<"$rollout")
    [[ -z $now || $now == "$step" ]] || info "$now"
    step=$now
    previous=$state
    if jq --exit-status 'any(.status.pauseConditions[]?; .reason == "InconclusiveAnalysisRun")' <<<"$rollout" >/dev/null; then
      state=inconclusive
      [[ $previous == inconclusive ]] && break
      sleep 2
      continue
    fi
    state=$(jq --raw-output --arg wanted "$1" '
      .status as $s | ($s.operationState // {}) as $op
      | if $s.sync.revision != $wanted or $s.sync.comparedTo.source.repoURL != .spec.source.repoURL or $op.phase == "Running" then "waiting"
        elif $s.sync.status == "Synced" and $s.health.status == "Healthy" then "done"
        elif $s.sync.status == "Synced" and $s.health.status == "Degraded" then "failed"
        elif ($op.phase == "Failed" or $op.phase == "Error") and $op.syncResult.revision == $s.sync.revision then "failed"
        else "waiting" end' <<<"$app")
    if [[ $state == "$previous" ]]; then
      case $state in
        done) return 0 ;;
        failed) break ;;
      esac
    fi
    sleep 2
  done
  message=$(jq --raw-output '.status | "sync \(.sync.status), health \(.health.status): " +
    ([.operationState.message, (.conditions[]?.message)] | map(select(.)) | join("; "))' <<<"$app")
  lab_kubectl get pods --namespace ecom >&2 </dev/null || true
  if [[ $state == inconclusive ]]; then
    fail 'the canary is paused: too little data to judge it. Decide with make rollout CMD="promote ecom" or CMD="abort ecom"'
  fi
  message+=$(jq --raw-output '.status.message // empty | "; rollout: \(.)"' <<<"$rollout")
  fail "the app was not deployed ($state): $message"
}

# prom_query QUERY [TIME] runs an instant PromQL query through the API server's
# service proxy and prints the JSON result. TIME is RFC 3339 or Unix seconds.
PROMETHEUS_PROXY=/api/v1/namespaces/monitoring/services/monitoring-prometheus:9090/proxy/api/v1
prom_query() {
  local args
  args="query=$(jq -rn --arg q "$1" '$q | @uri')"
  [[ -z ${2:-} ]] || args+="&time=$2"
  lab_kubectl get --raw "$PROMETHEUS_PROXY/query?$args" </dev/null | jq -e 'select(.status == "success") | .data.result'
}

# prom_value QUERY [TIME] prints the first sample's value, or nothing.
prom_value() { prom_query "$@" | jq -r '.[0].value[1] // empty'; }

# prom_range QUERY START END STEP runs a range query and prints the JSON result.
prom_range() {
  local q
  q=$(jq -rn --arg q "$1" '$q | @uri')
  lab_kubectl get --raw "$PROMETHEUS_PROXY/query_range?query=$q&start=$2&end=$3&step=$4" </dev/null \
    | jq -e 'select(.status == "success") | .data.result'
}
