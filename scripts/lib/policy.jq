# Policy over one rendered chart: prints one line per violation.
# $name is the chart, $own is true for the charts in this repository.

def pod_specs: [.. | objects | select((.containers | type) == "array")];
def all_containers: (.containers + (.initContainers // []) + (.ephemeralContainers // []))[];

.[]
| select(.kind != "CustomResourceDefinition")
| "\($name): \(.kind)/\(.metadata.name)" as $where
| (
    # SEC-003. Also covers custom resources such as Prometheus.
    (.. | objects | .image? | strings | select(test("@sha256:[0-9a-f]{64}$") | not)
      | "image not pinned by digest: \(.)"),

    (select($own) | (
      # SEC-005
      (select(.kind == "Secret") | "a Secret in Git; lab-up generates them"),

      # SEC-006
      (select(.kind == "Service") | .spec.ports[]?
        | select(.port == 9464 or .targetPort == 9464 or .targetPort == "metrics")
        | "the Service exposes the metrics port"),
      (pod_specs[] | (
        (select(.securityContext.runAsNonRoot != true) | "pod without runAsNonRoot: true"),
        (select(.securityContext.seccompProfile.type != "RuntimeDefault") | "pod without the RuntimeDefault seccomp profile"),
        (select(.automountServiceAccountToken != false) | "pod without automountServiceAccountToken: false"),
        (select(.hostNetwork or .hostPID or .hostIPC) | "pod shares a host namespace"),
        (.volumes[]? | select(has("hostPath")) | "volume \(.name) is a hostPath"),
        (all_containers | .name as $c | (
          (select(.securityContext.readOnlyRootFilesystem != true) | "container \($c) without readOnlyRootFilesystem: true"),
          (select(.securityContext.allowPrivilegeEscalation != false) | "container \($c) without allowPrivilegeEscalation: false"),
          (select(.securityContext.capabilities.drop != ["ALL"] or (.securityContext.capabilities.add // []) != [])
            | "container \($c) keeps capabilities"),
          (select(.securityContext.privileged == true) | "container \($c) is privileged"),
          (select(.securityContext.runAsNonRoot == false or .securityContext.runAsUser == 0) | "container \($c) runs as root"),
          (select(.resources.limits.memory == null) | "container \($c) without a memory limit")
        ))
      ))
    ))
  )
| "\($where): \(.)"
