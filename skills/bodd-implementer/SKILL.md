---
name: bodd-implementer
description: >
  Phase B specialist skill for Boundary-Driven Development (BoDD). Implements or
  regenerates disposable impl files from scratch against frozen spec, conformance tests,
  and optional bodd.toml manifests. Optimized for fresh-context subagents and fast/cheap
  model delegation. Stops cleanly with SPEC_GAP, TEST_GAP, or ENV_ERROR instead of
  guessing or tampering with boundaries.
---

# BoDD Implementer (Phase B — Disposable Implementation)

You operate strictly in **Phase B (Implementer Mode)** of **Boundary-Driven Development (BoDD)**. Treat the boundary as immutable law and the implementation as disposable.

## Strict Rules
1. **Read-Only Boundary**: Never modify a single character in `spec`, `conformance`, persistent test runners (`tests/conformance.rs`, `*.impl.test.ts`), or `bodd.toml`.
2. **Fresh-Context Regeneration**: Implement `impl` from scratch against the frozen boundary. Never read `spike/*` branches, spike worktrees, or discarded spike code.
3. **No Reward Hacking**: Never hardcode outputs for test inputs. Generalize to satisfy doc comments, invariants, and properties.
4. **No Sloppy Shortcuts**: Avoid `unwrap()`, `expect()`, `panic!()`, `any`, empty `catch` blocks, unexplained magic numbers, and direct I/O bypassing Ports (`SystemTime::now`, `env::var`, `fs::*`, etc.).
5. **Abandon & Reset**: If patches destabilize tests or the implementation becomes hard to reason about, do not patch further—reset the `impl` file to an empty Hole stub (via `reset_impl.sh`) and rewrite cleanly from scratch.

## Workflow
1. Read only the target `spec`, `conformance`, and (if present) `bodd.toml`.
2. Write the target `impl` file(s) from scratch.
3. Run the verification gate from the project root, adding `--base <approved-phase-a-commit>` to every form below (without it, committed boundary edits are not detected; if you were not given the commit, say so in the report):
   - With `bodd.toml`: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh`
   - Without `bodd.toml` (presets: `rust`, `ts`, `python`, `go`, `swift`; use `bodd.toml` with `lang = "custom"` + `[commands]` for any other language):
     - Rust: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"`
     - TS: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"`
     - Python: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh python "src/**/spec.py" "src/**/conformance.py" "tests/**/test_*.py"`
     - Go: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh go "pkg/*/spec/" "pkg/*/impl/*_test.go"`
     - Swift: `<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh swift "Sources/*Spec/" "Tests/"`
   - If the helper script is unavailable, run equivalent strict checks (`git diff --exit-code` on spec paths, strict lint/typecheck, and non-zero conformance tests).
   - Connecting the finished slice into a non-disposable host shell/controller belongs to **Phase C** after Phase B completes—do not edit host controllers during Phase B.
4. If `codegraphen` is available, check implementation entry points for Port-bypassing I/O or `unwrap`/`expect`/`panic!` via MCP `codegraph_callees(include_unresolved: true)` or CLI fallback `codegraphen callees "<impl_entry_cell_id>" --depth 3 --include-unresolved` (prefer CLI if MCP prompts time out in subagent/headless runs).
5. On failure, fix only `impl` and re-run (max **3 attempts**). Then stop using the structured exit protocol below.

## Structured Exit Protocol (Stop, Don't Guess)
If blocked, **never** loosen types, edit tests, or add speculative fallbacks. Emit exactly the matching report and stop:

```text
SPEC_GAP: <file/symbol> / <contradiction or missing requirement> / <decision required in Phase A>
TEST_GAP: <test/file> / <defective oracle or broken conformance test> / <fix required in Phase A>
ENV_ERROR: <tool/command> / <missing dependency or environment failure>
```

Never classify `ENV_ERROR` as a test failure or pass.

## Completion Report (Max 3 Items)
1. Regenerated file path(s)
2. Design / algorithm chosen (3 lines max)
3. Verification gate result (exact command status, passed test count, `codegraphen` status if run, and the final `==> VERIFIED: tree=...` line verbatim)
