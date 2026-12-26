#!/usr/bin/env bash
set -euo pipefail

# Reset the specified impl file back to an empty Hole stub for regeneration.
# Safety guard: refuses to reset files whose repo-relative path (or last 3 path segments)
# contains spec / conformance / tests.
# Usage:
#   <skill-dir>/scripts/reset_impl.sh <target_impl_file>

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <target_impl_file>" >&2
  exit 1
fi

TARGET="$1"

if [ ! -f "$TARGET" ]; then
  echo "ERROR: File not found: $TARGET" >&2
  exit 1
fi

TARGET_DIR=$(cd "$(dirname "$TARGET")" && pwd)
TARGET_BASE=$(basename "$TARGET")
ABS_TARGET="${TARGET_DIR}/${TARGET_BASE}"

REPO_ROOT=""
CHECK_PATH=""
if command -v git >/dev/null 2>&1; then
  REPO_ROOT=$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null || true)
fi

if [ -n "$REPO_ROOT" ]; then
  CHECK_PATH="${ABS_TARGET#"$REPO_ROOT"/}"
else
  # Outside git, inspect only the last 3 segments to avoid false matches in parent directories.
  CHECK_PATH=$(printf '%s' "$ABS_TARGET" | awk -F/ '{
    n = NF
    if (n >= 3) print $(n-2)"/"$(n-1)"/"$n
    else if (n == 2) print $(n-1)"/"$n
    else print $n
  }')
fi

if [[ "$CHECK_PATH" == *-spec/* ]] \
  || [[ "$CHECK_PATH" == *spec.* ]] \
  || [[ "$CHECK_PATH" == *conformance* ]] \
  || [[ "$CHECK_PATH" == */tests/* ]] \
  || [[ "$CHECK_PATH" == tests/* ]] \
  || [[ "$CHECK_PATH" == *.test.* ]] \
  || [[ "$CHECK_PATH" == *.spec.* ]]; then
  echo "ERROR: Refusing to reset boundary/spec/test file: $CHECK_PATH" >&2
  exit 1
fi

if [ -n "$REPO_ROOT" ] && command -v codegraphen >/dev/null 2>&1; then
  echo "==> Checking symbols via codegraphen before reset..."
  codegraphen sync "$REPO_ROOT" --json >/dev/null 2>&1 || true
  if OUTLINE=$(codegraphen outline --repo "$REPO_ROOT" "$CHECK_PATH" 2>/dev/null); then
    printf '%s\n' "$OUTLINE" | head -n 20
    echo "    TIP: Confirm no external crate calls these impl internals via 'codegraphen callers <symbol>'."
  fi
fi

EXT="${TARGET_BASE##*.}"

case "$EXT" in
  rs)
    cat <<'EOF' > "$ABS_TARGET"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding *-spec crate.
// Persistent conformance tests in tests/conformance.rs remain untouched.
#![allow(dead_code, unused_imports)]
EOF
    ;;
  ts|tsx)
    cat <<'EOF' > "$ABS_TARGET"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec.ts & conformance.ts.
export {};
throw new Error("TODO: REGENERATE_FROM_SPEC");
EOF
    ;;
  *)
    echo "ERROR: Unsupported extension '.$EXT' (supported: rs, ts, tsx)" >&2
    exit 1
    ;;
esac

echo "==> Reset '$CHECK_PATH' to an empty Hole stub. Ready for Phase B regeneration."
