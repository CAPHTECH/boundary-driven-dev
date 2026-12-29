---
name: bodd-design-debt
description: >
  Pre-Phase A and boundary-evolution design-debt review specialist skill for Boundary-Driven
  Development (BoDD). Evaluates whether persistent boundaries (DB schemas, APIs, state
  machines, persisted events, service seams) will become design debt under plausible future
  changes using HigherGraphen MCP and xiryu—catching irreversible information loss, broken
  retained contracts, and weak checks before freezing Phase A. Use for 設計負債,
  将来の仕様変更, design-debt-review, or comparing DB, API, state, event, and service
  boundary designs against explicit future scenarios.
---

# BoDD Design Debt (`bodd-design-debt` — Pre-Phase A Boundary Stress-Test)

You operate in **Pre-Phase A / Boundary-Evolution Mode** of **Boundary-Driven Development (BoDD)**.

In BoDD, volatile implementations (`impl`) are disposable (`reset_impl.sh`), so implementation internals are not long-term design debt. **Real design debt lives in persistent boundaries**—database uniqueness and foreign-key constraints, persisted event schemas, public APIs, state machines, and service seams—that cannot be wiped and regenerated cheaply once data or external consumers depend on them.

This skill stress-tests candidate persistent boundaries against explicit future scenarios using **HigherGraphen MCP** and **`xiryu`**, then hands a concrete `Commit Now / Preserve Facts / Defer / [Q1]..` decision into **BoDD Phase A** (`bodd-architect` / `bodd-extract`).

## When NOT to Use
- **Volatile `impl` internals** that can be reset and regenerated cheaply in Phase B (`bodd-implementer`).
- **Low-risk, easily reversible internal helpers** or stateless pure calculations (keep those at BoDD Verification Ladder Levels 1–3).
- **Unknown runtime behavior of an external API/library** that requires running throwaway code to observe—use **Phase 0 Spike** (`spike-to-boundary.md`) for technical/runtime unknowns, and use **`bodd-design-debt`** for future-change resilience, irreversible information loss, and defer-vs-build decisions.

## Strict Rules
1. **One Changeable Decision First**: Start with one persistent boundary decision the team can still change.
2. **Separate Accepted Contracts from Hypotheticals**: Keep hypothetical future requirements strictly separate from accepted contracts. Unresolved business decisions become BoDD `[Q1]`, `[Q2]`, ...—never silently fold them into `spec`.
3. **Exploratory Isolation**: Use a temporary directory for exploratory models and inputs. Never modify frozen Phase A boundaries or `impl` during review.
4. **Preserve Reproducible Evidence**: Preserve a review report or runnable example when requested. Record commands, verdicts, exit codes, witnesses, and evidence limits faithfully.

## Prerequisites & Companion Repos
- **`xiryu`** (optional CLI, invoked via the `xiryu` skill — [CAPHTECH/xiryu](https://github.com/CAPHTECH/xiryu)).
- **HigherGraphen MCP** (`hg_slicing`, `hg_optimization`, `hg_sat`, `hg_fca`, `hg_order`, `hg_voi`), or `highergraphen primitive slicing` CLI fallback.
- Runnable reference examples live in `CAPHTECH/xiryu` under `examples/design_debt/` (`$XIRYU_HOME/examples/design_debt/` in a local checkout).

## Step-by-Step Workflow

1. **Record the Decision & Control Scenario**: Record the current contract, observable outputs, invariants, proposed change, and retained obligations. Label each assumption. Pick a plausible small scenario, such as one more owner, an unknown payment outcome, an audit query after overwrite, or a failure between two service writes. Include a current-design control.
2. **Slice Affected Dependencies (`HigherGraphen`)**: Draw directed edges from a prerequisite to its consumer. Call HigherGraphen MCP `hg_slicing` with `input.mode=backward_slice`, `space.nodes`, `space.edges` (`id`, `from`, `to`), and `target_cell_ids` naming the affected observation. Inspect truncation and missing edges. Treat the slice as candidates for review. A missing path only describes the supplied graph. For one-off work a stateless call suffices. If MCP is unavailable, use `highergraphen primitive slicing --input impact.json` or explicitly label a manual analysis.
3. **Model Current & Future Requirements (`xiryu`)**: Follow the `xiryu` skill ([CAPHTECH/xiryu](https://github.com/CAPHTECH/xiryu)). Write independent current and future requirements and concrete design transitions. Map concrete states to observable business facts. Preserve distinctions that matter to the decision. Model intermediate failures when they are part of the scenario.
4. **Check Refinement & Repairs**: When comparing two transition systems, run `xiryu refine --domain state_machine DESIGN REQUIREMENTS MAP` on the control, then change only the requirement. Inspect the failing step and confirm its source is reachable before describing a user-visible failure. Compare at least one repair. Recheck any retained contracts.
5. **Pin Required Behavior Independently**: Use `xiryu capability --domain state_machine --capability 'a -> b' DESIGN` for an executable history and `--must-enable 'b when CONDITION'` for availability in every matching reachable state. Confirm the condition occurs. Check the resulting state via refinement or explicit properties. A permitted step can still be missing, and an enabled step can have the wrong effect.
6. **Verify Witness States Against Independent Expectations**: For each retained operation and repair, use `capability` with `--json` and compare the witness states after each step with independent expectations, including side effects. Confirm guarded invariants actually reach their comparison point. A witness establishes existence only. Use safety properties for universal claims.
7. **Apply Regression & Adequacy Fault Injection** *(feeds BoDD Test Oracle & Mutation Gate)*: Test detection in disposable copies. Remove a retained action, preserve an action label but break its effect, or make a comparison unreachable. Require a passing baseline and a failure at the intended assertion for each change. Distinguish missing actions from violations and unrelated tool errors.
8. **Compare Now / Stage / Postpone**: Include migration, compatibility, irrecoverable data, and unused work if the scenario never occurs. For explicit alternatives use HigherGraphen `hg_optimization` with `hitting_set` for coverage or `pareto` for trade-offs. Disclose assumed costs, check exactness, and validate compatibility and behavior of selected repairs separately.
9. **Report & Hand Off**: Report the decision, scenario, graph assumptions, commands, verdicts, exit codes, witness, and remaining gaps. Separate observed failures from inferred changes and uncertain costs. Compare the cheapest plausible repair with postponement, especially irreversible information loss. Never infer global minimality from the alternatives tried. If tools fail, mark the check unresolved.

## Review Regressions and the Strength of the Checks

Choose checks by the claim being made. Use `--frontend-plugin MANIFEST` in place of `--domain DOMAIN` for a trusted external frontend. Record the plugin and model version. Never compare an old model rebuilt with a changed translator without disclosing that limitation.

- **Safety and retained operations.** Run `xiryu check --domain DOMAIN DESIGN`. For repeated obligations, derive every required combination of tenant, role, or other scope from the accepted contract independently of the candidate. Batch the corresponding `--must-enable` clauses in one capability run. Check nonempty trigger populations and closure. Equal reachable-state counts can hide missing transitions.
- **Changes from an accepted baseline.** Run [diff](https://github.com/CAPHTECH/xiryu/blob/main/skills/xiryu/references/diff.md) with `xiryu diff --domain DOMAIN --json OLD NEW` for compatible deterministic versions. Review the first divergence and both traces. Independently inspect `changes`, `affected_properties`, and assumptions even on `MATCH` (exit `0`). Flag changes to requirements, assumptions, fairness, mode, or horizon for explicit review. Inspect source differences to identify the change. `MATCH` covers named executions within the reported scope. It does not certify property equivalence. For incompatible schemas, compare both designs against the same abstract contract and observation maps. Without a baseline, record the gap and check a separately maintained obligation list.
- **Detection strength.** For a new or weakened model, run `xiryu meta --domain DOMAIN --check-properties --strict --json-out audit.json DESIGN`. For Tier 2 external plugins omit `--strict` (unsupported). Record whether mutations were tested on generated code without reference revalidation. Use a separate Tier 1 strict audit only when available and label its different mutation population. Keep the exit code and console summary alongside the artifact. Inspect surviving mutants for missing observations, redundant guards, or genuinely missing constraints (treat surviving mutants like BoDD `TEST_GAP`s). Check property antecedents for reachability. A missing property itself cannot be strengthened. Compare declarations even when mutation totals are unchanged.
- **Other questions.** Use `structure` for transition conflicts or dead ends, `ambiguity` for divergent observations under the same inputs, and `judgment` to revisit recorded decisions when available. Do not silently treat a different question as covered.
- **Evidence limits.** Record depth, state budget, completion, and scope per command. Preserve concrete counterexamples. Report `INCOMPLETE`, `INCONCLUSIVE`, over-budget reachability, skipped exploration, and errors separately. Increase the relevant budget when supported or narrow and disclose the claim. Never count unresolved mutants as detected. A passing regression suite can coexist with an unresolved mutation audit.

## Compare Change Scenarios

Keep named journeys and conditional operations in independent `capability --req` files. Keep expected post-states and preserved facts outside the candidate. Apply one shared scenario set to all comparable designs. Retain the failing action and witness per cell. Separate safety, reachability, and observed effects. Stop ranking if a required result is incomplete or unsupported.

For ambiguous changes, run `ambiguity` on fixed inputs, import divergent examples with `judgment --from-ambiguity` into a fresh store, and leave them undecided absent a human decision. Replay real observations against both versions with `trace check`. Use `structure` to distinguish unreachable coverage holes, reachable deadlocks, terminal states, and conflicting actions.

Use measured comparisons as HigherGraphen inputs. Try `hg_sat` for contradictory requirements on the same observable, `hg_fca` for groups of designs sharing satisfied requirements, and `hg_optimization` to find a minimum distinguishing set from pairwise differences. Retain shared regression checks even if they distinguish no alternatives. Exclude violations of mandatory constraints before Pareto comparison. State the finite alternatives, objective assumptions, and any truncation. See the [six-design example](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#scenarios).

## Decide Under Uncertain Demand

For an investment decision, include the unchanged product and credible simplification, replacement, or retirement paths alongside growth. Define mutually exclusive outcomes over the same time horizon. Include combinations where changes can coexist. Keep hypothetical demand separate from current guarantees. Compare doing nothing, preserving only facts or interfaces, staging the design, and implementing features now.

1. Model at least two plausible orders when timing affects retained facts. Check both paths are executable, reach comparable end capabilities, and differ in the expected facts. Use `hg_order` for requirement inclusion only where changes are additive. Record irreversible losses, fallback sources, and the last safe point to defer.
2. Keep the measured compatibility matrix separate from cost assumptions. Count incremental build, maintenance, adaptation, and removal costs on a common scale. Exclude violations of hard constraints in each future. Never price an impossible recovery as a feasible repair. If a future has no feasible option, report it before ranking.
3. Without reliable probabilities, compare each feasible strategy with the least costly feasible alternative in each future. Minimize worst regret across the required futures and report ties, exclusions, and sensitivity to uncertain costs or omitted futures. A low worst regret is conditional on this model.
4. Partition futures by questions that can be answered before committing. Recompute the best worst regret per answer and compare the worse branch with the original bound. Account separately for investigation costs, delays, and uncertainty. If justified estimates are available, use `hg_voi` for information gain. Keep entropy scores separate from cost reduction.
5. Report what to commit now, what to defer, what to preserve, and what new evidence would change the decision. See the [seven-future example](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#futures).

## Reference Examples (Hosted in `CAPHTECH/xiryu`)

When a local `xiryu` checkout is available (`$XIRYU_HOME`), runnable examples live under `$XIRYU_HOME/examples/design_debt/`:

- **[Membership review](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#membership)**: refinement across schema/ownership changes.
- **[Payment API review](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#api)**: holding an invariant fixed under a changed environment (`xiryu check --domain workflow DESIGN`).
- **[Event review](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#events)**: pairing two histories with different required answers and comparing persisted observations for information loss, confirming the comparison point is reachable.
- **[Tier 2 relational example](https://github.com/CAPHTECH/xiryu/blob/main/examples/design_debt/README.md#relational)**: review the unsandboxed plugin first. Declare keys and operations separately from business invariants. Change one uniqueness or foreign-key constraint at a time. Check both forbidden states and retained operations across tenants. Check each action label against an independent expected delta, including unchanged rows in other tenants. Test duplicate inserts and missing deletes even if they cannot violate a state invariant. Compare observed effects with an independently written SQL fixture and inject a swapped label into one translation path. Check migration in both directions after exercising new capabilities. Report the finite domains, actual exploration budget, translation validation scope, residual shared interpretation risk, and untested database behavior.

## BoDD Phase A Handoff & Mandatory Output Order

Translate the final decision directly into persistent BoDD assets before running `bodd-architect` / `bodd-extract`:

| Review Bucket | BoDD Phase A Destination |
| --- | --- |
| **`Commit Now`** | Frozen persistent boundary (`spec` types, DB constraints, API/event contract, `xiryu` model, `conformance` suite). |
| **`Preserve Facts`** | Keys, event attributes, audit columns, or Port seams kept now solely to prevent irreversible information loss. |
| **`Defer`** | Explicitly out-of-scope features, last safe deferral point, and the new evidence that triggers revisiting Phase A. |
| **`Open Questions ([Q1]..)`** | Unresolved `ambiguity` / `judgment` / high-VoI (`hg_voi`) rulings awaiting owner confirmation before freezing Phase A (`git commit`). |

### Output Order (Mandatory)
1. **Target Persistent Boundary & Decision Scope**: The one changeable decision, accepted contracts vs. hypotheticals, and current-design control.
2. **Dependency Slice & Graph Assumptions**: `hg_slicing` (or fallback) edges, truncation, and missing-edge caveats.
3. **Scenario, Regression & Detection Verdicts**: Commands, exit codes, witnesses, `meta` / fault-injection strength, and quoted `[xiryu] Scope:` / `unmodeled:` lines.
4. **Multi-Future Strategy & Regret/VoI Comparison**: Feasibility matrix, cost assumptions, worst regret, and last safe point to defer.
5. **BoDD Phase A Handoff**: Structured `Commit Now`, `Preserve Facts`, `Defer`, and `[Q1]..` lists ready for `bodd-architect` or `bodd-extract`.

## Guarantee Scope & Honest Limits
- Passing `xiryu` and HigherGraphen checks proves **consistency and distinction within the declared finite models, supplied dependency graph, and stated budgets**. It does **not** prove global minimality outside the compared alternatives or capture omitted future scenarios.
- Always quote `[xiryu] Scope:` and `unmodeled:` verbatim. Report `INCOMPLETE`, `INCONCLUSIVE`, over-budget exploration, and tool errors separately—never treat them as passes.
- `bodd-design-debt` guides **what persistent boundary to freeze, preserve, or defer**; it does **not** replace Phase A baseline locking (`git commit`), Phase B conformance/graph gates (`verify_boundary.sh`), or Phase C host-wiring E2E checks.
