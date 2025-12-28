# Ninda Coordination Primitives Specification

## Overview

ninda/coordination/ モジュールは、分散システムで必要となる汎用的な協調プリミティブを提供する。
これらはML以外のユースケース（ETL、クラスタリング、ワークフロー等）でも再利用可能。

---

## Module Structure

```
ninda/
└── coordination/
    ├── lease.nim       # タスクリース管理
    ├── barrier.nim     # バリア同期
    ├── rendezvous.nim  # ランデブー調整
    └── capability.nim  # ワーカー能力登録
```

---

## 1. Lease Module (`coordination/lease.nim`)

### Purpose

タスクの排他的リースを管理し、冪等性と障害復旧を保証する。

### Types

```nim
type
  LeaseId* = distinct string

  LeaseStatus* = enum
    lsAvailable   # リース可能
    lsLeased      # リース中
    lsExpired     # 期限切れ（回収可能）
    lsCompleted   # 完了済み
    lsFailed      # 失敗

  LeaseEntry* = object
    id*: LeaseId
    taskId*: string
    holder*: string           # リース保持者のworker_id
    acquiredAt*: Time
    expiresAt*: Time
    attempt*: int             # 試行回数（冪等性用）
    status*: LeaseStatus
    metadata*: Table[string, string]

  LeaseManager* = ref object
    space*: TupleSpace
    defaultTtl*: Duration
    checkInterval*: Duration
```

### Tuple Patterns

```
# リース要求
(LeaseRequest, task_id: string, requester_id: string, ttl_ms: int64)

# リース付与
(Lease, lease_id: string, task_id: string, holder_id: string,
 expires_at: int64, attempt: int, status: string)

# リース完了報告
(LeaseComplete, lease_id: string, success: bool, result_ref: string,
 input_digest: string, output_digest: string)

# リース解放
(LeaseRelease, lease_id: string, reason: string)
```

### API

```nim
proc newLeaseManager*(space: TupleSpace,
                      defaultTtl = initDuration(seconds = 60),
                      checkInterval = initDuration(seconds = 10)): LeaseManager

proc acquire*(lm: LeaseManager, taskId: string, holderId: string,
              ttl: Duration = default): Future[Option[LeaseEntry]]
  ## タスクのリースを取得。既にリースされていればnone。

proc renew*(lm: LeaseManager, leaseId: LeaseId,
            extension: Duration = default): Future[bool]
  ## リースを延長。成功すればtrue。

proc release*(lm: LeaseManager, leaseId: LeaseId, reason: string): Future[void]
  ## リースを明示的に解放。

proc complete*(lm: LeaseManager, leaseId: LeaseId,
               success: bool, resultRef: string,
               inputDigest, outputDigest: string): Future[void]
  ## タスク完了を報告。

proc isCompleted*(lm: LeaseManager, taskId: string): Future[bool]
  ## タスクが既に完了済みかどうか（冪等性チェック）。

proc getAttempt*(lm: LeaseManager, taskId: string): Future[int]
  ## 現在の試行回数を取得。

proc startExpirationChecker*(lm: LeaseManager): Future[void]
  ## 期限切れリースを定期的に回収するバックグラウンドタスクを開始。

proc reclaimExpired*(lm: LeaseManager): Future[seq[LeaseEntry]]
  ## 期限切れリースを回収して返す。
```

### State Machine

```
[Available] --acquire--> [Leased] --complete(success)--> [Completed]
                |                  \
                |                   --complete(fail)--> [Failed]
                |                  /
                --expire/release--> [Expired] --acquire--> [Leased]
```

### Idempotency

- `(taskId, attempt)` の組で結果を識別
- 同じ `taskId` で `attempt` が異なれば別の試行
- 既に `Completed` なら再実行不要

---

## 2. Barrier Module (`coordination/barrier.nim`)

### Purpose

N個のワーカーが特定のポイントで同期するためのバリア。

### Types

```nim
type
  BarrierId* = distinct string

  BarrierStatus* = enum
    bsWaiting     # 待機中
    bsReached     # 全員到達
    bsTimedOut    # タイムアウト
    bsCancelled   # キャンセル

  BarrierEntry* = object
    id*: BarrierId
    name*: string
    expectedCount*: int
    arrivedWorkers*: seq[string]
    status*: BarrierStatus
    createdAt*: Time
    reachedAt*: Option[Time]
    deadline*: Option[Time]

  BarrierManager* = ref object
    space*: TupleSpace
    defaultTimeout*: Duration
```

### Tuple Patterns

```
# バリア作成
(BarrierCreate, barrier_id: string, name: string, expected_count: int,
 deadline_ms: int64)

# バリア到達通知
(BarrierArrive, barrier_id: string, worker_id: string, timestamp: int64)

# バリア状態
(Barrier, barrier_id: string, name: string, expected_count: int,
 arrived_workers: seq[string], status: string, reached_at: int64)
```

### API

```nim
proc newBarrierManager*(space: TupleSpace,
                        defaultTimeout = initDuration(seconds = 300)): BarrierManager

proc create*(bm: BarrierManager, name: string, expectedCount: int,
             timeout: Duration = default): Future[BarrierId]
  ## 新しいバリアを作成。

proc arrive*(bm: BarrierManager, barrierId: BarrierId,
             workerId: string): Future[BarrierStatus]
  ## バリアに到達を通知。全員揃えば bsReached を返す。

proc wait*(bm: BarrierManager, barrierId: BarrierId,
           timeout: Duration = default): Future[BarrierStatus]
  ## バリアが完了するまで待機。

proc arriveAndWait*(bm: BarrierManager, barrierId: BarrierId,
                    workerId: string,
                    timeout: Duration = default): Future[BarrierStatus]
  ## 到達通知と待機を一度に行う。

proc cancel*(bm: BarrierManager, barrierId: BarrierId): Future[void]
  ## バリアをキャンセル。待機中のワーカーは bsCancelled を受け取る。

proc getStatus*(bm: BarrierManager, barrierId: BarrierId): Future[BarrierEntry]
  ## バリアの現在状態を取得。
```

---

## 3. Rendezvous Module (`coordination/rendezvous.nim`)

### Purpose

参加者集合を確定し、エポックを管理する。Barrierより柔軟で、参加者数が動的。

### Types

```nim
type
  RendezvousId* = distinct string

  RendezvousStatus* = enum
    rsGathering   # 参加者収集中
    rsSealed      # 確定済み
    rsExpired     # 期限切れ

  RendezvousEntry* = object
    id*: RendezvousId
    epoch*: int
    participants*: seq[string]
    status*: RendezvousStatus
    createdAt*: Time
    sealedAt*: Option[Time]
    minParticipants*: int
    maxParticipants*: Option[int]

  RendezvousManager* = ref object
    space*: TupleSpace
    gatheringDuration*: Duration
```

### Tuple Patterns

```
# ランデブー作成
(RendezvousCreate, rendezvous_id: string, epoch: int,
 min_participants: int, max_participants: int, deadline_ms: int64)

# 参加表明
(RendezvousJoin, rendezvous_id: string, worker_id: string,
 capabilities: string, timestamp: int64)

# ランデブー確定
(Rendezvous, rendezvous_id: string, epoch: int,
 participants: seq[string], status: string, sealed_at: int64)
```

### API

```nim
proc newRendezvousManager*(space: TupleSpace,
                           gatheringDuration = initDuration(seconds = 30)): RendezvousManager

proc create*(rm: RendezvousManager, epoch: int,
             minParticipants: int,
             maxParticipants: Option[int] = none(int),
             gatheringDuration: Duration = default): Future[RendezvousId]
  ## 新しいランデブーを作成。

proc join*(rm: RendezvousManager, rendezvousId: RendezvousId,
           workerId: string, capabilities: JsonNode = nil): Future[bool]
  ## ランデブーに参加。確定後は参加不可。

proc seal*(rm: RendezvousManager, rendezvousId: RendezvousId): Future[RendezvousEntry]
  ## ランデブーを確定。現在の参加者で固定。

proc waitForSeal*(rm: RendezvousManager, rendezvousId: RendezvousId,
                  timeout: Duration = default): Future[RendezvousEntry]
  ## ランデブーが確定するまで待機。

proc getParticipants*(rm: RendezvousManager,
                      rendezvousId: RendezvousId): Future[seq[string]]
  ## 確定済みの参加者リストを取得。

proc nextEpoch*(rm: RendezvousManager, prevId: RendezvousId): Future[RendezvousId]
  ## 次のエポックのランデブーを作成。
```

---

## 4. Capability Module (`coordination/capability.nim`)

### Purpose

ワーカーの能力を登録・検索し、ヘルスチェックを管理する。

### Types

```nim
type
  WorkerId* = distinct string

  WorkerStatus* = enum
    wsAlive       # 正常
    wsSuspect     # 応答遅延
    wsDead        # 停止

  BackendKind* = enum
    bkCpu, bkCuda, bkMetal, bkWasm

  WorkerCapability* = object
    workerId*: WorkerId
    hostname*: string
    os*: string               # "linux", "darwin", "windows"
    backend*: BackendKind
    deviceId*: string
    memoryBytes*: uint64
    dtypeSupport*: set[DType]
    opsSupport*: set[OpKind]
    bandwidthScore*: float
    localityTags*: seq[string]
    metadata*: Table[string, string]

  WorkerState* = object
    cap*: WorkerCapability
    status*: WorkerStatus
    lastHeartbeat*: Time
    loadPercent*: float
    activeTasks*: int
    registeredAt*: Time

  CapabilityRegistry* = ref object
    space*: TupleSpace
    heartbeatInterval*: Duration
    suspectTimeout*: Duration
    deadTimeout*: Duration
```

### Tuple Patterns

```
# ワーカー登録
(WorkerRegister, worker_id: string, hostname: string, os: string,
 backend: string, device_id: string, memory_bytes: int64,
 dtype_support: seq[string], locality_tags: seq[string])

# ハートビート
(Heartbeat, worker_id: string, timestamp: int64,
 load_percent: float, active_tasks: int)

# ワーカー状態
(WorkerState, worker_id: string, status: string,
 last_heartbeat: int64, cap_json: string)

# ワーカー離脱
(WorkerLeave, worker_id: string, reason: string, timestamp: int64)
```

### API

```nim
proc newCapabilityRegistry*(space: TupleSpace,
                            heartbeatInterval = initDuration(seconds = 10),
                            suspectTimeout = initDuration(seconds = 30),
                            deadTimeout = initDuration(seconds = 60)): CapabilityRegistry

proc register*(cr: CapabilityRegistry, cap: WorkerCapability): Future[void]
  ## ワーカーを登録。

proc heartbeat*(cr: CapabilityRegistry, workerId: WorkerId,
                loadPercent: float, activeTasks: int): Future[void]
  ## ハートビートを送信。

proc leave*(cr: CapabilityRegistry, workerId: WorkerId,
            reason: string): Future[void]
  ## ワーカーを明示的に離脱。

proc getWorker*(cr: CapabilityRegistry,
                workerId: WorkerId): Future[Option[WorkerState]]
  ## ワーカー状態を取得。

proc getAliveWorkers*(cr: CapabilityRegistry): Future[seq[WorkerState]]
  ## 生存中のワーカー一覧。

proc findWorkers*(cr: CapabilityRegistry,
                  backend: Option[BackendKind] = none(BackendKind),
                  minMemory: uint64 = 0,
                  locality: seq[string] = @[]): Future[seq[WorkerState]]
  ## 条件に合うワーカーを検索。

proc startHealthChecker*(cr: CapabilityRegistry): Future[void]
  ## ヘルスチェックのバックグラウンドタスクを開始。

proc onStatusChange*(cr: CapabilityRegistry,
                     callback: proc(workerId: WorkerId,
                                   oldStatus, newStatus: WorkerStatus)): void
  ## ステータス変更時のコールバックを登録。
```

### Health Check State Machine

```
[Unknown] --register--> [Alive] --heartbeat--> [Alive]
                            |
                            --suspectTimeout--> [Suspect] --heartbeat--> [Alive]
                                                    |
                                                    --deadTimeout--> [Dead]
                                                    |
                                                    --heartbeat--> [Alive]
```

---

## Integration Example

```nim
import ninda
import ninda/coordination/[lease, barrier, rendezvous, capability]

# Initialize
let space = newTupleSpace("distributed-ml")
let leaseManager = newLeaseManager(space)
let barrierManager = newBarrierManager(space)
let rendezvousManager = newRendezvousManager(space)
let capRegistry = newCapabilityRegistry(space)

# Register worker
await capRegistry.register(WorkerCapability(
  workerId: WorkerId("worker-1"),
  backend: bkMetal,
  memoryBytes: 32 * 1024 * 1024 * 1024,  # 32GB
  localityTags: @["rack-1", "datacenter-us-west"]
))

# Start background tasks
asyncCheck leaseManager.startExpirationChecker()
asyncCheck capRegistry.startHealthChecker()

# Coordinate workers for training step
let epoch = 1
let rv = await rendezvousManager.create(epoch, minParticipants = 2)
discard await rendezvousManager.join(rv, "worker-1")
let participants = await rendezvousManager.waitForSeal(rv)

# Create barrier for gradient sync
let barrier = await barrierManager.create("grad-sync-epoch-1", participants.len)

# Acquire task lease
let lease = await leaseManager.acquire("forward-batch-0", "worker-1")
if lease.isSome:
  # Do work...
  await leaseManager.complete(lease.get.id, success = true,
                              resultRef = "hash:abc123",
                              inputDigest = "hash:input",
                              outputDigest = "hash:output")

# Sync at barrier
let status = await barrierManager.arriveAndWait(barrier, "worker-1")
assert status == bsReached
```

---

## Dependencies

- `ninda/types` - TupleValue, Pattern
- `ninda/space` - TupleSpace
- `ninda/events` - Event subscriptions
- `std/times` - Time, Duration
- `std/options` - Option type
- `std/tables` - Table type
- `std/json` - JsonNode for metadata

---

## Error Handling

```nim
type
  CoordinationError* = object of CatchableError
  LeaseError* = object of CoordinationError
  BarrierError* = object of CoordinationError
  RendezvousError* = object of CoordinationError
  CapabilityError* = object of CoordinationError

  LeaseNotFoundError* = object of LeaseError
  LeaseExpiredError* = object of LeaseError
  LeaseAlreadyHeldError* = object of LeaseError

  BarrierTimeoutError* = object of BarrierError
  BarrierCancelledError* = object of BarrierError

  RendezvousSealedError* = object of RendezvousError
  RendezvousExpiredError* = object of RendezvousError

  WorkerNotFoundError* = object of CapabilityError
```
