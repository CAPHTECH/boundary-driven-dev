# `xiryu` Integration Reference (Optional Formal Verification)

A guide for pairing **Boundary-Driven Development (BoDD)** with [`xiryu`](https://github.com/CAPHTECH/xiryu) to formally verify persistent boundaries, audit decision ledgers, and guard the operational layers that BoDD cannot treat as disposable.

- **BoDD** governs code structure (**persistent boundaries vs. disposable implementations**) and the Phase 0 / A / B regeneration loop.
- **`codegraphen`** checks the static code graph (minimal cuts, cycles, layer order, forbidden call paths, unresolved I/O).
- **`xiryu`** checks whether the **persistent boundary itself** is unambiguous, deadlock-free, and tamper-evident—and guards non-disposable DB/infra/runtime layers.

---

## 1. Positioning: When to Use & When NOT to Use

### Use `xiryu` with BoDD when:
- Designing **stateful or protocol boundaries**: workflows, state machines, retries, sagas, idempotency, RBAC/approval policies, concurrency, or ordering invariants.
- Guarding **non-disposable persistence & ops layers**: PostgreSQL / MySQL zero-downtime migrations (`guard postgres|mysql`, `sql_migration`) and Terraform / K8s / Docker Compose (`guard terraform|k8s|compose`).
- Mechanically surfacing **Phase A `[Q1]..` ambiguities** (`ambiguity`), pinning **human decisions** against silent deletion/relaxation (`judgment --baseline`), auditing **spec updates** (`diff --allow`), checking **positive reachability** (`capability`), or gating PRs (`contract check`).
- Checking **language-agnostic implementation conformance** (`conformance`) and **production / agent audit logs** (`trace check --domain`).
- Stress-testing **candidate persistent boundaries before Phase A freeze** against future change scenarios and irreversible information loss via [`bodd-design-debt`](../../bodd-design-debt/SKILL.md) (pairs `xiryu` with HigherGraphen MCP: `hg_slicing`, `hg_optimization`, `hg_sat`, `hg_fca`, `hg_order`, `hg_voi`).

### Do NOT use DSFL modeling for:
- Plain calculations, conversions, stateless transforms, or single-function pure logic.
- Memory safety or bounds checks (leave those to the host language and compiler).
- Cases where an existing reference implementation already serves as the oracle.
- Keep those at BoDD Verification Ladder **Levels 1–3** (types, Ports, conformance tests, property/mutation tests, and `codegraphen`).

---

## 2. Stage-by-Stage BoDD Recipes

### Phase A (Boundary Design, `[Q1]..` Extraction & Spec Health)
Verify the boundary *before* freezing it with `git commit` and delegating Phase B:

| BoDD Task | `xiryu` Command |
| --- | --- |
| Surface ambiguous edge cases as `[Q1]..` | `xiryu ambiguity --domain <D> --input-actions ... --observe ... --json <SPEC>` |
| Record and lock human answers to `[Q1]..` (tamper-evident) | `xiryu judgment --domain <D> --store <FILE> --baseline <REF> --json <SPEC>` |
| Verify safety / liveness (deadlock, double-execute, bypass) | `xiryu check --domain <D> --json <SPEC>` |
| Confirm guards are not too strict (positive reachability) | `xiryu capability --domain <D> --req <REQ_FILE> --json <SPEC>` |
| Audit boundary updates after `SPEC_GAP` / `TEST_GAP` | `xiryu diff --domain <D> --allow <ALLOW_TOML> --json <OLD> <NEW>` |

- Treat `ambiguity` (`DIVERGENT`, exit `1`) strictly as **decision material for humans**, never automatically as a defect—do not silently constrain intentional nondeterminism.
- `judgment` treats `undecided` entries as **unapproved** (exit `3`, `UNDECIDED`).
- When comparing multiple candidate DB, API, state, event, or service boundary designs (adopt now vs. stage vs. defer), run [`bodd-design-debt`](../../bodd-design-debt/SKILL.md) first and feed its `Commit Now / Preserve Facts / Defer / [Q1]..` handoff into Phase A.

### Phase B (Disposable Implementation Conformance & PR Gate)
Verify the freshly regenerated `impl` against the frozen model (wireable into CI or `bodd.toml` `[commands]`):

- **Serial / PBT replay**: `xiryu conformance --domain <D> <SPEC> <OBS> --plan <PLAN> --cmd <CMD> --check-properties --json`
- **Counterexample / runtime trace check**: `xiryu trace check --domain <D> --jsonl <SPEC> <TRACE>`
- **Combined PR contract gate** (spec health + `diff` + `judgment --baseline` + mapped `trace check`): `xiryu contract check --base-ref <REF> --json`

### Operations & Non-Disposable Layers
BoDD cannot discard production data, schema migrations, or infrastructure state. Guard them directly with `xiryu`:

- **Database migrations**: `xiryu guard postgres <migrations/>` or `xiryu guard mysql <migrations/>`
- **Infrastructure manifests**: `xiryu guard terraform <plan.json>` / `xiryu guard k8s <manifests/>` / `xiryu guard compose <dir>`
- **Runtime / AI agent operations audit**: `xiryu trace check --domain <D> --map <MAP> --jsonl <SPEC> <AUDIT_LOG>` (turns production anomalies into concrete runtime `SPEC_GAP` evidence; does not prevent natural-language prompt injection).

---

## 3. Mapping `xiryu` Exit Codes to BoDD Failure Classes

| Exit | `xiryu` Status (Examples) | BoDD Meaning / Action |
| :---: | :--- | :--- |
| `0` | `VERIFIED` / `CONFORMS` / `PASS` / `MATCH` / `ALLOWED` / `SATISFIED` | Pass **within the quoted `Scope:`** only. |
| `1` | `VIOLATION` / `PROPERTY_VIOLATED` / `FAIL` / `CHANGED` / `DIVERGENT` / `UNSATISFIED` | Fix `impl` (if `impl` broke spec), escalate `SPEC_GAP` / `TEST_GAP` (if spec/decision conflict), or present `DIVERGENT` to humans. |
| `2` | `SPEC ERROR` / `ERROR` / `DOMAIN MISMATCH` | Treat as `ENV_ERROR` (missing tool/input) or `SPEC_GAP` (malformed spec / translator mismatch). Never treat as pass. |
| `3` | `INCONCLUSIVE` / `VACUOUS` / `UNDECIDED` / `INCOMPLETE` / `UNREACHABLE` | Unproven — **block Phase A handoff** until resolved (`undecided` is never approved; `bounded`/`incomplete` is not proof). |
| `4` | `REJECTED` | Proof kernel (`xiryu-kernel`) refused a proof — stop and report immediately. |
| `5` | `INVALID_TRACE` | Trace or projection mapping disagrees with the spec (`TEST_GAP` / instrumentation mismatch). |

---

## 4. Scope of Guarantees (No Overclaiming)

- Always quote `xiryu`'s `[xiryu] Scope:` and `unmodeled:` lines verbatim. A `bounded:` verdict covers only runs up to the stated step bound; `trace check` reports `not a proof`.
- Passing `xiryu` proves checked properties within the declared model and scope. It does **not** prove the model captures unmodeled business intent, and it does **not** replace conformance tests or independent review.
- Keep optional exploratory `xiryu test *` commands as human-reviewed hypotheses requiring replay—never as automatic default CI pass/fail gates.
