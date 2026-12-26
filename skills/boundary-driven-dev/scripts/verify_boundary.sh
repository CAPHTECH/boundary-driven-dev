#!/usr/bin/env bash
set -euo pipefail

# Phase B (Implementation & Regeneration Mode) verification gate.
# Run from the target project root directory.
# Usage:
#   <skill-dir>/scripts/verify_boundary.sh [--manifest <path>] [rust|ts] [spec_path_glob...]
# Examples:
#   <skill-dir>/scripts/verify_boundary.sh                                        # reads ./bodd.toml
#   <skill-dir>/scripts/verify_boundary.sh --manifest path/to/bodd.toml
#   <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
#   <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
#
# Environment variables:
#   SKIP_CODEGRAPH=1|0      Explicitly skip (1) or force (0) Step [4/4] codegraphen gate
#                           (overrides [gates] skip_codegraph in bodd.toml)
#   CODEGRAPH_FORBID="..."  Verify forbidden call paths given as "from=>target" pairs (newline- or ;-separated)
#                           (merged with [gates] forbid in bodd.toml when both are set)

toml_scalar() {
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
    BEGIN { cur_sec = "" }
    {
      line = strip_comment($0)
      t = trim(line)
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
          if (length(v) >= 2 && substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") {
            v = substr(v, 2, length(v) - 2)
            gsub(/\\"/, "\"", v)
            gsub(/\\\\/, "\\", v)
          } else if (length(v) >= 2 && substr(v, 1, 1) == "\047" && substr(v, length(v), 1) == "\047") {
            v = substr(v, 2, length(v) - 2)
          }
          print v
          exit
        }
      }
    }
  ' "$file"
}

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

MANIFEST_PATH=""
EXPLICIT_MANIFEST=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --manifest)
      if [ "$#" -lt 2 ]; then
        echo "ERROR [ENV_ERROR]: --manifest requires a file path." >&2
        exit 1
      fi
      MANIFEST_PATH="$2"
      EXPLICIT_MANIFEST=1
      shift 2
      ;;
    --manifest=*)
      MANIFEST_PATH="${1#--manifest=}"
      EXPLICIT_MANIFEST=1
      shift
      ;;
    --)
      shift
      while [ "$#" -gt 0 ]; do
        POSITIONAL+=("$1")
        shift
      done
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [ "$EXPLICIT_MANIFEST" -eq 1 ]; then
  if [ ! -f "$MANIFEST_PATH" ]; then
    echo "ERROR [ENV_ERROR]: Manifest not found: $MANIFEST_PATH" >&2
    exit 1
  fi
elif [ -f "bodd.toml" ]; then
  MANIFEST_PATH="bodd.toml"
fi

LANG_MODE=""
SPEC_ARGS=()

if [ "${#POSITIONAL[@]}" -gt 0 ]; then
  LANG_MODE="${POSITIONAL[0]}"
  if [ "${#POSITIONAL[@]}" -gt 1 ]; then
    SPEC_ARGS=("${POSITIONAL[@]:1}")
  fi
elif [ -n "$MANIFEST_PATH" ]; then
  LANG_MODE=$(toml_scalar "$MANIFEST_PATH" "" "lang")
  if [ -z "$LANG_MODE" ]; then
    LANG_MODE="rust"
  fi
  while IFS= read -r SPEC_ITEM; do
    [ -n "$SPEC_ITEM" ] && SPEC_ARGS+=("$SPEC_ITEM")
  done < <(toml_array "$MANIFEST_PATH" "boundary" "spec_paths")
  echo "==> Loaded manifest: $MANIFEST_PATH (lang=$LANG_MODE, spec_paths=${#SPEC_ARGS[@]})"
else
  LANG_MODE="rust"
fi

EFFECTIVE_SKIP_CODEGRAPH="${SKIP_CODEGRAPH:-}"
if [ -z "${SKIP_CODEGRAPH+x}" ] && [ -n "$MANIFEST_PATH" ]; then
  MANIFEST_SKIP=$(toml_scalar "$MANIFEST_PATH" "gates" "skip_codegraph")
  if [ "$MANIFEST_SKIP" = "true" ]; then
    EFFECTIVE_SKIP_CODEGRAPH="1"
  else
    EFFECTIVE_SKIP_CODEGRAPH="0"
  fi
elif [ -z "$EFFECTIVE_SKIP_CODEGRAPH" ]; then
  EFFECTIVE_SKIP_CODEGRAPH="0"
fi

MANIFEST_FORBID=""
if [ -n "$MANIFEST_PATH" ]; then
  MANIFEST_FORBID=$(toml_array "$MANIFEST_PATH" "gates" "forbid")
fi

EFFECTIVE_FORBID=""
if [ -n "$MANIFEST_FORBID" ] && [ -n "${CODEGRAPH_FORBID:-}" ]; then
  EFFECTIVE_FORBID="${MANIFEST_FORBID}"$'\n'"${CODEGRAPH_FORBID}"
elif [ -n "$MANIFEST_FORBID" ]; then
  EFFECTIVE_FORBID="$MANIFEST_FORBID"
else
  EFFECTIVE_FORBID="${CODEGRAPH_FORBID:-}"
fi

echo "==> [1/4] Checking boundary integrity (spec files must be unmodified)..."
if [ "${#SPEC_ARGS[@]}" -gt 0 ]; then
  if ! command -v git >/dev/null 2>&1 || ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR [ENV_ERROR]: Not a git repository or git unavailable. Cannot verify boundary integrity." >&2
    exit 1
  fi

  PATHSPECS=()
  for arg in "${SPEC_ARGS[@]}"; do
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
    echo "ERROR [BOUNDARY_VIOLATION]: Spec pathspec matched 0 tracked files: ${SPEC_ARGS[*]}" >&2
    echo "       Did you commit Phase A spec files or pass the right glob?" >&2
    exit 1
  fi

  set +e
  git diff --exit-code -- "${PATHSPECS[@]}" >/dev/null 2>&1
  DIFF_RC=$?
  set -e
  if [ "$DIFF_RC" -eq 1 ]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Spec/boundary files were modified during Phase B!" >&2
    git diff --stat -- "${PATHSPECS[@]}" >&2
    exit 1
  elif [ "$DIFF_RC" -gt 1 ]; then
    echo "ERROR [ENV_ERROR]: git diff failed (exit $DIFF_RC)." >&2
    exit "$DIFF_RC"
  fi

  set +e
  git diff --cached --exit-code -- "${PATHSPECS[@]}" >/dev/null 2>&1
  CACHED_RC=$?
  set -e
  if [ "$CACHED_RC" -eq 1 ]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Spec/boundary files have staged modifications during Phase B!" >&2
    git diff --cached --stat -- "${PATHSPECS[@]}" >&2
    exit 1
  elif [ "$CACHED_RC" -gt 1 ]; then
    echo "ERROR [ENV_ERROR]: git diff --cached failed (exit $CACHED_RC)." >&2
    exit "$CACHED_RC"
  fi

  UNTRACKED=$(git ls-files --others --exclude-standard -- "${PATHSPECS[@]}")
  if [ -n "$UNTRACKED" ]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Untracked files detected in spec paths:" >&2
    echo "$UNTRACKED" >&2
    exit 1
  fi
else
  echo "WARN: No spec path glob provided. Skipping git diff boundary check."
fi

case "$LANG_MODE" in
  rust)
    if ! command -v cargo >/dev/null 2>&1; then
      echo "ERROR [ENV_ERROR]: cargo CLI not found in PATH." >&2
      exit 1
    fi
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
      echo "ERROR [VERIFICATION_FAILURE]: 0 tests were executed! Ensure conformance tests are wired in tests/conformance.rs." >&2
      exit 1
    fi
    echo "    Verified total passed tests: $TOTAL_PASSED"
    ;;
  ts)
    if ! command -v npx >/dev/null 2>&1; then
      echo "ERROR [ENV_ERROR]: npx CLI not found in PATH." >&2
      exit 1
    fi
    echo "==> [2/4] Running TypeScript typecheck..."
    npx tsc --noEmit
    echo "==> [3/4] Running Vitest conformance tests..."
    npx vitest run
    ;;
  *)
    echo "ERROR [ENV_ERROR]: Unknown language mode '$LANG_MODE'. Use 'rust' or 'ts'." >&2
    exit 1
    ;;
esac

echo "==> [4/4] Running codegraphen structural gate..."
if [ "$EFFECTIVE_SKIP_CODEGRAPH" = "1" ]; then
  echo "    INFO: SKIP_CODEGRAPH=1 set (or skip_codegraph=true in manifest). Skipping codegraphen gate."
elif ! command -v codegraphen >/dev/null 2>&1; then
  echo "    INFO: codegraphen CLI not found in PATH. Skipping structural gate."
else
  codegraphen sync . --json >/dev/null

  CYCLES_JSON=$(codegraphen cycles --repo . --json)
  CYCLES_COMPACT=$(printf '%s' "$CYCLES_JSON" | tr -d '[:space:]')
  if [ "$CYCLES_COMPACT" != "[]" ]; then
    echo "ERROR [VERIFICATION_FAILURE]: Directed dependency cycle detected by codegraphen!" >&2
    codegraphen cycles --repo . >&2
    exit 1
  fi

  AUDIT_JSON=$(codegraphen audit --repo . --json)
  if ! printf '%s' "$AUDIT_JSON" | grep -Eq '"layer_order_violations"[[:space:]]*:[[:space:]]*0([^0-9]|$)'; then
    echo "ERROR [VERIFICATION_FAILURE]: Layer order violation detected by codegraphen audit!" >&2
    codegraphen audit --repo . >&2
    exit 1
  fi
  codegraphen audit --repo . | tail -n 5

  echo "    diff-impact summary:"
  codegraphen diff-impact --repo . --git-diff --summary || true

  if [ -n "$EFFECTIVE_FORBID" ]; then
    while IFS= read -r RULE; do
      RULE=$(printf '%s' "$RULE" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      [ -z "$RULE" ] && continue
      if [[ "$RULE" != *"=>"* ]]; then
        echo "ERROR [ENV_ERROR]: Invalid CODEGRAPH_FORBID rule (expected 'from=>target'): $RULE" >&2
        exit 1
      fi
      FROM_SYM="${RULE%%=>*}"
      TARGET_SYM="${RULE#*=>}"
      FROM_SYM=$(printf '%s' "$FROM_SYM" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      TARGET_SYM=$(printf '%s' "$TARGET_SYM" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      VERIFY_JSON=$(codegraphen verify --repo . --from "$FROM_SYM" --target "$TARGET_SYM" --include-possible --json)
      if ! printf '%s' "$VERIFY_JSON" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"safe"'; then
        echo "ERROR [VERIFICATION_FAILURE]: Forbidden call path detected ($FROM_SYM -> $TARGET_SYM)!" >&2
        printf '%s\n' "$VERIFY_JSON" >&2
        exit 1
      fi
      echo "    verify OK (safe): $FROM_SYM -> $TARGET_SYM"
    done < <(printf '%s\n' "$EFFECTIVE_FORBID" | tr ';' '\n')
  fi
fi

echo "==> PASS: Boundary intact and all conformance tests succeeded."
