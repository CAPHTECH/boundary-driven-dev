#!/usr/bin/env bash
set -euo pipefail

# Pre-Tool Write Guard for Boundary-Driven Development (BoDD) Phase B.
# Blocks edits/writes to boundary, spec, conformance, test, and bodd.toml files
# during Phase B. Intended for direct CLI checks or Claude Code PreToolUse hooks.
#
# Usage:
#   <skill-dir>/scripts/pre_tool_guard.sh <file_path>
#   printf '{"tool_input":{"file_path":"..."}}' | <skill-dir>/scripts/pre_tool_guard.sh
#
# Environment variables:
#   BODD_PHASE=A      Bypass guard (Phase A edits boundaries). Defaults to B.
#   BODD_GUARD_OFF=1  Bypass guard explicitly.
#
# Exit codes:
#   0  Allowed (or bypassed, or empty/missing path in hook payload)
#   2  Blocked ([BOUNDARY_VIOLATION])

if [ "${BODD_PHASE:-B}" = "A" ] || [ "${BODD_GUARD_OFF:-0}" = "1" ]; then
  exit 0
fi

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

extract_path_from_json() {
  local payload="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(0)
try:
    data = json.loads(raw)
except Exception:
    sys.exit(0)
if not isinstance(data, dict):
    sys.exit(0)
path = ""
tool_input = data.get("tool_input")
if isinstance(tool_input, dict):
    val = tool_input.get("file_path")
    if isinstance(val, str):
        path = val
    elif isinstance(tool_input.get("path"), str):
        path = tool_input["path"]
if not path:
    for key in ("file_path", "path"):
        val = data.get(key)
        if isinstance(val, str) and val:
            path = val
            break
if path:
    sys.stdout.write(path)
' <<< "$payload"
  else
    printf '%s\n' "$payload" | awk '
      function extract_key(s, key,    pat, rest, out, i, c, prev) {
        pat = "\"" key "\"[ \t\r\n]*:[ \t\r\n]*\""
        if (match(s, pat)) {
          rest = substr(s, RSTART + RLENGTH)
          out = ""
          prev = ""
          for (i = 1; i <= length(rest); i++) {
            c = substr(rest, i, 1)
            if (c == "\\" && prev != "\\") {
              prev = c
              continue
            }
            if (c == "\"" && prev != "\\") {
              return out
            }
            out = out c
            prev = ""
          }
        }
        return ""
      }
      { buf = buf $0 " " }
      END {
        p = extract_key(buf, "file_path")
        if (p == "") p = extract_key(buf, "path")
        if (p != "") printf "%s", p
      }
    '
  fi
}

TARGET=""
if [ "$#" -ge 1 ]; then
  TARGET="$1"
elif [ ! -t 0 ]; then
  PAYLOAD=$(cat)
  if [ -n "$PAYLOAD" ]; then
    TARGET=$(extract_path_from_json "$PAYLOAD")
  fi
fi

if [ -z "$TARGET" ]; then
  exit 0
fi

# Resolve candidate path lexically against nearest existing ancestor so new files work too.
if [[ "$TARGET" == /* ]]; then
  RAW_ABS="$TARGET"
else
  RAW_ABS="${PWD}/${TARGET}"
fi

# Normalize duplicate slashes and '.' segments.
CANDIDATE=$(printf '%s' "$RAW_ABS" | awk -F/ '
  BEGIN { n = 0 }
  {
    for (i = 1; i <= NF; i++) {
      if ($i == "" || $i == ".") continue
      if ($i == "..") {
        if (n > 0) n--
      } else {
        stack[++n] = $i
      }
    }
  }
  END {
    if (n == 0) print "/"
    else {
      out = ""
      for (i = 1; i <= n; i++) out = out "/" stack[i]
      print out
    }
  }
')

# Walk up to nearest existing directory to resolve symlinks consistently with git rev-parse.
PROBE="$CANDIDATE"
SUFFIX=""
while [ ! -d "$PROBE" ] && [ "$PROBE" != "/" ]; do
  BASE=$(basename "$PROBE")
  if [ -z "$SUFFIX" ]; then
    SUFFIX="$BASE"
  else
    SUFFIX="${BASE}/${SUFFIX}"
  fi
  PROBE=$(dirname "$PROBE")
done

if [ -d "$PROBE" ]; then
  RESOLVED_PROBE=$(cd "$PROBE" && pwd -P)
  if [ -n "$SUFFIX" ]; then
    if [ "$RESOLVED_PROBE" = "/" ]; then
      ABS_TARGET="/${SUFFIX}"
    else
      ABS_TARGET="${RESOLVED_PROBE}/${SUFFIX}"
    fi
  else
    ABS_TARGET="$RESOLVED_PROBE"
  fi
  SEARCH_DIR="$RESOLVED_PROBE"
else
  ABS_TARGET="$CANDIDATE"
  SEARCH_DIR="$PWD"
fi

TARGET_BASE=$(basename "$ABS_TARGET")

REPO_ROOT=""
if command -v git >/dev/null 2>&1; then
  REPO_ROOT=$(git -C "$SEARCH_DIR" rev-parse --show-toplevel 2>/dev/null || true)
fi

CHECK_PATH=""
if [ -n "$REPO_ROOT" ] && [[ "$ABS_TARGET" == "${REPO_ROOT}/"* ]]; then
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

block_write() {
  local display_path="$1"
  local reason="${2:-}"
  if [ -n "$reason" ]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Blocked write to boundary file during Phase B: ${display_path} (${reason})" >&2
  else
    echo "ERROR [BOUNDARY_VIOLATION]: Blocked write to boundary file during Phase B: ${display_path}" >&2
  fi
  exit 2
}

if [ "$TARGET_BASE" = "bodd.toml" ]; then
  block_write "$CHECK_PATH"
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
  || [[ "$CHECK_PATH" == */test_* ]] \
  || [[ "$CHECK_PATH" == *Spec.swift ]] \
  || [[ "$CHECK_PATH" == *Conformance*.swift ]] \
  || [[ "$CHECK_PATH" == *Tests.swift ]] \
  || [[ "$CHECK_PATH" == Tests/* ]] \
  || [[ "$CHECK_PATH" == */Tests/* ]]; then
  block_write "$CHECK_PATH"
fi

MANIFEST_FILE=""
if [ -n "$REPO_ROOT" ] && [ -f "${REPO_ROOT}/bodd.toml" ]; then
  MANIFEST_FILE="${REPO_ROOT}/bodd.toml"
elif [ -z "$REPO_ROOT" ] && [ -f "${PWD}/bodd.toml" ]; then
  MANIFEST_FILE="${PWD}/bodd.toml"
fi

if [ -n "$MANIFEST_FILE" ]; then
  while IFS= read -r RAW_PAT; do
    [ -z "$RAW_PAT" ] && continue
    if match_glob "$CHECK_PATH" "$RAW_PAT"; then
      block_write "$CHECK_PATH" "protected by bodd.toml"
    fi
  done < <(toml_array "$MANIFEST_FILE" "boundary" "spec_paths")
fi

exit 0
