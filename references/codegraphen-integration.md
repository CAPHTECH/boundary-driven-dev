# `codegraphen` Integration Reference (v0.15.0+)

`boundary-driven-dev` の境界設計・再生成・副作用隔離を、`codegraphen` のコードグラフ解析と不変条件検証で補強するガイド。

> **適用方針**: 新規の小規模クレート（100行前後）では `verify_boundary.sh` の `[1/4]`〜`[3/4]` だけでも十分だが、**既存コードへの境界切り出し（Brownfield Phase A）**・**複数クレート**・**継続運用時の境界腐敗防止**で `codegraphen` の効果が最大化される。

---

## 前提設定
- `.gitignore` に `.codegraphen/` を追加する（`index.db` がリポジトリ直下に生成されるため）。
- CLI または MCP Server（`codegraphen`）のどちらからでも利用可能。

---

## 局面別の標準レシピ

### 1. Phase A（既存コードへの導入・`SPEC_GAP` 解消）
実装本体を丸ごと読む前に、構造だけを低トークンで把握して境界（Port / Trait）を切る。

| 目的 | MCP ツール | CLI 例 |
| --- | --- | --- |
| 全体構造・シグネチャ把握 | `codegraph_overview(level: "symbols", signatures_only: true, budget: 25)` | `codegraphen overview --level symbols --signatures --budget 25` |
| Port / Trait 境界を切る最小切断点の特定 | `codegraph_cut(from: "<entry>", to: "<side_effect>")` | `codegraphen cut <entry> <side_effect>` |
| 境界変更・`SPEC_GAP` 解消の影響範囲見積もり | `codegraph_impact(target: "<sym>", summary: true, tests_minimal: true)` | `codegraphen impact <sym> --summary --tests-minimal` |
| 循環依存の事前確認 | `codegraph_cycles()` | `codegraphen cycles` |

### 2. Phase B（検証ゲート・副作用漏れの機械検出）
`scripts/verify_boundary.sh` の Step `[4/4]` が以下を自動実行する（`codegraphen` 未導入時は自動スキップ、`SKIP_CODEGRAPH=1` で明示スキップ可）:

1. `codegraphen sync . --json` — インデックスを最新化
2. `codegraphen cycles --repo . --json` — 循環依存が `[]` でなければ FAIL
3. `codegraphen audit --repo . --json` — `layer_order_violations` が `0` 以外なら FAIL
4. `codegraphen diff-impact --repo . --git-diff --summary` — 変更差分の影響範囲と健全性を表示
5. `CODEGRAPH_FORBID` 指定時 — `codegraphen verify --from <FROM> --target <TARGET> --include-possible --json` で禁止到達パスが `safe` でなければ FAIL

**禁止呼び出しパスの指定例（`CODEGRAPH_FORBID`）**:
```bash
cd <project-root> && \
CODEGRAPH_FORBID="sym:crates/coupon-impl/src/lib.rs:function:build_apply_plan=>sym:crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage" \
  <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
```
複数ルールは `;` または改行で区切る。

**未解決の標準ライブラリ／外部 I/O 漏れチェック（Phase B 完了前）**:
`SystemTime::now`・`env::var`・`fs::*` などの外部依存は `unresolved` エッジに現れる。Phase B 完了前に必ず確認する：
- MCP: `codegraph_callees(target: "<impl_entry_cell_id>", depth: 3, include_unresolved: true)`
- CLI: `codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved`

### 3. リセット前（`<skill-dir>/scripts/reset_impl.sh` 前の再生成可能性チェック）
`*-impl` を捨てる前に、外部クレートが `*-spec` を迂回して `*-impl` 内部シンボルに直接依存していないか確認する：
- MCP: `codegraph_callers(target: "<impl_symbol>")` / `codegraph_scenario(mode: "what-if", target: "<impl_symbol>")`
- CLI: `codegraphen callers "<impl_symbol>"` / `codegraphen scenario --mode what-if --target "<impl_symbol>"`

---

## `codegraphen 0.15.0` の既知の注意点（実測済み）

1. **`verify` は `unsafe` でも終了コード `0` を返す**
   - 必ず `--json` 出力の `"status": "safe"` / `"unsafe"` を検査する（`verify_boundary.sh` は対応済み）。
2. **`verify --before` は関数内の文順序ではなくコールグラフ到達性を検査する**
   - 同一関数内から `build_plan()` と `commit_plan()` の両方を順に呼ぶ場合、`commit_plan` への直接エッジが存在するため `--before` は `VIOLATED` になる。フェーズ分離を検証する場合は「`build_plan` から `increment_usage`（副作用）への到達禁止（`forbidden`）」として書く。
3. **`macro_rules!` 生成テストは静的インデックスで展開されない**
   - Rust では `tests/conformance.rs` に明示的な `#[test]` 関数を書くことで、`codegraphen` のテストカバレッジ解析・最小テスト計画にも反映される（`references/rust-conformance.md` 参照）。
4. **Trait / Interface 越しの呼び出しは `open_with_obstructions` になりやすい**
   - Port を多用する構造上、`possible_calls` / `implements_method` が増えるのは正常。必要に応じて `codegraph_resolve` や `codegraph_evidence(action: "lsp-resolve")` で確定できる。
5. **値レベル・業務ルールの矛盾は検出できない**
   - 例: 「`now == expires_at` が `Ok` か `Err(Expired)` か」の矛盾は `codegraphen` ではなく契約テスト（および Phase B の `SPEC_GAP` 停止）で防ぐ。
