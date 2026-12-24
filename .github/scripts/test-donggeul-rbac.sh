#!/usr/bin/env bash
# 동글이 옵스 RBAC 렌더 검사(helm·yq·jq). 저장소 루트에서 실행한다.
# - 빈 resourceNames 는 "이름 제한 없음"이라 그 종류 전부를 연다 — 렌더 결과에 있으면 실패.
# - 켠 채로 목록만 빈 값은 렌더가 실패해야 한다.
# - 토큰 갱신 전용 Role 은 렌더된 동글이 SA 만 가리켜야 한다.
set -uo pipefail

chart=common/bootstrap-v2
fail=0
bad() { echo "FAIL: $*"; fail=1; }

check_render() { # <이름> <helm template 인자…>
  local name=$1 json out; shift
  if ! json=$(set -o pipefail; helm template bootstrap "$@" | yq -o json -I0 '.' | jq -cs '[.[] | select(. != null)]'); then
    bad "$name: 렌더 실패"; return
  fi
  out=$(jq -r '
    .[] | select(.kind == "Role" or .kind == "ClusterRole") | . as $r | .rules[]?
    | select(has("resourceNames"))
    | select((.resourceNames | type) != "array" or (.resourceNames | length) == 0 or any(.resourceNames[]; . == null or . == ""))
    | "\($r.kind) \($r.metadata.namespace // "-")/\($r.metadata.name)"' <<<"$json")
  [ -z "$out" ] || bad "$name: 빈 resourceNames — $out"
  # 이름 제한이 꼭 있어야 하는 규칙
  out=$(jq -r '
    .[] | select((.kind == "Role" or .kind == "ClusterRole") and (.metadata.name | startswith("donggeul-"))) | . as $r | .rules[]?
    | select(has("resourceNames") | not)
    | select(any(.resources[]; . == "secrets" or . == "serviceaccounts/token" or . == "services/proxy" or . == "pods/portforward" or . == "statefulsets/scale" and ($r.metadata.name | startswith("donggeul-rotate")))
        or (any(.apiGroups[]; . == "argoproj.io") and any(.verbs[]; . == "patch" or . == "update" or . == "delete" or . == "create" or . == "*")))
    | "\($r.kind) \($r.metadata.namespace // "-")/\($r.metadata.name)"' <<<"$json")
  [ -z "$out" ] || bad "$name: 이름 제한 없는 규칙 — $out"
  out=$(jq -r '
    ([.[] | select(.kind == "ServiceAccount" and .metadata.namespace == "donggeul-ops") | .metadata.name] | sort) as $sa
    | ([.[] | select(.kind == "Role" and .metadata.name == "donggeul-token-renewer") | .rules[].resourceNames[]] | sort) as $renew
    | if $sa == $renew then empty else "SA=\($sa) 갱신 대상=\($renew)" end' <<<"$json")
  [ -z "$out" ] || bad "$name: 갱신 대상이 렌더된 SA 와 다름 — $out"
  echo "checked $name"
}

must_fail() { # <이름> <values yaml>
  local name=$1 out
  if out=$(printf '%s\n' "$2" | helm template bootstrap "$chart" -f - 2>&1); then
    bad "$name: 렌더가 실패해야 한다"
  elif ! grep -q 'donggeulOps\.' <<<"$out"; then
    bad "$name: 다른 이유로 실패 — $(tail -1 <<<"$out")"
  else
    echo "checked $name"
  fi
}

for cluster in 9c-main 9c-internal 9c-ncp-internal 9c-ncp-main-a 9c-ncp-main-b; do
  check_render "$cluster" "$chart" -f "$cluster/values.yaml"
done
check_render pt6 charts/donggeul-ops-read

# 빈 목록·꺼짐은 Role 을 그리지 않고 렌더된다
off=$(mktemp); trap 'rm -f "$off"' EXIT
cat > "$off" <<'Y'
donggeulOps:
  enabled: true
  restartNamespaces: []
  scaleNamespaces: []
  secretReads: {}
  logfile: { namespaces: [] }
  rbGateway: { enabled: false }
  rotate: { enabled: false }
  sync: { enabled: false }
Y
check_render "모두 끔" "$chart" -f "$off"
extra=$(helm template bootstrap "$chart" -f "$off" | yq -o json -I0 '.' | jq -rs '
  .[] | select(. != null) | select(.kind == "Role" or .kind == "ClusterRole") | .metadata.name
  | select(startswith("donggeul-")) | select(. != "donggeul-ops-read" and . != "donggeul-token-renewer")')
[ -z "$extra" ] || bad "모두 끔: 남은 Role — $extra"
vap=$(helm template bootstrap "$chart" -f "$off" | yq -o json -I0 '.' | jq -rs '
  [.[] | select(. != null) | select(.kind == "ValidatingAdmissionPolicy") | .metadata.name] | sort | join(" ")')
[ "$vap" = "donggeul-ops-logfile-exec donggeul-token-request" ] || bad "모두 끔: 남아야 할 정책이 다름 — $vap"

must_fail "secretReads 이름 없음" 'donggeulOps: {enabled: true, secretReads: {portal: []}}'
must_fail "sync.apps 없음" 'donggeulOps: {enabled: true, sync: {enabled: true}}'
must_fail "sync.apps 빈 목록" 'donggeulOps: {enabled: true, sync: {enabled: true, apps: []}}'
must_fail "rotate.namespaces 없음" 'donggeulOps: {enabled: true, rotate: {enabled: true, trimJobs: [t]}}'
must_fail "rotate statefulsets 빈 목록" 'donggeulOps: {enabled: true, rotate: {enabled: true, trimJobs: [t], namespaces: {odin: {app: odin, statefulsets: []}}}}'
must_fail "rotate app 없음" 'donggeulOps: {enabled: true, rotate: {enabled: true, trimJobs: [t], namespaces: {odin: {statefulsets: [a]}}}}'
must_fail "loki.service 없음" 'donggeulOps: {enabled: true, loki: {enabled: true, namespace: monitoring}}'
must_fail "dbRelay.host 없음" 'donggeulOps: {enabled: true, dbRelay: {enabled: true, port: 5432, image: x}}'

exit $fail
