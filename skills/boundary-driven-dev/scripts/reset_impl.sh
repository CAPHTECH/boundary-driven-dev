#!/usr/bin/env bash
set -euo pipefail

# Reset the specified impl file (or all [volatile] impl_paths from bodd.toml)
# back to an empty Hole stub for regeneration.
# Safety guard: refuses to reset files whose repo-relative path (or last 3 path segments)
# contains spec / conformance / tests, is bodd.toml, or matches [boundary] spec_paths in bodd.toml.
# Usage:
#   <skill-dir>/scripts/reset_impl.sh <target_impl_file>
#   <skill-dir>/scripts/reset_impl.sh --all [--manifest <path>]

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

match_glob() {
  local path="$1" raw_pat="$2"
  local pat="${raw_pat#./}"
  local bash_pat=""
  if [[ "$pat" == */ ]]; then
    bash_pat="${pat//\*\*/*}*"
    # shellcheck disable=SC2053
    if [[ "$path" == $bash_pat ]]; then
      return 0
    fi
    if [[ "$pat" == *"**/"* ]]; then
      local collapsed="${pat//\*\*\//}"
      bash_pat="${collapsed//\*\*/*}*"
      # shellcheck disable=SC2053
      if [[ "$path" == $bash_pat ]]; then
        return 0
      fi
    fi
  else
    bash_pat="${pat//\*\*/*}"
    # shellcheck disable=SC2053
    if [[ "$path" == $bash_pat ]] || [[ "$path" == $bash_pat/* ]]; then
      return 0
    fi
    if [[ "$pat" == *"**/"* ]]; then
      local collapsed="${pat//\*\*\//}"
      bash_pat="${collapsed//\*\*/*}"
      # shellcheck disable=SC2053
      if [[ "$path" == $bash_pat ]] || [[ "$path" == $bash_pat/* ]]; then
        return 0
      fi
    fi
  fi
  return 1
}

is_supported_ext() {
  case "$1" in
    rs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|swift|cs|c|cc|cpp|cxx|zig|dart|scala|rb|ex|exs)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_builtin_protected() {
  local check_path="$1"
  local base_name
  base_name=$(basename "$check_path")
  if [ "$base_name" = "bodd.toml" ]; then
    return 0
  fi
  if [[ "$check_path" == *-spec/* ]] \
    || [[ "$check_path" == spec/* ]] \
    || [[ "$check_path" == */spec/* ]] \
    || [[ "$check_path" == *spec.* ]] \
    || [[ "$check_path" == *_spec.* ]] \
    || [[ "$check_path" == *conformance* ]] \
    || [[ "$check_path" == */tests/* ]] \
    || [[ "$check_path" == tests/* ]] \
    || [[ "$check_path" == *.test.* ]] \
    || [[ "$check_path" == *.spec.* ]] \
    || [[ "$check_path" == *_test.* ]] \
    || [[ "$check_path" == test_* ]] \
    || [[ "$check_path" == */test_* ]] \
    || [[ "$check_path" == *Spec.swift ]] \
    || [[ "$check_path" == *Conformance*.swift ]] \
    || [[ "$check_path" == *Tests.swift ]] \
    || [[ "$check_path" == Tests/* ]] \
    || [[ "$check_path" == */Tests/* ]]; then
    return 0
  fi
  return 1
}

is_manifest_protected() {
  local check_path="$1" manifest_file="$2"
  [ -z "$manifest_file" ] && return 1
  [ ! -f "$manifest_file" ] && return 1
  while IFS= read -r RAW_PAT; do
    [ -z "$RAW_PAT" ] && continue
    if match_glob "$check_path" "$RAW_PAT"; then
      return 0
    fi
  done < <(toml_array "$manifest_file" "boundary" "spec_paths")
  return 1
}

write_stub_for_file() {
  local abs_target="$1" ext="$2"
  local pkg_line=""
  case "$ext" in
    rs)
      cat <<'EOF' > "$abs_target"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding *-spec crate.
// Persistent conformance tests in tests/conformance.rs remain untouched.
#![allow(dead_code, unused_imports)]
EOF
      ;;
    ts|tsx)
      cat <<'EOF' > "$abs_target"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec.ts & conformance.ts.
export {};
throw new Error("TODO: REGENERATE_FROM_SPEC");
EOF
      ;;
    js|jsx|mjs|cjs)
      cat <<'EOF' > "$abs_target"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
export {};
throw new Error("TODO: REGENERATE_FROM_SPEC");
EOF
      ;;
    py)
      cat <<'EOF' > "$abs_target"
# REGENERATION TARGET (Phase B)
# Keep this file isolated. Re-implement against the corresponding spec.py & conformance.py.
raise NotImplementedError("TODO: REGENERATE_FROM_SPEC")
EOF
      ;;
    go)
      pkg_line=$(grep -m1 '^package[[:space:]]\+' "$abs_target" || true)
      if [ -z "$pkg_line" ]; then
        pkg_line="package impl"
      fi
      {
        printf '%s\n\n' "$pkg_line"
        cat <<'EOF'
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
      } > "$abs_target"
      ;;
    java|kt|kts)
      pkg_line=$(grep -m1 '^package[[:space:]]\+' "$abs_target" || true)
      {
        if [ -n "$pkg_line" ]; then
          printf '%s\n\n' "$pkg_line"
        fi
        cat <<'EOF'
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
      } > "$abs_target"
      ;;
    swift|cs|c|cc|cpp|cxx|zig|dart|scala)
      cat <<'EOF' > "$abs_target"
// REGENERATION TARGET (Phase B)
// Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
      ;;
    rb|ex|exs)
      cat <<'EOF' > "$abs_target"
# REGENERATION TARGET (Phase B)
# Keep this file isolated. Re-implement against the corresponding spec & conformance suite.
EOF
      ;;
    *)
      echo "ERROR [ENV_ERROR]: Unsupported extension '.$ext' (supported: rs, ts, tsx, js, jsx, mjs, cjs, py, go, java, kt, kts, swift, cs, c, cc, cpp, cxx, zig, dart, scala, rb, ex, exs)" >&2
      return 1
      ;;
  esac
}

compute_check_path() {
  local abs_target="$1" repo_root="$2"
  if [ -n "$repo_root" ] && [[ "$abs_target" == "${repo_root}/"* ]]; then
    printf '%s' "${abs_target#"$repo_root"/}"
  else
    # Outside git, inspect only the last 3 segments to avoid false matches in parent directories.
    printf '%s' "$abs_target" | awk -F/ '{
      n = NF
      if (n >= 3) print $(n-2)"/"$(n-1)"/"$n
      else if (n == 2) print $(n-1)"/"$n
      else print $n
    }'
  fi
}

RESET_ALL=0
MANIFEST_ARG=""
EXPLICIT_MANIFEST=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --all)
      RESET_ALL=1
      shift
      ;;
    --manifest)
      if [ "$#" -lt 2 ]; then
        echo "ERROR [ENV_ERROR]: --manifest requires a file path." >&2
        exit 1
      fi
      MANIFEST_ARG="$2"
      EXPLICIT_MANIFEST=1
      shift 2
      ;;
    --manifest=*)
      MANIFEST_ARG="${1#--manifest=}"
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

if [ "$RESET_ALL" -eq 1 ]; then
  if [ "${#POSITIONAL[@]}" -ne 0 ]; then
    echo "Usage: $0 --all [--manifest <path>]" >&2
    exit 1
  fi

  REPO_ROOT=""
  if command -v git >/dev/null 2>&1; then
    REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || true)
  fi

  MANIFEST_PATH=""
  if [ "$EXPLICIT_MANIFEST" -eq 1 ]; then
    MANIFEST_PATH="$MANIFEST_ARG"
  elif [ -f "./bodd.toml" ]; then
    MANIFEST_PATH="./bodd.toml"
  elif [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/bodd.toml" ]; then
    MANIFEST_PATH="${REPO_ROOT}/bodd.toml"
  else
    MANIFEST_PATH="./bodd.toml"
  fi

  if [ ! -f "$MANIFEST_PATH" ]; then
    echo "ERROR [ENV_ERROR]: Manifest not found for --all: $MANIFEST_PATH" >&2
    exit 1
  fi

  MANIFEST_DIR=$(cd "$(dirname "$MANIFEST_PATH")" && pwd)
  MANIFEST_ABS="${MANIFEST_DIR}/$(basename "$MANIFEST_PATH")"

  if command -v git >/dev/null 2>&1; then
    MANIFEST_REPO_ROOT=$(git -C "$MANIFEST_DIR" rev-parse --show-toplevel 2>/dev/null || true)
    if [ -n "$MANIFEST_REPO_ROOT" ]; then
      REPO_ROOT="$MANIFEST_REPO_ROOT"
    fi
  fi

  IMPL_PATTERNS=()
  while IFS= read -r IMPL_ITEM; do
    [ -n "$IMPL_ITEM" ] && IMPL_PATTERNS+=("$IMPL_ITEM")
  done < <(toml_array "$MANIFEST_ABS" "volatile" "impl_paths")

  if [ "${#IMPL_PATTERNS[@]}" -eq 0 ]; then
    echo "ERROR [ENV_ERROR]: [volatile] impl_paths is empty or missing in manifest: $MANIFEST_PATH" >&2
    exit 1
  fi

  if [ -n "$REPO_ROOT" ] && command -v codegraphen >/dev/null 2>&1; then
    echo "==> Syncing codegraphen before batch reset..."
    codegraphen sync "$REPO_ROOT" --json >/dev/null 2>&1 || true
  fi

  RESET_COUNT=0
  SKIP_COUNT=0

  while IFS= read -r ABS_FILE; do
    [ -z "$ABS_FILE" ] && continue
    FILE_BASE=$(basename "$ABS_FILE")
    if [[ "$FILE_BASE" != *.* ]]; then
      continue
    fi
    EXT="${FILE_BASE##*.}"
    if ! is_supported_ext "$EXT"; then
      continue
    fi

    REL_PATH="${ABS_FILE#"$MANIFEST_DIR"/}"
    MATCHED=0
    for RAW_IMPL_PAT in "${IMPL_PATTERNS[@]}"; do
      if match_glob "$REL_PATH" "$RAW_IMPL_PAT"; then
        MATCHED=1
        break
      fi
    done
    [ "$MATCHED" -eq 0 ] && continue

    CHECK_PATH=$(compute_check_path "$ABS_FILE" "$REPO_ROOT")
    if is_builtin_protected "$CHECK_PATH" || is_manifest_protected "$CHECK_PATH" "$MANIFEST_ABS"; then
      echo "==> Skipping protected boundary file: $CHECK_PATH"
      SKIP_COUNT=$((SKIP_COUNT + 1))
      continue
    fi

    write_stub_for_file "$ABS_FILE" "$EXT"
    echo "==> Reset '$CHECK_PATH' to an empty Hole stub."
    RESET_COUNT=$((RESET_COUNT + 1))
  done < <(
    find "$MANIFEST_DIR" \
      -type d \( -name .git -o -name target -o -name node_modules -o -name .codegraphen -o -name __pycache__ \) -prune \
      -o -type f -print \
      | LC_ALL=C sort
  )

  echo "==> Batch reset complete: ${RESET_COUNT} reset, ${SKIP_COUNT} protected skipped. Ready for Phase B regeneration."
  exit 0
fi

if [ "${#POSITIONAL[@]}" -ne 1 ]; then
  echo "Usage: $0 <target_impl_file>" >&2
  echo "       $0 --all [--manifest <path>]" >&2
  exit 1
fi

TARGET="${POSITIONAL[0]}"

if [ ! -f "$TARGET" ]; then
  echo "ERROR [ENV_ERROR]: File not found: $TARGET" >&2
  exit 1
fi

TARGET_DIR=$(cd "$(dirname "$TARGET")" && pwd)
TARGET_BASE=$(basename "$TARGET")
ABS_TARGET="${TARGET_DIR}/${TARGET_BASE}"

REPO_ROOT=""
if command -v git >/dev/null 2>&1; then
  REPO_ROOT=$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null || true)
fi

CHECK_PATH=$(compute_check_path "$ABS_TARGET" "$REPO_ROOT")

if is_builtin_protected "$CHECK_PATH"; then
  echo "ERROR [BOUNDARY_VIOLATION]: Refusing to reset boundary/spec/test file: $CHECK_PATH" >&2
  exit 1
fi

MANIFEST_FILE=""
if [ "$EXPLICIT_MANIFEST" -eq 1 ]; then
  if [ ! -f "$MANIFEST_ARG" ]; then
    echo "ERROR [ENV_ERROR]: Manifest not found: $MANIFEST_ARG" >&2
    exit 1
  fi
  MANIFEST_FILE="$MANIFEST_ARG"
elif [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/bodd.toml" ]; then
  MANIFEST_FILE="${REPO_ROOT}/bodd.toml"
fi

if [ -n "$MANIFEST_FILE" ] && is_manifest_protected "$CHECK_PATH" "$MANIFEST_FILE"; then
  echo "ERROR [BOUNDARY_VIOLATION]: Refusing to reset boundary/spec/test file (protected by bodd.toml): $CHECK_PATH" >&2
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
write_stub_for_file "$ABS_TARGET" "$EXT"

echo "==> Reset '$CHECK_PATH' to an empty Hole stub. Ready for Phase B regeneration."
