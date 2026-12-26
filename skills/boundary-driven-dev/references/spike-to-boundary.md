# Phase 0: Spike -> Discard -> Boundary

Use a **timeboxed, throwaway Spike** *before* Phase A when you cannot design the persistent boundary without running code. A Spike produces **evidence and behavioral tests**, never production code.

---

## 0. Entry Gate (Both A and B Required)

Run a Spike **only** when **both** conditions hold:

- **A. Runtime evidence is required** (at least one):
  - Unfamiliar API, SDK, or library sits at the core of the boundary.
  - Two or more competing designs exist and cannot be chosen on paper.
  - Performance, real data shape, or external system behavior is unknown until executed.
  - Interactive UX or requirement details cannot be confirmed without seeing something run.
- **B. Getting the boundary wrong is costly to reverse**:
  - Data shape / schema, public API, external Port contract, or core library choice.

Otherwise, **skip the Spike**:
- If docs or existing code answer the question -> research first, then go straight to Phase A.
- If B does not hold (cheap to change later) -> build incrementally or skip BoDD altogether.
- If A does not hold -> go straight to Phase A.

---

## 1. Scale & Timebox

| Scale | Questions | Timebox | `spike-card` Detail |
| --- | --- | --- | --- |
| **S** | 1 question | ~30 min | 3–5 lines |
| **L** | 2–3 questions | Max half day | Full template below |

If a question cannot be answered within half a day, split it or switch to research first.

---

## 2. Write the `spike-card` First

Define falsifiable questions before writing any Spike code. "Check if it works" is not a question—state what decision changes based on the answer.

```markdown
# spike-card: <topic>
Questions:
- Q1: <What would change our boundary design if discovered?>
  - Falsifying observation: <test fails / metric exceeds X / API does not return Y>
Timebox: <30 min / half day>
Base commit: <SHA to branch both the spike and the clean Phase A branch from>
Thin path: <Single most uncertain end-to-end path>
Non-goals: <error handling, polish, refactoring, unrelated cases>
```

---

## 3. Execute on a Disposable Branch

1. Branch `spike/<topic>` (or create a dedicated worktree) from the **base commit**. Never work on the main branch.
2. Optimize strictly for answering the `spike-card` questions. Skip refactoring, polish, and code review.
3. Write **executable behavioral tests** covering the questions and run them. Tests are the primary asset carried out of a Spike (unexecuted tests do not count as evidence).
4. Record surprises as one-line notes under `Surprises` in `handoff.md` as they occur.
5. **Stop** when any of these holds:
   - All questions are answered with observed evidence.
   - The timebox expires (move unanswered items to `Untested / Open` and choose one: extend once, narrow and re-spike, or accept the risk into Phase A).
   - The questions themselves turn out to be wrong (rewrite the `spike-card` or abort).

---

## 4. Extract `handoff.md` & Filter Tests

Carry **only** `handoff.md` and qualifying behavioral tests out of the Spike. Never carry Spike implementation code forward.

```markdown
# handoff: <topic>
## Answers
- Q1 <question>: <answer> — Evidence: <executed test name & result / metric & conditions / observation>
## Decisions
- <boundary shape, data format, chosen library & version>
## Rejected Options
- <option> — <falsifying observation>
## Carried-Over Tests
- <path> — <behavior verified> (matches original requirement; must pass in Phase B)
## Surprises
- <unexpected finding>
## Untested / Open
- <anything skipped or unresolved by the Spike>
```

Filter carried-over tests strictly by two rules:
1. They assert **external behavior**, not Spike implementation details.
2. That behavior matches the **original requirements**. Do not freeze incidental Spike quirks (e.g., duplicate requests or hacky defaults) as expected test values—record those under `Surprises` instead.

For UX or requirement questions decided by a human, record *who looked at what and what they decided* as the evidence.

---

## 5. Discard & Transition to Phase A (Fresh Context)

1. Cut a **new branch from the original base commit** (never from `spike/<topic>`).
2. Copy **only** these three items onto the new branch:
   - `handoff.md`
   - Filtered behavioral tests (to be turned into `*-spec` / `conformance` tests)
   - Original requirements (written to a file if they lived only in chat/issue)
3. Leave `spike/<topic>` unmerged (keep it for reference only until the owner explicitly approves deletion).
4. Start Phase A (and later Phase B) in a **fresh session / subagent** with these explicit rules:
   - *"Do not read the `spike/<topic>` branch, worktree, or spike code. All verified findings are in `handoff.md`."*
   - *"Stay within the original requirements; do not gold-plate beyond spec (no Second-System Syndrome)."*

---

## Mid-Flight Entry ("Abandon & Reset")

Use this recovery path when an implementation in progress becomes incomprehensible or patches keep breaking conformance tests:

1. Check `git status` and preserve the messy work on a separate branch (`spike/<topic>`) **without** touching unrelated edits. (Never run destructive `git reset` / `clean` / `push --force` on main without explicit confirmation.)
2. Write `handoff.md` summarizing verified learnings and decisions from the attempt.
3. Audit any tests written during the messy run against the `spec`—discard any test asserting accidental behavior instead of real requirements.
4. Reset the `impl` file via `reset_impl.sh` (or cut a clean branch from the pre-mess base commit) and regenerate from scratch in a **fresh context**.
