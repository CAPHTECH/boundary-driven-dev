#!/usr/bin/env bash
set -euo pipefail

# Reset the specified impl file back to an empty Hole stub for regeneration.
# Safety guard: refuses to reset files whose repo-relative path (or last 3 path segments)
# contains spec / conformance / tests, or matches [boundary] spec_paths in bodd.toml.
# Usage:
#   <skill-dir>/scripts/reset_impl.sh <target_impl_file>

toml_array() {
  local file="$1" section="$2" key="$3"
  awk -v target_sec="$section" -v target_key="$key" '
    function trim(s) {
      sub(/^[ \t\r]+/, "", s)
      sub(/[ \t\r]+$/, "", s)
      return s
    }
    function strip_comment(line,    i, c, prev, in_dq, in_sq, out) {
      in_dq = 0; in_sq = 0; out = ""; prev = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (c == "\"" && !in_sq && prev != "\\") {
          in_dq = !in_dq
        } else if (c == "\047" && !in_dq) {
          in_sq = !in_sq
        } else if (c == "#" && !in_dq && !in_sq) {
          break
        }
        out = out c
        if (prev == "\\" && c == "\\") prev = ""
        else prev = c
      }
      return out
    }
    function emit_items(buf,    i, n, c, prev, item, mode) {
      n = length(buf); mode = 0; item = ""; prev = ""
      for (i = 1; i <= n; i++) {
        c = substr(buf, i, 1)
        if (mode == 0) {
          if (c == "\"") { mode = 1; item = ""; prev = "" }
          else if (c == "\047") { mode = 2; item = "" }
        } else if (mode == 1) {
          if (c == "\\" && prev != "\\") {
            prev = c
            continue
          }
          if (c == "\"" && prev != "\\") {
            print item
            mode = 0
            prev = ""
          } else {
            item = item c
            prev = ""
          }
        } else if (mode == 2) {
          if (c == "\047") {
            print item
            mode = 0
          } else {
            item = item c
          }
        }
      }
    }
    function find_close_bracket(buf,    i, c, prev, in_dq, in_sq) {
      in_dq = 0; in_sq = 0; prev = ""
      for (i = 1; i <= length(buf); i++) {
        c = substr(buf, i, 1)
        if (c == "\"" && !in_sq && prev != "\\") in_dq = !in_dq
        else if (c == "\047" && !in_dq) in_sq = !in_sq
        else if (c == "]" && !in_dq && !in_sq) return i
        if (prev == "\\" && c == "\\") prev = ""
        else prev = c
      }
      return 0
    }
    BEGIN { cur_sec = ""; collecting = 0; buf = "" }
    {
      line = strip_comment($0)
      t = trim(line)
      if (collecting) {
        buf = buf " " t
        end_idx = find_close_bracket(buf)
        if (end_idx > 0) {
          emit_items(substr(buf, 1, end_idx - 1))
          exit
        }
        next
      }
      if (t == "") next
      if (t ~ /^\[[^\[\]]+\]$/) {
        cur_sec = trim(substr(t, 2, length(t) - 2))
        next
      }
      if (cur_sec == target_sec && index(t, "=") > 0) {
        eq = index(t, "=")
        k = trim(substr(t, 1, eq - 1))
        if (k == target_key) {
          v = trim(substr(t, eq + 1))
          if (substr(v, 1, 1) == "[") {
            rest = substr(v, 2)
            end_idx = find_close_bracket(rest)
            if (end_idx > 0) {
              emit_items(substr(rest, 1, end_idx - 1))
              exit
            } else {
              collecting = 1
              buf = rest
            }
          }
        }
      }
    }
  ' "$file"
}

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <target_impl_file>" >&2
  exit 1
fi

TARGET="$1"

if [ ! -f "$TARGET" ]; then
  echo "ERROR [ENV_ERROR]: File not found: $TARGET" >&2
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
  || [[ "$CHECK_PATH" == spec/* ]] \
  || [[ "$CHECK_PATH" == */spec/* ]] \
  || [[ "$CHECK_PATH" == *spec.* ]] \
  || [[ "$CHECK_PATH" == *_spec.* ]] \
  || [[ "$CHECK_PATH" == *conformance* ]] \
  || [[ "$CHECK_PATH" == */tests/* ]] \
  || [[ "$CHECK_PATH" == tests/* ]] \
  || [[ "$CHECK_PATH" == *.test.* ]] \
  || [[ "$CHECK_PATH" == *.spec.* ]] \
  || [[ "$CHECK_PATH" == *_test.* ]] \
  || [[ "$CHECK_PATH" == test_* ]] \
  || [[ "$CHECK_PATH" == */test_* ]]; then
  echo "ERROR [BOUNDARY_VIOLATION]: Refusing to reset boundary/spec/test file: $CHECK_PATH" >&2
  exit 1
fi

if [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/bodd.toml" ]; then
  while IFS= read -r RAW_PAT; do
    [ -z "$RAW_PAT" ] && continue
    PAT="${RAW_PAT#./}"
    if [[ "$PAT" == */ ]]; then
      BASH_PAT="${PAT//\*\*/*}*"
      # shellcheck disable=SC2053
      if [[ "$CHECK_PATH" == $BASH_PAT ]]; then
        echo "ERROR [BOUNDARY_VIOLATION]: Refusing to reset boundary/spec/test file (protected by bodd.toml): $CHECK_PATH" >&2
        exit 1
      fi
    else
      BASH_PAT="${PAT//\*\*/*}"
      # shellcheck disable=SC2053
      if [[ "$CHECK_PATH" == $BASH_PAT ]] || [[ "$CHECK_PATH" == $BASH_PAT/* ]]; then
        echo "ERROR [BOUNDARY_VIOLATION]: Refusing to reset boundary/spec/test file (protected by bodd.toml): $CHECK_PATH" >&2
        exit 1
      fi
    fi
  done < <(toml_array "${REPO_ROOT}/bodd.toml" "boundary" "spec_paths")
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
  js|jsx|mjs|cjs)
    cat <<'EOF' > "$ABS_TARGET"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
export {};
throw new Error("TODO: REGENERATE_FROM_SPEC");
EOF
    ;;
  py)
    cat <<'EOF' > "$ABS_TARGET"
# REGENERATION TARGET (Phase B)
# Keep this file isolated. Re-implement against the corresponding spec.py & conformance.py.
raise NotImplementedError("TODO: REGENERATE_FROM_SPEC")
EOF
    ;;
  go)
    PKG_LINE=$(grep -m1 '^package[[:space:]]\+' "$ABS_TARGET" || true)
    if [ -z "$PKG_LINE" ]; then
      PKG_LINE="package impl"
    fi
    {
      printf '%s\n\n' "$PKG_LINE"
      cat <<'EOF'
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
    } > "$ABS_TARGET"
    ;;
  java|kt|kts)
    PKG_LINE=$(grep -m1 '^package[[:space:]]\+' "$ABS_TARGET" || true)
    {
      if [ -n "$PKG_LINE" ]; then
        printf '%s\n\n' "$PKG_LINE"
      fi
      cat <<'EOF'
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
    } > "$ABS_TARGET"
    ;;
  swift|cs|c|cc|cpp|cxx|zig|dart|scala)
    cat <<'EOF' > "$ABS_TARGET"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
    ;;
  rb|ex|exs)
    cat <<'EOF' > "$ABS_TARGET"
# REGENERATION TARGET (Phase B)
# Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
    ;;
  *)
    echo "ERROR [ENV_ERROR]: Unsupported extension '.$EXT' (supported: rs, ts, tsx, js, jsx, mjs, cjs, py, go, java, kt, kts, swift, cs, c, cc, cpp, cxx, zig, dart, scala, rb, ex, exs)" >&2
    exit 1
    ;;
esac

echo "==> Reset '$CHECK_PATH' to an empty Hole stub. Ready for Phase B regeneration."
