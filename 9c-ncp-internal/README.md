# 9c-ncp-internal

NCP 단일 서버 `nc-internal-1`(RKE2 한 노드)용 인터널 값입니다. 옛 인터널(`9c-internal`)과 같은 DB 계정·서명 키를 읽으므로, **두 클러스터에서 같은 것을 동시에 켜지 않습니다.** 2026-12-16 전환으로 브릿지를 뺀 모든 스위치를 켰습니다. 되돌리려면 아래 값을 먼저 끄고 sync 한 뒤 옛 쪽을 올립니다.

> 앱 이름(`odin`, `heimdall`, `portal` …)이 옛 인터널·메인넷과 똑같습니다. 모든 명령에 `--context <새 컨텍스트>` 를 적고, 먼저 `kubectl --context <새 컨텍스트> get nodes` 에 `nc-internal-1` 만 나오는지 확인합니다.

비밀값은 AWS Secrets Manager 에서 읽지 않습니다. 같은 이름의 Secret 을 사람이 클러스터에 직접 만들고 고칩니다.

## 전환 때 켤 값

옛 클러스터에서 같은 것이 내려간 것을 확인한 뒤에만 켭니다.

| 파일 | 값 | 지금 → 전환 |
|---|---|---|
| `network/odin.yaml`, `network/heimdall.yaml` | `validator.count` | 0 → 1 |
| 〃 | `arenaService.enabled` | false → true |
| 〃 | `arenaService.backoffice.enabled` | false → true |
| 〃 | `mimir.enabled`(gql·diff·block 워커 전부) | false → true |
| 〃 | `marketService.enabled` | false → true |
| `common-dbs/psql-guard.yaml` | `spec.suspend` | true → false. DB 덤프를 복원하고 `dbguard` 로그인을 확인한 뒤 |
| `network/heimdall.yaml` | `bridgeService.enabled`, `bridgeService.db.enabled` | false → true. 먼저 IAM 역할을 만들어 `serviceAccount.roleArn` 에 적는다 |

서비스 앱(`external-services`, `portal`, `petpop`, `maple-go`, `ragnarok-breaker-staging-web2`)은 끄는 값 대신 **전환 전에 sync 하지 않는 것**이 안전장치입니다(자동 sync 없음). 전환 전에 기동만 보려면 먼저 끌 값:

| 앱 | 끌 값 |
|---|---|
| external-services | `iap.worker.enabled`, `seasonpass.worker.enabled`, `seasonpass.tracker.enabled`, `seasonpass.api.checkNonceProbe.enabled` |
| petpop | `workers.{rankingWorker,blockResetWorker,walletMonitorWorker,seasonAutomation}.enabled` |
| ragnarok-breaker-staging-web2 | 워커별 `enabled` |
| maple-go | `rosterSync.enabled` |
| portal | **끄는 값이 없습니다.** 출금 처리·출금 상태·포인트샵 지급 확인 크론이 같이 뜨므로 전환 전에는 sync 하지 않습니다 |

## 하임달 RPC 노드만 먼저 띄울 때

지금 기본값으로 `heimdall` 을 sync 하면 시드와 `remote-headless-1` 만 뜹니다. RPC 노드는 기동 전에 `global.validatorPath` 의 `/ui/playground` 응답을 기다리므로, 검증자가 0 인 동안은 다음을 임시로 바꿉니다.

- `global.validatorPath`: `heimdall-internal-rpc.nine-chronicles.com`(옛 인터널)
- `global.peerStrings`: 옛 하임달 검증자를 추가. 추가하지 않으면 복사해 온 높이에서 멈춰 있습니다

검증자를 켤 때 둘 다 되돌립니다.

## 체인 볼륨

| PV | 호스트 경로(블록 볼륨은 한 단계 위에 마운트) | 안의 배치 |
|---|---|---|
| `odin-validator-5` | `/mnt/chain/odin-validator/store` | `validator/` |
| `heimdall-validator-5` | `/mnt/chain/heimdall-validator/store` | `validator/` |
| `heimdall-remote-headless-1` | `/mnt/chain/heimdall-rpc/store` | `headless/` |

`store/` 는 볼륨을 마운트한 뒤 그 안에 만듭니다. 마운트가 빠지면 `path ... does not exist` 로 파드가 멈춥니다.

PVC 를 지웠다 다시 만들면 PV 가 `Released` 로 남아 새 PVC 가 `Pending` 이 됩니다. 옛 PVC 의 흔적만 비우면 다시 묶입니다(데이터는 그대로).

```bash
kubectl --context <새 컨텍스트> patch pv <PV 이름> --type json \
  -p '[{"op":"remove","path":"/spec/claimRef/uid"},{"op":"remove","path":"/spec/claimRef/resourceVersion"}]'
```

## Postgres 첫 기동과 복원

빈 볼륨이면 `initdb` 초기화 컨테이너가 DB 를 만듭니다. 로컬 접속도 비밀번호가 필요하고, `root` 는 파드 안에서만 로그인할 수 있습니다. `root` DB 는 만들지 않으므로 `-d postgres` 로 붙습니다.

**덤프를 `kubectl exec -i … psql < dump.sql` 로 흘려 넣지 않습니다.** 약 3GB 덤프에서 끝부분(데이터베이스 하나 전체)이 사라졌는데도 종료 코드는 0 이었습니다(2026-12-16). 파일로 옮겨 파드 안에서 복원합니다. 쓰는 앱을 먼저 내린 뒤 진행합니다.

1. 옛 파드 안에서 파일로 덤프하고, 끝 표시와 해시를 확인합니다. `database cluster dump complete` 가 나오지 않으면 잘린 덤프입니다.

   ```bash
   kubectl --context <옛 컨텍스트> -n common-dbs exec psql-0 -- sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" pg_dumpall -U root -f /tmp/all.sql && tail -n 5 /tmp/all.sql | grep "database cluster dump complete" && sha256sum /tmp/all.sql'
   ```

2. 파일을 새 노드의 psql 볼륨 경로에 `all.sql` 로 둡니다. `pgdata/` 안이 아니라 그 옆입니다. `kubectl cp` 도 exec 와 같은 통로라 잘릴 수 있으니 옮긴 뒤 3번의 해시로 확인합니다.

   ```bash
   # 노드 위의 볼륨 경로
   kubectl --context <새 컨텍스트> get pv "$(kubectl --context <새 컨텍스트> -n common-dbs get pvc psql-data-psql-0 -o jsonpath='{.spec.volumeName}')" \
     -o jsonpath='{.spec.hostPath.path}{.spec.local.path}{"\n"}'
   # 노드에서: 파드(uid 999)만 읽게 한다
   sudo chown 999:999 <볼륨 경로>/all.sql && sudo chmod 600 <볼륨 경로>/all.sql
   ```

3. 새 파드 안에서 해시가 1번과 같은지 보고 복원합니다. 접속이 끊겨도 계속 돌도록 뒤로 보냅니다.

   ```bash
   kubectl --context <새 컨텍스트> -n common-dbs exec psql-0 -c psql -- sha256sum /var/lib/postgresql/data/all.sql
   kubectl --context <새 컨텍스트> -n common-dbs exec psql-0 -c psql -- sh -c \
     'nohup sh -c "PGPASSWORD=\"\$POSTGRES_PASSWORD\" psql -X -U root -d postgres -f /var/lib/postgresql/data/all.sql; echo exit=\$?" > /tmp/restore.log 2>&1 &'
   # 끝나면 마지막 줄이 exit=0. 오류는 role "root" already exists 하나만 정상이다
   kubectl --context <새 컨텍스트> -n common-dbs exec psql-0 -c psql -- sh -c 'tail -n 1 /tmp/restore.log; grep -nE "ERROR|FATAL" /tmp/restore.log'
   ```

4. 모든 DB 의 테이블별 행 수를 양쪽에서 뽑아 비교합니다. 차이가 없어야 합니다.

   ```bash
   cat > counts.sh <<'EOF'
   export PGUSER=root PGPASSWORD="$POSTGRES_PASSWORD"
   for db in $(psql -d postgres -Atc "select datname from pg_database where datallowconn and not datistemplate order by 1"); do
     psql -d "$db" -At -F ' ' -c "select current_database(), schemaname||'.'||relname, (xpath('/row/c/text()', query_to_xml(format('select count(*) c from %I.%I', schemaname, relname), false, true, '')))[1] from pg_stat_user_tables order by 2"
   done
   EOF
   kubectl --context <옛 컨텍스트> -n common-dbs exec -i psql-0 -- sh -s < counts.sh > old.txt
   kubectl --context <새 컨텍스트> -n common-dbs exec -i psql-0 -c psql -- sh -s < counts.sh > new.txt
   wc -l old.txt new.txt && diff old.txt new.txt
   ```

5. `pg_hba.conf` 를 다시 넣습니다. **이 파일은 PGDATA 안에 있고 `pg_dumpall` 에 들어가지 않습니다.** `initdb` 가 만든 기본값에는 `root` 차단만 있고 `donggeul`(덤프로 들어오는 슈퍼유저) 차단이 없습니다. 먼저 맞는 줄이 이기므로 `host all all all …` 보다 **위에** 둡니다. 옛 클러스터 파일에 다른 규칙이 있으면 같이 옮깁니다.

   ```
   local all all scram-sha-256
   host all "root" all reject
   host all donggeul all reject
   host all all all scram-sha-256
   ```

   `select pg_reload_conf()` 로 적용하고, `select line_number, user_name, auth_method, error from pg_hba_file_rules` 에 `error` 가 비어 있는지 확인합니다.

6. 양쪽의 덤프 파일(`all.sql`)과 작업 중 복사본을 지웁니다. 계정 비밀번호 해시가 들어 있습니다. 그다음 `psql-guard` 를 켭니다.

## DB 접속 주소

- 클러스터 안: `psql-service.common-dbs.svc.cluster.local`, `mongodb-service.common-dbs.svc.cluster.local`. 쓰는 네임스페이스는 `common-dbs/network-policy.yaml` 에 있어야 합니다. 포탈 DB(`portal-internal`)도 2026-12-16 부터 여기 있습니다.
- 클러스터 밖: `psql-internal.9c.gg`, `mongodb-internal.9c.gg`(허용 IP + TLS, 읽기 전용 계정). 서비스는 쓰지 않습니다.
- 인터널 공개 이름(`*-internal-rpc`, `*-internal-mimir` 등)을 클러스터 안에서 부르면 CoreDNS 가 traefik 서비스로 바로 보냅니다(`cluster-dns/coredns.yaml`). 새 공개 이름을 안에서 부르게 되면 정규식에 추가합니다.

## Mongo 색인

9cscan 이 쓰는 목록 조회는 아래 색인이 없으면 전체를 훑어 10초를 넘깁니다. 차트나 mimir 가 만들지 않으므로 Mongo 를 다시 만들거나 복원하면 `odin`, `heimdall` DB 에 직접 만듭니다.

```js
db.block.createIndex({"Object.Index": -1}, {background: true})
db.transaction.createIndex({"BlockIndex": -1}, {background: true})
```

## 노드 설정에서 놓치기 쉬운 것

실제 서버에서 확인한 내용입니다.

- **`/etc/hosts`**: NCP 우분투 이미지에는 `localhost` 줄이 없습니다. RKE2 를 설치하기 전에 루프백 주소의 `localhost` 줄을 넣습니다.
- **RKE2 `resolv-conf: /run/systemd/resolve/resolv.conf`**: 우분투의 `/etc/resolv.conf` 는 systemd-resolved 의 로컬 주소를 가리켜, 그대로 두면 파드가 그 주소를 DNS 로 쓰게 됩니다.
- **RKE2 `control-plane-resource-requests`**: 기본 요청이 4 vCPU 한 노드에 커서 낮춰 두었습니다. 시스템 파드 합이 약 0.9코어입니다. 노드를 다시 만들 때 빠뜨리면 전환 뒤 파드가 `Pending` 이 됩니다.

- **`fs.inotify.max_user_instances`**: 기본 128 이면 .NET 파드(시드·마켓·아레나 등)가 `The configured user limit (128) on the number of inotify instances` 로 기동하지 못합니다. `/etc/sysctl.d/90-k8s-inotify.conf` 에 8192 로 올려 두었습니다.
- **다른 쪽에서 파일을 받을 때도** `kubectl exec … cat` 은 큰 파일의 끝이 잘립니다. 크기를 보고 이어받고 해시를 대조합니다.

## 메인넷 RPC 입구(`mainnet-edge/`)

메인넷 노드가 이 망으로 올 때까지 메인넷 RPC 공개 이름(`odin-rpc-1`, `odin-gql`, `heimdall-rpc-1`, `heimdall-gql` 등)을 이 서버가 대신 받습니다.
traefik → nginx 2개 → 메인넷 노드 순서입니다.

- **이 이름들의 DNS 는 사람이 바꿉니다.** 라우트를 `IngressRoute` 로 둔 것은 external-dns 가 읽지 않게 하려는 것입니다. `HTTPRoute` 로 바꾸면 이 클러스터가 메인넷 DNS 를 고치려 듭니다.
- DNS 가 이쪽을 가리키는 동안 서버 재시작·traefik 설정 변경·`mainnet-edge` 재기동은 **메인넷 작업**입니다. 재기동하면 열려 있던 블록 알림 스트림이 끊기고 클라이언트가 다시 붙습니다.
- gRPC 는 이름 하나에 노드 하나입니다. 노드를 나눠 붙이거나 예비를 더하지 않습니다.
- `nginx.conf.yaml` 을 바꾸면 `deployment.yaml` 의 `config-rev` 도 올립니다.
- DNS 를 바꾸지 않고 시험: `curl --resolve <이름>:443:<서버 IP> https://<이름>/graphql …`

## ArgoCD 화면

`https://argocd-internal.planetarium.network` 로만, 허용한 출발지에서만 엽니다(`common/bootstrap-v2/templates/argocd-ingressroute.yaml`). 로그인은 GitHub 이고 `values.yaml` 의 `argocd.githubLogin.teams` 팀만 됩니다. 로컬 admin 로그인, 익명 접근, 상태 배지는 꺼 두었습니다.

사람이 만드는 것 두 가지입니다. 저장소에 적지 않습니다. 형식은 `9c-ncp-main-a/README.md` 의 "ArgoCD 화면" 과 같습니다.

- Middleware `argocd/argocd-allow-sources`: 허용할 출발지 주소. 없으면 화면은 404 로 답합니다.
- 시크릿 `argocd/github-ssh-client`: GitHub OAuth 앱의 값. 콜백 주소는 `https://argocd-internal.planetarium.network/api/dex/callback` 입니다.

DNS 는 external-dns 가 만듭니다(`DNSEndpoint/argocd-server-public`). 인증서는 traefik 기본 인증서의 와일드카드를 씁니다.

주소를 바꿀 때는 순서를 지킵니다. `Application/argocd` 를 sync 하면 예전 Ingress 가 지워지고 external-dns 가 그 이름의 DNS 도 지웁니다.

1. `DNSEndpoint`, `Middleware`, `IngressRoute` 만 먼저 sync 하고 새 이름이 열리는지 봅니다. 이때는 예전 이름도 그대로 열립니다.
2. 확인되면 `Application/argocd` 를 sync 합니다.

허용한 출발지 밖에서는 `argocd admin dashboard --kubeconfig <이 클러스터 kubeconfig> -n argocd` 로 로컬에 화면을 띄웁니다.

## 알림

Grafana 가 디스크, 읽기 전용 전환, 메모리, OOM·재시작 반복, 미가동을 슬랙으로 알립니다(`common/bootstrap-v2/files/node-alerts.yaml`). `psql-guard` 와 같은 인터널 웹훅입니다. 노드가 하나라 **노드 자체가 죽으면 Grafana 도 같이 죽어 알림이 오지 않습니다.** 그 경우는 클러스터 밖에서 감시해야 합니다.

## 옛 폴더와 어긋나기 쉬운 값

- `network/{odin,heimdall}.yaml` 이 인터널의 원본입니다(2026-12-16~). `Manage Apv` 워크플로는 dir-name `9c-ncp-internal` 로 실행합니다.
- 이미지 태그는 계속 `9c-internal/` 아래에서 고칩니다(`network/general.yaml`, 각 서비스 `values.yaml`). 새 클러스터가 그 파일을 먼저 읽고 `9c-ncp-internal/` 값을 덮어씁니다. 그래서 `9c-internal/` 폴더는 옛 클러스터를 없앤 뒤에도 지우지 않습니다.
- `reset-bridge-service` 워크플로는 `9c-ncp-internal/network/heimdall.yaml` 의 `bridgeService.rdb.defaultStartBlockIndex` 를 고칩니다.
