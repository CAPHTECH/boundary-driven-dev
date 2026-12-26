# Mutation Gate Guide

Mutation testing validates the **Phase A boundary itself**, not just the current `impl`. It injects small faults (mutants) into volatile implementation code and checks whether the frozen `conformance` suite fails.

- **Killed mutant**: at least one conformance test failed. The boundary caught the fault.
- **Surviving mutant**: all conformance tests still passed after breaking `impl`.

> **Core rule**: Treat a surviving mutant as a **`TEST_GAP` in Phase A**, never as an `impl` bug to patch silently. Strengthen the conformance suite (or types / invariants), re-lock the boundary, then re-run verification.

---

## Golden Rules

1. **Mutate volatile `impl` only.** Never run mutation tools against `spec/`, `*-spec/`, or `conformance` files.
2. **Run after `verify_boundary.sh` passes.** Mutation testing requires a green baseline; otherwise every mutant looks "killed".
3. **Keep runs scoped and fast.** Target the changed module or package rather than the entire workspace on every PR.
4. **Classify every survivor.** Mark each survivor as one of:
   - `TEST_GAP`: missing edge case, boundary condition, error branch, or invariant assertion -> escalate to Phase A.
   - **Equivalent mutant**: fault cannot change observable behavior (for example, `x + 0` vs `x - 0` or dead formatting code) -> ignore or simplify.
   - **Dead / redundant code**: unreachable branch in `impl` -> remove during Phase B regeneration or simplify the spec.

---

## Rust (`cargo-mutants`)

Install:

```bash
cargo install --locked cargo-mutants
```

Run against the volatile impl crate only:

```bash
cargo mutants --package demo-impl -- --test conformance
```

Narrow to a single file or changed lines:

```bash
cargo mutants --package demo-impl --file crates/demo-impl/src/lib.rs
cargo mutants --in-diff <(git diff main) --package demo-impl
```

Check `mutants.out/missed.txt` for surviving mutants. If a missed mutant flips `<=` to `<` on an expiry boundary or replaces a discount formula with `0`, report a `TEST_GAP` and add an exact boundary test in `crates/demo-spec/src/conformance.rs`.

---

## TypeScript (`@stryker-mutator/core`)

Install in devDependencies:

```bash
npm install --save-dev @stryker-mutator/core @stryker-mutator/vitest-runner
```

Minimal `stryker.config.json` (scoped to volatile impl files):

```json
{
  "testRunner": "vitest",
  "mutate": [
    "src/**/*.impl.ts",
    "!src/**/*.test.ts",
    "!src/**/spec.ts",
    "!src/**/conformance.ts"
  ],
  "thresholds": { "high": 80, "low": 60, "break": null }
}
```

Run:

```bash
npx stryker run
```

Review surviving mutants in `reports/mutation/mutation.html` (or console summary). Add missing assertions to `conformance.ts` in Phase A.

---

## Python (`mutmut`)

Install:

```bash
pip install mutmut
```

Run against the volatile impl module only:

```bash
mutmut run --paths-to-mutate=src/quota/impl.py
mutmut results
mutmut show <mutant-id>
```

Keep `spec.py`, `conformance.py`, and `tests/` outside `--paths-to-mutate`. Re-run `python3 -m pytest` (or `python3 -m unittest discover -s tests -v`) as the baseline before starting `mutmut`.

---

## Lightweight Scripted Mutation Auditing

When heavy mutation tools are unavailable (for example, Go, custom languages, or offline CI), apply a short checklist of high-signal manual or scripted mutations on a disposable copy of `impl`:

1. **Boundary flip**: change `<=` to `<`, `>=` to `>`, or `==` to `!=`.
2. **Off-by-one**: change `+ 1` / `- 1` or clamp bounds (`min`/`max`).
3. **Return stub**: replace a pure return value with a constant (`0`, `""`, `None`, `Ok(default)`).
4. **Drop side-effect guard**: remove an error early-return or call a mutating Port method twice.
5. **Negate condition**: invert an `if` branch covering validation or quota checks.

Example workflow on a temporary branch or scratch copy:

```bash
# 1. Confirm green baseline
<skill-dir>/scripts/verify_boundary.sh

# 2. Apply one targeted fault to volatile impl (never touch spec/tests)
# 3. Run the conformance suite (skip boundary-diff check while testing the fault)
cargo test --package demo-impl --test conformance   # expect NON-ZERO exit

# 4. Restore impl immediately
git checkout -- crates/demo-impl/src/lib.rs
```

If step 3 exits `0`, record the exact mutation and line as a `TEST_GAP` and hand it back to Phase A.

---

## Reporting a `TEST_GAP`

Use a concise, reproducible report so Phase A can close the gap cleanly:

```text
TEST_GAP: <impl_file>:<line> — mutant `<original>` -> `<mutated>` survived conformance suite
Suggested Phase A assertion: <minimal input + expected output/invariant>
```

Do not patch `impl` to satisfy mutation metrics. The goal is a conformance suite strong enough that regenerating `impl` from scratch cannot pass with subtle bugs.
