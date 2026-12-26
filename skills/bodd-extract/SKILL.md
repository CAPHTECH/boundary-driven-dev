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

### 3. Pick One Module Slice
Choose **one** cohesive slice with:
- Clear entry point(s) and bounded side-effect surface (from Step 2).
- Manageable blast radius.
- High change frequency, defect cost, or AI-maintenance risk.

Record out-of-scope modules explicitly and leave them untouched. If an opaque external API or undocumented legacy protocol makes the seam impossible to determine on paper and expensive to reverse, run a timeboxed throwaway **Phase 0 Spike** on a `spike/<topic>` branch first.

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
  - Other languages: separate boundary/conformance files from disposable impl files and configure `lang = "custom"` + `[commands]` in `bodd.toml`.
- **Disposable implementation** (`impl`): existing legacy logic adapted to satisfy the new Port/contract with **no behavioral changes** during extraction.
- Keep existing public entry points as thin compatibility wrappers if external callers cannot be updated in this slice.

### 6. Author `bodd.toml`
Create `bodd.toml` at the project root so BoDD gates enforce the extracted boundary mechanically:

```toml
lang = "rust" # "rust", "ts", "python", "go", or "custom"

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
skip_codegraph = false
```

- List `bodd.toml` itself in `[boundary] spec_paths` so Phase B cannot weaken its own gate.
- Encode known invariant boundaries (such as read-only planners reaching mutating repository methods) in `[gates] forbid` using exact symbol IDs verified with `codegraphen outline`.
- Ensure `.codegraphen/` is listed in `.gitignore` before committing.

### 7. Verify Baseline, Lock, and Optionally Regenerate
1. Run the boundary verification gate from the project root:
   ```bash
   cd <project-root> && <boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh
   ```
   (Or pass `--manifest path/to/bodd.toml` if the manifest is not at the root.)
2. Verify structural health when `codegraphen` is installed:
   ```bash
   codegraphen sync . --json
   codegraphen cycles --repo . --json
   codegraphen audit --repo . --json
   ```
   Confirm dependency cycles are `[]` and `layer_order_violations` is `0`. Inspect implementation callees (`codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved`) for Port-bypassing I/O.
3. Confirm characterization/conformance tests pass with non-zero test count.
4. Lock the extracted baseline with `git commit` (including `bodd.toml`, boundary files, tests, and adapted `impl`).
5. **Optional Regeneration Check**: Once `[Q1]..` questions are resolved and owner-confirmed, reset only the volatile `impl` with `<boundary-driven-dev-skill-dir>/scripts/reset_impl.sh` (or `--all --manifest bodd.toml`) and regenerate from scratch in a **fresh session** using `bodd-implementer`.

## Output Order (Mandatory)
1. **Slice Selected & Cut Point**: Entry point(s), isolated side effects, blast radius summary, and explicitly out-of-scope modules.
2. **Open Questions (`[Q1]`, `[Q2]`, ...)**: Questionable legacy behaviors spotted during characterization awaiting owner confirmation.
3. **Boundary & Port Definitions (`spec`)**: Types, errors, Ports, and contracts introduced.
4. **Characterization / Conformance Tests**: Tests added, clearly distinguishing confirmed contracts from `[Q1]..` characterization snapshots.
5. **`bodd.toml` & Verification Result**: Exact `verify_boundary.sh` and `codegraphen` (`cycles`, `audit`, `forbid`) results plus baseline commit SHA (or readiness to commit).

## Guarantee Scope & Honest Limits
- Extraction and passing characterization tests prove that **observed behavior is preserved within the covered test cases** and that the new static boundary separates `spec` from `impl` without cycles or forbidden call paths.
- Extraction does **not** prove that legacy behavior matches true business intent—legacy bugs remain preserved until flagged (`[Q1]..`), reviewed by an owner, and updated in Phase A.
- Static graph checks (`codegraphen`) do not detect value-level or business-rule contradictions; those require conformance tests and human contract review.
