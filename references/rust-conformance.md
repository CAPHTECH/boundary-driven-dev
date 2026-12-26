# Rust Conformance Test Reference

Cargo Workspace で `*-spec`（永続）と `*-impl`（揮発）を物理分離し、テストランナーも `tests/conformance.rs`（永続）へ隔離する標準パターン。

## Directory Layout
```text
crates/
├── <feature>-spec/
│   ├── Cargo.toml             # 依存は最小限（外部I/Oクレートを入れない）
│   └── src/
│       ├── lib.rs             # ドメイン型, Error, Port Trait, 契約 Trait
│       └── conformance.rs     # 任意の T: Trait を検証する関数群 (+ 任意マクロ)
└── <feature>-impl/
    ├── Cargo.toml             # <feature>-spec にのみ依存
    ├── src/
    │   └── lib.rs             # 【揮発】実装（reset_impl.sh で丸ごと再生成）
    └── tests/
        └── conformance.rs     # 【永続】契約テスト呼び出しランナー（明示的 #[test]）
```

> **なぜ `tests/conformance.rs` に分離するのか？**
> - TypeScript 版の `gen.impl.test.ts` と同じ対称構造になり、`reset_impl.sh` で `src/lib.rs` を空にしても契約テストが絶対に消えない。
> - `macro_rules!` 生成ではなく明示的な `#[test]` 関数として書くことで、`codegraphen`（静的 AST 解析）からもテスト呼び出し関係が可視化される。

## `crates/<feature>-spec/src/lib.rs`
```rust
pub mod conformance;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Amount(pub u64);

#[derive(Debug, PartialEq, Eq)]
pub enum DomainError {
    Overflow,
}

/// 契約: 事前条件・事後条件を Doc コメントに明記する
pub trait Calculator {
    fn compute(&self, input: Amount) -> Result<Amount, DomainError>;
}
```

## `crates/<feature>-spec/src/conformance.rs`
```rust
use crate::{Amount, Calculator, DomainError};

pub fn contract_basic_case<C: Calculator>(calc: &C) {
    assert_eq!(calc.compute(Amount(100)), Ok(Amount(90)));
}

pub fn contract_invariant_never_exceeds_input<C: Calculator>(calc: &C) {
    for v in [0, 1, 10, 99, 1000, 1_000_000] {
        if let Ok(out) = calc.compute(Amount(v)) {
            assert!(out.0 <= v, "invariant violated: {} > {}", out.0, v);
        }
    }
}

pub fn contract_overflow_guard<C: Calculator>(calc: &C) {
    assert_eq!(calc.compute(Amount(u64::MAX)), Err(DomainError::Overflow));
}
```

## `crates/<feature>-impl/src/lib.rs` (Phase A の空スタブ)
```rust
use feature_spec::{Amount, Calculator, DomainError};

pub struct DefaultCalculator;

impl Calculator for DefaultCalculator {
    fn compute(&self, _input: Amount) -> Result<Amount, DomainError> {
        todo!("ASSUMPTION_NEEDED: [Q1] 端数処理の仕様確定後に実装")
    }
}
```

## `crates/<feature>-impl/tests/conformance.rs` (永続ランナー)
```rust
use feature_impl::DefaultCalculator;
use feature_spec::conformance;

#[test]
fn basic_case() {
    conformance::contract_basic_case(&DefaultCalculator);
}

#[test]
fn invariant_never_exceeds_input() {
    conformance::contract_invariant_never_exceeds_input(&DefaultCalculator);
}

#[test]
fn overflow_guard() {
    conformance::contract_overflow_guard(&DefaultCalculator);
}
```

## 検証コマンド（Phase B）
対象プロジェクトルートをカレントディレクトリにして実行する：
```bash
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
```
`CODEGRAPH_FORBID` による禁止呼び出し検証を組み合わせる場合は [codegraphen-integration.md](./codegraphen-integration.md) を参照。
