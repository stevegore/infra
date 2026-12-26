{{- define "np.ports" -}}
toPorts:
  - ports:
      {{- range . }}
      - port: {{ . | quote }}
        protocol: TCP
      {{- end }}
{{- end }}
