#!/usr/bin/env bash
# The lab's Helm releases: the platform and the data services. lab-up installs them; the same arguments render
# them for the repository checks. Sourced after common.sh and load_versions.
# shellcheck disable=SC2034 # the scripts that source this file use the variables

# image_values KEY FORMAT prints --set-string options for the image pinned as
# KEY_IMAGE. FORMAT is a list of PATH=TEMPLATE, where a template may use
# {registry}, {path}, {repository} (both together), {tag}, {digest}, {hex} and
# {reference} (all of it).
image_values() {
  local key=$1_IMAGE ref name digest tag repository template
  shift
  ref=${!key:?}
  name=${ref%@*} digest=${ref#*@}
  tag=${name##*:} repository=${name%:*}
  for template in "$@"; do
    template=${template//'{registry}'/${repository%%/*}}
    template=${template//'{path}'/${repository#*/}}
    template=${template//'{repository}'/$repository}
    template=${template//'{tag}'/$tag}
    template=${template//'{digest}'/$digest}
    template=${template//'{reference}'/$ref}
    template=${template//'{hex}'/${digest#sha256:}}
    printf '%s\n' --set-string "$template"
  done
}

# chart_image KEY PREFIX: for charts with registry, repository, tag and sha.
chart_image() {
  image_values "$1" "$2.registry={registry}" "$2.repository={path}" "$2.tag={tag}" "$2.sha=${3:-{hex\}}"
}

# platform_release NAME sets release_namespace, release_chart and release_values.
# release_chart is a path, or the versions.env key of a chart to download.
platform_release() {
  local component values=(--values "lab/platform/$1.yaml") images=()
  case $1 in
    cert-manager)
      release_namespace=cert-manager release_chart=CERT_MANAGER
      for component in CONTROLLER: WEBHOOK:webhook. CAINJECTOR:cainjector. STARTUPAPICHECK:startupapicheck. ACMESOLVER:acmesolver.; do
        mapfile -t -O "${#images[@]}" images < <(image_values "CERT_MANAGER_${component%%:*}" \
          "${component#*:}image.repository={repository}" "${component#*:}image.tag={tag}" "${component#*:}image.digest={digest}")
      done
      ;;
    kube-prometheus-stack)
      release_namespace=monitoring release_chart=PROMETHEUS_STACK
      mapfile -t images < <(
        chart_image PROMETHEUS prometheus.prometheusSpec.image
        chart_image PROMETHEUS_OPERATOR prometheusOperator.image
        chart_image PROMETHEUS_CONFIG_RELOADER prometheusOperator.prometheusConfigReloader.image
        chart_image THANOS prometheusOperator.thanosImage
        chart_image WEBHOOK_CERTGEN prometheusOperator.admissionWebhooks.patch.image
        chart_image GRAFANA grafana.image
        chart_image GRAFANA_SIDECAR grafana.sidecar.image
        chart_image KUBE_STATE_METRICS kube-state-metrics.image '{digest}'
      )
      ;;
    argo-rollouts)
      release_namespace=argo-rollouts release_chart=ROLLOUTS
      mapfile -t images < <(image_values ROLLOUTS 'controller.image.registry={registry}' \
        'controller.image.repository={path}' 'controller.image.tag={tag}@{digest}')
      ;;
    argo-cd)
      release_namespace=argocd release_chart=ARGOCD
      mapfile -t images < <(
        image_values ARGOCD 'global.image.repository={repository}' 'global.image.tag={tag}@{digest}'
        image_values ARGOCD_REDIS 'redis.image.repository={repository}' 'redis.image.tag={tag}@{digest}'
      )
      ;;
    lab-data)
      # Its settings are in the chart's own values.yaml.
      release_namespace=ecom release_chart=deploy/charts/lab-data values=()
      mapfile -t images < <(
        image_values POSTGRES 'images.postgres={reference}'
        image_values MAILPIT 'images.mailpit={reference}'
        image_values ECOM_BASE 'images.app={reference}'
      )
      ;;
    git-mirror)
      release_namespace=argocd release_chart=deploy/charts/git-mirror values=()
      mapfile -t images < <(image_values ARGOCD 'images.argocd={reference}')
      ;;
    lab-traffic)
      release_namespace=lab release_chart=deploy/charts/lab-traffic values=()
      mapfile -t images < <(
        image_values K6 'images.k6={reference}'
        image_values POSTGRES 'images.postgres={reference}'
      )
      ;;
    *) fail "unknown platform release: $1" ;;
  esac
  release_values=(--namespace "$release_namespace" "${values[@]}" "${images[@]}")
}
# In install order: the Rollouts chart needs the ServiceMonitor CRD.
PLATFORM_RELEASES=(cert-manager kube-prometheus-stack argo-rollouts argo-cd)
