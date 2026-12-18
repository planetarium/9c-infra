# 9c-ncp-main-a

NCP 메인넷 서버 A(`nc-main-a`, RKE2 한 노드)용 값입니다. 하임달 체인을 올리는 서버이고, 지금은 시드만 돕니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-a` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-a/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-a/bootstrap.yaml` 뒤 bootstrap 앱에서 `argocd`, `local-path-provisioner`, `heimdall` Application 만 지정해 sync 합니다.
4. 나머지(cert-manager, external-secrets, traefik, grafana, prometheus, loki, fluent-bit)는 AWS 역할을 만든 뒤 sync 합니다. 역할과 순서는 `9c-ncp-main-b/README.md` 의 "AWS 역할" 과 같습니다. 역할이 없으면 인증서와 슬랙 알림 주소를 받지 못합니다.
   - 알림은 슬랙 두 곳입니다. 노드·파드 일반(`common/bootstrap-v2/files/node-alerts.yaml`)은 하임달 메인넷 웹훅, rb·redis-durable(`common/bootstrap-v2/files/rb-alerts.yaml`·`redis-durable-alerts.yaml`, 라벨 `team=rb`)은 옛 클러스터와 같은 `ragnarok-infra-alert-slack` 입니다. 앞의 것은 `ExternalSecret/slack-node-alert`, 뒤의 것은 `ExternalSecret/slack-rb`(SecretStore `monitoring-secretstore`)가 가져오고, 없으면 Grafana 파드가 뜨지 않습니다.
   - 로그는 이 서버의 Loki(`monitoring/loki-gateway`, 14일)로 갑니다. 라벨은 옛 클러스터와 같습니다(`{job="ragnarok-breaker"}`, `{job="shared-services"}`). 화면은 밖에 열지 않아 `kubectl port-forward` 로 봅니다.

## 하임달 시드

`chain/heimdall.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,heimdall}.yaml` 위에 `network/heimdall.yaml` 을 얹습니다.

- **릴리즈 때 이 클러스터의 `heimdall` 앱도 sync 합니다.** 시드도 APV 를 `9c-main` 에서 읽습니다.
- 시드 키는 `heimdall/private-keys` 시크릿의 `seed-private-key-1` 입니다. 사람이 넣고, 차트는 이 시크릿을 그리지 않습니다.
- NCP ACG 에서 31234·31235·31237 을 전체 공개합니다. 31237 을 닫으면 하임달 노드와 검증자가 새로 뜰 때 `wait` 에서 멈춥니다.
