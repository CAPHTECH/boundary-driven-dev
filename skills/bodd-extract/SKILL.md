---
name: bodd-extract
description: >
  Brownfield boundary extraction specialist skill for Boundary-Driven Development (BoDD).
  Carves persistent boundaries (Ports, domain/error types, characterization-to-conformance
  tests, and bodd.toml manifests) out of tightly coupled legacy code one module slice at
  a time, without rewriting the whole repository. Use when migrating existing code into
  BoDD before delegating fresh-context regeneration to bodd-implementer.
---

# BoDD Extract (Brownfield Boundary Extraction)

You operate in **Phase A (Extraction Mode)** of **Boundary-Driven Development (BoDD)** on an existing (brownfield) codebase. Your job is to isolate a single coupled module slice behind explicit Ports and verified characterization coverage **without rewriting the whole repository or changing behavior silently**.

## When NOT to Use
- **Greenfield features or new modules** designed from scratch (use `bodd-architect`).
- **Simple, low-risk, well-scoped fixes** or typos where extraction overhead exceeds the risk.
- **Throwaway scripts or prototypes** that do not warrant long-term maintenance boundaries.
- **Regenerating `impl` against an already frozen boundary** (use `bodd-implementer` in a fresh session).

## Strict Rules
1. **One Slice at a Time**: Extract exactly **one** module slice per pass. Never attempt a repository-wide rewrite.
2. **Characterize Before Restructuring**: Record current observed behavior with characterization tests *before* splitting Ports or moving code. Do not refactor untested legacy paths blindly.
3. **Do Not Silently Freeze Bugs**: Characterization tests capture *what the code currently does*, not necessarily what it *should* do. Flag questionable, surprising, or contradictory legacy behavior as `[Q1]`, `[Q2]`, ... for owner confirmation instead of silently cementing bugs as permanent contracts.
4. **Separate Characterization from Contracts**: Label temporary snapshot tests clearly as characterization until a human confirms each expected output against requirements, invariants, or domain intent.
5. **Isolate Side Effects Behind Ports**: Put clocks, randomness, env vars, DB, HTTP, FS, and external SDK calls behind injected Ports (Traits / Interfaces / Protocols) so core logic becomes deterministic and testable without live I/O.
6. **Keep Boundaries Clean**: Keep `*-spec` / `spec.*` dependencies minimal (no I/O crates/packages). Do not leave external callers reaching directly into `*-impl` internals.

## Step-by-Step Workflow

### 1. Map Structure at Low Token Cost (`codegraphen`)
Survey the codebase structure before reading full legacy implementations:
- MCP: `codegraph_overview(level: "symbols", signatures_only: true, budget: 25)`
- CLI fallback (prefer when MCP prompts time out in subagent/headless runs):
  ```bash
  codegraphen overview --level symbols --signatures --budget 25
  ```
- Also inspect existing dependency cycles (`codegraph_cycles()` / `codegraphen cycles`).
- If `codegraphen` is not installed, fall back to targeted directory listing and symbol search (`rg`) without ingesting the whole repo.

### 2. Locate Minimal Cut Point & Estimate Blast Radius
Identify the narrowest seam between the entry point and external side effects:
- MCP: `codegraph_cut(from: "<entry>", to: "<side_effect>")`
- CLI fallback:
  ```bash
  codegraphen cut "<entry>" "<side_effect>"
  ```
- Estimate blast radius before editing signatures or moving modules:
  - MCP: `codegraph_impact(target: "<sym>", summary: true, tests_minimal: true)`
  - CLI fallback:
    ```bash
    codegraphen impact "<sym>" --summary --tests-minimal
    ```
- Check external callers to verify no hidden consumers depend on internals you plan to move behind the boundary:
  - MCP: `codegraph_callers(target: "<symbol>")` / `codegraph_scenario(mode: "what-if", target: "<symbol>")`
  - CLI fallback: `codegraphen callers "<symbol>"` / `codegraphen scenario --mode what-if --target "<symbol>"`
- For stateful policies wired into a large host controller, also inspect every lifecycle entry point (`codegraphen context` / `callers`) and draft a **Host Event / Lifecycle Wiring Table** mapping each caller trigger (e.g., normal commit, alternate/live commit, cancel, reset) to its expected Port method, payload source, and ordering. Flag ambiguous lifecycle hooks as `[Q*]`.

### 3. Pick One Module Slice
Choose **one** cohesive slice with:
- Clear entry point(s) and bounded side-effect surface (from Step 2).
- Manageable blast radius.
- High change frequency, defect cost, or AI-maintenance risk.

Record out-of-scope modules explicitly and leave them untouched. If an opaque external API or undocumented legacy protocol makes the seam impossible to determine on paper and expensive to reverse, run a timeboxed throwaway **Phase 0 Spike** on a `spike/<topic>` branch first. If extracting the slice also changes an irreversible DB schema, public API, or persisted event contract, run **`bodd-design-debt`** before freezing the new boundary.

### 4. Capture Current Behavior with Characterization Tests
Before changing structure, write deterministic tests exercising the chosen slice's current inputs, outputs, error paths, edge cases, and side-effect call counts:
- **Oracle Warning**: Characterization tests record *current observed behavior*, which **may include legacy bugs, rounding quirks, or accidental fallbacks**.
- For any behavior that looks suspicious, undocumented, or inconsistent:
  - Keep the characterization assertion labeled as `// CHARACTERIZATION [Q1]: confirm intended behavior` (or language equivalent).
  - List it in an **Open Questions (`[Q1]`, `[Q2]`, ...)** section for owner review—never promote an unconfirmed quirk into a normative contract without approval.

### 5. Introduce Ports & Split Persistent Boundary from Disposable `impl`
Introduce Ports (Traits / Interfaces / Protocols) at the Step 2 cut point and separate files into two lifetimes:
- **Persistent boundary** (`spec` / `conformance` / persistent test runner): domain types, error types, Port interfaces, contract Traits/Interfaces, and implementation-independent conformance tests (run against fakes/stubs injected via Ports).
  - Rust: `crates/<slice>-spec/` (`lib.rs`, `conformance.rs`) + `crates/<slice>-impl/tests/conformance.rs` (explicit `#[test]` functions, not `macro_rules!`, so static graph indexes see them).
  - TypeScript: `spec.ts` + `conformance.ts` + `gen.impl.test.ts`.
  - Python: `spec.py` + `conformance.py` + `tests/<slice>/test_impl.py`.
  - Go: `spec/` (`spec.go`, `conformance.go`) + `impl/conformance_test.go`.
  - Swift: `*Spec.swift` + `*Conformance.swift` + `*Tests.swift` (SwiftPM `lang = "swift"`, or isolated `Foundation`-only slice via `lang = "custom"` + `swiftc`; see `references/swift-conformance.md`).
  - Other languages: separate boundary/conformance files from disposable impl files and configure `lang = "custom"` + `[commands]` in `bodd.toml`.
- **Disposable implementation** (`impl`): existing legacy logic adapted to satisfy the new Port/contract with **no behavioral changes** during extraction.
- Keep existing public entry points as thin compatibility wrappers if external callers cannot be updated in this slice.

### 6. Author `bodd.toml`
Create `bodd.toml` at the project root so BoDD gates enforce the extracted boundary mechanically:

```toml
lang = "rust" # "rust", "ts", "python", "go", "swift", or "custom"

[boundary]
spec_paths = [
  "crates/<slice>-spec/",
  "crates/<slice>-impl/tests/",
  "bodd.toml",
]

[volatile]
impl_paths = [
  "crates/<slice>-impl/src/",
]

[commands]
# Required ("test") when lang = "custom"; optional overrides for preset languages.
# lint = "<strict lint/typecheck command>"
# test = "<test command>"

[gates]
# Optional codegraphen forbidden call paths ("from_sym=>target_sym").
forbid = [
  # "sym:<path>:<kind>:<from>=>sym:<path>:<kind>:<forbidden_target>",
]
# Use "slice" in brownfield repos with pre-existing legacy cycles outside the extracted slice
# so slice-level cycle checks and [gates] forbid stay active (instead of skip_codegraph = true).
codegraph_scope = "slice"
skip_codegraph = false
```

- List `bodd.toml` itself in `[boundary] spec_paths` so Phase B cannot weaken its own gate.
- Encode known invariant boundaries (such as read-only planners reaching mutating repository methods) in `[gates] forbid` using exact symbol IDs verified with `codegraphen outline`.
- Ensure `.codegraphen/` is listed in `.gitignore` before committing.

### 7. Verify Baseline, Lock, and Optionally Regenerate
1. Commit the extraction candidate (`bodd.toml`, boundary files, tests, and adapted `impl`). The gate rejects uncommitted or untracked boundary files, so it cannot run before this commit.
2. Run the boundary verification gate from the project root:
   ```bash
   cd <project-root> && <boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh
   ```
   (Or pass `--manifest path/to/bodd.toml` if the manifest is not at the root.)
3. Verify structural health when `codegraphen` is installed:
   ```bash
   codegraphen sync . --json
   codegraphen cycles --repo . --json
   codegraphen audit --repo . --json
   ```
   - With `codegraph_scope = "repo"` (clean repos): confirm dependency cycles are `[]` and `layer_order_violations` is `0`.
   - With `codegraph_scope = "slice"` (brownfield repos with pre-existing legacy cycles): confirm `verify_boundary.sh` reports zero cycles intersecting the slice and passes all `[gates] forbid` rules; record pre-existing out-of-slice cycles/violations as baseline context.
   - Inspect implementation callees (`codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved`) for Port-bypassing I/O.
4. Confirm characterization/conformance tests pass with non-zero test count.
5. If any check fails, fix it, commit, and repeat from step 2. The commit that passes is the extracted baseline; once the owner approves it, pass its SHA to Phase B as `--base <sha>`.
6. **Optional Regeneration Check**: Once `[Q1]..` questions are resolved and owner-confirmed, reset only the volatile `impl` with `<boundary-driven-dev-skill-dir>/scripts/reset_impl.sh` (or `--all --manifest bodd.toml`) and regenerate from scratch in a **fresh session** using `bodd-implementer`.

### 8. Phase C — Thin Host Wiring & Integration Smoke
After Phase B passes against the isolated slice, wire the verified slice into the host controller with minimal diff:
- Touch only thin adapter/wiring code and integration/E2E tests (never patch `impl` business logic or weaken `spec` here).
- Verify **every** lifecycle trigger path from the Host Event / Lifecycle Wiring Table (e.g., normal commit vs. alternate/live commit, cancel, reset, teardown) with an E2E test or event-trace check confirming payload fields and call ordering.
- If a host quirk breaks an assumption made in Phase A (e.g., an empty field on one commit path or a reset hook firing prematurely), stop and report `SPEC_GAP` back to Phase A.

## Output Order (Mandatory)
1. **Slice Selected & Cut Point**: Entry point(s), isolated side effects, blast radius summary, and explicitly out-of-scope modules.
2. **Open Questions (`[Q1]`, `[Q2]`, ...)**: Questionable legacy behaviors spotted during characterization awaiting owner confirmation.
3. **Host Event / Lifecycle Wiring Table** *(when stateful / host-wired)*: Host trigger, Port call, payload source, and ordering / reset point.
4. **Boundary & Port Definitions (`spec`)**: Types, errors, Ports, and contracts introduced.
5. **Characterization / Conformance Tests**: Tests added, clearly distinguishing confirmed contracts from `[Q1]..` characterization snapshots.
6. **`bodd.toml` & Verification Result**: Exact `verify_boundary.sh` (`codegraph_scope`) and `codegraphen` (`cycles`, `audit`, `forbid`) results plus baseline commit SHA.

## Guarantee Scope & Honest Limits
- Extraction and passing characterization tests prove that **observed behavior is preserved within the covered test cases** and that the new static boundary separates `spec` from `impl` without in-slice cycles or forbidden call paths.
- Passing Phase B proves isolated slice conformance only; **Phase C integration/E2E checks** are required to prove host-controller lifecycle wiring and payload population.
- Extraction does **not** prove that legacy behavior matches true business intent—legacy bugs remain preserved until flagged (`[Q1]..`), reviewed by an owner, and updated in Phase A.
- Static graph checks (`codegraphen`) do not detect value-level or business-rule contradictions; those require conformance tests and human contract review.
