# 9c-ncp-main-b

NCP 메인넷 서버 B(`nc-main-b`, RKE2 한 노드)용 값입니다. 지금은 메인넷 RPC 입구와 노드 알림만 올립니다. 유저 접속은 아직 `nc-internal-1` 이 받습니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-b` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다. `bootstrap.yaml` 이 이 프로젝트를 쓰는데, 프로젝트를 만드는 것도 그 앱입니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-b/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-b/bootstrap.yaml` 뒤 **Application 들만 먼저** sync 합니다. cert-manager, external-secrets, traefik 의 CRD 가 생긴 다음 전체를 sync 합니다.
   `amazon-eks-pod-identity-webhook` 은 cert-manager 보다 먼저 시도해 실패로 남을 수 있습니다. 그 앱만 다시 sync 합니다.
4. AWS 역할이 생기기 전까지 아래 두 시크릿은 손으로 만듭니다. 없으면 traefik 은 자체 서명 인증서로 응답하고 Grafana 는 뜨지 않습니다.

| 시크릿 | 내용 |
|---|---|
| `traefik/certificate-secret` | `*.nine-chronicles.com` 인증서. `nc-internal-1` 의 것을 복사 |
| `monitoring/slack-node-alert` | 키 `webhook`. 메인넷 슬랙 웹훅 |

**복사한 인증서는 자동으로 갱신되지 않습니다.** 만료 전에 다시 복사하거나 아래 역할을 만들어야 합니다.

## AWS 역할

`terraform/environments/ncp-main-b` 에 있습니다. 적용 순서는 `main.tf` 머리말을 봅니다. 적용한 뒤 `values.yaml` 에 채울 값:

- `externalSecrets.serviceAccount.annotations`, `certManager.serviceAccount.annotations`: 역할 ARN
- `certManager.dnsNames`: `["*.nine-chronicles.com"]`
- `grafana.nodeAlerting.secret`: `region: us-east-2`, `key: 9c-main-v2/heimdall/slack`, `property: slack-webhook-url`

## 입구를 이 서버로 옮길 때

1. 위 AWS 역할 작업을 먼저 끝냅니다. 유저 접속을 받는 중에 발급자를 바꾸면 traefik 등이 API 서버에서 잠시 거부됩니다.
   끝내지 못했으면 인증서 만료일을 적어 두고, 나중에 점검 시간을 잡아 합니다.
2. 파드 상태와 인증서를 확인하고, Grafana 시험 알림이 슬랙에 오는지 봅니다. 이 서버가 통째로 죽으면 여기 Grafana 는 알리지 못합니다.
3. NCP ACG 에서 80·443·31238 을 엽니다.
4. DNS 를 바꾸지 않고 밖에서 시험합니다: `curl --resolve <이름>:443:<서버 IP> https://<이름>/graphql …`, gRPC 는 실제 메서드(`IBlockChainService/GetTip`)로 호출합니다.
5. DNS 를 바꿉니다(사람이 합니다). 되돌리기도 DNS 입니다. `nc-internal-1` 의 입구는 며칠 남겨 둡니다.
6. 공개 주소 감시(`9c-main` 의 `edge-probe`)는 주소가 그대로라 바꿀 것이 없습니다. 다만 `rpc-1` 이름 2개만 봅니다.

입구 설정은 `9c-ncp-internal/mainnet-edge/` 를 같이 씁니다. 그 폴더를 고치면 두 서버를 모두 sync 합니다.
