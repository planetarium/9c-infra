{{- /* 부트스트랩 앱의 helm parameters — values 문자열 위에 얹는 클러스터별 덮어쓰기(values.yaml 의 helmParameters). 비면 아무것도 그리지 않는다.
  values 문자열에 덧붙이면 같은 최상위 키(controller, server …)가 겹치지만 parameters 는 키 단위로 합쳐진다. */}}
{{- define "bootstrap.helmParameters" -}}
{{- with index (.root.Values.helmParameters | default dict) .app }}
parameters:
  {{- range $name, $value := . }}
  - name: {{ $name | quote }}
    value: {{ $value | quote }}
  {{- end }}
{{- end }}
{{- end }}
