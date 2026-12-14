#!/usr/bin/env bash
# Forwards the platform's web pages to this machine until Ctrl+C.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

pids=()
# Stops the docker commands, which are children of the background shells. docker
# run passes SIGTERM on, and --rm removes the container.
# shellcheck disable=SC2329 # called by the trap
stop_forwards() {
  local pid
  for pid in "${pids[@]}"; do
    pkill -TERM --parent "$pid" || true
  done
  wait
}
trap stop_forwards EXIT
trap 'exit 0' INT TERM

forward() {
  lab_kubectl port-forward --address 127.0.0.1 --namespace "$1" "service/$2" "$3" >/dev/null </dev/null &
  pids+=($!)
}
forward argocd argocd-server 8444:443
forward monitoring grafana 8445:80
forward monitoring monitoring-prometheus 8446:9090
forward ecom mailpit 8447:8025

cat <<'TEXT'
Argo CD      https://localhost:8444   user admin (its certificate is self-signed)
Grafana      http://localhost:8445    user admin
Prometheus   http://localhost:8446
Mailpit      http://localhost:8447    captured mail

Show a password, in a terminal with KUBECONFIG set:
  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
  kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.password}' | base64 -d; echo

Press Ctrl+C to stop.
TEXT
wait -n || true
fail 'a port-forward stopped; is the lab up, and are ports 8444 to 8447 free?'
