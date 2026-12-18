# 9c-ncp-main-a

NCP 메인넷 서버 A(`nc-main-a`, RKE2 한 노드)용 값입니다. 하임달 체인을 올리는 서버입니다. 시드와 RPC 노드, 하임달 이름의 입구(`mainnet-edge`)를 올립니다. 유저 접속을 지금 어느 서버가 받는지는 `dig heimdall-rpc-1.nine-chronicles.com` 으로 확인합니다.

모든 명령에 `--context <이 클러스터>` 를 적고, 먼저 `get nodes` 에 `nc-main-a` 만 나오는지 확인합니다.

## 설치

1. ArgoCD 를 설치합니다. 릴리스 이름과 네임스페이스는 `argocd`, 차트 판과 값은 `common/bootstrap-v2/templates/argocd.yaml` 과 같게 합니다.
2. AppProject `infra` 를 먼저 적용합니다.
   `helm template x common/bootstrap-v2 -f 9c-ncp-main-a/values.yaml -s templates/argocd-appproject-infra.yaml | kubectl apply -f -`
3. `kubectl apply -f 9c-ncp-main-a/bootstrap.yaml` 뒤 bootstrap 앱에서 `argocd`, `local-path-provisioner`, `heimdall` Application 만 지정해 sync 합니다.
4. 나머지(cert-manager, external-secrets, traefik, grafana, prometheus)는 AWS 역할을 만든 뒤 sync 합니다. 역할과 순서는 `9c-ncp-main-b/README.md` 의 "AWS 역할" 과 같습니다. 역할이 없으면 인증서와 슬랙 알림 주소를 받지 못합니다.

## 하임달 시드와 RPC 노드

`chain/heimdall.yaml` 앱이 메인넷과 같은 차트를 씁니다. 값은 `9c-main/network/{general,heimdall}.yaml` 위에 `network/heimdall.yaml` 을 얹습니다.

- **릴리즈 때 이 클러스터의 `heimdall` 앱도 sync 합니다.** 시드도 APV 를 `9c-main` 에서 읽습니다.
- 시드 키는 `heimdall/private-keys` 시크릿의 `seed-private-key-1` 입니다. 사람이 넣고, 차트는 이 시크릿을 그리지 않습니다.
- NCP ACG 에서 31234·31235·31237 을 전체 공개합니다. 31237 을 닫으면 하임달 노드와 검증자가 새로 뜰 때 `wait` 에서 멈춥니다.
- 피어 포트는 RPC 31241 입니다. 검증자는 31240 을 쓸 자리로 비워 둡니다. ACG 에서 다른 메인넷 노드만 허용합니다.
- RPC 데이터는 `/mnt/chain/heimdall` 볼륨에 있습니다(`chain/volumes.yaml`). 앱을 sync 하기 전에 볼륨이 마운트돼 있고 같은 볼륨을 쓰는 다른 파드가 없어야 합니다. `chain/` 의 볼륨은 bootstrap 앱 소속이라 먼저 sync 합니다.

## 하임달 이름의 입구

`mainnet-edge/` 는 `9c-ncp-main-b/mainnet-edge` 에서 하임달만 남긴 것입니다. 여는 순서도 `9c-ncp-main-b/README.md` 의 "입구를 이 서버로 옮길 때" 와 같습니다. DNS 를 바꾸기 전에 `curl --resolve` 로 https 인증서가 맞는지 꼭 확인합니다. `traefik/certificate-secret` 이 없으면 자체 서명 인증서로 응답합니다.
