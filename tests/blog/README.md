# ブログ記事コード検証テスト

このディレクトリには、`docs/blog/` のアドベントカレンダー記事に掲載されているコードスニペットを検証するテストが含まれています。

## 目的

- 記事のコード例が正しく動作することを保証する
- 演習問題の解答例を提供する
- APIの変更時に記事の更新が必要かを検出する

## テストファイル一覧

| ファイル | 対象記事 | テーマ |
|---------|---------|--------|
| `test_day04_basic_operations.nim` | Day 4 | write, read, take の基本操作 |
| `test_day05_pattern_matching.nim` | Day 5 | パターンマッチングとワイルドカード |
| `test_day06_async_programming.nim` | Day 6 | async/await と並行処理 |
| `test_day12_typed_api.nim` | Day 12 | defineTuple マクロと型安全API |
| `test_day13_producer_consumer.nim` | Day 13 | Producer-Consumer パターン |

## テストの実行

### 個別実行

```bash
# Day 4 のテストを実行
nim c -r tests/blog/test_day04_basic_operations.nim

# Day 5 のテストを実行
nim c -r tests/blog/test_day05_pattern_matching.nim
```

### 全テスト実行

```bash
# 全ブログテストを順次実行
for f in tests/blog/test_*.nim; do
  echo "=== $f ==="
  nim c -r "$f"
done
```

### リリースビルドでテスト

```bash
nim c -d:release -r tests/blog/test_day04_basic_operations.nim
```

## テスト構成

各テストファイルは以下の構造で構成されています：

```nim
## Blog code verification: Day N - Topic
## Verifies code snippets from docs/blog/day-N-topic.md

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/space
import ../../src/ninda/manager

suite "Day N - Section Name":
  test "specific feature from blog":
    # 記事のコード例をそのままテスト
    ...

suite "Day N - Exercise Solutions":
  test "exercise N-1: problem description":
    # 演習問題の解答例
    ...
```

## 各テストの詳細

### Day 4: 基本操作

**検証内容:**
- `writeAsync` によるタプル書き込み
- `readAsync` による非破壊的読み取り
- `takeAsync` による破壊的取り出し
- `tryRead` / `tryTake` の非ブロッキング操作
- 重複書き込みの動作確認

**演習問題:**
- カウンターの実装（take → increment → write）
- 複数タイプのデータ混在
- FIFO非保証の確認

### Day 5: パターンマッチング

**検証内容:**
- 完全マッチと部分マッチ
- `nilValue()` ワイルドカード
- 長さと型のマッチングルール
- 第1フィールドインデックスの効率性
- タイプタグパターン

**演習問題:**
- 商品検索システム
- イベントフィルタ

### Day 6: 非同期プログラミング

**検証内容:**
- `writeAsync`, `readAsync`, `takeAsync`
- 並行ワーカーパターン
- Rendezvous（待ち合わせ）パターン

**演習問題:**
- 並行カウンター
- パイプライン処理（input → transform → output）

### Day 12: 型安全API

**検証内容:**
- `defineTuple` マクロによる型定義
- `toTuple()` / `fromTuple()` 変換
- `*Pattern()` パターンビルダー
- 複数型の同時利用

**演習問題:**
- Eコマースドメインモデル（Customer, Product, Order）
- パターン検索
- 安全な型変換

### Day 13: Producer-Consumer

**検証内容:**
- 基本的なProducer-Consumer構造
- 複数Consumerによる負荷分散
- 複数Producerからの入力
- 優先度付きキュー
- 完了通知パターン
- パイプライン処理

**演習問題:**
- 負荷分散の確認
- デッドレターキュー

## テストと記事の対応

テストは記事のコードスニペットを可能な限り忠実に再現しています：

```nim
# 記事からのコード（Day 4）
await ts.writeAsync(toTuple(strVal("message"), strVal("hello")))

# テストでの検証
test "simple write stores tuple":
  proc testSimpleWrite() {.async.} =
    let manager = newSpaceManager()
    let ts = manager.space()

    # From blog: シンプルな書き込み
    await ts.writeAsync(toTuple(toValue("message"), toValue("hello")))

    let result = ts.tryRead(toPattern(toValue("message"), nilValue()))
    check result.isSome
    check result.get()[1].strVal == "hello"
```

## 新しいテストの追加

新しいブログ記事のテストを追加する場合：

1. `test_dayNN_topic.nim` ファイルを作成
2. 記事のコードスニペットごとにテストを作成
3. 演習問題の解答例を追加
4. このREADMEのテストファイル一覧を更新

### テンプレート

```nim
## Blog code verification: Day NN - Topic
## Verifies code snippets from docs/blog/day-NN-topic.md

import std/[unittest, asyncdispatch, options]
import ../../src/ninda/types
import ../../src/ninda/space
import ../../src/ninda/manager

suite "Day NN - Main Concept":
  test "feature from blog":
    proc testFeature() {.async.} =
      let manager = newSpaceManager()
      let ts = manager.space()

      # Code from blog article
      ...

      # Verification
      check ...

    waitFor testFeature()

suite "Day NN - Exercise Solutions":
  test "exercise NN-1: description":
    proc testExercise() {.async.} =
      ...
    waitFor testExercise()
```

## CI/CDでの利用

GitHub Actionsなどでブログテストを実行する例：

```yaml
- name: Run blog tests
  run: |
    for f in tests/blog/test_*.nim; do
      nim c -r "$f" || exit 1
    done
```

## トラブルシューティング

### コンパイルエラー: モジュールが見つからない

`tests/config.nims` でパスが設定されていることを確認：

```nim
switch("path", "$projectDir/../src")
```

### defineTuple がエラー

`defineTuple` マクロはトップレベルでのみ使用可能です。suite内では使えません：

```nim
# ❌ エラー
suite "Test":
  defineTuple(Foo):
    x: int64

# ✅ 正しい
defineTuple(Foo):
  x: int64

suite "Test":
  test "use Foo":
    let foo = Foo(x: 1)
```

### 非同期テストのタイムアウト

長時間かかるテストには明示的なタイムアウトを設定：

```nim
test "long running test":
  proc testLong() {.async.} =
    # タイムアウト付きの操作
    let result = await ts.readAsync(pattern, timeout = 5000)
```
