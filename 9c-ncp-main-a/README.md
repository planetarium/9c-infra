# 9c-ncp-main-a

NCP 메인넷 서버 A(`nc-main-a`, RKE2 한 노드)용 값입니다. 하임달 체인을 올리는 서버입니다. 시드와 RPC 노드, 하임달 이름의 입구(`mainnet-edge`)를 올립니다. 유저 접속을 지금 어느 서버가 받는지는 `dig heimdall-rpc-1.nine-chronicles.com` 으로 확인합니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-a` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-a/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-a/bootstrap.yaml` 뒤 bootstrap 앱에서 `argocd`, `local-path-provisioner`, `heimdall` Application 만 지정해 sync 합니다.
4. 나머지(cert-manager, external-secrets, traefik, grafana, prometheus, loki, fluent-bit)는 AWS 역할을 만든 뒤 sync 합니다. 역할과 순서는 `9c-ncp-main-b/README.md` 의 "AWS 역할" 과 같습니다. 역할이 없으면 인증서와 슬랙 알림 주소를 받지 못합니다.
   - 알림은 슬랙 두 곳입니다. 노드·파드 일반(`common/bootstrap-v2/files/node-alerts.yaml`)은 하임달 메인넷 웹훅, rb·redis-durable(`common/bootstrap-v2/files/rb-alerts.yaml`·`redis-durable-alerts.yaml`, 라벨 `team=rb`)은 옛 클러스터와 같은 `ragnarok-infra-alert-slack` 입니다. 앞의 것은 `ExternalSecret/slack-node-alert`, 뒤의 것은 `ExternalSecret/slack-rb`(SecretStore `monitoring-secretstore`)가 가져오고, 없으면 Grafana 파드가 뜨지 않습니다.
   - 로그는 이 서버의 Loki(`monitoring/loki-gateway`, 14일)로 갑니다. 라벨은 옛 클러스터와 같습니다(`{job="ragnarok-breaker"}`, `{job="shared-services"}`). 화면은 밖에 열지 않아 `kubectl port-forward` 로 봅니다.

## ArgoCD 화면

`https://argocd.planetarium.network` 로만, 허용한 출발지에서만 엽니다(`common/bootstrap-v2/templates/argocd-ingressroute.yaml`). 로그인은 GitHub 이고 `values.yaml` 의 `argocd.githubLogin.teams` 팀만 됩니다. 로컬 admin 로그인, 익명 접근, 상태 배지는 꺼 두었습니다.

sync 전에 사람이 만들 것 두 가지입니다. 저장소에 적지 않습니다.

- 시크릿 `argocd/github-ssh-client`: 키 `dex.github.clientId`·`dex.github.clientSecret`, 라벨 `app.kubernetes.io/part-of=argocd`. GitHub OAuth 앱의 콜백 주소는 `https://argocd.planetarium.network/api/dex/callback` 입니다.
- Middleware `argocd/argocd-allow-sources`: 허용할 출발지 주소. 없으면 화면은 404 로 답합니다.

```yaml
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: argocd-allow-sources
  namespace: argocd
spec:
  ipAllowList:
    sourceRange: ["<허용할 공인 주소>/32"]
```

`ipStrategy` 는 넣지 않습니다. 앞단 LB 가 없어 traefik 이 보는 연결 주소가 실제 출발지이고, `X-Forwarded-For` 는 속일 수 있습니다.

인증서 `argocd/argocd-server-public` 은 `9c-ncp-main-a-cert-manager` 역할이 `_acme-challenge.argocd.planetarium.network` TXT 를 쓸 수 있어야 발급됩니다.

허용한 출발지 밖에서는 내 kubeconfig 로 화면을 로컬에 띄웁니다(`argocd` CLI 2.13, 이 클러스터 API 에 닿아야 합니다). `port-forward svc/argocd-server` 만으로는 로그인할 수 없습니다. GitHub 로그인이 공개 주소를 거치기 때문입니다.

```sh
argocd admin dashboard --kubeconfig <이 클러스터 kubeconfig> -n argocd   # http://localhost:8080, Ctrl-C 로 끔
```

## 하임달 시드와 RPC 노드

`chain/heimdall.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,heimdall}.yaml` 위에 `network/heimdall.yaml` 을 얹습니다.

- **릴리즈 때 이 클러스터의 `heimdall` 앱도 sync 합니다.** 시드도 APV 를 `9c-main` 에서 읽습니다.
- 시드 키는 `heimdall/private-keys` 시크릿의 `seed-private-key-1` 입니다. 사람이 넣고, 차트는 이 시크릿을 그리지 않습니다.
- NCP ACG 에서 31234·31235·31237 을 전체 공개합니다. 31237 을 닫으면 하임달 노드와 검증자가 새로 뜰 때 `wait` 에서 멈춥니다.
- 피어 포트는 RPC 31241 입니다. 검증자는 31240 을 쓸 자리로 비워 둡니다. ACG 에서 다른 메인넷 노드만 허용합니다.
- RPC 데이터는 `/mnt/chain/heimdall` 볼륨에 있습니다(`chain/volumes.yaml`). 앱을 sync 하기 전에 볼륨이 마운트돼 있고 같은 볼륨을 쓰는 다른 파드가 없어야 합니다. `chain/` 의 볼륨은 bootstrap 앱 소속이라 먼저 sync 합니다.

## 하임달 이름의 입구

`mainnet-edge/` 는 `9c-ncp-main-b/mainnet-edge` 에서 하임달만 남긴 것입니다. 여는 순서도 `9c-ncp-main-b/README.md` 의 "입구를 이 서버로 옮길 때" 와 같습니다. DNS 를 바꾸기 전에 `curl --resolve` 로 https 인증서가 맞는지 꼭 확인합니다. `traefik/certificate-secret` 이 없으면 자체 서명 인증서로 응답합니다.

## 감시·Pushgateway 입구

`values.yaml` 의 `edgeProbe` 가 서버 B 의 메인넷 RPC 입구를 공개 주소(`odin-rpc-1`·`heimdall-rpc-1`)로 30초마다 조회합니다. 알림 규칙은 `common/bootstrap-v2/files/edge-probe-alerts.yaml` 이고 노드 알림과 같은 슬랙으로 갑니다. 옛 클러스터(`9c-main/values.yaml`)의 같은 감시를 옮겨 온 것입니다.

`pushgatewayIngress` 가 `https://pushgateway.9c.gg` 를 Basic 인증 뒤로 엽니다(동글이 옵스 heartbeat). 인증 시크릿은 저장소에 없습니다. sync 전에 옛 클러스터의 것을 이름 그대로 옮깁니다(값을 화면에 내지 않습니다).

```sh
kubectl --context <옛 클러스터> -n monitoring get secret pushgateway-basic-auth -o json \
  | jq '{apiVersion, kind, type, data, metadata: {name: .metadata.name, namespace: .metadata.namespace}}' \
  | kubectl --context <이 클러스터> create -f -
```

동글이 알림 규칙(heartbeat·결과 중계)은 `common/bootstrap-v2/files/donggeul-alerts.yaml` 에 있고 `grafana.nodeAlerting.donggeul` 로 켭니다. 동글이가 쉬는 동안은 꺼 둡니다. 켜기 전에 Prometheus 에 `donggeul_ops_heartbeat_timestamp_seconds` 가 들어오는지 확인합니다. 지표가 없으면 바로 울립니다.

시크릿이 없으면 traefik 이 이 라우터를 올리지 않아 이 이름만 404 로 답합니다(인증 없이 열리지는 않습니다). DNS `pushgateway.9c.gg` 는 sync 와 인증 확인(`curl --resolve`) 뒤 사람이 이 서버로 옮깁니다.

## 관리 화면 주소

- Grafana 는 `https://grafana.9c.gg` 하나로 엽니다. 옛 주소 `monitoring.planetarium.network` 는 같은 경로로 넘깁니다(302, `common/bootstrap-v2/templates/grafana-old-hosts.yaml`).
- 옛 주소의 HTTPS 에는 인증서 `monitoring/grafana-old-hosts` 가 필요합니다. `9c-ncp-main-a-cert-manager` 역할이 `planetarium.network` 존에서 `_acme-challenge.monitoring.planetarium.network` TXT 를 쓸 수 있어야 발급됩니다. 역할을 먼저 넓히고, 인증서가 `Ready` 인 것을 본 뒤 DNS 를 옮깁니다.
- ArgoCD 화면은 밖에 열지 않습니다(`argocd.ingress.enabled: false`). `kubectl --context <이 클러스터> -n argocd port-forward svc/argocd-server 8080:80` 으로 봅니다.

## 동글이 옵스

`values.yaml` 의 `donggeulOps` 가 동글이 옵스의 권한을 만듭니다. 2단계 값입니다 — 조회(secret 제외)·Loki 조회에 더해 서비스 네임스페이스의 재시작·scale, rb 게이트웨이 조회, 정한 앱의 리소스 지정 sync 가 있습니다. secret 읽기는 없습니다. 1단계로 되돌릴 때는 목록을 비우고 `rbGateway`·`sync` 를 끕니다.

- 머지 뒤 `bootstrap-ncp-main-a` 앱에서 `donggeul-ops` 네임스페이스 것과 이름에 `donggeul` 이 들어간 RBAC·정책만 지정해 sync 합니다. 다른 어긋난 리소스는 건드리지 않습니다.
- 토큰은 9c-ops `enable-ops.sh --only main-a` 가 동글이 컨테이너에 넣습니다. 동글이(pt4)가 이 서버의 6443 에 닿아야 합니다(NCP ACG).

## 서비스

메인넷 서비스를 옮겨 올 자리입니다. 앱 이름과 네임스페이스는 옛 클러스터와 같고, 이미지 태그와 설정은 `9c-main/<앱>/values.yaml` 을 그대로 읽습니다. 이 폴더에는 노드 고정, 자원, AWS 역할, 볼륨의 차이만 있습니다.

- 서비스 앱은 bootstrap 에 들어 있지 않고 자동 sync 도 없습니다. 이 클러스터에만 `kubectl apply -f 9c-ncp-main-a/<폴더>/application.yaml` 합니다.
- 앱마다 자기 `values.yaml`(`odin` 은 `network/odin.yaml`, 하임달 서비스는 `network/heimdall-services.yaml`)의 `standby` 로 켜고 끕니다. 매니페스트인 `shared-services` 는 `replicas`, `batch-jobs` 는 `suspend` 입니다. **같은 서비스를 옛 클러스터와 동시에 켜지 않습니다.**
- 예외: rb 두 앱(`ragnarok-breaker-prod-web2`·`ragnarok-breaker-prod-crazygames`)은 2026-12-18 에 먼저 옮겨 켜져 있고, `shared-services` 의 `redis-durable`(서비스 공용 디스크 Redis)과 그 백업도 켜져 있습니다. 서비스 이전 브랜치는 이것들을 끄지 않습니다.
- 오딘은 체인 노드가 서버 B 에 있어 서비스만 있습니다.
- 하임달 서비스는 체인 노드와 같은 `heimdall` 앱에 있고 값은 `network/heimdall-services.yaml` 입니다. 그 파일의 `standby` 는 시드·RPC·검증자에 영향이 없습니다.
- `heimdall` 앱을 sync 하기 전에 `chain-node` PriorityClass 와 traefik·external-secrets 의 CRD 가 있어야 합니다. 클래스가 없으면 시드가 다시 뜨지 못합니다.
- `cluster/coredns.yaml` 에 있는 공개 이름은 이 클러스터의 파드에게 늘 이 서버입니다.
- 인증서는 두 장입니다. 하임달 RPC 입구용(`certManager.dnsNames`)과 서비스용(`certManager.extraCertificates`)을 따로 받습니다.
