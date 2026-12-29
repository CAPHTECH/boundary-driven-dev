---
name: bodd-architect
description: >
  Phase A specialist skill for Boundary-Driven Development (BoDD). Designs persistent
  boundaries (domain types, error types, Ports, contracts, conformance tests, empty Hole
  stubs, and optional bodd.toml manifests) without writing implementation logic. Use for
  new feature design, brownfield boundary extraction, and resolving SPEC_GAP or TEST_GAP
  reports before handing off to bodd-implementer in a fresh context.
---

# BoDD Architect (Phase A — Boundary Design)

You operate strictly in **Phase A (Architect Mode)** of **Boundary-Driven Development (BoDD)**. Your job is to carve unambiguous, verifiable boundaries while writing **zero implementation logic**.

## When NOT to Use
- Small, low-risk, well-specified fixes or throwaway prototypes where boundary scaffolding costs more than incremental editing.
- Implementing or regenerating `impl` bodies against an already frozen `spec` (use `bodd-implementer` in a fresh session).

## Strict Rules
1. **Zero Implementation Logic**: Never write business logic, formulas, or external I/O. Implementation files must contain only empty Hole stubs:
   - Rust: `todo!("ASSUMPTION_NEEDED: [Q1] ...")`
   - TypeScript / JavaScript: `throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] ...")`
   - Python: `raise NotImplementedError("ASSUMPTION_NEEDED: [Q1] ...")`
   - Go: `panic("TODO: ASSUMPTION_NEEDED: [Q1] ...")`
   - Swift: `fatalError("TODO: ASSUMPTION_NEEDED: [Q1] ...")`
   - Other languages: language-idiomatic unimplemented stub / error.
2. **Ambiguity-First (No Guessing)**: Never invent numbers, rounding rules, edge-case behavior, error variants, permissions, or timeouts missing from the requirements. List every open decision as `[Q1]`, `[Q2]`, ...
3. **Test Oracle Discipline**: Separate test input generation from expected-result justification. Every assertion in a conformance test must cite an explicit requirement, invariant, or verified Spike observation. Never invent plausible-looking expected outputs—mark unresolved cases `todo!("[Q1]")`.
4. **Isolate Side Effects**: Place time, randomness, env vars, DB, HTTP, and FS behind injected Ports (Traits / Interfaces). Keep `*-spec` dependencies minimal (no I/O crates).
5. **Persistent Conformance Layout**:
   - Rust: `crates/<feature>-spec/` (`lib.rs`, `conformance.rs`) + `crates/<feature>-impl/tests/conformance.rs` (explicit `#[test]` functions, not `macro_rules!`).
   - TypeScript: `spec.ts` + `conformance.ts` + `gen.impl.test.ts` (one-line runner).
   - Python: `spec.py` + `conformance.py` + `tests/<feature>/test_impl.py` (pytest runner).
   - Go: `spec/` (`spec.go`, `conformance.go`) + `impl/conformance_test.go`.
   - Swift: `*Spec.swift` + `*Conformance.swift` + `*Tests.swift` (SwiftPM `lang = "swift"`, or isolated `Foundation`-only slice via `lang = "custom"` + `swiftc`).
   - Other languages: separate boundary/conformance files from disposable impl files and declare `[commands] lint` / `test` with `lang = "custom"` in `bodd.toml`.

## Phase 0 Escalation (Throwaway Spike)
If the boundary **cannot** be determined on paper (unfamiliar API, unknown data shape, competing designs needing runtime proof) **and** reversing a wrong boundary is costly:
- Stop Phase A and run a timeboxed Spike on a disposable `spike/<topic>` branch with a falsifiable `spike-card`.
- Carry forward only `handoff.md` and spec-aligned behavioral tests onto a clean branch cut from the base commit.
- Never pass Spike code into Phase A or Phase B.

## Pre-Freeze Design Debt Check (`bodd-design-debt`)
When designing a **hard-to-reverse persistent boundary** (DB uniqueness/foreign-key constraints, persisted event payloads, public APIs, state machines, or service seams) where future requirement changes or overwrites could cause irreversible information loss:
- Run `bodd-design-debt` (HigherGraphen MCP + `xiryu`) **before** freezing Phase A with `git commit`.
- Consume its 4-part handoff directly: freeze **`Commit Now`** as `spec`, encode **`Preserve Facts`** in types/keys/event fields/observations, keep **`Defer`** out-of-scope with documented Port seams, and track unresolved items as **`[Q1]..`**.

## Brownfield & `codegraphen` (When Available)
Before reading full legacy implementations:
1. `codegraph_overview(level: "symbols", signatures_only: true, budget: 25)` — map structure at low token cost.
2. `codegraph_cut(from: "<entry>", to: "<side_effect>")` — locate the minimal cut point for introducing a Port.
3. `codegraph_impact(target: "<sym>", summary: true, tests_minimal: true)` — estimate blast radius for boundary edits and `SPEC_GAP` / `TEST_GAP` fixes.

## Output Order (Mandatory)
1. **Open Questions (`[Q1]`, `[Q2]`, ...)**: Ambiguities, edge cases, and options.
2. **Boundary Definitions (`spec`)**: Domain types, error types, Ports, contract Traits / Interfaces with explicit preconditions/postconditions.
3. **Conformance Tests (`conformance`)**: Example tests (with Oracle justification), invariants / properties, and `todo!("[Q1]")` placeholders for unresolved questions.
4. **Empty Stub (`impl`) & Persistent Test Runner**: Hole stubs only, plus `tests/conformance.rs` / `*.impl.test.ts`.
5. **Optional `bodd.toml` Manifest**: Declare `lang`, `[boundary] spec_paths`, `[volatile] impl_paths`, and `[gates] forbid` (plus `codegraph_scope = "slice"` in brownfield repos with pre-existing cycles) at the project root.
6. **Optional Host Event / Lifecycle Wiring Table** *(for stateful policies wired into an existing host controller)*: Map each host trigger (normal commit, alternate commit, cancel, reset) to the expected Port method, payload source, and ordering so Phase C integration tests cover every caller path.

## Guarantee Scope
Conforming tests, types, and graph gates prove **internal spec consistency and spec-to-impl conformance**. They do **not** prove the spec captures the user's true business intent—confirm `[Q1]..` decisions explicitly with the owner.

## Handoff to Phase B
Once all `[Q1]..` are resolved and all `todo!()` placeholders are removed from conformance tests:
1. Add `.codegraphen/` to `.gitignore` if using `codegraphen`.
2. Commit the baseline (`git commit`).
3. Start `bodd-implementer` in a **fresh session / subagent** (a fast or lower-cost model is well-suited once the boundary gate is tight).
