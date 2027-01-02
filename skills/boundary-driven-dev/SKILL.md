---
name: boundary-driven-dev
description: >
  Boundary-Driven Development (BoDD) workflow (Persistent Boundaries, Disposable Implementations).
  Separates persistent boundaries (types, traits/interfaces, Ports, conformance tests) from
  volatile, regenerable implementations. Use when designing new features or refactoring
  coupled code without premature implementation (Phase A: Architect), running a timeboxed
  throwaway spike before committing to a hard-to-reverse boundary (Phase 0: Spike),
  regenerating implementations from scratch against frozen specs (Phase B: Implementer),
  or resolving SPEC_GAP / TEST_GAP reports. Supports bodd.toml manifests and optional
  codegraphen structural verification.
---

# Boundary-Driven Development (BoDD)

> **Persistent Boundaries, Disposable Implementations**

This skill prevents AI agents from silently filling in missing requirements ("omniscient mode") by separating **persistent boundaries** (`spec`, Ports, conformance tests) from **implementations** (`impl`) that can be reset to an empty stub (Hole) and regenerated from scratch at any time.

## Applicability (When NOT to Use BoDD)

Skip BoDD when boundary scaffolding costs more than the risk it prevents:
- Small, low-risk, well-specified fixes or typos.
- Throwaway UI explorations or one-off scripts.
- Changes that are cheap to reverse and easy to verify directly.

Use BoDD when ambiguity, external I/O, blast radius, or long-term AI maintenance makes silent assumptions expensive.

**Highest-ROI sweet spots** (where heavy Phase A boundary design reliably pays back):
- Stateful transitions with rollback, time windows, or cross-event coupling.
- Multi-condition policies where implicit interactions silently break behavior.
- Logic normally embedded inside heavy UI/ML/framework hosts that can be isolated behind Ports down to stdlib / `Foundation` for sub-second verification.
- Keep thin host-shell event wiring (e.g., giant controller callbacks, lifecycle hooks) **outside** Phase B—verify it explicitly in **Phase C** with minimal wiring tests / E2E checks.

## Core Pillars

1. **Ambiguity-First Spec**: List every ambiguity upfront as `[Q1]`, `[Q2]`, ... instead of guessing.
2. **Hole Stubbing & Regeneration**: Start implementations from an empty stub (Hole), and regenerate from scratch instead of making patchwork edits.
3. **Conformance & Graph Gates**: Mechanically verify boundary integrity and side-effect isolation with conformance tests, optional `bodd.toml` manifests, and optional structural analysis (`codegraphen`, etc.).
4. **Structured Escape Hatches**: Never swallow spec contradictions, broken tests, or environment errors inside the implementation. Stop immediately and route them back (`SPEC_GAP`, `TEST_GAP`, `ENV_ERROR`).

---

## 0. Mode & Reference Routing

Execute **exactly one** mode below per session/turn. **Never mix Phase A and Phase B in a single session.** Read **only** the references for the active mode:

| Mode | Triggers | Editable Scope | Read These References |
| --- | --- | --- | --- |
| **Phase 0 (Spike)** | Boundary cannot be known without running code AND wrong boundary is costly to reverse | Disposable `spike/<topic>` branch/worktree only | [spike-to-boundary.md](./references/spike-to-boundary.md) |
| **Pre-Phase A / Boundary Review (`bodd-design-debt`, Optional)** | Irreversible DB, API, state, event, or service boundary faces plausible future changes or information-loss risk | Temporary exploratory models/reviews only; never edit frozen `spec` or `impl` | [xiryu-integration.md](./references/xiryu-integration.md) (and specialist skill `bodd-design-debt`) |
| **Phase A (Architect)** | New feature design, brownfield boundary extraction, spec changes, resolving `SPEC_GAP` / `TEST_GAP` | `*-spec` (or `spec.*` / `conformance.*`), `bodd.toml`, and initial empty `*-impl` stub + persistent runner | [rust-conformance.md](./references/rust-conformance.md), [ts-conformance.md](./references/ts-conformance.md), [python-conformance.md](./references/python-conformance.md), [go-conformance.md](./references/go-conformance.md), [swift-conformance.md](./references/swift-conformance.md), [verification-ladder.md](./references/verification-ladder.md), [mutation-gate.md](./references/mutation-gate.md), [codegraphen-integration.md](./references/codegraphen-integration.md), [xiryu-integration.md](./references/xiryu-integration.md), [bodd.toml.example](./assets/bodd.toml.example) |
| **Phase B (Implementer)** | Implementing, regenerating, or swapping algorithms in `impl` against frozen `spec` (**fresh session / subagent recommended**) | `*-impl/src/` (or `*.impl.ts`) only; `spec`, tests, and `bodd.toml` are strictly read-only | [verify_boundary.sh](./scripts/verify_boundary.sh), [reset_impl.sh](./scripts/reset_impl.sh), [pre_tool_guard.sh](./scripts/pre_tool_guard.sh), [hook-claude-code.json](./assets/hook-claude-code.json), [mutation-gate.md](./references/mutation-gate.md), [codegraphen-integration.md](./references/codegraphen-integration.md), [xiryu-integration.md](./references/xiryu-integration.md) |
| **Phase C (Wiring & Integration, Optional)** | Connecting a verified Phase B slice into a non-disposable host shell (controller, router, UI lifecycle) | Thin host adapter/wiring + integration/E2E tests only; never patch `impl` business rules or weaken `spec` | [verification-ladder.md](./references/verification-ladder.md), [codegraphen-integration.md](./references/codegraphen-integration.md) |

> **Specialist Skills**: When installed alongside this skill, delegate **pre-freeze design-debt & future-change stress-testing** on irreversible persistent boundaries to `bodd-design-debt`, **Phase A** (greenfield) to `bodd-architect` (high-reasoning model), **brownfield extraction** to `bodd-extract`, **production incidents / incident-to-conformance ops** to `bodd-incident`, and **Phase B** to `bodd-implementer` (fast/lower-cost model in a fresh context).

---

## Phase 0: Throwaway Spike (Optional)

When a boundary cannot be designed on paper (unfamiliar API, unknown data shape, competing designs needing runtime proof) **and** reversing a wrong boundary is costly, follow [spike-to-boundary.md](./references/spike-to-boundary.md):
- Write a falsifiable `spike-card` with a strict timebox (`S`: ~30 min, `L`: max half day).
- Build on a disposable `spike/<topic>` branch; **never** merge Spike code.
- Carry forward only `handoff.md` and spec-aligned behavioral tests onto a clean branch cut from the original base commit.

---

## Phase A: Architect Mode (Boundary Design)

### Strict Rules
1. **No Implementation**: Do not write business logic, formulas, or external I/O. Implementation files must contain only empty stubs (e.g., `todo!("ASSUMPTION_NEEDED: [Q1] ...")`, `throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] ...")`, `raise NotImplementedError("ASSUMPTION_NEEDED: [Q1] ...")`, or `panic("TODO: ASSUMPTION_NEEDED: [Q1] ...")`).
2. **No Guessing**: Never invent numbers, rounding rules, error behaviors, permissions, or timeouts that are not explicitly specified in the requirements. List every one as `[Q1]`, `[Q2]`, ...
3. **Test Oracle Discipline**: Separate test input generation from expected-result justification. Every assertion in a conformance test must trace back to an explicit requirement, invariant, or verified Spike observation. Never invent plausible expected outputs—leave unresolved cases as `todo!("[Q1]")`.
4. **Isolate Side Effects**: Extract all external dependencies (time, randomness, environment variables, DB, HTTP, FS, etc.) behind Ports (Traits / Interfaces) and inject them.
5. **Separate Conformance Tests**: Place implementation-independent conformance tests on the `spec` side so they can run against any implementation, and isolate the runner in a persistent file (`tests/conformance.rs` / `gen.impl.test.ts`).

### Verification Strength
Select the appropriate rung from [verification-ladder.md](./references/verification-ladder.md) (Level 1 static types up to Level 5 multi-boundary composition & Chaos Regeneration CI) based on blast radius and cost of reversal. At Level 3+, use [mutation-gate.md](./references/mutation-gate.md) to expose surviving mutants (`TEST_GAP`s in Phase A boundaries rather than `impl` bugs).

### Output Order (Mandatory)
1. **Open Questions (`[Q1]`, `[Q2]`, ...)**: List ambiguous requirements, edge cases, and options first.
2. **Boundary Definitions (`spec`)**: Domain types, error types, Ports, and contract Traits / Interfaces.
3. **Conformance Tests (`conformance`)**: Example-based tests (with Oracle justification), invariants / properties, and `todo!("[Q1]")` placeholders for unresolved behavior.
4. **Empty Stub (`impl`) & Persistent Test Runner**: Empty stub (`todo!()` only) plus `tests/conformance.rs` / `*.impl.test.ts`.
5. **Optional `bodd.toml` Manifest**: Copy and customize [bodd.toml.example](./assets/bodd.toml.example) at the project root to declare `lang`, `[boundary] spec_paths`, `[volatile] impl_paths`, and `[gates] forbid`.

### Guarantee Scope
Passing types, conformance tests, and graph gates proves **internal spec consistency and spec-to-impl conformance**. It does **not** prove the spec captures the user's true business intent—confirm `[Q1]..` decisions explicitly with the owner.

### Phase A -> Phase B Handoff
Once every `[Q1]..` from Phase A is resolved and all `todo!()` placeholders are removed from the conformance tests, **always lock the baseline with `git commit`** (including `bodd.toml` if used) before starting Phase B, and pass that commit SHA to Phase B as the approved baseline (`--base <sha>`). Ensure `.codegraphen/` is listed in `.gitignore`.

---

## Phase B: Implementer Mode (Implementation & Regeneration)

### Strict Rules
1. **Read-Only Spec**: Do not modify a single character in `spec`, `conformance`, persistent test runners (`tests/conformance.rs`, `*.impl.test.ts`), or `bodd.toml`. Optionally wire [pre_tool_guard.sh](./scripts/pre_tool_guard.sh) into agent pre-tool hooks (example Claude Code config: [hook-claude-code.json](./assets/hook-claude-code.json)) to block Phase B boundary edits before they hit disk (`BODD_PHASE=A` or `BODD_GUARD_OFF=1` bypasses).
2. **Regenerate from Scratch (Fresh Context & Model Arbitrage)**: Do not apply patchwork edits to an existing `impl`. Run Phase B in a fresh session/subagent (fast or lower-cost models work well once the boundary gate is tight). Never read `spike/*` branches or discarded spike code. When resetting an existing `impl`, use [reset_impl.sh](./scripts/reset_impl.sh) (`<skill-dir>/scripts/reset_impl.sh <file>` or `reset_impl.sh --all [--manifest <path>]` to reset all `[volatile] impl_paths` declared in `bodd.toml`).
3. **No Reward Hacking**: Do not hardcode outputs for test inputs. Generalize to satisfy doc comments, invariants, and properties.
4. **No Sloppy Shortcuts**: Do not use `unwrap()`, `expect()`, `panic!()`, `any`, empty `catch` blocks, unjustified magic numbers, or direct I/O bypassing Ports (`SystemTime::now`, `env::var`, `fs::*`, etc.).
5. **Abandon & Reset**: If patches destabilize tests or the implementation becomes hard to reason about, stop patching—reset the `impl` file via `reset_impl.sh` and regenerate cleanly in a fresh context.
6. **Composition Rule**: Never infer that `A + B` works just because `A` and `B` pass individually; run integration conformance tests across composed boundaries.
7. **Structured Escape Hatches**: If blocked, **stop immediately instead of guessing** and emit the matching report:
   ```text
   SPEC_GAP: <file/symbol> / <contradiction or missing detail> / <decision required in Phase A>
   TEST_GAP: <test/file> / <defective oracle or broken conformance test> / <fix required in Phase A>
   ENV_ERROR: <tool/command> / <missing dependency or environment failure>
   ```
   Never misclassify `ENV_ERROR` as a test failure or pass.

### Workflow
1. Read only the target `spec`, `conformance`, and (if present) `bodd.toml`.
2. Implement only the target `impl` file(s) from scratch.
3. Run [verify_boundary.sh](./scripts/verify_boundary.sh) (`<skill-dir>/scripts/verify_boundary.sh`) from the target project root to verify unmodified `spec` files, no changes outside `[volatile] impl_paths` (when declared), lints, all conformance tests (0-test runs are rejected), and the `codegraphen` structural gate (when installed; required if `[gates] forbid` rules are declared).
   - Always pass the approved Phase A commit with `--base <sha>` (or `BODD_BASE`). Without it, only **uncommitted** boundary edits are detected and the gate prints a `WARN`.
   - With `bodd.toml` at project root (positional globs, if any, only add to its `spec_paths`):
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh --base <phase-a-commit>
     ```
   - With explicit manifest path:
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh --manifest path/to/bodd.toml
     ```
   - Without `bodd.toml` (explicit args — presets: `rust`, `ts`, `python`, `go`, `swift`; use `lang = "custom"` + `[commands]` in `bodd.toml` for any other language or standalone compiler loop):
     ```bash
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh python "src/**/spec.py" "src/**/conformance.py" "tests/**/test_*.py"
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh go "pkg/*/spec/" "pkg/*/impl/*_test.go"
     cd <project-root> && <skill-dir>/scripts/verify_boundary.sh swift "Sources/*Spec/" "Tests/"
     ```
4. When `codegraphen` is available, check the implementation entry point for Port-bypassing I/O or `unwrap`/`expect`/`panic!` via MCP `codegraph_callees(include_unresolved: true)` or CLI fallback `codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved` (prefer CLI if MCP prompts time out in subagent/headless runs; see [codegraphen-integration.md](./references/codegraphen-integration.md)).
5. On failure, fix only `impl` and re-run (up to 3 attempts). If the issue is not resolved within 3 attempts, or points to a problem in `spec`, tests, or environment, emit `SPEC_GAP`, `TEST_GAP`, or `ENV_ERROR` and stop.

### Output Format (On Completion)
1. Regenerated file path(s)
2. Design / algorithm chosen (3 lines max)
3. `verify_boundary.sh` (and `codegraphen`) execution result, including the final `==> VERIFIED: tree=...` line verbatim

### Accepting the Result
A `PASS` covers only the recorded tree. Before accepting, confirm `base=` is the approved Phase A commit and that `git rev-parse <commit>^{tree}` equals `tree=`. If they differ (later edits, or a merge that brought in other changes), re-run the gate on the state being accepted.

Treat the Phase B session's own `PASS` as development feedback. Make the final decision from a run on a **fresh checkout** of the commit being accepted (for example in CI), with `--base` chosen by the reviewer or CI, not by the Phase B session.

On GitHub, [github-actions-bodd.yml](./assets/github-actions-bodd.yml) does this for pull requests through [ci_gate.sh](./scripts/ci_gate.sh): the target branch is the approved baseline, and a boundary change needs an approving review from a listed approver. Merge Phase A first, then open Phase B as a separate pull request. Branch rules must require the check; the setup steps are in the file.

---

## Phase C: Thin Host Wiring & Integration (Optional)

Passing Phase B proves the isolated slice conforms to `spec`—it does **not** prove a non-disposable host shell (e.g., an IME controller, HTTP router, or UI view controller) invokes the Port at the right lifecycle hook or passes populated fields.

- **Scope**: Minimal adapter/wiring edits in the host shell plus integration/E2E tests only. Never patch `impl` business rules or weaken `spec` during Phase C. If `verify_boundary.sh --base` must keep passing after wiring, list the host files in `[gates] allow_paths` during Phase A.
- **Verify every trigger path**: Walk each host event / lifecycle trigger mapped in Phase A (normal commit, alternate/live commit, cancel, reset, teardown) with an E2E test or event-trace check confirming the expected Port call order and payload.
- **Escape Hatch**: If host reality contradicts a Phase A assumption (for example, a field is empty on one commit path or a reset hook fires too early), stop and report `SPEC_GAP` back to Phase A rather than hiding workarounds in `impl`.

---

## CodeGraph Integration (`codegraphen`)

When `codegraphen` is installed or connected via MCP, strengthen boundary design and verification in three places (details: [codegraphen-integration.md](./references/codegraphen-integration.md)):

- **Phase A (Brownfield / Resolving `SPEC_GAP` / `TEST_GAP`)**: Use `codegraph_overview(signatures_only: true)` -> `codegraph_cut` to locate the minimal cut point, and `codegraph_impact(summary: true, tests_minimal: true)` to estimate the blast radius of boundary changes.
- **Phase B (Verification Gate)**: Step `[4/4]` of `verify_boundary.sh` automatically runs `sync`, `cycles`, `audit` (`layer_order_violations == 0`), `diff-impact`, and `CODEGRAPH_FORBID` / `[gates] forbid` (`verify --include-possible`). In brownfield repos with pre-existing cycles outside the slice, set `codegraph_scope = "slice"` (or `CODEGRAPH_SCOPE=slice`) instead of `skip_codegraph = true`. Also run `codegraph_callees(include_unresolved: true)` to check for side-effect leaks.
- **Pre-Reset (Regenerability Check)**: Run `codegraph_callers` / `codegraph_scenario(mode: "what-if")` to confirm no external code depends directly on `*-impl` internals.

---

## Formal Verification Integration (`xiryu`, Optional)

For **stateful, concurrent, authorization, retry, or non-disposable ops/migration boundaries**, pair BoDD with `xiryu` (skip DSFL modeling for plain stateless transforms; details: [xiryu-integration.md](./references/xiryu-integration.md)):

- **Phase A (Spec Verification & `[Q1]..`)**: Surface ambiguities with `xiryu ambiguity`, lock human answers with `xiryu judgment --baseline`, check safety/reachability with `xiryu check` / `capability`, and audit spec changes with `xiryu diff --allow`.
- **Phase B & PR Gate**: Replay disposable implementations via `xiryu conformance`, inspect runtime/audit logs via `xiryu trace check`, or gate PRs with `xiryu contract check`.
- **Pre-Freeze Design-Debt Review**: Use [`bodd-design-debt`](../bodd-design-debt/SKILL.md) to compare candidate DB, API, state, event, and service boundaries against explicit future scenarios by pairing `xiryu` with HigherGraphen MCP (`hg_slicing`, `hg_optimization`, `hg_sat`, `hg_fca`, `hg_order`, `hg_voi`).
- **Non-Disposable Ops Layers**: Guard DB migrations and infra configs directly with `xiryu guard postgres|mysql|terraform|k8s|compose`. Always quote `[xiryu] Scope:` and `unmodeled:` verbatim.
