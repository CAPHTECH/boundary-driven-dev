# boundary-driven-dev

> **Persistent Boundaries, Disposable Implementations**

An Agent Skill that prevents AI agents from silently filling in ambiguous requirements ("omniscient mode") by separating **persistent boundaries** (types, Ports, conformance tests) from **disposable implementations** that can be reset to an empty Hole stub and regenerated from scratch at any time.

## Core Pillars

1. **Ambiguity-First Spec** — List unspecified behavior, edge cases, and error handling upfront as `[Q1]`, `[Q2]`, ... and forbid guessing.
2. **Hole Stubbing & Regeneration** — Start implementations as empty stubs (Hole), and reset them with `reset_impl.sh` to regenerate from scratch instead of making patchwork edits.
3. **Conformance & Graph Gates** — Mechanically verify unmodified boundaries, non-zero executed tests, zero dependency cycles, and no side-effect leaks using conformance tests and optional structural analysis ([`codegraphen`](https://github.com/CAPHTECH/codegraphen)).
4. **`SPEC_GAP` Escape Hatch** — When contracts contradict each other or requirements are missing, stop immediately instead of hiding it in the implementation and hand back to Phase A (boundary design).

---

## Workflow (Strict Phase A / Phase B Separation)

| Mode | Goal | Editable Scope |
| --- | --- | --- |
| **Phase A (Architect)** | Surface open questions `[Q1]..`, define boundaries, isolate Ports, write conformance tests | `*-spec/` (initial setup only: empty `*-impl` stub and persistent test runner) |
| **Phase B (Implementer)** | Implement or regenerate from scratch against finalized `spec` (**separate session / subagent recommended**) | `*-impl/src/` (or `*.impl.ts`) only; `spec` and conformance tests are read-only |

Once all `[Q1]..` from Phase A are resolved, lock the baseline with `git commit` and start Phase B.

---

## Installation

### `npx skills`
```bash
npx skills add CAPHTECH/boundary-driven-dev
```

### Antigravity (Global / Workspace)
```bash
# Global
git clone https://github.com/CAPHTECH/boundary-driven-dev.git ~/.gemini/config/skills/boundary-driven-dev

# Workspace-scoped
git clone https://github.com/CAPHTECH/boundary-driven-dev.git .agents/skills/boundary-driven-dev
```

### Claude Code
```bash
git clone https://github.com/CAPHTECH/boundary-driven-dev.git ~/.claude/skills/boundary-driven-dev
```

### Codex
```bash
git clone https://github.com/CAPHTECH/boundary-driven-dev.git ~/.codex/skills/boundary-driven-dev
```

---

## Quickstart (Verification & Reset Scripts)

Run the scripts **from the target project root**, invoking them from the installed skill directory.

```bash
# Rust (boundary integrity + clippy + 0-test guard + optional codegraphen gate)
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"

# TypeScript
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"

# Reset an implementation file to an empty Hole stub for regeneration (protects spec / conformance / tests)
<skill-dir>/scripts/reset_impl.sh crates/coupon-impl/src/lib.rs
```

### Environment Variables (`verify_boundary.sh`)
- `SKIP_CODEGRAPH=1`: Explicitly skip the `codegraphen` structural gate (Step `[4/4]`); auto-skipped when `codegraphen` is not installed.
- `CODEGRAPH_FORBID="from=>target;..."`: Check forbidden call paths with `codegraphen verify --include-possible --json`.

---

## Optional: `codegraphen` Integration

Pairing this skill with [`codegraphen`](https://github.com/CAPHTECH/codegraphen) (v0.15.0+) catches structural violations and side-effect leaks that conformance tests alone cannot detect:

- **Phase A (Brownfield)**: Use `codegraph_cut` to locate the minimal cut point for introducing a Port, and `codegraph_impact` to estimate blast radius.
- **Phase B (Gate)**: Step `[4/4]` of `verify_boundary.sh` automatically checks dependency cycles, layer violations, and forbidden call paths (`CODEGRAPH_FORBID`).
- **Side-Effect Leak Check**: Use `codegraph_callees(include_unresolved: true)` to catch direct calls such as `SystemTime::now` or `env::var` that slip past tests.

See [references/codegraphen-integration.md](./references/codegraphen-integration.md) for details.

---

## Self-Test

```bash
./tests/test_scripts.sh
```
Tests Rust and TypeScript boundary edits, 0-test rejection, `reset_impl.sh` guards, and (when `codegraphen` is installed) `CODEGRAPH_FORBID` inside an isolated temporary directory.

---

## Directory Layout

| Path | Purpose |
| --- | --- |
| [SKILL.md](./SKILL.md) | Core skill definition (Mode Routing, Phase A/B rules, workflow) |
| [references/rust-conformance.md](./references/rust-conformance.md) | Rust workspace layout and persistent `tests/conformance.rs` pattern |
| [references/ts-conformance.md](./references/ts-conformance.md) | TypeScript / Vitest layout pattern |
| [references/codegraphen-integration.md](./references/codegraphen-integration.md) | `codegraphen` integration recipes and known caveats |
| [scripts/verify_boundary.sh](./scripts/verify_boundary.sh) | Phase B verification gate (boundary integrity, lint, tests, `codegraphen`) |
| [scripts/reset_impl.sh](./scripts/reset_impl.sh) | Guarded `impl` reset script |
| [tests/test_scripts.sh](./tests/test_scripts.sh) | Script regression self-test suite (Rust / TS / `codegraphen`) |
| [LICENSE](./LICENSE) | MIT License |
