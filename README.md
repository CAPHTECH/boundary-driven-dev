# boundary-driven-dev

> **Persistent Boundaries, Disposable Implementations**（永続する境界、使い捨ての実装）

AIエージェントが曖昧な要件を勝手に補間して実装してしまう問題（全知モード）を防ぎ、**永続する境界（型・Port・契約テスト）**と**いつでも空（Hole）に戻してゼロから再生成できる実装**を分離する Agent Skill です。

## Core Pillars

1. **Ambiguity-First Spec** — 要件に書かれていない仕様・境界条件・エラー挙動を `[Q1]`, `[Q2]`... として先に列挙し、推測を禁止する。
2. **Hole Stubbing & Regeneration** — 実装は空スタブ（Hole）から始め、必要ならツギハギ修正せず `reset_impl.sh` で空にしてゼロから再生成する。
3. **Conformance & Graph Gates** — 契約テストと任意の構造解析（[`codegraphen`](https://github.com/CAPHTECH/codegraphen)）で、境界未改変・0テスト通過禁止・循環依存・副作用リークを機械検証する。
4. **`SPEC_GAP` Escape Hatch** — 契約同士の矛盾や仕様不足を見つけたら実装側で握りつぶさず、即停止して Phase A（境界設計）へ差し戻す。

---

## Workflow（Phase A / Phase B の厳格な分離）

| モード | 目的 | 編集できる範囲 |
| --- | --- | --- |
| **Phase A（Architect）** | 未確認事項 `[Q1]..` の洗い出し、境界定義、Port 隔離、契約テスト作成 | `*-spec/`（初回のみ `*-impl` の空スタブと永続テストランナー） |
| **Phase B（Implementer）** | 確定した `spec` に対するゼロからの実装・再生成（**別セッション / 別 subagent 推奨**） | `*-impl/src/`（または `*.impl.ts`）のみ。`spec` と契約テストは読み取り専用 |

Phase A の `[Q1]..` をすべて解消したら `git commit` でベースラインを固定し、Phase B を開始します。

---

## Installation

### `npx skills`
```bash
npx skills add CAPHTECH/boundary-driven-dev
```

### Antigravity（グローバル / ワークスペース）
```bash
# グローバル
git clone https://github.com/CAPHTECH/boundary-driven-dev.git ~/.gemini/skills/boundary-driven-dev

# ワークスペース単位
git clone https://github.com/CAPHTECH/boundary-driven-dev.git .agents/skills/boundary-driven-dev
```

### Claude Code / Codex
```bash
git clone https://github.com/CAPHTECH/boundary-driven-dev.git ~/.claude/skills/boundary-driven-dev
```

---

## Quickstart（検証・リセットスクリプト）

スクリプトは **対象プロジェクトルートをカレントディレクトリにして**、スキルディレクトリ配下から呼び出します。

```bash
# Rust（境界保全 + clippy + テスト0件ガード + 任意の codegraphen ゲート）
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"

# TypeScript
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"

# 実装ファイルを再生成用の空スタブ（Hole）に戻す（spec / conformance / tests は保護）
<skill-dir>/scripts/reset_impl.sh crates/coupon-impl/src/lib.rs
```

### 環境変数（`verify_boundary.sh`）
- `SKIP_CODEGRAPH=1`: `codegraphen` 構造ゲート（Step `[4/4]`）を明示スキップ（未インストール時は自動スキップ）
- `CODEGRAPH_FORBID="from=>target;..."`: `codegraphen verify --include-possible --json` で禁止呼び出しパスを検査

---

## Optional: `codegraphen` Integration

[`codegraphen`](https://github.com/CAPHTECH/codegraphen)（v0.15.0+）と併用すると、契約テストだけでは検知できない構造違反・副作用リークまで検査できます：

- **Phase A（既存改修）**: `codegraph_cut` で最小切断点（Port を切る位置）を特定し、`codegraph_impact` で影響範囲を見積もる
- **Phase B（ゲート）**: 循環依存・レイヤ違反・禁止到達パス（`CODEGRAPH_FORBID`）を `verify_boundary.sh` の Step `[4/4]` で自動検証
- **副作用リーク検査**: `codegraph_callees(include_unresolved: true)` でテストをすり抜ける `SystemTime::now` / `env::var` 等の直呼びを検出

詳細は [references/codegraphen-integration.md](./references/codegraphen-integration.md) を参照してください。

---

## Self-Test

```bash
./tests/test_scripts.sh
```
一時ディレクトリ上で Rust / TypeScript の境界改変・0テスト通過・`reset_impl.sh` 保護・（`codegraphen` 導入時は）`CODEGRAPH_FORBID` を検証します。

---

## Directory Layout

| パス | 役割 |
| --- | --- |
| [SKILL.md](./SKILL.md) | スキル本体（Mode Routing・Phase A/B ルール・ワークフロー） |
| [references/rust-conformance.md](./references/rust-conformance.md) | Rust ワークスペース構成・永続 `tests/conformance.rs` パターン |
| [references/ts-conformance.md](./references/ts-conformance.md) | TypeScript / Vitest 構成パターン |
| [references/codegraphen-integration.md](./references/codegraphen-integration.md) | `codegraphen` 連携レシピと既知の注意点 |
| [scripts/verify_boundary.sh](./scripts/verify_boundary.sh) | Phase B 検証ゲート（境界未改変・Lint・テスト・`codegraphen`） |
| [scripts/reset_impl.sh](./scripts/reset_impl.sh) | 安全装置付き `impl` リセットスクリプト |
| [tests/test_scripts.sh](./tests/test_scripts.sh) | スクリプト自己回帰テストスイート（Rust / TS / `codegraphen`） |
| [LICENSE](./LICENSE) | MIT License |
