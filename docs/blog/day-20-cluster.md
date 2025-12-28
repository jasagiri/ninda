# 20日目: クラスタ構成 〜Gossipとメンバーシップ〜

[前回: Raft合意](./day-19-raft.md) | [目次](./day-01-index.md) | [次回: パーティショニング](./day-21-partitioning.md)

---

## 今日のゴール

- Gossipプロトコルの仕組みを理解する
- メンバーシップ管理を学ぶ
- ノードの動的な参加・離脱を理解する

---

### Gossipプロトコル

噂話（Gossip）のように情報が伝播：

```mermaid
graph LR
    subgraph Round1["Round 1"]
        A1["A*"]
        B1[B]
        C1[C]
        D1[D]
        A1 --> B1
    end
    subgraph Round2["Round 2"]
        A2["A*"]
        B2["B*"]
        C2[C]
        D2[D]
        A2 --> C2
        B2 --> C2
    end
    subgraph Round3["Round 3"]
        A3["A*"]
        B3["B*"]
        C3["C*"]
        D3["D*"]
    end
    Round1 --> Round2 --> Round3
```

少数のノードに伝え、それが拡散していく。

---

### Gossip設定

```nim
let config = GossipConfig(
  intervalMs: 1000,      # 1秒ごとにGossip
  fanout: 3,             # 各ラウンドで3ノードに送信
  suspectTimeout: 5000,  # 5秒応答なしでsuspect
  deadTimeout: 30000     # 30秒応答なしでdead
)

let node = newClusterNode("node-1", "0.0.0.0", 9000, config)
```

---

### メンバーシップ管理

```nim
proc membershipExample() {.async.} =
  let node = newClusterNode("node-1", "0.0.0.0", 9000)

  # ピアを追加
  node.addPeer("node-2", "192.168.1.2", 9000)
  node.addPeer("node-3", "192.168.1.3", 9000)

  await node.start()

  # クラスタ統計
  let (tuples, peers, alive) = node.stats()
  echo "Tuples: ", tuples
  echo "Peers: ", peers
  echo "Alive: ", alive

  # ピアを削除
  node.removePeer("node-3")

  node.stop()

waitFor membershipExample()
```

---

### ノードステータス遷移

```mermaid
stateDiagram-v2
    [*] --> Unknown
    Unknown --> Alive: heartbeat
    Unknown --> Suspect: timeout
    Alive --> Suspect: timeout
    Suspect --> Alive: heartbeat
    Suspect --> Dead: timeout
    Dead --> [*]
```

---

### まとめ

今日はクラスタ構成を学びました：

- **Gossip**: 分散的な情報伝播
- **メンバーシップ**: ノードの状態管理
- **障害検出**: タイムアウトベースの検出

---

[前回: Raft合意](./day-19-raft.md) | [目次](./day-01-index.md) | [次回: パーティショニング](./day-21-partitioning.md)
