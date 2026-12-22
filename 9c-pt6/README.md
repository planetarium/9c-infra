# 9c-pt6

사내 단일 노드 클러스터(RKE2)의 값입니다. 메인넷 오딘·하임달 스냅샷 잡과 동글이 옵스의 읽기 권한만 돕니다.

pt6 는 자기 안의 ArgoCD(`argocd/`)로 관리합니다. 이 ArgoCD 는 GitHub 에서 저장소를 읽기만 합니다. 다른 클러스터가 pt6 에 접속하지 않고, 밖에서 들어오는 길도 없습니다.

## 설치와 판올림

pt6 를 가리키는 kubectl·helm 으로 실행합니다. 먼저 `kubectl get nodes` 에 `pt6` 만 나오는지 확인합니다.

```sh
helm upgrade --install argocd argo-cd --repo https://argoproj.github.io/argo-helm --version 7.7.16 \
  -n argocd --create-namespace -f 9c-pt6/argocd/values.yaml
kubectl apply -f 9c-pt6/argocd/apps.yaml
```

`apps.yaml` 은 앱을 등록만 합니다. 자동 sync 가 없어 이 단계에서는 아무 자원도 바뀌지 않습니다.

## sync

1. 앱의 차이를 화면에서 봅니다. 화면은 port-forward 로만 엽니다: `kubectl -n argocd port-forward svc/argocd-server 8080:80`
2. 차이가 예상과 같으면 앱 하나씩 sync 합니다. **prune 은 쓰지 않습니다.**

```sh
kubectl -n argocd patch applications.argoproj.io <앱> --type merge \
  -p '{"operation":{"initiatedBy":{"username":"<이름>"},"sync":{"revision":"main","prune":false}}}'
```

- 이미지 태그와 APV 는 `9c-main/network/` 에서 읽습니다. 메인넷 릴리즈 때 `pt6-odin`·`pt6-heimdall` 도 sync 합니다.
- 스냅샷 잡이 도는 중에 sync 해도 이미 뜬 잡은 바뀌지 않습니다. 바뀐 내용은 다음 회차부터 적용됩니다.
- 같은 자원을 `kubectl apply` 로 따로 고치지 않습니다. 추적 라벨이 빠져 앱이 어긋난 것으로 보입니다.

## 시크릿

스냅샷 잡이 읽는 `aws-keys`·`slack` 시크릿은 사람이 클러스터에 직접 만듭니다. 차트는 그리지 않고(`externalSecret.manual: true`), ArgoCD 프로젝트도 Secret·ExternalSecret·SecretStore 를 허용하지 않습니다.
