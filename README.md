# boundary-driven-dev

> **Persistent Boundaries, Disposable Implementations**

**Docs & Walkthrough:** [English Site](https://caphtech.github.io/boundary-driven-dev/) | [Japanese Site](https://caphtech.github.io/boundary-driven-dev/ja/) | [Benchmarks & Mutation Audit](./docs/benchmarks.md)

An Agent Skill for **Boundary-Driven Development (BoDD)** that prevents AI agents from silently filling in ambiguous requirements ("omniscient mode") by separating **persistent boundaries** (types, Ports, conformance tests) from **disposable implementations** that can be reset to an empty Hole stub and regenerated from scratch at any time.

## Core Pillars

1. **Ambiguity-First Spec** — List unspecified behavior, edge cases, and error handling upfront as `[Q1]`, `[Q2]`, ... and forbid guessing.
2. **Hole Stubbing & Regeneration** — Start implementations as empty stubs (Hole), and reset them with `reset_impl.sh` to regenerate from scratch instead of making patchwork edits.
3. **Conformance & Graph Gates** — Mechanically verify unmodified boundaries, non-zero executed tests, zero dependency cycles, and no side-effect leaks using conformance tests and optional structural analysis ([`codegraphen`](https://github.com/CAPHTECH/codegraphen)).
4. **`SPEC_GAP` Escape Hatch** — When contracts contradict each other or requirements are missing, stop immediately instead of hiding it in the implementation and hand back to Phase A (boundary design).

For the full rationale and design philosophy behind these pillars, see [docs/philosophy.md](./docs/philosophy.md).

---

## Workflow (Strict Phase Separation)

| Mode | Goal | Editable Scope |
| --- | --- | --- |
| **Phase 0 (Spike, Optional)** | Answer hard-to-reverse runtime unknowns with a timeboxed, throwaway experiment | Disposable `spike/<topic>` branch/worktree only (never merged) |
| **Pre-Phase A / Boundary Review (`bodd-design-debt`, Optional)** | Stress-test irreversible DB/API/state/event/service boundaries against future changes & information loss (`xiryu` + HigherGraphen MCP) | Temporary exploratory models/reviews only (hands off `Commit Now / Preserve Facts / Defer / [Q1]..` to Phase A) |
| **Phase A (Architect)** | Surface open questions `[Q1]..`, define boundaries, isolate Ports, write conformance tests & optional `bodd.toml` | `*-spec/` (plus `bodd.toml` and initial empty `*-impl` stub / persistent runner) |
| **Phase B (Implementer)** | Implement or regenerate from scratch against frozen `spec` (**separate fresh session / subagent recommended**) | `*-impl/src/` (or `*.impl.ts`) only; `spec`, tests, and `bodd.toml` are read-only |
| **Phase C (Wiring, Optional)** | Connect a verified Phase B slice into a non-disposable host shell (controller/router/UI lifecycle) | Thin host adapter/wiring + integration/E2E tests only (no `impl` business-rule patches or `spec` edits) |

Once all `[Q1]..` from Phase A are resolved, lock the baseline with `git commit` and start Phase B. If Phase B hits a contradiction, broken oracle, or environment failure, it stops cleanly with `SPEC_GAP`, `TEST_GAP`, or `ENV_ERROR`.

---

## Skills Included

This repository ships six composable skills under `./skills/`:

| Skill | Purpose | Recommended Model |
| --- | --- | --- |
| [`boundary-driven-dev`](./skills/boundary-driven-dev/SKILL.md) | Full BoDD workflow (Phase 0 / A / B / C routing, references, scripts, hooks, `bodd.toml.example`) | Any |
| [`bodd-design-debt`](./skills/bodd-design-debt/SKILL.md) | Pre-Phase A & boundary-evolution design-debt review (future scenarios, info-loss & regret/VoI via `xiryu` + HigherGraphen MCP) | High-reasoning model |
| [`bodd-architect`](./skills/bodd-architect/SKILL.md) | Standalone Phase A specialist (greenfield boundary design, Oracle discipline, `[Q1]..`, `bodd.toml`) | High-reasoning model |
| [`bodd-extract`](./skills/bodd-extract/SKILL.md) | Standalone brownfield extraction specialist (slice isolation, characterization tests, Ports, `bodd.toml`) | High-reasoning model |
| [`bodd-incident`](./skills/bodd-incident/SKILL.md) | Standalone incident-to-conformance ops specialist (triage, repro promotion, authority guard, reset & regen) | Any / high-reasoning for triage |
| [`bodd-implementer`](./skills/bodd-implementer/SKILL.md) | Standalone, ultra-lean Phase B specialist (fresh-context zero-based implementation) | Fast / lower-cost model (**model arbitrage**) |

---

## Installation

### `npx skills`
```bash
# Install all skills in this repository
npx skills add CAPHTECH/boundary-driven-dev

# Or install an individual skill
npx skills add CAPHTECH/boundary-driven-dev --skill bodd-design-debt
npx skills add CAPHTECH/boundary-driven-dev --skill bodd-architect
npx skills add CAPHTECH/boundary-driven-dev --skill bodd-extract
npx skills add CAPHTECH/boundary-driven-dev --skill bodd-incident
npx skills add CAPHTECH/boundary-driven-dev --skill bodd-implementer
```

### Manual Install (Clone & Symlink)

Because the skills live under `skills/` for multi-skill scalability, clone the repository once and symlink the skill(s) you want into your agent's skills directory:

```bash
git clone https://github.com/CAPHTECH/boundary-driven-dev.git
cd boundary-driven-dev

# Antigravity (Global)
ln -sfn "$(pwd)/skills/boundary-driven-dev" ~/.gemini/config/skills/boundary-driven-dev
ln -sfn "$(pwd)/skills/bodd-design-debt" ~/.gemini/config/skills/bodd-design-debt
ln -sfn "$(pwd)/skills/bodd-architect" ~/.gemini/config/skills/bodd-architect
ln -sfn "$(pwd)/skills/bodd-extract" ~/.gemini/config/skills/bodd-extract
ln -sfn "$(pwd)/skills/bodd-incident" ~/.gemini/config/skills/bodd-incident
ln -sfn "$(pwd)/skills/bodd-implementer" ~/.gemini/config/skills/bodd-implementer

# Antigravity (Workspace-scoped)
ln -sfn "$(pwd)/skills/boundary-driven-dev" <project-root>/.agents/skills/boundary-driven-dev

# Agent Skills (~/.agents/skills)
ln -sfn "$(pwd)/skills/boundary-driven-dev" ~/.agents/skills/boundary-driven-dev
ln -sfn "$(pwd)/skills/bodd-design-debt" ~/.agents/skills/bodd-design-debt
ln -sfn "$(pwd)/skills/bodd-architect" ~/.agents/skills/bodd-architect
ln -sfn "$(pwd)/skills/bodd-extract" ~/.agents/skills/bodd-extract
ln -sfn "$(pwd)/skills/bodd-incident" ~/.agents/skills/bodd-incident
ln -sfn "$(pwd)/skills/bodd-implementer" ~/.agents/skills/bodd-implementer

# Claude Code
ln -sfn "$(pwd)/skills/boundary-driven-dev" ~/.claude/skills/boundary-driven-dev
ln -sfn "$(pwd)/skills/bodd-design-debt" ~/.claude/skills/bodd-design-debt
ln -sfn "$(pwd)/skills/bodd-architect" ~/.claude/skills/bodd-architect
ln -sfn "$(pwd)/skills/bodd-extract" ~/.claude/skills/bodd-extract
ln -sfn "$(pwd)/skills/bodd-incident" ~/.claude/skills/bodd-incident
ln -sfn "$(pwd)/skills/bodd-implementer" ~/.claude/skills/bodd-implementer

# Codex
ln -sfn "$(pwd)/skills/boundary-driven-dev" ~/.codex/skills/boundary-driven-dev
ln -sfn "$(pwd)/skills/bodd-design-debt" ~/.codex/skills/bodd-design-debt
ln -sfn "$(pwd)/skills/bodd-architect" ~/.codex/skills/bodd-architect
ln -sfn "$(pwd)/skills/bodd-extract" ~/.codex/skills/bodd-extract
ln -sfn "$(pwd)/skills/bodd-incident" ~/.codex/skills/bodd-incident
ln -sfn "$(pwd)/skills/bodd-implementer" ~/.codex/skills/bodd-implementer
```

---

## Quickstart (Verification & Reset Scripts)

Run the scripts **from the target project root**, invoking them from the installed skill directory.

```bash
# With bodd.toml at the project root (zero-arg; copy from assets/bodd.toml.example)
# --base: the approved Phase A commit. Without it, only uncommitted boundary edits are detected.
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh --base <phase-a-commit>

# Or point to a manifest explicitly
<skill-dir>/scripts/verify_boundary.sh --manifest path/to/bodd.toml

# Without bodd.toml — language presets: rust, ts, python, go, swift
cd <project-root>
<skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
<skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
<skill-dir>/scripts/verify_boundary.sh python "src/**/spec.py" "src/**/conformance.py" "tests/**/test_*.py"
<skill-dir>/scripts/verify_boundary.sh go "pkg/*/spec/" "pkg/*/impl/*_test.go"
<skill-dir>/scripts/verify_boundary.sh swift "Sources/*Spec/" "Tests/"

# Any other language: set lang = "custom" with [commands] lint / test in bodd.toml

# Reset an implementation file to an empty Hole stub for regeneration
# (supports common extensions: rs, ts/tsx, js/jsx/mjs/cjs, py, go, java, kt/kts, swift, cs, c/cpp, zig, dart, scala, rb, ex/exs)
# (protects spec / conformance / tests AND any paths listed in bodd.toml [boundary] spec_paths)
<skill-dir>/scripts/reset_impl.sh crates/coupon-impl/src/lib.rs

# Batch-reset all volatile files listed under [volatile] impl_paths in bodd.toml
<skill-dir>/scripts/reset_impl.sh --all
<skill-dir>/scripts/reset_impl.sh --all --manifest path/to/bodd.toml

# Optional Phase B Pre-Tool Write Guard (blocks edits to boundary files & bodd.toml with exit 2)
# Example Claude Code hook config: skills/boundary-driven-dev/assets/hook-claude-code.json
<skill-dir>/scripts/pre_tool_guard.sh crates/coupon-spec/src/lib.rs
# Bypass during Phase A with BODD_PHASE=A (or BODD_GUARD_OFF=1)
```

### Environment Variables (`verify_boundary.sh` & `pre_tool_guard.sh`)
- `BODD_BASE=<commit>`: Approved Phase A commit to compare against (same as `--base`).
- `SKIP_CODEGRAPH=1|0`: Explicitly skip (`1`) or force (`0`) Step `[4/4]` (overrides `[gates] skip_codegraph` in `bodd.toml`; auto-skipped when `codegraphen` is not installed).
- `CODEGRAPH_SCOPE=repo|slice`: Scope Step `[4/4]` cycles/audit to the entire repo (default) or to the slice (`[gates] scope_paths`, or `[boundary] spec_paths` + `[volatile] impl_paths`). Overrides `[gates] codegraph_scope` in `bodd.toml`.
- `CODEGRAPH_SCOPE_MODE=intersecting|closed`: Match mode when `CODEGRAPH_SCOPE=slice` and `codegraphen` supports `--scope-mode` (`v0.17.0+`; default `intersecting`). Overrides `[gates] codegraph_scope_mode` in `bodd.toml`.
- `CODEGRAPH_FORBID="from=>target;..."`: Check forbidden call paths with `codegraphen verify --include-possible --json` (merged with `[gates] forbid` in `bodd.toml`).
- `ALLOW_UNCHECKED_FORBID=1`: Accept a run that cannot check declared forbid rules because `codegraphen` is skipped or missing. Without it, such a run fails.
- `BODD_PHASE=A` / `BODD_GUARD_OFF=1`: Bypass `pre_tool_guard.sh` enforcement (defaults to Phase B enforcement).

### What a `PASS` Covers
With `bodd.toml`, the gate also rejects edits to the manifest itself and, when `[volatile] impl_paths` is declared, any other changed file under the project root (exceptions: `[gates] allow_paths` and git-ignored files). It fails if files change while it runs, so use check-only lint commands and commit lockfiles. The last line records the verified state:

```text
==> VERIFIED: tree=<git tree> head=<commit> base=<commit|none> boundary=base|uncommitted-only|skipped scope=checked|host-only|skipped forbid=checked|unchecked|none
```

Treat a local `PASS` as development feedback: local git configuration, ignored files, and uncommitted state can still influence it. Make the final decision from a run on a fresh checkout of the commit being accepted (for example in CI), with `--base` set by the reviewer or CI rather than by the Phase B session, and with a copy of the scripts that Phase B cannot edit.

When accepting the work, check that `base=` is the approved commit and that `git rev-parse <commit>^{tree}` equals `tree=`. Re-run the gate after merging if the merged tree differs.

### Enforcing the Gate on Pull Requests (GitHub Actions)
Copy [`assets/github-actions-bodd.yml`](./skills/boundary-driven-dev/assets/github-actions-bodd.yml) to `.github/workflows/` and follow the setup steps at its top. It runs [`ci_gate.sh`](./skills/boundary-driven-dev/scripts/ci_gate.sh) on the merge result and uses the **target branch as the approved baseline**, so merge Phase A before opening the Phase B pull request.

| Pull request changes | Result |
| --- | --- |
| Only `impl_paths` / `allow_paths` | Passes when lint and tests pass |
| Neither the boundary nor `impl_paths` | Passes when lint and tests pass (`scope=host-only`) |
| The boundary or `bodd.toml`, or `impl_paths` together with other files | Also needs an approving review of the current head by a login in `BODD_APPROVERS`; then re-run the failed job |

Limits:
- It blocks merging only if branch rules require the check. A pull request runs its own version of the workflow file, so also require code-owner review for `/.github/`.
- GitHub does not let authors approve their own pull requests. If an agent opens pull requests with the approver's account, that person cannot approve them; give the agent a separate account.
- The project's tests run in the same job as the gate. This stops mistakes and shortcuts, not code written to attack the runner.

---

## Examples

Working reference projects under [`./examples/`](./examples/):

| Example | Language / Gates | What It Demonstrates |
| --- | --- | --- |
| [`examples/rust-coupon/`](./examples/rust-coupon/README.md) | Rust (`cargo` + `clippy` + `codegraphen` + `xiryu`) | Two-crate `coupon-spec` / `coupon-impl` workspace, `FakeCouponRepo`/`FakeClock`, 8 conformance tests, `[gates] forbid`, and declarative `spec/coupon_workflow.dsl` |
| [`examples/python-quota/`](./examples/python-quota/README.md) | Python stdlib (`unittest`, `lang = "custom"`) | `Protocol` Ports, frozen dataclasses, `Ok`/`Err` union, Oracle-commented conformance checks, and zero-dependency `bodd.toml` verification |

---

## Verification Ladder

Dial verification rigor to blast radius—from **Level 1** (static types & Ports) and **Level 2** (conformance + `codegraphen`) up through **Level 3** (property-based & mutation testing — see [mutation-gate.md](./skills/boundary-driven-dev/references/mutation-gate.md)), **Level 4** (stateful Fake Ports & formal pre-verification), and **Level 5** (multi-boundary composition & Chaos Regeneration CI). See [verification-ladder.md](./skills/boundary-driven-dev/references/verification-ladder.md).

---

## Optional: `codegraphen` Integration

Pairing this skill with [`codegraphen`](https://github.com/CAPHTECH/codegraphen) (v0.15.0+) catches structural violations and side-effect leaks that conformance tests alone cannot detect:

- **Phase A (Brownfield)**: Use `codegraph_cut` to locate the minimal cut point for introducing a Port, and `codegraph_impact` to estimate blast radius.
- **Phase B (Gate)**: Step `[4/4]` of `verify_boundary.sh` automatically checks dependency cycles, layer violations, and forbidden call paths (`CODEGRAPH_FORBID`).
- **Side-Effect Leak Check**: Use `codegraph_callees(include_unresolved: true)` to catch direct calls such as `SystemTime::now` or `env::var` that slip past tests.

See [skills/boundary-driven-dev/references/codegraphen-integration.md](./skills/boundary-driven-dev/references/codegraphen-integration.md) for details.

---

## Optional: `xiryu` Formal Verification Integration

For stateful workflows, permissions, retries, zero-downtime DB migrations, and infra configs, pair BoDD with [`xiryu`](https://github.com/CAPHTECH/xiryu):

- **Phase A**: Surface ambiguities (`ambiguity`), lock human decisions (`judgment --baseline`), check safety & reachability (`check` / `capability`), and audit spec edits (`diff --allow`).
- **Phase B & Ops**: Check implementation conformance (`conformance`), audit runtime logs (`trace check`), gate PRs (`contract check`), and guard non-disposable DB/infra layers (`guard postgres|mysql|terraform|k8s|compose`).

See [skills/boundary-driven-dev/references/xiryu-integration.md](./skills/boundary-driven-dev/references/xiryu-integration.md) for recipes, exit-code mapping, and when *not* to use DSFL modeling.

---

## Self-Test

```bash
./tests/test_scripts.sh
```
Tests Rust, TypeScript, Python, Go, and Swift boundary edits, 0-test rejection, `reset_impl.sh` guards (including `--all`), `pre_tool_guard.sh` CLI/JSON enforcement (T26-T30), Swift PascalCase guards, slice-scoped `codegraphen` checks (`--path` / `--scope-mode`), and `CODEGRAPH_FORBID` (T31-T36) inside an isolated temporary directory.

---

## Directory Layout

| Path | Purpose |
| --- | --- |
| [skills/boundary-driven-dev/SKILL.md](./skills/boundary-driven-dev/SKILL.md) | Core skill definition (Phase 0/A/B/C routing, rules, escape hatches, workflow) |
| [skills/bodd-design-debt/SKILL.md](./skills/bodd-design-debt/SKILL.md) | Standalone Pre-Phase A design-debt review specialist skill (`xiryu` + HigherGraphen MCP) |
| [skills/bodd-architect/SKILL.md](./skills/bodd-architect/SKILL.md) | Standalone Phase A specialist skill (greenfield boundary design, Oracle discipline) |
| [skills/bodd-extract/SKILL.md](./skills/bodd-extract/SKILL.md) | Standalone brownfield extraction specialist skill (one slice, characterization tests, Ports) |
| [skills/bodd-incident/SKILL.md](./skills/bodd-incident/SKILL.md) | Standalone incident-to-conformance specialist skill (triage, repro promotion, authority guard) |
| [skills/bodd-implementer/SKILL.md](./skills/bodd-implementer/SKILL.md) | Standalone Phase B specialist skill (fresh-context zero-based implementation) |
| [docs/philosophy.md](./docs/philosophy.md) | Design philosophy, empirical grounding, and limits of BoDD |
| [docs/benchmarks.md](./docs/benchmarks.md) | Reproducible LOC ratios, 6-mutant audit, Chaos Regeneration drill, and caveats |
| [skills/boundary-driven-dev/references/spike-to-boundary.md](./skills/boundary-driven-dev/references/spike-to-boundary.md) | Phase 0 throwaway Spike and mid-flight Abandon & Reset workflow |
| [skills/boundary-driven-dev/references/verification-ladder.md](./skills/boundary-driven-dev/references/verification-ladder.md) | 5-rung Verification Ladder (types to Chaos Regeneration CI) |
| [skills/boundary-driven-dev/references/mutation-gate.md](./skills/boundary-driven-dev/references/mutation-gate.md) | Mutation Gate guide (`cargo-mutants`, Stryker, `mutmut`, scripted auditing) |
| [skills/boundary-driven-dev/references/rust-conformance.md](./skills/boundary-driven-dev/references/rust-conformance.md) | Rust workspace layout and persistent `tests/conformance.rs` pattern |
| [skills/boundary-driven-dev/references/ts-conformance.md](./skills/boundary-driven-dev/references/ts-conformance.md) | TypeScript / Vitest layout pattern |
| [skills/boundary-driven-dev/references/python-conformance.md](./skills/boundary-driven-dev/references/python-conformance.md) | Python / pytest / `Protocol` layout pattern |
| [skills/boundary-driven-dev/references/go-conformance.md](./skills/boundary-driven-dev/references/go-conformance.md) | Go / `go test` / `interface` layout pattern |
| [skills/boundary-driven-dev/references/swift-conformance.md](./skills/boundary-driven-dev/references/swift-conformance.md) | Swift / SwiftPM & isolated `Foundation`-only `swiftc` layout patterns |
| [skills/boundary-driven-dev/references/codegraphen-integration.md](./skills/boundary-driven-dev/references/codegraphen-integration.md) | `codegraphen` integration recipes and known caveats |
| [skills/boundary-driven-dev/references/xiryu-integration.md](./skills/boundary-driven-dev/references/xiryu-integration.md) | Optional `xiryu` formal verification & ops guard integration |
| [skills/boundary-driven-dev/assets/bodd.toml.example](./skills/boundary-driven-dev/assets/bodd.toml.example) | Example declarative `bodd.toml` manifest |
| [skills/boundary-driven-dev/assets/hook-claude-code.json](./skills/boundary-driven-dev/assets/hook-claude-code.json) | Example Claude Code `PreToolUse` hook config for `pre_tool_guard.sh` |
| [skills/boundary-driven-dev/scripts/verify_boundary.sh](./skills/boundary-driven-dev/scripts/verify_boundary.sh) | Phase B verification gate (manifest, boundary integrity, lint, tests, `codegraphen`) |
| [skills/boundary-driven-dev/scripts/reset_impl.sh](./skills/boundary-driven-dev/scripts/reset_impl.sh) | Guarded `impl` reset script (single-file or `--all` via `bodd.toml`) |
| [skills/boundary-driven-dev/scripts/pre_tool_guard.sh](./skills/boundary-driven-dev/scripts/pre_tool_guard.sh) | Phase B pre-tool write guard (blocks edits to boundaries and `bodd.toml`) |
| [examples/rust-coupon/](./examples/rust-coupon/README.md) | Rust workspace example with `codegraphen` forbid gate and `xiryu` workflow spec |
| [examples/python-quota/](./examples/python-quota/README.md) | Pure stdlib Python example (`unittest`, `lang = "custom"`) |
| [tests/test_scripts.sh](./tests/test_scripts.sh) | Script regression self-test suite (T1-T36: Rust / TS / Python / Go / Swift / `codegraphen` slice, scope-mode & forbid / guard / batch reset) |
| [site/](./site/index.html) | Bilingual zero-build GitHub Pages site (`index.html`, `ja/index.html`, `assets/style.css`, `assets/stack.svg`) |
| [.github/workflows/pages.yml](./.github/workflows/pages.yml) | GitHub Actions workflow deploying `site/` to GitHub Pages |
| [LICENSE](./LICENSE) | MIT License |
