# 9c-ncp-internal

NCP 단일 서버 `nc-internal-1`(RKE2 한 노드)용 인터널 값입니다. 옛 인터널(`9c-internal`)과 같은 DB 계정·서명 키를 읽으므로, **전환 전에는 쓰기를 하는 것을 모두 꺼 둡니다.**

> 앱 이름(`odin`, `heimdall`, `portal` …)이 옛 인터널·메인넷과 똑같습니다. 모든 명령에 `--context <새 컨텍스트>` 를 적고, 먼저 `kubectl --context <새 컨텍스트> get nodes` 에 `nc-internal-1` 만 나오는지 확인합니다.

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

```bash
kubectl --context <새 컨텍스트> -n common-dbs exec -i psql-0 -c psql -- \
  sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U root -d postgres' < dump.sql
```

**`pg_hba.conf` 는 PGDATA 안에 있고 `pg_dumpall` 에 들어가지 않습니다.** 복원이 끝나면 옛 클러스터의 `pg_hba.conf` 규칙을 다시 넣고 `select pg_reload_conf()` 로 적용합니다.

## 옛 폴더와 어긋나기 쉬운 값

- `network/{odin,heimdall}.yaml` 은 사본입니다. 두 클러스터가 같이 도는 동안 APV·피어를 `9c-internal` 과 함께 고칩니다. 이미지 태그는 `9c-internal/network/general.yaml` 을 같이 읽으므로 따로 고치지 않습니다.
- `reset-bridge-service` 워크플로는 `9c-internal/network/heimdall.yaml` 의 `bridgeService.rdb.defaultStartBlockIndex` 만 고칩니다. 브릿지를 켜기 직전에 여기 값을 맞춥니다.
