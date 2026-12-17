# 9c-ncp-main-b

NCP 메인넷 서버 B(`nc-main-b`, RKE2 한 노드)용 값입니다. 메인넷 RPC 입구, 오딘 시드·RPC 노드·검증자, 노드 알림을 올립니다. 하임달은 서버 A(`9c-ncp-main-a`)로 옮겼습니다. 유저 접속을 지금 어느 서버가 받는지는 `dig odin-rpc-1.nine-chronicles.com` 으로 확인합니다.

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
5. DNS 를 바꿉니다(사람이 합니다). 되돌리기도 DNS 입니다. `nc-internal-1` 의 입구는 며칠 남겨 둡니다.
6. 공개 주소 감시(`9c-main` 의 `edge-probe`)는 주소가 그대로라 바꿀 것이 없습니다. 다만 `rpc-1` 이름 2개만 봅니다.

`9c-ncp-internal/mainnet-edge/` 는 `nc-internal-1` 에 남겨 둔 되돌리기용 입구입니다. 이쪽은 둘 다 옛 노드로 보냅니다.

## 오딘 시드, RPC 노드, 검증자

`chain/{odin,heimdall}.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,<체인>}.yaml` 위에 `network/<체인>.yaml` 을 얹습니다.

- **릴리즈 때 메인넷 앱과 함께 이 클러스터의 같은 이름 앱도 sync 합니다.** 이미지 태그와 APV 를 `9c-main` 에서 읽으므로 고칠 파일은 없습니다.
- 시드는 31234·31235·31237 을 전체 공개합니다. 31237 을 닫으면 오딘 노드와 검증자가 새로 뜰 때 `wait` 에서 멈춥니다.
- 피어 포트는 검증자 31240, RPC 31241 입니다. ACG 에서 다른 메인넷 노드, 스냅샷 노드, 이 서버 자신의 공인 주소만 허용합니다(검증자와 RPC 가 공개 이름으로 서로 붙습니다). 검증자의 합의 포트 6000 은 이 서버 자신의 공인 주소만 허용합니다.
- **검증자는 메인넷 전체에서 이 클러스터에만 있어야 합니다.** 같은 키로 둘이 뜨면 체인이 갈라집니다. 검증자 데이터는 `/mnt/chain/odin-validator` 볼륨에 있습니다. `chain/` 의 볼륨과 우선순위 클래스는 bootstrap 앱 소속이라 odin 앱보다 먼저 sync 합니다.
- 시드 키(`seed-private-key-1`)와 검증자 키(`validator-private-key-5`)는 `odin/private-keys` 시크릿에 사람이 넣습니다. 차트는 이 시크릿을 그리지 않습니다.
- 되돌리기: `mainnet-edge/nginx.conf.yaml` 의 대상을 `odin-node-1.nine-chronicles.com` 으로 바꾸고 `config-rev` 를 올려 sync 합니다.
- 하임달 이름으로 이 서버에 온 요청은 서버 A 의 입구로 넘깁니다. 옛 DNS 를 들고 온 요청을 위한 것이라 며칠 뒤 지웁니다.
