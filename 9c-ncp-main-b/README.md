# 9c-ncp-main-b

NCP 메인넷 서버 B(`nc-main-b`, RKE2 한 노드)용 값입니다. 메인넷 RPC 입구, 오딘·하임달 RPC 노드, 노드 알림을 올립니다. 유저 접속을 지금 어느 서버가 받는지는 `dig odin-rpc-1.nine-chronicles.com` 으로 확인합니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-b` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다. `bootstrap.yaml` 이 이 프로젝트를 쓰는데, 프로젝트를 만드는 것도 그 앱입니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-b/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-b/bootstrap.yaml` 뒤 **Application 들만 먼저** sync 합니다. cert-manager, external-secrets, traefik 의 CRD 가 생긴 다음 전체를 sync 합니다.
   `amazon-eks-pod-identity-webhook` 은 cert-manager 보다 먼저 시도해 실패로 남을 수 있습니다. 그 앱만 다시 sync 합니다.
4. 아래 "AWS 역할" 을 연결하면 인증서(`traefik/certificate-secret`)와 슬랙 웹훅(`monitoring/slack-node-alert`)이 자동으로 채워집니다. 둘이 없으면 traefik 은 자체 서명 인증서로 응답하고 Grafana 는 뜨지 않습니다.

`argocd-secretstore`, `monitoring-secretstore` 는 이 서버에서 쓰지 않습니다.

## AWS 역할

`terraform/environments/ncp-main-b` 에 있고, 적용 순서는 `main.tf` 머리말에 있습니다. cert-manager 역할은 `_acme-challenge.nine-chronicles.com` TXT 만, external-secrets 역할은 슬랙 시크릿 하나만 씁니다.

서버를 다시 만들면 서비스 계정 서명 키가 바뀝니다. `scripts/pt6-oidc-sync.sh` 로 공개키를 다시 올려야 합니다.

## 입구를 이 서버로 옮길 때

1. 위 AWS 역할 작업을 먼저 끝냅니다.
2. 파드 상태와 인증서를 확인하고, Grafana 시험 알림이 슬랙에 오는지 봅니다. 이 서버가 통째로 죽으면 여기 Grafana 는 알리지 못합니다.
3. NCP ACG 에서 80·443·31238 을 엽니다.
4. DNS 를 바꾸지 않고 밖에서 시험합니다: `curl --resolve <이름>:443:<서버 IP> https://<이름>/graphql …`, gRPC 는 실제 메서드(`IBlockChainService/GetTip`)로 호출합니다.
5. DNS 를 바꿉니다(사람이 합니다).
6. 공개 주소 감시(`9c-main` 의 `edge-probe`)는 주소가 그대로라 바꿀 것이 없습니다. 다만 `rpc-1` 이름 2개만 봅니다.

번호 없는 `odin-rpc`·`heimdall-rpc` 도 이 입구가 `rpc-1` 과 같은 노드로 보냅니다(HTTP·gRPC). DNS 는 사람이 이 서버로 옮깁니다.

`9c-ncp-internal/mainnet-edge/` 는 예전 되돌리기용 입구로, 대상이 전부 옛 클러스터 노드입니다. 옛 클러스터를 해지하면 쓸 수 없습니다 — DNS 를 그쪽으로 돌리지 않습니다.

## RPC 노드

`chain/{odin,heimdall}.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,<체인>}.yaml` 위에 `network/<체인>.yaml` 을 얹습니다.

- **릴리즈 때 메인넷 앱과 함께 이 클러스터의 같은 이름 앱도 sync 합니다.** 이미지 태그와 APV 를 `9c-main` 에서 읽으므로 고칠 파일은 없습니다.
- 피어 포트는 오딘 31234, 하임달 31235 입니다. NCP ACG 에서 메인넷 노드만 허용합니다.
- 옛 노드(`<체인>-node-1`)로의 예비·되돌리기는 옛 클러스터 해지에 앞서 없앴습니다. RPC 노드가 하나라 그 노드가 다시 뜨는 동안 HTTP 도 502 입니다.

## 입구 기록

`mainnet-edge/edge-logs.yaml` 이 입구 접속 기록과 노드의 트랜잭션 접수 요청을 서버 A 의 Loki 로 보냅니다(14일). 이 서버의 파드 로그는 1시간도 남지 않으므로 출처 추적은 Loki 에서 합니다.

- 접속 기록: `{job="mainnet-edge", kind="access"}`. 출처 IP 는 `xff=` 입니다. gRPC 접수는 `PutTransaction` 으로 찾습니다.
- 트랜잭션 접수: `{job="mainnet-edge", kind="stage", namespace="odin"}`. 출처 IP 가 없으니 같은 시각의 접속 기록과 맞춰 봅니다.
- 우리 서버(사무실·서버 A·C)의 성공한 GraphQL 요청은 양이 많아 빼고 보냅니다. 우리 서비스가 접수한 트랜잭션은 `kind="stage"` 에만 남습니다.
