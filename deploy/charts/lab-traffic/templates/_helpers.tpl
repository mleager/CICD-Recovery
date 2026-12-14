{{- define "lab-traffic.podSecurity" -}}
runAsNonRoot: true
runAsUser: 12345
runAsGroup: 12345
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "lab-traffic.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}

{{- define "lab-traffic.k6Env" -}}
- name: BASE_URL
  value: {{ .Values.baseURL }}
- name: ORIGIN
  value: {{ .Values.origin }}
- name: SSL_CERT_FILE
  value: /etc/ecom/ca/ca.crt
- name: K6_NO_USAGE_REPORT
  value: "true"
{{- end }}
