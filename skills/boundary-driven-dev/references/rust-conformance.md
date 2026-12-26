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

## Injected Fake Ports (Avoiding HRTB Lifetime Errors)
When a conformance factory accepts an injected Fake Port, prefer an **owned, `Clone` handle backed by `Rc<Cell<_>>` / `Rc<RefCell<_>>`** over a borrowed reference (`&FakeRepo`). Passing `DefaultService::new` to a bound like `F: Fn(FakeClock, &FakeRepo) -> S` fails to compile with ``implementation of `std::ops::Fn` is not general enough``; using an owned cloneable fake lets callers pass `DefaultService::new` directly and still assert recorded call counts afterward.

```rust
use std::cell::Cell;
use std::rc::Rc;

#[derive(Clone)]
pub struct FakeRepo {
    writes: Rc<Cell<u32>>,
}

impl FakeRepo {
    pub fn new() -> Self {
        Self { writes: Rc::new(Cell::new(0)) }
    }

    pub fn writes(&self) -> u32 {
        self.writes.get()
    }
}

pub fn contract_plan_is_read_only<S, F>(make: F)
where
    S: Service,
    F: Fn(FakeClock, FakeRepo) -> S,
{
    let repo = FakeRepo::new();
    let svc = make(FakeClock { now: 100 }, repo.clone());
    let _ = svc.plan();
    assert_eq!(repo.writes(), 0);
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
# With bodd.toml at the project root
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh

# Without bodd.toml (explicit globs)
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
```
To combine this with forbidden call-path checks via `CODEGRAPH_FORBID`, see [codegraphen-integration.md](./codegraphen-integration.md).
