# 9c-ncp-main-a

NCP 메인넷 서버 A(`nc-main-a`, RKE2 한 노드)용 값입니다. 하임달 체인을 올리는 서버입니다. 시드, RPC 노드, 검증자와 하임달 이름의 입구(`mainnet-edge`)를 올립니다. 유저 접속을 지금 어느 서버가 받는지는 `dig heimdall-rpc-1.nine-chronicles.com` 으로 확인합니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-a` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-a/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-a/bootstrap.yaml` 뒤 bootstrap 앱에서 `argocd`, `local-path-provisioner`, `heimdall` Application 만 지정해 sync 합니다.
4. 나머지(cert-manager, external-secrets, traefik, grafana, prometheus)는 AWS 역할을 만든 뒤 sync 합니다. 역할과 순서는 `9c-ncp-main-b/README.md` 의 "AWS 역할" 과 같습니다. 역할이 없으면 인증서와 슬랙 알림 주소를 받지 못합니다.

## 하임달 시드, RPC 노드, 검증자

`chain/heimdall.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,heimdall}.yaml` 위에 `network/heimdall.yaml` 을 얹습니다.

- **릴리즈 때 이 클러스터의 `heimdall` 앱도 sync 합니다.** 시드도 APV 를 `9c-main` 에서 읽습니다.
- 시드 키는 `heimdall/private-keys` 시크릿의 `seed-private-key-1` 입니다. 사람이 넣고, 차트는 이 시크릿을 그리지 않습니다.
- NCP ACG 에서 31234·31235·31237 을 전체 공개합니다. 31237 을 닫으면 하임달 노드와 검증자가 새로 뜰 때 `wait` 에서 멈춥니다.
- 피어 포트는 검증자 31240, RPC 31241 입니다. ACG 에서 다른 메인넷 노드, 스냅샷 노드, 이 서버 자신의 공인 주소만 허용합니다(검증자와 RPC 가 공개 이름으로 서로 붙습니다). 검증자의 합의 포트 6000 은 이 서버 자신의 공인 주소만 허용합니다(시드가 공개 이름으로 검증자를 찾습니다).
- **검증자는 메인넷 전체에서 이 클러스터에만 있어야 합니다.** 같은 키로 둘이 뜨면 체인이 갈라집니다. 검증자 데이터는 `/mnt/chain/heimdall-validator` 볼륨에 있습니다.
- 검증자 키는 `heimdall/private-keys` 의 `validator-private-key-5` 입니다. 사람이 넣습니다.
- RPC 데이터는 `/mnt/chain/heimdall` 볼륨에 있습니다(`chain/volumes.yaml`). 앱을 sync 하기 전에 볼륨이 마운트돼 있고 같은 볼륨을 쓰는 다른 파드가 없어야 합니다. `chain/` 의 볼륨과 우선순위 클래스는 bootstrap 앱 소속이라 먼저 sync 합니다.

## 하임달 이름의 입구

`mainnet-edge/` 는 `9c-ncp-main-b/mainnet-edge` 에서 하임달만 남긴 것입니다. 여는 순서도 `9c-ncp-main-b/README.md` 의 "입구를 이 서버로 옮길 때" 와 같습니다. DNS 를 바꾸기 전에 `curl --resolve` 로 https 인증서가 맞는지 꼭 확인합니다. `traefik/certificate-secret` 이 없으면 자체 서명 인증서로 응답합니다.
