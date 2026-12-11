# ADR-0006: Replica-based canary with Prometheus analysis, canary vs stable

**Status:** Accepted (2026-12-11)

## Context

Argo Rollouts can split traffic in two ways:
- **By replica count:** "basic canary", with no traffic router.
- **Through a traffic router:** an ingress controller, Gateway API or a service mesh.

The analysis must use the application's own metrics. Ecom-Base exposes `http_server_request_duration_seconds` with `http_route`, `http_request_method` and `http_response_status_class` labels on `METRICS_ADDR`. Health probes are excluded, so they don't dilute the ratios.

## Decision

- **Basic canary:** 5 replicas, steps of 20% → 40% → 60% → 80% → 100%, with pauses between steps. The exact steps go in RELEASE_STRATEGY.md.
- **Background analysis from the first step:** Prometheus queries filtered by the `rollouts-pod-template-hash` pod label. Rollouts fills the hashes in with `podTemplateHashValue: Latest` and `Stable`.
  - **Canary 5xx ratio:** must stay below an absolute limit and no more than a margin above stable.
  - **Canary p95 latency:** must stay below an absolute limit and within a factor of stable.
  - **Service-wide 5xx ratio:** the guard that catches failures in the *stable* pods.
  - **A minimum request count:** too little data is inconclusive, which pauses the rollout. It never passes.
- **`progressDeadlineAbort: true`,** so a canary that never becomes ready aborts the rollout.

## Alternatives

- **A Gateway API controller with the Rollouts Gateway plugin.** Exact percentages and header-based canaries, but one more controller and plugin to install. The app also terminates TLS itself, so the gateway would need TLS passthrough or re-encryption.
- **A service mesh.** Ruled out by the master context (§4.3).
- **Analysis only between steps.** It reacts more slowly than background analysis.

## Rationale

The engineering content is the analysis: choosing signals, comparing against a baseline, handling missing data. Replica-based weights are coarse but honest, and they keep the moving parts few.

## Consequences

- The canary share is 1 pod out of 5, so about 20%, and only as even as the Service's load balancing.
- Prometheus must keep the `rollouts_pod_template_hash` label when it scrapes. A PodMonitor relabel rule does this.

## Risks

- Low traffic gives noisy ratios. Mitigation: a steady traffic generator (FR-028) plus the minimum request count.
- Thresholds that are too strict cause false aborts. Mitigation: calibrate them against baseline runs and record them in RESULTS.md.
