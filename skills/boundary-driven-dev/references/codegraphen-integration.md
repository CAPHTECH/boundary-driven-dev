# `codegraphen` Integration Reference (v0.15.0+)

A guide for strengthening `boundary-driven-dev` boundary design, regeneration, and side-effect isolation using `codegraphen` code graph analysis and invariant verification.

> **Adoption guidance**: For small greenfield crates (~100 lines), steps `[1/4]` through `[3/4]` of `verify_boundary.sh` are often enough. `codegraphen` provides the most value for **brownfield boundary extraction (Phase A)**, **multi-crate workspaces**, and **preventing boundary drift over time**.

---

## Prerequisites
- Add `.codegraphen/` to `.gitignore` (because `index.db` is created at the repository root).
- Usable via either the CLI or the `codegraphen` MCP server.

---

## Stage-by-Stage Recipes

### 1. Phase A (Brownfield Adoption & Resolving `SPEC_GAP`)
Understand the structure at low token cost before reading full implementations, then cut Port / Trait boundaries.

| Goal | MCP Tool | CLI Example |
| --- | --- | --- |
| Survey overall structure & signatures | `codegraph_overview(level: "symbols", signatures_only: true, budget: 25)` | `codegraphen overview --level symbols --signatures --budget 25` |
| Find minimal cut point for Port / Trait boundary | `codegraph_cut(from: "<entry>", to: "<side_effect>")` | `codegraphen cut <entry> <side_effect>` |
| Estimate blast radius of boundary / `SPEC_GAP` changes | `codegraph_impact(target: "<sym>", summary: true, tests_minimal: true)` | `codegraphen impact <sym> --summary --tests-minimal` |
| Check for existing dependency cycles | `codegraph_cycles()` | `codegraphen cycles` |

### 2. Phase B (Verification Gate & Detecting Side-Effect Leaks)
Step `[4/4]` of `scripts/verify_boundary.sh` runs the following automatically (auto-skipped when `codegraphen` is not installed; explicitly skippable with `SKIP_CODEGRAPH=1`). If forbid rules are declared, a skipped or missing `codegraphen` fails the gate unless `ALLOW_UNCHECKED_FORBID=1` is set, in which case the result is recorded as `forbid=unchecked`:

1. `codegraphen sync . --json` — Refresh the graph index.
2. `codegraphen cycles --repo . --json` — Fail if dependency cycles are not `[]` (or, under `codegraph_scope = "slice"`, fail only on cycles intersecting the target slice).
3. `codegraphen audit --repo . --json` — Fail if `layer_order_violations` is non-zero (in `slice` mode on `codegraphen 0.16.0`, logged as non-blocking until native `--path` support lands).
4. `codegraphen diff-impact --repo . --git-diff --summary` — Print blast radius and health summary for the current diff.
5. When `CODEGRAPH_FORBID` or `[gates] forbid` is set — Run `codegraphen verify --from <FROM> --target <TARGET> --include-possible --json` and fail if any forbidden call path is not `"safe"`.

**Brownfield slice scoping (`codegraph_scope = "slice"` / `CODEGRAPH_SCOPE=slice`)**:
In brownfield repositories with pre-existing dependency cycles outside the extracted BoDD slice, prefer `codegraph_scope = "slice"` over `skip_codegraph = true` so slice-level cycle checks and `[gates] forbid` stay active:
```toml
[gates]
codegraph_scope = "slice" # "repo" (default) or "slice"
codegraph_scope_mode = "intersecting" # "intersecting" (default) or "closed" (requires codegraphen v0.17.0+)
# Optional explicit globs; defaults to [boundary] spec_paths + [volatile] impl_paths
# scope_paths = ["Sources/Dict/", "Tests/DictTests/"]
forbid = [
  "sym:Sources/Dict/DictionarySuggestionPolicy.swift:function:evaluate=>sym:Sources/Host/InputController.swift:method:InputController::commit",
]
skip_codegraph = false
```
- **Native scoping (`codegraphen v0.17.0+`)**: Resolved in `CAPHTECH/codegraphen#26`. `verify_boundary.sh` detects `--path` and `--scope-mode` via `--help` and invokes `codegraphen cycles` / `audit` natively with `--path <glob>... --scope-mode intersecting|closed`, avoiding legacy `--max-cycles` truncation and scoping `layer_order_violations` to the slice.
- **Fallback (`codegraphen <= 0.16.0`)**: When `--path` is not available, `verify_boundary.sh` queries `cycles --max-cycles 200 --json`, filters cycles whose `vertex_cell_ids` intersect the slice globs (warning if the 200-cycle cap is hit or if `closed` mode is requested), and logs repo-wide `layer_order_violations` as non-blocking while strictly enforcing every `[gates] forbid` rule.

**Example forbidden call path (`CODEGRAPH_FORBID`)**:
```bash
cd <project-root> && \
CODEGRAPH_FORBID="sym:crates/coupon-impl/src/lib.rs:function:build_apply_plan=>sym:crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage" \
  <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
```
Separate multiple rules with `;` or newlines.

**Unresolved stdlib / external I/O leak check (before completing Phase B)**:
External dependencies such as `SystemTime::now`, `env::var`, and `fs::*` appear as `unresolved` edges. Always inspect them before finishing Phase B:
- MCP: `codegraph_callees(target: "<impl_entry_cell_id>", depth: 3, include_unresolved: true)`
- CLI: `codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved`

### 3. Pre-Reset (Regenerability Check before `<skill-dir>/scripts/reset_impl.sh`)
Before discarding `*-impl`, confirm no external crate bypasses `*-spec` to depend directly on `*-impl` internals:
- MCP: `codegraph_callers(target: "<impl_symbol>")` / `codegraph_scenario(mode: "what-if", target: "<impl_symbol>")`
- CLI: `codegraphen callers "<impl_symbol>"` / `codegraphen scenario --mode what-if --target "<impl_symbol>"`

---

## Known Caveats in `codegraphen 0.15.0` (Verified)

1. **`verify` exits with code `0` even when status is `unsafe`**
   - Always inspect `"status": "safe"` / `"unsafe"` in the `--json` output (`verify_boundary.sh` already handles this).
2. **`verify --before` checks call-graph reachability, not statement order within a function**
   - When a single function calls both `build_plan()` and `commit_plan()` in sequence, a direct edge to `commit_plan` exists, so `--before` reports `VIOLATED`. Express phase separation as a forbidden reachability rule instead (e.g., `build_plan` must not reach `increment_usage`).
3. **`macro_rules!`-generated tests are not expanded in the static index**
   - In Rust, write explicit `#[test]` functions in `tests/conformance.rs` so they appear in `codegraphen` test-coverage analysis and minimal test plans (see `references/rust-conformance.md`).
4. **Calls through Traits / Interfaces often report `open_with_obstructions`**
   - Increased `possible_calls` / `implements_method` edges are expected in Port-heavy designs. Use `codegraph_resolve` or `codegraph_evidence(action: "lsp-resolve")` when resolution is needed.
5. **Value-level and business-rule contradictions are not detected**
   - For example, contradictions like whether `now == expires_at` returns `Ok` or `Err(Expired)` must be caught by conformance tests (and Phase B stopping with `SPEC_GAP`), not by `codegraphen`.
