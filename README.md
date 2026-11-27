# PostgreSQL の RLS と LEAKPROOF の検証

RLS（行レベルセキュリティ）を有効にしたテーブルで、条件に使う関数・演算子が LEAKPROOF かどうかによって
インデックスの使われ方がどう変わるか、またなぜそうなっているのかを再現して確かめた記録。

- PostgreSQL 18.7（`postgres:18@sha256:64c8b0d3…`、Docker）
- `results/` の各ファイルは、`cases/` の同名 SQL を `run.sh` で流した出力そのもの（クエリ本文付き）。
  各ケースは 2 回流して出力がバイト単位で一致することを確認している。

## 結論

1. **RLS が効くロールでは、非 LEAKPROOF の関数・演算子を列に掛けた条件はインデックスの条件に使えない。**
   ポリシーの条件より先に評価できないため、ポリシーの条件（`tenant_id = …`）でテナントの行を全部読んでから Filter で絞る形になる。
   `=` や `<`（int・text・uuid・timestamptz など）は LEAKPROOF なので影響を受けない。
2. **原因は LEAKPROOF の有無そのもの。** 他の条件を変えず `lower` だけを LEAKPROOF にすると、式インデックスが使われるようになる。
3. **LEAKPROOF は「先に評価してよい」という許可で、それが値を漏らす関数に付くと RLS の分離が破られる。**
   値を NOTICE に出す関数を LEAKPROOF にすると、結果の行は自テナントの 1 行のままなのに、他テナントの行の値が NOTICE に出た。
   PostgreSQL が `lower` のような実害のない関数まで非 LEAKPROOF として扱うのは、この経路を塞ぐため。
4. **結合条件も同じ。** RLS テーブルを内側にしたパラメータ付き Index Scan（外側の値でインデックスを引く Nested Loop）は、
   結合条件が LEAKPROOF のときだけ使える。非 LEAKPROOF だと Hash Join になり、テナントの行を全部読む。
5. **影響を受けるのは、行を絞り込むために Scan ノードまで下りる条件だけ。** SELECT 句・ORDER BY・集計関数を含む HAVING・window 関数は影響を受けない。
   ただし集計関数を含まない HAVING や、window 関数のサブクエリの外側の条件は、プランナが WHERE に押し下げるので影響を受ける。

## 実行方法

```sh
./run.sh cases/01_basic.sql   # → results/01_basic.out
```

`run.sh` は毎回コンテナを作り直し、`setup.sql` を流してから指定のケースを流す。前回の状態は残らない。

`setup.sql` の構成:

- `docs`（100 万行、100 テナント。1 テナントあたり 1 万行）
- インデックス: `docs_tenant_idx (tenant_id)`、`docs_title_idx (title)`、`docs_lower_title_idx (lower(title))`
- ポリシー: `tenant_id = current_setting('app.tenant_id')::int`
- ロール: `app_user`（`NOBYPASSRLS`）。比較用の `postgres` はスーパーユーザーなので RLS を迂回する

各ケースは `SET app.tenant_id = '42'` で、テナント 42 として実行する。

## ケース

### 01: 基本の再現 — `cases/01_basic.sql`

LEAKPROOF の `title =`（`texteq`）と非 LEAKPROOF の `lower(title) =` を、`postgres` / `app_user` の 2×2 で比べる。

| | `title = 'title-42'` | `lower(title) = 'title-42'` |
|---|---|---|
| `postgres` | `docs_title_idx` の Index Scan | `docs_lower_title_idx` の Index Scan |
| `app_user` | `docs_title_idx` の Index Scan（ポリシーは Filter） | **`docs_tenant_idx` で 1 万行読み、Filter で 9,999 行捨てる** |

```
=== 4. app_user / lower(title) =
 Bitmap Heap Scan on docs (actual rows=1.00 loops=1)
   Recheck Cond: (tenant_id = (current_setting('app.tenant_id'::text))::integer)
   Filter: (lower(title) = 'title-42'::text)
   Rows Removed by Filter: 9999
   ->  Bitmap Index Scan on docs_tenant_idx (actual rows=10000.00 loops=1)
```

計画だけを見て RLS が効いているか見分けるには、ポリシーの条件 `tenant_id = (current_setting(…))::integer` が出ているかを見る。

### 02: 原因の切り分け — `cases/02_lower_leakproof.sql`

01 の 4 と同じクエリで、`lower` だけを `BEGIN` 内で `ALTER FUNCTION lower(text) LEAKPROOF` にして `ROLLBACK` する。

| `lower` の `proleakproof` | Index Cond | Filter | 読んだ行 |
|---|---|---|---|
| `f` | `tenant_id = …`（ポリシー） | `lower(title) = …` | 10,000 |
| `t` | `lower(title) = …` | `tenant_id = …`（ポリシー） | 1 |

LEAKPROOF になると、プランナはクエリの条件をポリシーより先に評価してよいと判断し、効率のよい式インデックスで先に絞る。

### 03: 値の漏洩 — `cases/03_leak.sql`

受け取った値を `RAISE NOTICE` で出す関数 `notice_row(tenant_id, title)` を `WHERE` に書き、`id` 40〜45 の 6 行を読む（テナント 42 の行は `id = 42` だけ）。

| `notice_row` | Filter の評価順 | 結果の行 | NOTICE に出た値 |
|---|---|---|---|
| 非 LEAKPROOF | ポリシー → `notice_row` | `id 42` の 1 行 | テナント 42 だけ |
| LEAKPROOF | **`notice_row` → ポリシー** | `id 42` の 1 行 | **テナント 40〜45 の 6 行分** |

NOTICE はクエリを実行したクライアント本人に届く。値が漏れる経路は NOTICE のほかに、エラーメッセージに入力値が入るもの
（例: `invalid input syntax for type integer: "title-1"`）や、エラーが起きるかどうか自体がある。

- LEAKPROOF を付けられるのはスーパーユーザーだけ。一般ユーザーはこの穴を自分では作れない。
- 結果の行の絞り込みは壊れない（条件は AND なので順序を変えても結果は同じ）。漏れるのは関数の副作用の経路。
- `notice_row` に `COST 0.001` を付けているのは、LEAKPROOF の条件をポリシーより前に並べるのが、そのコストが
  `cpu_operator_cost` の 10 倍未満のときだけだから（後述の「仕組み」の 3）。
- 引数を 2 つに分けているのは、`tenant_id || ':' || title` のように連結すると非 LEAKPROOF の `textcat` が挟まり、
  式全体が先に評価できなくなるため。

### 04: 結合条件 — `cases/04_join.sql`

招待 `invitations`（RLS なし、3 件）のメールアドレスを、ユーザー `users`（RLS あり、10 万人・1 テナント 1,000 人）と突き合わせる。

| | 結合条件 | ロール | 計画 |
|---|---|---|---|
| 1 | `users.email = invitations.email` | `postgres` | Nested Loop、`users_email_idx` を招待のアドレスで引く |
| 2 | `lower(users.email) = invitations.email` | `postgres` | Nested Loop、`users_lower_email_idx` を引く |
| 3 | `users.email = invitations.email` | `app_user` | 1 と同じ |
| 4 | `lower(users.email) = invitations.email` | `app_user` | **Hash Join。`users_tenant_idx` でテナントの 1,000 人を全部読む** |
| 5 | 4 と同じ、`lower` だけ LEAKPROOF | `app_user` | **Nested Loop に戻り `users_lower_email_idx` を引く** |

- 外側の値で内側のインデックスを引く条件は、内側のテーブルの Scan ノードでポリシーより先に評価されるので LEAKPROOF が要る。
- 結合ノードで評価される条件（4 の `Hash Cond`）は、すでにポリシーを通った行しか見ないので非 LEAKPROOF でも許される。
- `Rows Removed by Filter: 0` はループ 1 回あたりの平均を丸めた値。3・5 では実際は `user7`（テナント 7）の 1 行が捨てられている（3 件中 2 行が返る）。

実務の外部キー結合（`bigint =` など）は LEAKPROOF なので、この問題は起きない。起きるのは `lower(email)` のように列に関数を掛けて結合するとき。

### 05: WHERE 以外の句 — `cases/05_clauses.sql`

| 書いた場所 | `app_user` での `lower` の扱い |
|---|---|
| SELECT 句 | 影響なし（返す行にだけ計算される） |
| ORDER BY `lower(title)` | 影響なし。`docs_lower_title_idx` を順に読み、ポリシーは Filter |
| HAVING（集計関数なし）`lower(title) = …` | **影響あり。** WHERE に押し下げられ、式インデックスを使えない |
| HAVING（集計関数あり）`count(*) > 1` | 影響なし。集計後の `GroupAggregate` の Filter で評価 |
| window 関数 `OVER (ORDER BY lower(title))` | 影響なし。絞り込み後の行を並べ替えるだけ |
| window 関数のサブクエリの外側 `WHERE lower(title) = …` | **影響あり。** PARTITION BY の列だけを参照する条件はサブクエリ内に押し下げられる |

集計関数（`count`・`sum`・`max` など）自体は非 LEAKPROOF だが、ポリシーを通った行に対してしか計算されないので問題にならない。

## 仕組み（PostgreSQL 18 のソース）

方針は `src/backend/optimizer/README` の security_level の節にある。RLS のポリシーの条件は `security_level = 0`、
クエリに書いた条件（結合条件を含む）はそれより 1 つ上で、レベルの高い条件は低い条件より後に評価する。ただし LEAKPROOF の条件は例外。
これを次の 3 か所で実装している（パスは `src/backend/optimizer/` から）。

### 1: 条件ごとに LEAKPROOF かを判定する — `util/restrictinfo.c`

条件（`RestrictInfo`）を作るときに `leakproof` を決める。

```c
if (security_level > 0)
    restrictinfo->leakproof = !contain_leaked_vars((Node *) clause);
else
    restrictinfo->leakproof = false;   /* really, "don't know" */
```

- レベル 0（ポリシーの条件）は後回しにされることがないので判定しない。
- `contain_leaked_vars()`（`util/clauses.c`）は、非 LEAKPROOF の関数呼び出しの下に **列（Var）があるとき** だけ「漏らしうる」と判定する。
  そのため `title = lower('TITLE-42')` や `created_at > now() - interval '1 day'` のように、非 LEAKPROOF の関数が定数にしか掛かっていなければ影響しない。

### 2: インデックスの条件にしてよいか — `util/restrictinfo.c` `restriction_is_securely_promotable()`

```c
if (restrictinfo->security_level <= rel->baserestrict_min_security ||
    restrictinfo->leakproof)
    return true;
```

- `path/indxpath.c` の `match_clause_to_index()` が、条件をインデックスの条件にする前にこれを確かめ、`false` なら使わない。結合条件も同じ経路。
- 01・02・04 で計画が変わったのはここ。コストの制限はないので、コストの高い LEAKPROOF 関数でもインデックスの条件には使える。

### 3: Filter に残った条件の並び順 — `plan/createplan.c` `order_qual_clauses()`

`(security_level, cost)` の昇順に、安定な挿入ソートで並べる。

```c
if (rinfo->leakproof && items[i].cost < 10 * cpu_operator_cost)
    items[i].security_level = 0;
else
    items[i].security_level = rinfo->security_level;
...
if (newitem.security_level > olditem->security_level ||
    (newitem.security_level == olditem->security_level &&
     newitem.cost >= olditem->cost))
    break;
```

- ポリシーの条件（レベル 0）がクエリの条件（レベル 1）より前に来る。
- LEAKPROOF で、かつコストが `cpu_operator_cost` の 10 倍未満（既定 0.0025 × 10 = 0.025 未満）の条件はレベル 0 として扱われ、ポリシーの条件とコストで比べられる。
- 同じレベルの中ではコストの安い順。同じなら元の順序を保つ。
- 03 で `notice_row` に `COST 0.001` を付けたのはこの制限のため。PL/pgSQL 関数の既定コスト 100 のままだと、LEAKPROOF でもレベル 1 のまま扱われ、ポリシーの後ろに並ぶ。

## 関数が LEAKPROOF かどうかの調べ方

```sql
SELECT oid::regprocedure, proleakproof
FROM pg_proc
WHERE oid = 'lower(text)'::regprocedure;

-- 演算子なら実装関数を見る
SELECT o.oprname, o.oprcode, p.proleakproof
FROM pg_operator o JOIN pg_proc p ON p.oid = o.oprcode
WHERE o.oprname = '=' AND o.oprleft = 'numeric'::regtype AND o.oprright = 'numeric'::regtype;
```

組み込み関数に `ALTER FUNCTION … LEAKPROOF` を付けるのは、このリポジトリでは原因を切り分けるためだけに `ROLLBACK` 前提で行っている。
実際に値を漏らしうる関数に付けると 03 のとおり RLS の分離が破られるので、対策として使うものではない。
