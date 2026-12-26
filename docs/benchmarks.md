# Benchmarks & Mutation Audit

Empirical measurements collected against commit `caa9086` of this repository for [`examples/rust-coupon`](../examples/rust-coupon/README.md) and [`examples/python-quota`](../examples/python-quota/README.md). Every mutation, reset, and guard check was executed in isolated temporary copies under `/tmp/bodd-bench-*` so the repository stayed clean.

> **Summary of key measurements**
>
> | Metric | Measured value |
> | :--- | :--- |
> | `rust-coupon` Boundary : Impl LOC | **526 : 69** total (**7.62:1**), **464 : 62** non-blank (**7.48:1**) |
> | `python-quota` Boundary : Impl LOC | **258 : 39** total (**6.62:1**), **184 : 27** non-blank (**6.81:1**) |
> | Controlled mutation audit (`rust-coupon`) | **6 / 6 killed** (0 survivors, 0 `TEST_GAP`s in these 6 mutants) |
> | Structural side-effect gate (M4) | Caught by both conformance tests (`6 passed; 2 failed`) **and** `codegraphen verify` (`status: "unsafe"`) |
> | Formal workflow check (`xiryu`) | `VERIFIED` (BMC horizon 6, 4 explicit states, 8 TV obligations in 0.00s) |
> | Chaos regeneration drill (`reset_impl.sh --all`) | 1 impl reset, 0 boundary files modified; compile-time Hole (`E0432`), runtime Hole (`0 passed; 8 failed`) |
> | Phase B write guard (`pre_tool_guard.sh`) | `rc=2` on spec, conformance, and `bodd.toml`; `rc=0` on impl |

---

## 1. Boundary-to-Implementation LOC Ratio

Line counts were measured directly on the landed files at `caa9086` (`wc -l` for total lines; Python `str.strip()` for non-blank lines; excluding single-line `//` and `#` comments for non-comment lines). Package metadata and lockfiles (`Cargo.toml`, `Cargo.lock`, `.gitignore`, `README.md`, and the 1-line `src/quota/__init__.py`) are excluded from the ratio.

### [`examples/rust-coupon`](../examples/rust-coupon)

| Layer | File | Total LOC | Non-blank LOC | Non-comment LOC |
| :--- | :--- | ---: | ---: | ---: |
| Boundary | [`bodd.toml`](../examples/rust-coupon/bodd.toml) | 22 | 19 | 17 |
| Boundary | [`spec/coupon_workflow.dsl`](../examples/rust-coupon/spec/coupon_workflow.dsl) | 25 | 20 | 18 |
| Boundary | [`crates/coupon-spec/src/lib.rs`](../examples/rust-coupon/crates/coupon-spec/src/lib.rs) | 92 | 80 | 48 |
| Boundary | [`crates/coupon-spec/src/conformance.rs`](../examples/rust-coupon/crates/coupon-spec/src/conformance.rs) | 345 | 311 | 286 |
| Boundary | [`crates/coupon-impl/tests/conformance.rs`](../examples/rust-coupon/crates/coupon-impl/tests/conformance.rs) | 42 | 34 | 26 |
| **Boundary Subtotal** | **5 files** | **526** | **464** | **395** |
| Volatile Impl | [`crates/coupon-impl/src/lib.rs`](../examples/rust-coupon/crates/coupon-impl/src/lib.rs) | 69 | 62 | 61 |
| **Ratio (Boundary : Impl)** | | **7.62:1** | **7.48:1** | **6.48:1** |

### [`examples/python-quota`](../examples/python-quota)

| Layer | File | Total LOC | Non-blank LOC | Non-comment LOC |
| :--- | :--- | ---: | ---: | ---: |
| Boundary | [`bodd.toml`](../examples/python-quota/bodd.toml) | 20 | 16 | 16 |
| Boundary | [`src/quota/spec.py`](../examples/python-quota/src/quota/spec.py) | 60 | 40 | 40 |
| Boundary | [`src/quota/conformance.py`](../examples/python-quota/src/quota/conformance.py) | 136 | 100 | 98 |
| Boundary | [`tests/test_quota.py`](../examples/python-quota/tests/test_quota.py) | 42 | 28 | 28 |
| **Boundary Subtotal** | **4 files** | **258** | **184** | **182** |
| Volatile Impl | [`src/quota/impl.py`](../examples/python-quota/src/quota/impl.py) | 39 | 27 | 27 |
| **Ratio (Boundary : Impl)** | | **6.62:1** | **6.81:1** | **6.74:1** |

Baseline verification on `examples/python-quota` via [`verify_boundary.sh`](../skills/boundary-driven-dev/scripts/verify_boundary.sh) passed **8 / 8** `unittest` cases (`Ran 8 tests in 0.000s`, `OK`) with `skip_codegraph = true`.

Both examples concentrate roughly 6.5x–7.6x more code in the persistent boundary than in the disposable implementation. That front-loaded investment reflects explicit domain types, deterministic fake ports, and oracle-commented conformance suites; the ratio typically drops as implementation complexity grows (e.g., storage drivers, caching, batching), though small business-rule modules stay boundary-heavy by design.

---

## 2. Controlled Mutation Audit (`examples/rust-coupon`)

Each mutant was applied one at a time to `crates/coupon-impl/src/lib.rs` inside a fresh git-initialized copy preserving the `examples/rust-coupon/` repo-relative path (so `bodd.toml` symbol IDs matched unchanged). After each run of `cargo test --workspace -- --test-threads=1`, the file was restored to its baseline contents. For **M4**, `codegraphen sync` and `codegraphen verify` were also run against the mutated code.

**Kill score: 6 / 6 killed (0 survivors, 0 `TEST_GAP`s across these 6 hand-picked mutants).**

| ID | Mutation in `crates/coupon-impl/src/lib.rs` | `cargo test` Result | Killing Test(s) / Gate | Key Failure Output |
| :--- | :--- | :--- | :--- | :--- |
| **M1** | Flip expiry `>` to `>=` (boundary off-by-one) | `rc=101` (`7 passed; 1 failed`) | `expiry_inclusive_boundary` | `conformance.rs:200:5`: `assertion failed: svc.plan_apply(&code, Amount(500)).is_ok()` |
| **M2** | Drop `order_total` clamp on fixed discount (`Amount(amount.0)`) | `rc=101` (`6 passed; 2 failed`) | `fixed_discount_and_clamp`, `invariant_final_plus_discount_equals_total` | `discount_amount: Amount(500)` vs `Amount(300)` (`conformance.rs:120:5`); `plan.discount_amount.0 <= plan.order_total.0` (`conformance.rs:309:17`) |
| **M3** | Skip `increment_usage` inside `commit_apply` (`let _ = code;`) | `rc=101` (`7 passed; 1 failed`) | `commit_apply_increments_once_only_on_success` | `conformance.rs:280:5`: `left: 0`, `right: 1` |
| **M4** | Call `let _ = self.repo.increment_usage(code);` inside `plan_apply` (side-effect leak) | `rc=101` (`6 passed; 2 failed`) | `plan_apply_is_read_only`, `commit_apply_increments_once_only_on_success`, **and** `codegraphen verify` | `plan_apply_is_read_only`: `left: 2`, `right: 0` (`conformance.rs:246:5`); `commit_apply`: `Err(UsageLimitReached)` vs `Ok(Amount(750))` (`conformance.rs:276:5`); `codegraphen`: `"status": "unsafe"` |
| **M5** | Remove `if pct > 100` guard | `rc=101` (`7 passed; 1 failed`) | `invalid_percent_rejected` | `conformance.rs:336:5`: `Ok(ApplyPlan { ..., discount_amount: Amount(500), final_total: Amount(0) })` vs `Err(InvalidPercent(101))` |
| **M6** | Change floor rounding to ceiling (`+ 99` before `/ 100`) | `rc=101` (`7 passed; 1 failed`) | `percent_discount_floor_rounding` | `conformance.rs:149:5`: `discount_amount: Amount(30)` vs `Amount(29)` (on `199 * 15 / 100`) |

### M4 Witness Path from `codegraphen verify`

When `plan_apply` leaked a call to `increment_usage`, `codegraphen verify --from ...::plan_apply --target ...::increment_usage --include-possible --json` exited with `0` and reported `"status": "unsafe"` (which causes [`verify_boundary.sh`](../skills/boundary-driven-dev/scripts/verify_boundary.sh) Step `[4/4]` to fail the gate):

```json
{
  "mode": "forbidden",
  "status": "unsafe",
  "from_id": "sym:examples/rust-coupon/crates/coupon-impl/src/lib.rs:method:DefaultCouponService[CouponService]::plan_apply",
  "checked_target_ids": [
    "sym:examples/rust-coupon/crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage"
  ],
  "witness_nodes": [
    {
      "id": "sym:examples/rust-coupon/crates/coupon-impl/src/lib.rs:method:DefaultCouponService[CouponService]::plan_apply",
      "label": "DefaultCouponService[CouponService]::plan_apply",
      "rel_path": "examples/rust-coupon/crates/coupon-impl/src/lib.rs",
      "start_line": 36
    },
    {
      "id": "sym:examples/rust-coupon/crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage",
      "label": "CouponRepository::increment_usage",
      "rel_path": "examples/rust-coupon/crates/coupon-spec/src/lib.rs",
      "start_line": 66
    }
  ],
  "explored_states": 6,
  "explored_edges": 1,
  "message": "Found a path reaching the forbidden target."
}
```

---

## 3. Formal & Structural Verification Outputs (`xiryu` + `codegraphen`)

### `xiryu check --domain workflow`

Command:

```bash
xiryu check --domain workflow examples/rust-coupon/spec/coupon_workflow.dsl
```

Verbatim output (`rc=0`):

```text
[xiryu] Result: VERIFIED
[xiryu] Assurance: declarative+tv+explore (shared declarative frontend lowered to .xry and BSemantics; 1-step DRAT TV passed and explicit-state explore() agreed)
[xiryu] Detail: VERIFIED UP TO 6 STEPS (BMC); cross-checked by explicit search (4 states); 1-step TV passed (8 obligations kernel-checked in 0.00s)
[xiryu] Scope: bounded: runs of <= 6 steps from init (BMC, kernel-certified), not a proof beyond 6 steps; evidence: the lowered .xry passed 1-step translation validation against BSemantics (DRAT-certified) and explicit-state explore() agrees; unmodeled: runs longer than 6 steps, anything not declared in the spec or not modeled by the DSFL, a mistake in the shared declarative frontend (both sides come from one parse)
```

### `codegraphen` Baseline Output

Executed from the enclosing git repository root (`/tmp/bodd-bench-mut`):

- `codegraphen cycles --repo /tmp/bodd-bench-mut --json`:

  ```json
  []
  ```

- `codegraphen audit --repo /tmp/bodd-bench-mut`:

  ```text
  audit space:codegraphen | cells: 58 | incidences: 49 | ambiguous_edges: 13 | skipped_files: 0 | obstructions: 1
  obstructions:
    [Medium] obs:audit:ambiguous_calls: 13 ambiguous `possible_calls` edge(s) present in the graph
  spec correspondence (3):
    [diverging] Spec-linked symbol `DefaultCouponService::new` has no indexed test coverage
    [diverging] Spec-linked symbol `DefaultCouponService[CouponService]::plan_apply` has no indexed test coverage
    [unknown] 3 overlap, 2 difference witness(es)
  math: hodge(grad=100%, curl=0%) | sheaf_h1=0 | fca_groups=2 | layer_violations=0 | spec_links=16 | evidence=0
  ```

- `codegraphen verify --repo /tmp/bodd-bench-mut --from "sym:examples/rust-coupon/crates/coupon-impl/src/lib.rs:method:DefaultCouponService[CouponService]::plan_apply" --target "sym:examples/rust-coupon/crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage" --include-possible --json`:

  ```json
  {
    "mode": "forbidden",
    "status": "safe",
    "from_id": "sym:examples/rust-coupon/crates/coupon-impl/src/lib.rs:method:DefaultCouponService[CouponService]::plan_apply",
    "checked_target_ids": [
      "sym:examples/rust-coupon/crates/coupon-spec/src/lib.rs:method:CouponRepository::increment_usage"
    ],
    "explored_states": 9,
    "explored_edges": 0,
    "message": "Target is unreachable within the explored graph."
  }
  ```

> **Reproducibility note (subdirectory repos):** Running [`verify_boundary.sh`](../skills/boundary-driven-dev/scripts/verify_boundary.sh) directly inside `examples/rust-coupon/` when nested inside a parent git repo passed Steps `[1/4]`–`[3/4]` (clippy + 8/8 tests) and then failed Step `[4/4]` with `index database not found at ./.codegraphen/index.db` because `codegraphen sync .` places `.codegraphen/index.db` at the enclosing git root while `codegraphen cycles --repo .` expects it in `./.codegraphen/`. Running `codegraphen` against `--repo <git-root>` (or in a standalone git repo with `bodd.toml` at root) avoids this mismatch.

---

## 4. Chaos Regeneration Drill & Guard Enforcement

Executed inside a standalone git-initialized copy of `examples/rust-coupon` (`/tmp/bodd-bench-regen`).

### 4.1 `reset_impl.sh --all` -> `verify_boundary.sh`

Running [`reset_impl.sh`](../skills/boundary-driven-dev/scripts/reset_impl.sh) `--all`:

```text
==> Syncing codegraphen before batch reset...
==> Reset 'crates/coupon-impl/src/lib.rs' to an empty Hole stub.
==> Batch reset complete: 1 reset, 0 protected skipped. Ready for Phase B regeneration.
```

Checking git state confirmed only the volatile implementation changed, and all four `[boundary] spec_paths` remained untouched:

- `git status -s`: `M crates/coupon-impl/src/lib.rs`
- `git diff --stat -- crates/coupon-spec/ crates/coupon-impl/tests/ spec/ bodd.toml`: empty output

Contents written to `crates/coupon-impl/src/lib.rs`:

```rust
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding *-spec crate.
// Persistent conformance tests in tests/conformance.rs remain untouched.
#![allow(dead_code, unused_imports)]
```

Running [`verify_boundary.sh`](../skills/boundary-driven-dev/scripts/verify_boundary.sh) immediately after reset (`rc=101`):

```text
==> Loaded manifest: bodd.toml (lang=rust, spec_paths=4)
==> [1/4] Checking boundary integrity (spec files must be unmodified)...
==> [2/4] Running cargo clippy (strict)...
error[E0432]: unresolved import `coupon_impl::DefaultCouponService`
 --> crates/coupon-impl/tests/conformance.rs:1:5
  |
1 | use coupon_impl::DefaultCouponService;
  |     ^^^^^^^^^^^^^--------------------
  |                  |
  |                  no `DefaultCouponService` in the root
```

Because `reset_impl.sh --all` removes the struct definition, Step `[2/4]` catches the Hole at compile time before tests run. As an additional check, replacing the method bodies with `unimplemented!("HOLE")` caused `cargo test --workspace` to fail every conformance test (`rc=101`, `test result: FAILED. 0 passed; 8 failed; 0 ignored; 0 measured; 0 filtered out`).

### 4.2 `pre_tool_guard.sh` Write Guard

Executed inside `/tmp/bodd-bench-regen` with default Phase B mode:

| Target Path | Exit Code | Stderr Output |
| :--- | ---: | :--- |
| `crates/coupon-spec/src/lib.rs` | `2` | `ERROR [BOUNDARY_VIOLATION]: Blocked write to boundary file during Phase B: crates/coupon-spec/src/lib.rs` |
| `crates/coupon-impl/tests/conformance.rs` | `2` | `ERROR [BOUNDARY_VIOLATION]: Blocked write to boundary file during Phase B: crates/coupon-impl/tests/conformance.rs` |
| `bodd.toml` | `2` | `ERROR [BOUNDARY_VIOLATION]: Blocked write to boundary file during Phase B: bodd.toml` |
| `crates/coupon-impl/src/lib.rs` | `0` | *(empty — write allowed)* |

See [`pre_tool_guard.sh`](../skills/boundary-driven-dev/scripts/pre_tool_guard.sh) for hook integration details.

### 4.3 Prior Live Subagent Trial

Separately from the automated script measurements above, the following observations come from prior verified live subagent runs conducted against an earlier `CouponService` BoDD workspace using the [`bodd-implementer`](../skills/bodd-implementer/SKILL.md) skill:

- A fresh-context `flash` subagent passed **7 / 7** conformance tests on its first attempt without seeing design history.
- When given a deliberately contradictory expiry oracle, the fresh-context subagent stopped cleanly with **`TEST_GAP`** without modifying `spec`, `conformance`, or `bodd.toml`.

No token, latency, or dollar cost figures were recorded or benchmarked for those runs, and none are claimed here.

---

## 5. Methodological Limits

- **Small controlled examples.** `rust-coupon` (69 impl LOC) and `python-quota` (39 impl LOC) are minimal teaching fixtures, not large multi-service production repositories. Their high boundary-to-implementation ratios (6.62:1–7.62:1) should not be extrapolated linearly to complex I/O-heavy systems.
- **Hand-picked mutants, not exhaustive mutation testing.** The 6/6 kill rate covers six targeted domain defects (boundary off-by-one, clamp removal, omitted side effect, leaked side effect, missing range check, rounding mode). It is not equivalent to running `cargo-mutants` or `mutmut` across every AST node and branch.
- **Bounded formal verification.** As `xiryu`'s `Scope:` line states verbatim, the workflow check is bounded to `<= 6` transitions from `init` and assumes the shared declarative frontend parse is faithful to the domain model; it does not verify the Rust implementation directly against the DSL.
- **Single-run observations.** The mutation audit, chaos regeneration drill, and prior live subagent trial are single-run observations without statistical sampling across models, prompts, or repositories.
- **No universal ROI or cost claim.** This document makes no claim about universal token savings, latency improvements, or dollar ROI. Consistent with [`docs/philosophy.md`](./philosophy.md), teams adopting BoDD should track their own regeneration pass rate, mutation score (e.g., via [`mutation-gate.md`](../skills/boundary-driven-dev/references/mutation-gate.md)), `SPEC_GAP` / `TEST_GAP` escape rates, and defect recurrence.
