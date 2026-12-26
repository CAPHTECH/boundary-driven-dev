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

> **Persistent Boundaries, Disposable Implementations**

This skill prevents AI agents from silently filling in missing requirements ("omniscient mode") by separating **persistent boundaries** (`spec`, Ports, conformance tests) from **implementations** (`impl`) that can be reset to an empty stub (Hole) and regenerated from scratch at any time.

## Core Pillars

1. **Ambiguity-First Spec**: List every ambiguity upfront as `[Q1]`, `[Q2]`, ... instead of guessing.
2. **Hole Stubbing & Regeneration**: Start implementations from an empty stub (Hole), and regenerate from scratch instead of making patchwork edits.
3. **Conformance & Graph Gates**: Mechanically verify boundary integrity and side-effect isolation with conformance tests and optional structural analysis (`codegraphen`, etc.).
4. **`SPEC_GAP` Escape Hatch**: Never swallow spec contradictions or missing requirements inside the implementation. Stop immediately and send them back to boundary design (Phase A).

---

## Mode Routing

Execute **exactly one** of the two modes below based on the user's request. **Never mix both modes in a single turn or session.**

- **Phase A (Architect / Boundary Design Mode)**
  - Triggers: Designing new features, extracting boundaries from existing code, changing specs, resolving `SPEC_GAP` reports, defining types and conformance tests.
  - Permissions: Allowed to edit `*-spec` (or `spec.*` / `conformance.*`), and on initial setup only, create the empty stub in `*-impl` and the persistent test runner (`tests/conformance.rs` / `*.impl.test.ts`). Do not write implementation logic.
- **Phase B (Implementer / Implementation & Regeneration Mode)**
  - Triggers: Implementing, regenerating, or swapping algorithms in `impl` against a finalized `spec`.
  - Permissions: Allowed to edit `*-impl/src/` (or `*.impl.ts`) only. `spec` and persistent test runners (`tests/conformance.rs` / `*.impl.test.ts`) are strictly read-only.

---

## Phase A: Architect Mode (Boundary Design)

### Strict Rules
1. **No Implementation**: Do not write business logic, formulas, or external I/O. Implementation files must contain only empty stubs: `todo!("ASSUMPTION_NEEDED: [Q1] ...")` or `throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] ...")`.
2. **No Guessing**: Never invent numbers, rounding rules, error behaviors, permissions, or timeouts that are not explicitly specified in the requirements. List every one as `[Q1]`, `[Q2]`, ...
3. **Isolate Side Effects**: Extract all external dependencies (time, randomness, environment variables, DB, HTTP, FS, etc.) behind Ports (Traits / Interfaces) and inject them.
4. **Separate Conformance Tests**: Place implementation-independent conformance tests on the `spec` side so they can run against any implementation, and isolate the runner in a persistent file (`tests/conformance.rs` / `gen.impl.test.ts`).

### Language & Tool References
Always read the relevant reference before generating code for the target language or setup:
- Rust: [rust-conformance.md](./references/rust-conformance.md)
- TypeScript: [ts-conformance.md](./references/ts-conformance.md)
- Brownfield refactoring / multi-crate workspaces / using `codegraphen`: [codegraphen-integration.md](./references/codegraphen-integration.md)

### Output Order (Mandatory)
1. **Open Questions (`[Q1]`, `[Q2]`, ...)**: List ambiguous requirements, edge cases, and options first.
2. **Boundary Definitions (`spec`)**: Domain types, error types, Ports, and contract Traits / Interfaces.
3. **Conformance Tests (`conformance`)**: Example-based tests, invariants, and `todo!("[Q1]")` placeholders for unresolved behavior.
4. **Empty Stub (`impl`) & Persistent Test Runner**: Empty stub (`todo!()` only) plus `tests/conformance.rs` / `*.impl.test.ts`.

### Phase A -> Phase B Handoff
Once every `[Q1]..` from Phase A is resolved and all `todo!()` placeholders are removed from the conformance tests, **always lock the baseline with `git commit`** before starting Phase B (a separate session or subagent is recommended). Ensure `.codegraphen/` is listed in `.gitignore`.

---

## Phase B: Implementer Mode (Implementation & Regeneration)

### Strict Rules
1. **Read-Only Spec**: Do not modify a single character in `spec`, `conformance`, or persistent test runners (`tests/conformance.rs`, `*.impl.test.ts`).
2. **Regenerate from Scratch**: Do not apply patchwork edits to an existing `impl`. When needed, reset it to an empty Hole stub with [reset_impl.sh](./scripts/reset_impl.sh) (`<skill-dir>/scripts/reset_impl.sh`) and rewrite from scratch.
3. **No Reward Hacking**: Do not hardcode outputs for test inputs. Generalize to satisfy the doc comments and invariants.
4. **No Sloppy Shortcuts**: Do not use `unwrap()`, `expect()`, `panic!()`, `any`, empty `catch` blocks, unjustified magic numbers, or direct I/O bypassing Ports (`SystemTime::now`, `env::var`, `fs::*`, etc.).
5. **Escape Hatch (`SPEC_GAP`)**: If during implementation you find that the `spec` types cannot express the requirement, conformance tests contradict each other, or an unspecified edge case requires a decision, **stop immediately instead of guessing** and report:
   ```text
   SPEC_GAP: <file/symbol> / <contradiction or missing detail> / <decision required in Phase A>
   ```

### Workflow
1. Read the target `spec` and `conformance` files.
2. Implement only the target `impl` file(s) from scratch.
3. Run [verify_boundary.sh](./scripts/verify_boundary.sh) (`<skill-dir>/scripts/verify_boundary.sh`) from the target project root to verify unmodified `spec` files, lints, all conformance tests (0-test runs are rejected), and the `codegraphen` structural gate (when installed).
   - Rust example:
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
     ```
   - TypeScript example:
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
     ```
4. When `codegraphen` is available, run `codegraph_callees(include_unresolved: true)` on the implementation entry point to confirm no Port-bypassing I/O or `unwrap`/`expect`/`panic!` slipped in (see [codegraphen-integration.md](./references/codegraphen-integration.md)).
5. On failure, fix only `impl` and re-run (up to 3 attempts). If the issue is not resolved within 3 attempts, or points to a problem in `spec`, output a `SPEC_GAP` report and stop.

### Output Format (On Completion)
1. Regenerated file path(s)
2. Design / algorithm chosen (3 lines max)
3. Output summary of `verify_boundary.sh` (and `codegraphen`, if run)

---

## CodeGraph Integration (`codegraphen`)

When `codegraphen` is installed or connected via MCP, strengthen boundary design and verification in three places (details: [codegraphen-integration.md](./references/codegraphen-integration.md)):

- **Phase A (Brownfield / Resolving `SPEC_GAP`)**: Use `codegraph_overview(signatures_only: true)` -> `codegraph_cut` to locate the minimal cut point, and `codegraph_impact(summary: true, tests_minimal: true)` to estimate the blast radius of boundary changes.
- **Phase B (Verification Gate)**: Step `[4/4]` of `verify_boundary.sh` automatically runs `sync`, `cycles`, `audit` (`layer_order_violations == 0`), `diff-impact`, and `CODEGRAPH_FORBID` (`verify --include-possible`). Also run `codegraph_callees(include_unresolved: true)` to check for side-effect leaks.
- **Pre-Reset (Regenerability Check)**: Run `codegraph_callers` / `codegraph_scenario(mode: "what-if")` to confirm no external code depends directly on `*-impl` internals.
