# BoDD Verification Ladder

Not every boundary needs maximum rigor. Dial verification strength up or down based on **blast radius** and **cost of reversal**.

---

## Overview

| Level | Gate | What It Stops | Typical Tools |
| --- | --- | --- | --- |
| **1. Static Types & Ports** | Compiler / typechecker | Invalid states, unisolated I/O, missing `todo!()` | Rust types / traits, TS branded types / interfaces |
| **2. Conformance & Call-Graph** | Unit / example tests + static graph | Regressions, spec edits, cycles, layer leaks, direct I/O | `cargo test`, `vitest`, `verify_boundary.sh`, `codegraphen` |
| **3. Property & Mutation** | Randomized invariants + mutant kills | Reward hacking, weak/holey conformance tests | `proptest`, `fast-check`, `cargo-mutants`, Stryker |
| **4. Stateful & Formal** | Fault-injecting fakes + pre-verified specs | Race/retry/idempotency bugs, contradictory state machines | Fake Ports, call-trace assertions, `xiryu`, `fsl`, TLA+ |
| **5. Composition & Chaos Regen** | Cross-boundary integration + periodic regen CI | Integration breakage (`A+B`), silent boundary drift | Integration suites, scheduled `reset_impl.sh` + regen |

---

## Level 1 — Static Types, Opaque Wrappers & Ports
- Encode domain invariants in types (`NonZeroU64`, newtypes, branded TS types, discriminated unions) so illegal states fail to compile.
- Inject every external dependency (clock, RNG, env, DB, HTTP, FS) behind a Port trait/interface.
- Keep `*-spec` dependencies minimal (no I/O crates).

## Level 2 — Example + Invariant Conformance & Call-Graph Gates
- Put generic conformance tests in `spec` / `conformance` and isolate the runner (`tests/conformance.rs` / `*.impl.test.ts`).
- Enforce unmodified boundaries, strict lint/typecheck, and non-zero executed tests via `verify_boundary.sh`.
- When `codegraphen` is installed, verify zero cycles, zero `layer_order_violations`, forbidden reachability (`CODEGRAPH_FORBID` / `[gates] forbid`), and unresolved callees (`codegraph_callees(include_unresolved: true)`).

## Level 3 — Property-Based & Mutation Testing
- **Property-based tests** (`proptest` in Rust, `fast-check` in TypeScript) inside `conformance` eliminate hardcoding and surface edge cases across hundreds of generated inputs.
- **Mutation testing** (`cargo-mutants` in Rust, Stryker in TypeScript) tests the **boundary itself** by mutating `*-impl` and checking whether `conformance` catches the fault.
  - A surviving mutant means the conformance suite has a blind spot—report it as a `TEST_GAP` and strengthen Phase A tests, not `impl`.

## Level 4 — Stateful / Protocol Conformance & Formal Pre-Verification
- Use **deterministic, fault-injecting Fake Ports** (controllable clocks, injectable timeouts/errors, recorded call traces) to test retry behavior, idempotency, ordering, and rollback semantics.
- For high-risk state machines, approval workflows, concurrency, or authorization boundaries, formally verify the **Phase A spec** before starting Phase B (for example, using [`xiryu`](./xiryu-integration.md), `fsl`, or TLA+).
- Before freezing irreversible DB, API, event, or service boundaries, optionally stress-test candidate designs against plausible future changes and information loss using [`bodd-design-debt`](../../bodd-design-debt/SKILL.md) (`xiryu` + HigherGraphen MCP).

> **Scope of Guarantees**: Passing Levels 1–4 proves **internal consistency of the spec** and **conformance of the implementation to that spec**. It does **not** prove that the spec matches the user's true business intent or covers unstated requirements.

## Level 5 — Multi-Boundary Composition & Chaos Regeneration
- **Never infer composition from isolation**: `A` passing its conformance tests and `B` passing its conformance tests does **not** prove `A + B` works together. Add integration conformance tests across composed boundaries whenever state, ordering, or shared Ports interact.
- **Chaos Regeneration CI**: On a regular cadence (or when upgrading models/toolchains), run `reset_impl.sh` on a disposable branch and regenerate `impl` from scratch in a fresh context against the frozen `spec`. Failures reveal undocumented implicit dependencies and silent boundary drift before they become unmaintainable.

---

## Choosing a Level

- **Internal pure helpers / low-risk business rules**: Level 1–2
- **Core pricing, quota, billing, auth, or parser logic**: Level 3
- **Distributed retries, sagas, RBAC, migrations, concurrency**: Level 4
- **Critical multi-module subsystems maintained by AI long-term**: Level 5
