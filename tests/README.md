# ninda テストスイート

このディレクトリには、nindaライブラリのテストが含まれています。

## ディレクトリ構造

```
tests/
├── config.nims      # テスト設定（パス、コンパイラオプション）
├── unit/            # ユニットテスト
├── contract/        # コントラクトテスト（API仕様）
├── integration/     # 統合テスト
└── blog/            # ブログ記事コード検証テスト
```

## テストカテゴリ

### unit/ - ユニットテスト

個々のモジュールや関数の動作を検証します。

| ファイル | 対象 |
|---------|------|
| `test_matching.nim` | パターンマッチングアルゴリズム |
| `test_macros.nim` | defineTuple マクロ |
| `test_channel.nim` | アクター間通信チャネル |
| `test_tuple.nim` | タプル操作 |
| `test_wal.nim` | Write-Ahead Log |
| `test_supervisor.nim` | アクターSupervisor |
| `test_protocol.nim` | 分散プロトコル |
| `test_crdt_space.nim` | CRDTスペース |
| `test_partition.nim` | パーティショニング |
| `test_consensus.nim` | Raft合意アルゴリズム |

### contract/ - コントラクトテスト

公開APIの仕様を検証します。

| ファイル | 対象 |
|---------|------|
| `test_api.nim` | write/read/take API |
| `test_bulk.nim` | バルク操作 API |
| `test_events.nim` | イベント通知 API |
| `test_typed_api.nim` | 型安全 API |

### integration/ - 統合テスト

複数のコンポーネントが連携する動作を検証します。

| ファイル | 対象 |
|---------|------|
| `test_distributed.nim` | 分散システム統合 |

### blog/ - ブログ記事検証テスト

アドベントカレンダー記事のコードスニペットが正しく動作することを検証します。

| ファイル | 対象記事 |
|---------|---------|
| `test_day04_basic_operations.nim` | Day 4: 基本操作 |
| `test_day05_pattern_matching.nim` | Day 5: パターンマッチング |
| `test_day06_async_programming.nim` | Day 6: 非同期プログラミング |
| `test_day12_typed_api.nim` | Day 12: 型安全API |
| `test_day13_producer_consumer.nim` | Day 13: Producer-Consumer |

詳細は [blog/README.md](./blog/README.md) を参照してください。

## テストの実行

### 全ユニットテスト

```bash
for f in tests/unit/test_*.nim; do
  echo "=== $f ==="
  nim c -r "$f"
done
```

### 全コントラクトテスト

```bash
for f in tests/contract/test_*.nim; do
  echo "=== $f ==="
  nim c -r "$f"
done
```

### 全ブログテスト

```bash
for f in tests/blog/test_*.nim; do
  echo "=== $f ==="
  nim c -r "$f"
done
```

### 特定のテストファイル

```bash
nim c -r tests/unit/test_matching.nim
```

### リリースビルドでテスト

```bash
nim c -d:release -r tests/unit/test_matching.nim
```

## テスト設定

`config.nims` で以下が設定されています：

```nim
switch("path", "$projectDir/../src")  # ソースパス
switch("threads", "on")                # スレッド有効
switch("gc", "orc")                    # ORCガベージコレクタ
```

## テストの書き方

### 基本構造

```nim
import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/space
import ../../src/ninda/manager

suite "Feature Name":
  test "specific behavior":
    # 同期テスト
    check someCondition == true

  test "async behavior":
    proc testAsync() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      await ts.writeAsync(someTuple)
      let result = await ts.readAsync(somePattern)

      check result == expected

    waitFor testAsync()
```

### ベストプラクティス

1. **テスト名は具体的に** - 何をテストしているか明確に
2. **1テスト1検証** - 各テストは1つの機能を検証
3. **独立性** - テスト間で状態を共有しない
4. **非同期は waitFor で** - async関数は `waitFor` で実行

## CI/CD

GitHub Actionsでの実行例：

```yaml
name: Tests
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: jiro4989/setup-nim-action@v2
        with:
          nim-version: '2.0.x'

      - name: Run unit tests
        run: |
          for f in tests/unit/test_*.nim; do
            nim c -r "$f" || exit 1
          done

      - name: Run contract tests
        run: |
          for f in tests/contract/test_*.nim; do
            nim c -r "$f" || exit 1
          done

      - name: Run blog tests
        run: |
          for f in tests/blog/test_*.nim; do
            nim c -r "$f" || exit 1
          done
```

## トラブルシューティング

### コンパイルエラー: cannot open file

```
Error: cannot open file: ../../src/ninda/types
```

`tests/` ディレクトリから実行しているか確認。プロジェクトルートから実行：

```bash
nim c -r tests/unit/test_matching.nim
```

### 非同期テストがハング

タイムアウトを追加：

```nim
test "with timeout":
  proc testWithTimeout() {.async.} =
    let result = await ts.readAsync(pattern, timeout = 5000)
  waitFor testWithTimeout()
```

### メモリリーク

ORCガベージコレクタが有効か確認：

```bash
nim c --gc:orc -r tests/unit/test_xxx.nim
```
