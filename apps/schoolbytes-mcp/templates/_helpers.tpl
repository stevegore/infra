{{/*
Expand the name of the chart.
*/}}
{{- define "schoolbytes-mcp.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "schoolbytes-mcp.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "schoolbytes-mcp.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{ include "schoolbytes-mcp.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "schoolbytes-mcp.selectorLabels" -}}
app.kubernetes.io/name: {{ include "schoolbytes-mcp.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
