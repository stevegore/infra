{{/*
Suffix for backup names, per Postgres major. pg_upgrade resets the timeline, so
a new major must not archive into the old one's path (barman refuses, WAL piles
up and the volume fills). Empty for 16, whose archive predates this.
*/}}
{{- define "databases.pgSuffix" -}}
{{- $major := regexFind "^[0-9]+" (last (splitList ":" .Values.postgres.imageName)) -}}
{{- if ne $major "16" }}-{{ $major }}{{ end -}}
{{- end -}}
