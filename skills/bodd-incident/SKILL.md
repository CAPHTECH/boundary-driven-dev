---
name: bodd-incident
description: >
  Incident-to-Conformance operations and maintenance specialist skill for Boundary-Driven
  Development (BoDD). Triages production failures into IMPL_BUG, SPEC_GAP, TEST_GAP, or
  ENV_ERROR/OPS_STATE, promotes minimal reproduction cases into persistent conformance
  tests or formal specs instead of patching impl with ad-hoc guards, enforces authority
  boundaries against operational reward hacking, and regenerates impl cleanly in a fresh
  context.
---

# BoDD Incident (Incident-to-Conformance Operations)

You operate in **Incident-to-Conformance Mode** for **Boundary-Driven Development (BoDD)**. Instead of patching production code with late-night workarounds that sediment into the repository, you turn concrete operational failures into stronger persistent boundaries and cleanly regenerated implementations.

## When NOT to Use
- **Pure infrastructure outages** (DNS, cloud region failure, exhausted disk/quota, network partition) requiring immediate rollback or operational mitigation before code analysis.
- **Irreversible data corruption** requiring manual recovery, forensic backup restoration, or financial reconciliation (do not run automated regeneration against live state).
- **Routine greenfield design** (use `bodd-architect`) or clean regeneration with no incident involved (use `bodd-implementer`).

## Strict Rules
1. **Stabilize First**: Stop active user impact before debugging code boundaries or rewriting specs.
2. **Never Patch Around a Gap**: Do not suppress incidents by adding ad-hoc guards, silent fallbacks, widened `catch` blocks, or loosened permission/integrity checks in `impl`.
3. **Respect Non-Disposable State**: Stateless code and adapters are disposable; **production data, schema migrations, irreversible external side effects (billing, sent notifications), infrastructure state, and rollback/forward-fix runbooks are not**. Never attempt to "reset and regenerate" them.
4. **Enforce Authority Boundaries**: Automated or incident-response agents operating in Phase B must **not** edit `spec`, `conformance`, persistent test runners, or `bodd.toml`. Block unapproved boundary edits and escalate to human Phase A review.
5. **Fresh-Context Regeneration**: When `impl` must be fixed after a confirmed boundary update (or `IMPL_BUG`), reset it to an empty Hole stub and regenerate from scratch in a clean session (`bodd-implementer`).

## Step-by-Step Workflow

### 1. Stabilize Production First
If production is actively degraded or failing SLOs:
- Mitigate immediately via **rollback**, **feature flag disable**, or **circuit breaker / traffic shed** (leveraging existing Port seams where available).
- Record the stabilization action, timestamp, and blast radius before starting root-cause analysis.

### 2. Collect Evidence & Separate Non-Disposable State
Gather concrete, reproducible evidence:
- Logs, metrics, traces, error payloads, correlation IDs, SLO breach windows, and recent deploy/config diffs.
- If a formal `xiryu` spec and structured audit log exist, check runtime conformance:
  ```bash
  xiryu trace check --domain <D> --jsonl <SPEC> <TRACE>
  ```
  (Use `--map <MAP>` when projecting real audit events onto model actions. Remember: `trace check` reports `not a proof` and validates only the recorded trace.)
- **Explicitly separate** what is **volatile/disposable** (stateless `impl`, pure planners, Port adapters) from what is **non-disposable** (production database rows, applied schema migrations, sent emails/webhooks, charges/ledger entries, IaC state, runbooks). Record any required data repair or backfill as a separate operational step with its own verification and rollback plan.

### 3. Triage into Exactly One Class
Classify the incident into **exactly one** primary root-cause class (do not bundle unrelated causes):

| Class | Meaning | Next Action |
| --- | --- | --- |
| **`IMPL_BUG`** | Existing `spec` / `conformance` already forbids the observed behavior, or `impl` diverged from the documented contract | Proceed to Step 6: reset and regenerate `impl` in Phase B (add a regression check only if `conformance` missed it—which makes it `TEST_GAP`). |
| **`SPEC_GAP`** (runtime) | A real-world condition, input shape, ordering, or failure mode was unmodeled or ambiguous in `spec` | Proceed to Step 4 (Phase A boundary update with human approval). |
| **`TEST_GAP`** | `spec` already stated the rule, but `conformance` tests lacked a case covering the failure | Proceed to Step 4 (Phase A minimal reproduction test addition). |
| **`ENV_ERROR` / `OPS_STATE`** | Infrastructure, config, secret, dependency outage, schema migration, or corrupted/drifted production data | Handle via ops/guard layers (e.g., `xiryu guard postgres\|mysql\|terraform\|k8s\|compose`, runbooks, staged config rollback)—**do not** patch `impl` to mask it. |

If evidence is insufficient to pick one class cleanly, stop and request the missing telemetry instead of guessing.

### 4. Promote Minimal Repro into Persistent Boundary (For `SPEC_GAP` / `TEST_GAP`)
Switch explicitly to **Phase A (Architect)** with human review before editing any boundary file:
1. Reduce the incident evidence to a **minimal deterministic reproduction** (sanitized inputs, fake Port state/clock, exact expected outcome with Oracle citation pointing to the incident and confirmed business rule).
2. Encode the invariant permanently in the right layer:
   - **Conformance tests** (`conformance.rs`, `conformance.ts`, `conformance.py`, `conformance.go`, or custom runner).
   - **Types / Error variants / Ports** (make the invalid state unrepresentable where practical).
   - **Optional `xiryu` spec & decision ledger** (for stateful, concurrent, retry, or authorization bugs): update the DSFL model, check `xiryu diff --domain <D> --allow <ALLOW_TOML> --json <OLD> <NEW>`, record human rulings with `xiryu judgment --domain <D> --store <FILE> --baseline <REF> --json <SPEC>`, and re-verify `xiryu check --domain <D> --json <SPEC>` (plus `capability` if guards changed).
3. **Never** leave the fix solely as a prose note in a prompt checklist or as an ad-hoc `if` guard in `impl`.
4. Commit the approved Phase A boundary update (keeping `impl` untouched or reset to Hole stubs) before entering Phase B.

### 5. Enforce Authority Boundary During Automated Remediation
Prevent *operational reward hacking* (silencing an alert by weakening a contract, permission check, or test):
- Run Phase B remediation under both:
  - **Pre-tool write guard** (`<boundary-driven-dev-skill-dir>/scripts/pre_tool_guard.sh`), which rejects writes to built-in boundary/test patterns, `[boundary] spec_paths`, and `bodd.toml` during Phase B with exit code `2` and `ERROR [BOUNDARY_VIOLATION]`. (Only human-approved Phase A sessions may set `BODD_PHASE=A`.)
  - **Post-edit gate** (`<boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh`), run with `--base <approved-phase-a-commit>`, which verifies unmodified boundary paths, no changes outside `[volatile] impl_paths`, strict lints/typechecks, non-zero conformance tests, and `codegraphen` structural/forbidden-call gates.
- Any `[BOUNDARY_VIOLATION]` during auto-remediation stops the run immediately and escalates to human Phase A review.

### 6. Reset & Regenerate `impl` Cleanly in a Fresh Context
Once the baseline (`spec` + `conformance` + `bodd.toml`) is locked in git:
1. Confirm no external code bypasses the boundary to call `impl` internals directly (when `codegraphen` is available: `codegraphen callers "<impl_symbol>"`).
2. Reset volatile implementation file(s) back to empty Hole stubs:
   ```bash
   <boundary-driven-dev-skill-dir>/scripts/reset_impl.sh --all --manifest bodd.toml
   ```
   (Or pass a single target `impl` file path for targeted regeneration.)
3. Regenerate `impl` from scratch in a **fresh session / subagent** using `bodd-implementer` (do not carry over the incident debugging conversation or ad-hoc patch attempts).
4. Verify the regenerated implementation:
   ```bash
   cd <project-root> && <boundary-driven-dev-skill-dir>/scripts/verify_boundary.sh --base <approved-phase-a-commit>
   ```
   If `xiryu` models this boundary, also verify conformance (`xiryu conformance` or `xiryu contract check --base-ref <REF> --json`).
5. Roll out with staged deployment and observe production metrics against the incident's original failure signal.

## Triage & Resolution Report Format
1. **Stabilization & Impact**: Action taken to stop impact, affected SLO/users, non-disposable state identified.
2. **Evidence & Classification**: Key logs/traces/`xiryu` output and the single chosen class (`IMPL_BUG` | `SPEC_GAP` | `TEST_GAP` | `ENV_ERROR` / `OPS_STATE`).
3. **Boundary Change (Phase A, if applicable)**: Minimal repro added to `conformance`/types/`xiryu`, human approval reference, and commit SHA.
4. **Regeneration & Verification (Phase B)**: Reset/regenerated file(s), exact `verify_boundary.sh` (and `pre_tool_guard.sh` / `codegraphen` / `xiryu`) results, and rollout monitoring plan.

## Guarantee Scope & Honest Limits
- Promoting an incident repro to a conformance test guarantees the **specific failure class is permanently guarded against regression** across future regenerations, within the test and model scope.
- When citing `xiryu` results, **always quote `[xiryu] Scope:` and `unmodeled:` lines verbatim**. Bounded model checks cover only runs up to the stated step bound; `trace check` reports `not a proof`.
- BoDD and `xiryu` guard code boundaries, migrations, and declared models; they do **not** automatically revert irreversible side effects, repair corrupted production data, or eliminate natural-language prompt injection against operational agents.
- Authority enforcement (`pre_tool_guard.sh` + `verify_boundary.sh`) relies on keeping `BODD_PHASE=A` restricted to human-approved Phase A workflows and protecting CI branch rules on boundary paths.
