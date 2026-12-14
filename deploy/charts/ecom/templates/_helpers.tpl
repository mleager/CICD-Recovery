{{/* The only way an image is referenced: by digest. */}}
{{- define "ecom.image" -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- end }}

{{/* The network rules in the lab-data chart select pods by these two labels. */}}
{{- define "ecom.selector" -}}
app.kubernetes.io/name: ecom
app.kubernetes.io/component: {{ . }}
{{- end }}

{{- define "ecom.release" -}}
app.kubernetes.io/version: {{ .Values.image.version | quote }}
ecom.lab/variant: {{ .Values.image.variant }}
{{- end }}

{{/* SEC-006 */}}
{{- define "ecom.podSecurity" -}}
automountServiceAccountToken: false
securityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  fsGroup: 65532
  seccompProfile:
    type: RuntimeDefault
{{- end }}

{{- define "ecom.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}
