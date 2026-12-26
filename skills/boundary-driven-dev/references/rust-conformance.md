# Rust Conformance Test Reference

Standard pattern for physically separating `*-spec` (persistent) and `*-impl` (volatile) in a Cargo workspace, while isolating the test runner in `tests/conformance.rs` (persistent).

## Directory Layout
```text
crates/
├── <feature>-spec/
│   ├── Cargo.toml             # Minimal dependencies (no external I/O crates)
│   └── src/
│       ├── lib.rs             # Domain types, Error, Port traits, contract trait
│       └── conformance.rs     # Generic contract test functions for any T: Trait (+ optional macro)
└── <feature>-impl/
    ├── Cargo.toml             # Depends only on <feature>-spec
    ├── src/
    │   └── lib.rs             # [Volatile] Implementation (regenerated wholesale via reset_impl.sh)
    └── tests/
        └── conformance.rs     # [Persistent] Conformance test runner (explicit #[test] functions)
```

> **Why separate into `tests/conformance.rs`?**
> - Matches the symmetric layout of TypeScript's `gen.impl.test.ts` so clearing `src/lib.rs` with `reset_impl.sh` never deletes the conformance tests.
> - Writing explicit `#[test]` functions instead of `macro_rules!` expansion keeps test call edges visible to static AST analysis in `codegraphen`.

## `crates/<feature>-spec/src/lib.rs`
```rust
pub mod conformance;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Amount(pub u64);

#[derive(Debug, PartialEq, Eq)]
pub enum DomainError {
    Overflow,
}

/// Contract: Document preconditions and postconditions explicitly in doc comments.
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

## `crates/<feature>-impl/src/lib.rs` (Phase A empty stub)
```rust
use feature_spec::{Amount, Calculator, DomainError};

pub struct DefaultCalculator;

impl Calculator for DefaultCalculator {
    fn compute(&self, _input: Amount) -> Result<Amount, DomainError> {
        todo!("ASSUMPTION_NEEDED: [Q1] Implement after rounding rules are finalized")
    }
}
```

## `crates/<feature>-impl/tests/conformance.rs` (persistent runner)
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

## Verification Command (Phase B)
Run from the target project root:
```bash
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
```
To combine this with forbidden call-path checks via `CODEGRAPH_FORBID`, see [codegraphen-integration.md](./codegraphen-integration.md).
