---
name: boundary-driven-dev
description: >
  Boundary-Driven Development workflow (Persistent Boundaries, Disposable Implementations).
  Separates persistent boundaries (types, traits/interfaces, Ports, conformance tests) from
  volatile, regenerable implementations. Use when designing new features or refactoring
  coupled code without premature implementation (Phase A: Architect), regenerating
  implementations from scratch against frozen specs (Phase B: Implementer), or resolving
  SPEC_GAP reports. Supports optional codegraphen structural verification.
---

# Boundary-Driven Development

> **Persistent Boundaries, Disposable Implementations**（永続する境界、使い捨ての実装）

AIの「勝手な補間（全知モード）」を防ぎ、**永続する境界（`spec`・Port・契約テスト）**と**いつでも空（Hole）に戻して再生成できる実装（`impl`）**を分離して開発するスキル。

## Core Pillars

1. **Ambiguity-First Spec**: 曖昧さを実装前に `[Q1]`, `[Q2]`... として列挙し、推測で埋めない。
2. **Hole Stubbing & Regeneration**: 実装は空スタブ（Hole）から始め、必要ならツギハギ修正せずゼロから再生成する。
3. **Conformance & Graph Gates**: 契約テストと任意の構造解析（`codegraphen` 等）で境界保全・副作用隔離を機械検証する。
4. **`SPEC_GAP` Escape Hatch**: 仕様の矛盾や不足を実装側で握りつぶさず、即停止して境界設計（Phase A）へ差し戻す。

---

## Mode Routing

ユーザーの依頼内容に応じて、以下の2つのモードのいずれか1つだけを実行すること。**1つのターン・セッションで両方を混ぜてはならない。**

- **Phase A（Architect / 境界設計モード）**
  - トリガー: 新機能の設計、既存コードへの境界切り出し、仕様変更、`SPEC_GAP` の解消、型・契約テストの定義。
  - 権限: `*-spec`（または `spec.*` / `conformance.*`）の編集、および初回のみ `*-impl` の空スタブと永続テストランナー（`tests/conformance.rs` / `*.impl.test.ts`）の作成を許可。実装の中身は書かない。
- **Phase B（Implementer / 実装・再生成モード）**
  - トリガー: 確定した `spec` に対する `impl` の実装、再生成、アルゴリズム差し替え。
  - 権限: `*-impl/src/`（または `*.impl.ts`）の編集のみ。`spec` と永続テストランナー（`tests/conformance.rs` / `*.impl.test.ts`）は完全読み取り専用。

---

## Phase A: Architect Mode (境界設計)

### Strict Rules
1. **実装の完全禁止**: ビジネスロジック、計算式、外部I/Oの実装を書かない。実装ファイルは `todo!("ASSUMPTION_NEEDED: [Q1] ...")` または `throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] ...")` のみの空スタブにする。
2. **推測の禁止**: 要件に明記されていない数値、端数処理、エラー挙動、権限、タイムアウトなどを勝手に決めない。すべて `[Q1]`, `[Q2]` として列挙する。
3. **副作用の隔離**: 時刻、乱数、環境変数、DB、HTTP、FS などの外部依存はすべて Port（Trait / Interface）として切り出し、注入する設計にする。
4. **契約テストの分離**: テストは実装に依存せず、任意の実装に対して実行できる Conformance Test として `spec` 側に配置し、ランナーは永続ファイル（`tests/conformance.rs` / `gen.impl.test.ts`）に分離する。

### Language & Tool References
対象言語・構成に応じて、必ず以下のリファレンスを参照してからコードを生成すること：
- Rust: [rust-conformance.md](./references/rust-conformance.md)
- TypeScript: [ts-conformance.md](./references/ts-conformance.md)
- 既存コード改修 / 複数クレート / `codegraphen` 利用時: [codegraphen-integration.md](./references/codegraphen-integration.md)

### Output Order (厳守)
1. **未確認事項リスト (`[Q1]`, `[Q2]`...)**: 曖昧な仕様・エッジケース・選択肢を最初に列挙する。
2. **境界定義 (`spec`)**: ドメイン型、エラー型、Port、契約となる Trait / Interface。
3. **契約テスト (`conformance`)**: 具体例テスト、不変条件（Invariants）、未確定部分は `todo!("[Q1]")`。
4. **空スタブ (`impl`) & 永続テストランナー**: 空スタブ（`todo!()` のみ）と、`tests/conformance.rs` / `*.impl.test.ts`。

### Phase A → Phase B ハンドオフ
Phase A の `[Q1]..` をすべて解消し契約テストから `todo!()` を撤去したら、**必ず `git commit` でベースラインを確定**してから Phase B（別セッション／別 subagent 推奨）を開始する。`.gitignore` に `.codegraphen/` を含めること。

---

## Phase B: Implementer Mode (実装・再生成)

### Strict Rules
1. **Read-Only Spec**: `spec` / `conformance` / 永続テストランナー（`tests/conformance.rs`, `*.impl.test.ts`）は1文字も変更しない。
2. **ゼロからの再生成**: 既存の `impl` にツギハギ修正をせず、必要なら [reset_impl.sh](./scripts/reset_impl.sh)（`<skill-dir>/scripts/reset_impl.sh`）で空にしてからゼロから書き直す。
3. **Reward Hacking 禁止**: テスト入力に対するハードコードを禁止する。Docコメントと不変条件を一般化して満たすこと。
4. **雑な回避の禁止**: `unwrap()`, `expect()`, `panic!()`, `any`, 空の `catch`、根拠のないマジックナンバー、Port を迂回した直接 I/O（`SystemTime::now`, `env::var`, `fs::*` 等）を禁止する。
5. **Escape Hatch (`SPEC_GAP`)**: 実装中に「`spec` の型で表現できない」「契約テスト同士が矛盾している」「仕様にないエッジケースの判断が必要」と気づいたら、**推測で続行せず即座に停止**し、以下を出力する：
   ```text
   SPEC_GAP: <該当ファイル/シンボル> / <矛盾・不足の内容> / <Phase Aで決めるべき事項>
   ```

### Workflow
1. 対象の `spec` と `conformance` を読み込む。
2. 対象の `impl` ファイルのみをゼロから実装する。
3. 対象プロジェクトルートをカレントディレクトリにして、[verify_boundary.sh](./scripts/verify_boundary.sh)（`<skill-dir>/scripts/verify_boundary.sh`）を実行し、`spec` 未改変・Lint・全契約テスト（0件通過禁止）・`codegraphen` 構造ゲート（導入時）の通過を確認する。
   - Rust 例:
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
     ```
   - TypeScript 例:
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
     ```
4. `codegraphen` が使える場合は、実装エントリの `codegraph_callees(include_unresolved: true)` で Port 迂回 I/O や `unwrap`/`expect`/`panic!` が混入していないか確認する（詳細は [codegraphen-integration.md](./references/codegraphen-integration.md)）。
5. 失敗時は `impl` のみを修正して再実行する（最大3回）。3回で解決できない場合、または `spec` 側の問題と判断した場合は `SPEC_GAP` を出力して停止する。

### Output Format (完了時)
1. 再生成したファイルパス
2. 採用した設計・アルゴリズム（3行以内）
3. `verify_boundary.sh`（および `codegraphen`）の実行結果

---

## CodeGraph Integration (`codegraphen`)

`codegraphen` がインストールまたは MCP 接続されている環境では、境界設計と検証を以下の3点で強化する（詳細: [codegraphen-integration.md](./references/codegraphen-integration.md)）：

- **Phase A（既存改修・`SPEC_GAP` 解消）**: `codegraph_overview(signatures_only: true)` → `codegraph_cut` で最小切断点を特定し、`codegraph_impact(summary: true, tests_minimal: true)` で境界変更の影響範囲を見積もる。
- **Phase B（検証ゲート）**: `verify_boundary.sh` の Step `[4/4]` で `sync` / `cycles` / `audit`（`layer_order_violations == 0`）/ `diff-impact` / `CODEGRAPH_FORBID`（`verify --include-possible`）を自動実行する。さらに `codegraph_callees(include_unresolved: true)` で副作用漏れを確認する。
- **リセット前（再生成可能性チェック）**: `codegraph_callers` / `codegraph_scenario(mode: "what-if")` で `*-impl` 内部シンボルへの直接依存がないことを確認する。
