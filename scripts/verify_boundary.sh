#!/usr/bin/env bash
set -euo pipefail

# Phase B (Implementation & Regeneration Mode) verification gate.
# Run from the target project root directory.
# Usage:
#   <skill-dir>/scripts/verify_boundary.sh [rust|ts] [spec_path_glob...]
# Examples:
#   <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
#   <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
#
# Environment variables:
#   SKIP_CODEGRAPH=1        Skip the codegraphen structural gate in Step [4/4]
#   CODEGRAPH_FORBID="..."  Verify forbidden call paths given as "from=>target" pairs (newline- or ;-separated)

LANG_MODE="${1:-rust}"
shift || true

echo "==> [1/4] Checking boundary integrity (spec files must be unmodified)..."
if [ "$#" -gt 0 ]; then
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR: Not a git repository or git unavailable. Cannot verify boundary integrity." >&2
    exit 1
  fi

  PATHSPECS=()
  for arg in "$@"; do
    if [[ "$arg" == :\(* ]]; then
      PATHSPECS+=("$arg")
    elif [[ "$arg" == *[\*\?\[]* ]]; then
      if [[ "$arg" == */ ]]; then
        PATHSPECS+=(":(glob)${arg}**")
      else
        PATHSPECS+=(":(glob)${arg}")
        PATHSPECS+=(":(glob)${arg}/**")
      fi
    else
      PATHSPECS+=("$arg")
    fi
  done

  TRACKED=$(git ls-files -- "${PATHSPECS[@]}")
  if [ -z "$TRACKED" ]; then
    echo "ERROR: Spec pathspec matched 0 tracked files: $*" >&2
    echo "       Did you commit Phase A spec files or pass the right glob?" >&2
    exit 1
  fi

  set +e
  git diff --exit-code -- "${PATHSPECS[@]}" >/dev/null 2>&1
  DIFF_RC=$?
  set -e
  if [ "$DIFF_RC" -eq 1 ]; then
    echo "ERROR: Spec/boundary files were modified during Phase B!" >&2
    git diff --stat -- "${PATHSPECS[@]}" >&2
    exit 1
  elif [ "$DIFF_RC" -gt 1 ]; then
    echo "ERROR: git diff failed (exit $DIFF_RC)." >&2
    exit "$DIFF_RC"
  fi

  set +e
  git diff --cached --exit-code -- "${PATHSPECS[@]}" >/dev/null 2>&1
  CACHED_RC=$?
  set -e
  if [ "$CACHED_RC" -eq 1 ]; then
    echo "ERROR: Spec/boundary files have staged modifications during Phase B!" >&2
    git diff --cached --stat -- "${PATHSPECS[@]}" >&2
    exit 1
  elif [ "$CACHED_RC" -gt 1 ]; then
    echo "ERROR: git diff --cached failed (exit $CACHED_RC)." >&2
    exit "$CACHED_RC"
  fi

  UNTRACKED=$(git ls-files --others --exclude-standard -- "${PATHSPECS[@]}")
  if [ -n "$UNTRACKED" ]; then
    echo "ERROR: Untracked files detected in spec paths:" >&2
    echo "$UNTRACKED" >&2
    exit 1
  fi
else
  echo "WARN: No spec path glob provided. Skipping git diff boundary check."
fi

case "$LANG_MODE" in
  rust)
    echo "==> [2/4] Running cargo clippy (strict)..."
    cargo clippy --workspace --all-targets -- -D warnings
    echo "==> [3/4] Running conformance & unit tests..."
    TMP_TEST_OUT=$(mktemp)
    trap 'rm -f "$TMP_TEST_OUT"' EXIT
    set +e
    cargo test --workspace 2>&1 | tee "$TMP_TEST_OUT"
    TEST_RC="${PIPESTATUS[0]}"
    set -e
    if [ "$TEST_RC" -ne 0 ]; then
      exit "$TEST_RC"
    fi
    TOTAL_PASSED=$(awk '
      /test result: ok\./ {
        for (i = 1; i <= NF; i++) {
          if ($i == "passed;") {
            sum += $(i - 1)
          }
        }
      }
      END { print sum + 0 }
    ' "$TMP_TEST_OUT")
    if [ "$TOTAL_PASSED" -eq 0 ]; then
      echo "ERROR: 0 tests were executed! Ensure conformance tests are wired in tests/conformance.rs." >&2
      exit 1
    fi
    echo "    Verified total passed tests: $TOTAL_PASSED"
    ;;
  ts)
    echo "==> [2/4] Running TypeScript typecheck..."
    npx tsc --noEmit
    echo "==> [3/4] Running Vitest conformance tests..."
    npx vitest run
    ;;
  *)
    echo "ERROR: Unknown language mode '$LANG_MODE'. Use 'rust' or 'ts'." >&2
    exit 1
    ;;
esac

echo "==> [4/4] Running codegraphen structural gate..."
if [ "${SKIP_CODEGRAPH:-0}" = "1" ]; then
  echo "    INFO: SKIP_CODEGRAPH=1 set. Skipping codegraphen gate."
elif ! command -v codegraphen >/dev/null 2>&1; then
  echo "    INFO: codegraphen CLI not found in PATH. Skipping structural gate."
else
  codegraphen sync . --json >/dev/null

  CYCLES_JSON=$(codegraphen cycles --repo . --json)
  CYCLES_COMPACT=$(printf '%s' "$CYCLES_JSON" | tr -d '[:space:]')
  if [ "$CYCLES_COMPACT" != "[]" ]; then
    echo "ERROR: Directed dependency cycle detected by codegraphen!" >&2
    codegraphen cycles --repo . >&2
    exit 1
  fi

  AUDIT_JSON=$(codegraphen audit --repo . --json)
  if ! printf '%s' "$AUDIT_JSON" | grep -Eq '"layer_order_violations"[[:space:]]*:[[:space:]]*0([^0-9]|$)'; then
    echo "ERROR: Layer order violation detected by codegraphen audit!" >&2
    codegraphen audit --repo . >&2
    exit 1
  fi
  codegraphen audit --repo . | tail -n 5

  echo "    diff-impact summary:"
  codegraphen diff-impact --repo . --git-diff --summary || true

  if [ -n "${CODEGRAPH_FORBID:-}" ]; then
    while IFS= read -r RULE; do
      RULE=$(printf '%s' "$RULE" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      [ -z "$RULE" ] && continue
      if [[ "$RULE" != *"=>"* ]]; then
        echo "ERROR: Invalid CODEGRAPH_FORBID rule (expected 'from=>target'): $RULE" >&2
        exit 1
      fi
      FROM_SYM="${RULE%%=>*}"
      TARGET_SYM="${RULE#*=>}"
      FROM_SYM=$(printf '%s' "$FROM_SYM" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      TARGET_SYM=$(printf '%s' "$TARGET_SYM" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      VERIFY_JSON=$(codegraphen verify --repo . --from "$FROM_SYM" --target "$TARGET_SYM" --include-possible --json)
      if ! printf '%s' "$VERIFY_JSON" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"safe"'; then
        echo "ERROR: Forbidden call path detected ($FROM_SYM -> $TARGET_SYM)!" >&2
        printf '%s\n' "$VERIFY_JSON" >&2
        exit 1
      fi
      echo "    verify OK (safe): $FROM_SYM -> $TARGET_SYM"
    done < <(printf '%s\n' "$CODEGRAPH_FORBID" | tr ';' '\n')
  fi
fi

echo "==> PASS: Boundary intact and all conformance tests succeeded."
