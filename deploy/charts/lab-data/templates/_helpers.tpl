{{- define "lab-data.labels" -}}
app.kubernetes.io/part-of: lab-data
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* The container rules of SEC-006. The namespace enforces all but the read-only root. */}}
{{- define "lab-data.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}
