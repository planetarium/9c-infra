set -e

find . -type d -name templates -not -path "./charts/all-in-one/*" -print | while read -r dir
do
    chart_dir=$(dirname "$dir")
    echo "Validating $chart_dir..."
    helm lint "$chart_dir"
    helm template "$chart_dir" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done

# Check multiplanetary networks manually
CLUSTERS=("9c-main" "9c-internal")
NETWORKS=("odin" "heimdall")
for cluster in "${CLUSTERS[@]}"; do
    for network in "${NETWORKS[@]}"; do
        helm template --values "$cluster/network/$network.yaml" \
            --values "$cluster/network/general.yaml" \
            "charts/all-in-one" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
    done
done

# charts/portal 은 오버레이로도 렌더한다.
#   위 루프는 **기본 values 로만** 돌기 때문에, 기본이 enabled: false 인 기능
#   (walletBalanceReport, withdrawalBacklogAlert 등)의 렌더 경로가 CI 에서 한 번도
#   실행되지 않는다. 그런 템플릿의 오류는 ArgoCD sync 시점에야 드러나고, 포탈 앱
#   sync 가 막히면 장애 중 이미지 롤백까지 같이 막힌다.
for cluster in "${CLUSTERS[@]}"; do
    echo "Validating charts/portal with $cluster overlay..."
    helm template --values "$cluster/portal/values.yaml" \
        "charts/portal" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done

# 9c-ncp-internal 은 9c-internal/network/general.yaml(이미지 태그) 위에 얹는 오버레이다(multiplanetary.yaml sharedValueFiles).
#   전환 전 기본값은 검증자·아레나·mimir·마켓·브릿지가 모두 꺼져 있어, 전환 뒤처럼 켠 상태로 렌더해 검사한다.
for network in "${NETWORKS[@]}"; do
    echo "Validating charts/all-in-one with 9c-ncp-internal/$network..."
    helm template "$network" --values "9c-internal/network/general.yaml" \
        --values "9c-ncp-internal/network/general.yaml" \
        --values "9c-ncp-internal/network/$network.yaml" \
        --set validator.count=1 \
        --set arenaService.enabled=true,arenaService.backoffice.enabled=true \
        --set mimir.enabled=true,marketService.enabled=true \
        --set bridgeService.enabled=true,bridgeService.db.enabled=true \
        "charts/all-in-one" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done
for cluster in 9c-ncp-internal 9c-ncp-main-a 9c-ncp-main-b; do
    echo "Validating common/bootstrap-v2 with $cluster..."
    helm template bootstrap --values "$cluster/values.yaml" \
        "common/bootstrap-v2" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done
echo "Validating charts/all-in-one with 9c-ncp-main-a/heimdall..."
helm template heimdall --values "9c-main/network/general.yaml" \
    --values "9c-main/network/heimdall.yaml" \
    --values "9c-ncp-main-a/network/heimdall.yaml" \
    "charts/all-in-one" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
for planet in odin heimdall; do
    echo "Validating charts/all-in-one with 9c-ncp-main-b/$planet..."
    helm template "$planet" --values "9c-main/network/general.yaml" \
        --values "9c-main/network/$planet.yaml" \
        --values "9c-ncp-main-b/network/$planet.yaml" \
        "charts/all-in-one" | ./kubeconform -strict -summary -skip "TCPRoute" -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done

echo "Checking donggeul-ops RBAC renders..."
bash .github/scripts/test-donggeul-rbac.sh
