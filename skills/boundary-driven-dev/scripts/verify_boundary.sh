#!/usr/bin/env bash
set -euo pipefail

# Phase B (Implementation & Regeneration Mode) verification gate.
# Run from the target project root directory.
# Usage:
#   <skill-dir>/scripts/verify_boundary.sh [--base <rev>] [--allow-host-only] [--manifest <path>] [rust|ts|python|go|swift|custom] [spec_path_glob...]
# Examples:
#   <skill-dir>/scripts/verify_boundary.sh                                        # reads ./bodd.toml
#   <skill-dir>/scripts/verify_boundary.sh --base <approved-phase-a-commit>       # also rejects committed boundary edits
#   <skill-dir>/scripts/verify_boundary.sh --manifest path/to/bodd.toml
#   <skill-dir>/scripts/verify_boundary.sh rust "crates/*-spec/" "crates/*-impl/tests/"
#   <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
#   <skill-dir>/scripts/verify_boundary.sh python "src/**/spec.py" "src/**/conformance.py" "tests/**/test_*.py"
#   <skill-dir>/scripts/verify_boundary.sh go "pkg/spec/" "pkg/impl/*_test.go"
#   <skill-dir>/scripts/verify_boundary.sh swift "Sources/*Spec/" "Tests/"
#
# In bodd.toml, [commands] lint and [commands] test override preset commands for any language
# (and are used for lang = "custom").
#
# When a manifest is loaded:
#   - its spec_paths are always checked; positional globs only add to them
#   - the manifest itself must be unmodified
#   - if [volatile] impl_paths is declared, every other change under the current directory is rejected
#     unless it matches [gates] allow_paths (lockfiles, host wiring, ...)
#   - with --allow-host-only, a change that touches nothing under impl_paths is not limited that way
#     (used by ci_gate.sh for pull requests unrelated to the slice); the boundary check still applies
#
# On success the last line records what was verified:
#   ==> VERIFIED: tree=<git tree> head=<commit> base=<commit|none> boundary=... scope=... forbid=...
# Once that exact state is committed, `git rev-parse <commit>^{tree}` equals tree=<git tree>.
#
# Environment variables:
#   BODD_BASE=<rev>         Same as --base (the flag wins)
#   SKIP_CODEGRAPH=1|0      Explicitly skip (1) or force (0) Step [4/4] codegraphen gate
#                           (overrides [gates] skip_codegraph in bodd.toml)
#   CODEGRAPH_SCOPE=repo|slice
#                           Scope Step [4/4] cycles/audit to the whole repo (default) or to the slice
#                           (overrides [gates] codegraph_scope in bodd.toml)
#   CODEGRAPH_SCOPE_MODE=intersecting|closed
#                           Match mode when CODEGRAPH_SCOPE=slice and codegraphen supports --scope-mode
#                           (v0.17.0+; overrides [gates] codegraph_scope_mode in bodd.toml; default: intersecting)
#   CODEGRAPH_FORBID="..."  Verify forbidden call paths given as "from=>target" pairs (newline- or ;-separated)
#                           (merged with [gates] forbid in bodd.toml when both are set)
#   ALLOW_UNCHECKED_FORBID=1
#                           Accept a run that cannot check declared forbid rules (codegraphen skipped or missing).
#                           Without it such a run fails; with it the VERIFIED line says forbid=unchecked.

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

# True for git exclusion pathspecs: ":(exclude)x", ":(top,exclude)x", ":!x", ":^x", ":/!x".
is_exclusion_pathspec() {
  local arg="$1" magic short_re='^:/*[!^]'
  if [[ "$arg" == :\(* ]]; then
    magic="${arg%%)*}"
    [[ "$magic" == *exclude* ]]
  else
    [[ "$arg" =~ $short_re ]]
  fi
}

SNAP_DIR=""
TMP_TEST_OUT=""
cleanup() {
  [ -n "$TMP_TEST_OUT" ] && rm -f "$TMP_TEST_OUT"
  [ -n "$SNAP_DIR" ] && rm -rf "$SNAP_DIR"
  return 0
}
trap cleanup EXIT

# Run git against the temporary index/object store so snapshots never touch the user's repository.
snap_git() {
  GIT_INDEX_FILE="${SNAP_DIR}/index" \
  GIT_OBJECT_DIRECTORY="${SNAP_DIR}/objects" \
  GIT_ALTERNATE_OBJECT_DIRECTORIES="${GIT_OBJECTS}${GIT_ALTERNATE_OBJECT_DIRECTORIES:+:${GIT_ALTERNATE_OBJECT_DIRECTORIES}}" \
    git "$@"
}

# Print the git tree id of the whole working tree (tracked + untracked, minus ignored files).
# Starts from HEAD and looks at the disk, so index flags such as assume-unchanged cannot hide edits or
# deletions. Only files left out by an enabled sparse checkout are treated as unchanged.
take_snapshot() (
  cd "$GIT_TOP" || exit 1
  rm -f "${SNAP_DIR}/index"
  snap_git read-tree HEAD || exit 1
  git ls-tree -r -z HEAD > "${SNAP_DIR}/head" || exit 1
  git ls-files -z --cached --others -x .codegraphen --exclude-standard > "${SNAP_DIR}/candidates" || exit 1
  : > "${SNAP_DIR}/present"
  : > "${SNAP_DIR}/deleted"
  : > "${SNAP_DIR}/sparse"
  while IFS= read -r -d '' ENTRY; do
    ENTRY_PATH="${ENTRY#*$'\t'}"
    if [ -f "$ENTRY_PATH" ] || [ -L "$ENTRY_PATH" ] || [ -e "$ENTRY_PATH/.git" ]; then
      printf '%s\0' "$ENTRY_PATH" >&3
    elif [[ "$ENTRY" != 160000\ * ]] || [ ! -d "$ENTRY_PATH" ]; then # keep uninitialized submodules
      printf '%s\0' "$ENTRY_PATH" >&4
    fi
  done < "${SNAP_DIR}/head" 3>> "${SNAP_DIR}/present" 4>> "${SNAP_DIR}/deleted"
  while IFS= read -r -d '' ENTRY; do
    ENTRY="${ENTRY%/}"
    if [ -f "$ENTRY" ] || [ -L "$ENTRY" ] || [ -e "$ENTRY/.git" ]; then
      printf '%s\0' "$ENTRY"
    fi
  done < "${SNAP_DIR}/candidates" >> "${SNAP_DIR}/present"
  if [ "$(git config --bool core.sparseCheckout || true)" = "true" ]; then
    git ls-files -t -s -z > "${SNAP_DIR}/candidates" || exit 1
    while IFS= read -r -d '' ENTRY; do
      ENTRY_PATH="${ENTRY#*$'\t'}"
      if [[ "$ENTRY" == S\ * ]] && [ ! -e "$ENTRY_PATH" ] && [ ! -L "$ENTRY_PATH" ]; then
        printf '%s\0' "${ENTRY#S }"
      fi
    done < "${SNAP_DIR}/candidates" > "${SNAP_DIR}/sparse"
  fi
  snap_git update-index --force-remove -z --stdin < "${SNAP_DIR}/deleted" || exit 1
  snap_git update-index -z --index-info < "${SNAP_DIR}/sparse" || exit 1
  snap_git update-index --add --replace -z --stdin < "${SNAP_DIR}/present" || exit 1
  snap_git write-tree
)

# List initialized submodules with uncommitted contents. A git tree records only a submodule's commit,
# so tree= would not describe the code that was actually tested.
list_dirty_submodules() (
  unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
  cd "$1" || exit 1
  LINKS=$(git -c core.quotepath=off ls-files -s) || exit 1
  while IFS= read -r ENTRY; do
    [[ "$ENTRY" == 160000\ * ]] || continue
    SUB="${ENTRY#*$'\t'}"
    [ -e "$SUB/.git" ] || continue
    SUB_STATUS=$(git -C "$SUB" status --porcelain --untracked-files=normal --ignore-submodules=none) || exit 1
    SUB_HIDDEN=$(git -C "$SUB" ls-files -v | sed -n '/^[a-z]/p') || exit 1 # assume-unchanged files
    if [ -n "$SUB_STATUS" ] || [ -n "$SUB_HIDDEN" ]; then
      printf '%s\n' "$2$SUB"
    else
      list_dirty_submodules "$SUB" "$2$SUB/" || exit 1
    fi
  done <<< "$LINKS"
)

require_clean_submodules() {
  local dirty
  if ! dirty=$(list_dirty_submodules "$GIT_TOP" ""); then
    echo "ERROR [ENV_ERROR]: Could not inspect submodules." >&2
    exit 1
  fi
  if [ -n "$dirty" ]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Submodules have uncommitted changes, which the verified tree cannot record:" >&2
    printf '%s\n' "$dirty" >&2
    exit 1
  fi
}

# List paths (relative to the repository root) that differ between two trees/commits.
changed_paths() {
  local from="$1" to="$2" z=""
  shift 2
  if [ "${1:-}" = "-z" ]; then
    z="-z"
    shift
  fi
  snap_git -c core.quotepath=off -c diff.relative=false diff --no-ext-diff --no-renames --ignore-submodules=none --name-only ${z:+"$z"} "$from" "$to" -- "$@"
}

extract_cycle_paths() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
raw = sys.stdin.read().strip()
if not raw:
    sys.exit(0)
data = json.loads(raw)
if not isinstance(data, list):
    sys.exit(0)
for cycle in data:
    paths = []
    seen = set()
    if isinstance(cycle, dict):
        for sym in cycle.get("vertex_cell_ids") or []:
            if isinstance(sym, str) and sym.startswith("sym:"):
                parts = sym.split(":", 2)
                if len(parts) >= 2 and parts[1] and parts[1] not in seen:
                    seen.add(parts[1])
                    paths.append(parts[1])
    if paths:
        print("\t".join(paths))
    else:
        print("<unknown>")
'
  else
    awk '
      function flush_cycle(    out, p) {
        if (!in_cycle) return
        out = ""
        for (p in seen) {
          if (out == "") out = p
          else out = out "\t" p
        }
        if (out == "") out = "<unknown>"
        print out
        delete seen
        in_cycle = 0
        in_verts = 0
      }
      {
        if ($0 ~ /"vertex_cell_ids"/) {
          flush_cycle()
          in_cycle = 1
          in_verts = 1
        }
        if (in_verts) {
          line = $0
          while (match(line, /"sym:[^":]+:/)) {
            token = substr(line, RSTART + 5, RLENGTH - 6)
            if (token != "") seen[token] = 1
            line = substr(line, RSTART + RLENGTH)
          }
          if ($0 ~ /\]/) {
            in_verts = 0
          }
        }
      }
      END {
        flush_cycle()
      }
    '
  fi
}

MANIFEST_PATH=""
EXPLICIT_MANIFEST=0
BASE_REV="${BODD_BASE:-}"
ALLOW_HOST_ONLY=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --base)
      if [ "$#" -lt 2 ] || [ -z "$2" ]; then
        echo "ERROR [ENV_ERROR]: --base requires a commit." >&2
        exit 1
      fi
      BASE_REV="$2"
      shift 2
      ;;
    --base=*)
      BASE_REV="${1#--base=}"
      if [ -z "$BASE_REV" ]; then
        echo "ERROR [ENV_ERROR]: --base requires a commit." >&2
        exit 1
      fi
      shift
      ;;
    --allow-host-only)
      ALLOW_HOST_ONLY=1
      shift
      ;;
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

if [ -n "$MANIFEST_PATH" ] && [ -L "$MANIFEST_PATH" ]; then
  if [[ "$(git ls-tree HEAD -- "$MANIFEST_PATH" 2>/dev/null || true)" == 100* ]]; then
    echo "ERROR [BOUNDARY_VIOLATION]: Manifest was replaced by a symbolic link: ${MANIFEST_PATH}" >&2
    exit 1
  fi
  echo "ERROR [ENV_ERROR]: Manifest is a symbolic link, so git cannot verify its contents: ${MANIFEST_PATH}" >&2
  echo "       Pass the real file with --manifest, or commit a regular bodd.toml." >&2
  exit 1
fi

LANG_MODE=""
SPEC_ARGS=()

if [ "${#POSITIONAL[@]}" -gt 0 ]; then
  LANG_MODE="${POSITIONAL[0]}"
  if [ "${#POSITIONAL[@]}" -gt 1 ]; then
    SPEC_ARGS=("${POSITIONAL[@]:1}")
  fi
fi
if [ -n "$MANIFEST_PATH" ]; then
  if [ -z "$LANG_MODE" ]; then
    LANG_MODE=$(toml_scalar "$MANIFEST_PATH" "" "lang")
  fi
  LANG_MODE="${LANG_MODE:-rust}"
  for arg in ${SPEC_ARGS[@]+"${SPEC_ARGS[@]}"}; do
    if is_exclusion_pathspec "$arg"; then
      echo "ERROR [ENV_ERROR]: Positional exclusions could hide manifest spec_paths and are not allowed: ${arg}" >&2
      exit 1
    fi
  done
  while IFS= read -r SPEC_ITEM; do
    [ -n "$SPEC_ITEM" ] && SPEC_ARGS+=("$SPEC_ITEM")
  done < <(toml_array "$MANIFEST_PATH" "boundary" "spec_paths")
  echo "==> Loaded manifest: $MANIFEST_PATH (lang=$LANG_MODE, spec_paths=${#SPEC_ARGS[@]})"
fi
LANG_MODE="${LANG_MODE:-rust}"

MANIFEST_SCOPE_PATHS=()
MANIFEST_IMPL_PATHS=()
MANIFEST_ALLOW_PATHS=()
if [ -n "$MANIFEST_PATH" ]; then
  while IFS= read -r SCOPE_ITEM; do
    [ -n "$SCOPE_ITEM" ] && MANIFEST_SCOPE_PATHS+=("$SCOPE_ITEM")
  done < <(toml_array "$MANIFEST_PATH" "gates" "scope_paths")
  while IFS= read -r IMPL_ITEM; do
    [ -n "$IMPL_ITEM" ] && MANIFEST_IMPL_PATHS+=("$IMPL_ITEM")
  done < <(toml_array "$MANIFEST_PATH" "volatile" "impl_paths")
  while IFS= read -r ALLOW_ITEM; do
    [ -n "$ALLOW_ITEM" ] && MANIFEST_ALLOW_PATHS+=("$ALLOW_ITEM")
  done < <(toml_array "$MANIFEST_PATH" "gates" "allow_paths")
fi

echo "==> [1/4] Checking boundary integrity (spec files must be unmodified)..."
PATHSPECS=()
if [ "${#SPEC_ARGS[@]}" -gt 0 ]; then
  if ! command -v git >/dev/null 2>&1 || ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR [ENV_ERROR]: Not a git repository or git unavailable. Cannot verify boundary integrity." >&2
    exit 1
  fi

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

# The checks above only see uncommitted edits. The checks below compare a snapshot of the whole
# working tree with the approved baseline (--base) or, when none is given, with HEAD.
TREE_ID=""
HEAD_ID="none"
BASE_ID="none"
BOUNDARY_STATUS="skipped"
SCOPE_STATUS="skipped"
if command -v git >/dev/null 2>&1 && git rev-parse --verify --quiet 'HEAD^{commit}' >/dev/null 2>&1; then
  HEAD_ID=$(git rev-parse --verify 'HEAD^{commit}')
  GIT_TOP=$(git rev-parse --show-toplevel)
  GIT_OBJECTS=$(cd "$(git rev-parse --git-path objects)" && pwd -P)
  SNAP_DIR=$(mktemp -d)
  mkdir "${SNAP_DIR}/objects"

  REF_ID="$HEAD_ID"
  REF_LABEL="HEAD"
  if [ -n "$BASE_REV" ]; then
    if [[ "$BASE_REV" == -* ]] || ! BASE_ID=$(git rev-parse --verify --quiet "${BASE_REV}^{commit}"); then
      echo "ERROR [ENV_ERROR]: Baseline commit not found: ${BASE_REV} (shallow clone? fetch it first)." >&2
      exit 1
    fi
    if [ "${#SPEC_ARGS[@]}" -eq 0 ]; then
      echo "ERROR [ENV_ERROR]: --base needs spec paths to compare ([boundary] spec_paths or positional globs)." >&2
      exit 1
    fi
    REF_ID="$BASE_ID"
    REF_LABEL="baseline ${BASE_ID}"
  fi

  if ! TREE_ID=$(take_snapshot 2>"${SNAP_DIR}/err"); then
    echo "ERROR [ENV_ERROR]: Could not snapshot the working tree:" >&2
    cat "${SNAP_DIR}/err" >&2
    exit 1
  fi

  if [ "${#SPEC_ARGS[@]}" -gt 0 ]; then
    CHANGED=$(changed_paths "$REF_ID" "$TREE_ID" "${PATHSPECS[@]}")
    if [ -n "$CHANGED" ]; then
      echo "ERROR [BOUNDARY_VIOLATION]: Spec/boundary files differ from ${REF_LABEL}:" >&2
      printf '%s\n' "$CHANGED" >&2
      exit 1
    fi
    if [ "$BASE_ID" = "none" ]; then
      BOUNDARY_STATUS="uncommitted-only"
      echo "    WARN: No --base given. Boundary edits that are already committed are NOT detected."
    else
      BOUNDARY_STATUS="base"
    fi
  fi

  if [ -n "$MANIFEST_PATH" ]; then
    MANIFEST_REAL="$(cd "$(dirname "$MANIFEST_PATH")" && pwd -P)/$(basename "$MANIFEST_PATH")"
    if [[ "$MANIFEST_REAL" != "${GIT_TOP}/"* ]]; then
      if [ "$BASE_ID" != "none" ]; then
        echo "ERROR [ENV_ERROR]: --base cannot vouch for a manifest outside this git repository: ${MANIFEST_PATH}" >&2
        exit 1
      fi
      echo "    WARN: Manifest is outside this git repository; its integrity is not checked."
    else
      MANIFEST_REL="${MANIFEST_REAL#"${GIT_TOP}/"}"
      if ! git cat-file -e "${REF_ID}:${MANIFEST_REL}" 2>/dev/null; then
        echo "ERROR [BOUNDARY_VIOLATION]: Manifest is not part of ${REF_LABEL}: ${MANIFEST_PATH} (commit it with the Phase A baseline)." >&2
        exit 1
      fi
      if [ "$(git rev-parse "${REF_ID}:${MANIFEST_REL}")" != "$(snap_git rev-parse --verify --quiet "${TREE_ID}:${MANIFEST_REL}")" ]; then
        echo "ERROR [BOUNDARY_VIOLATION]: Manifest differs from ${REF_LABEL}: ${MANIFEST_PATH}" >&2
        exit 1
      fi
    fi
  elif git cat-file -e "${REF_ID}:./bodd.toml" 2>/dev/null; then
    echo "ERROR [BOUNDARY_VIOLATION]: bodd.toml exists in ${REF_LABEL} but is missing from the working tree." >&2
    exit 1
  fi

  if [ "${#MANIFEST_IMPL_PATHS[@]}" -gt 0 ]; then
    # match_glob is shared with reset_impl.sh, so whatever --all resets is also accepted here.
    PREFIX=$(git rev-parse --show-prefix)
    CHANGED=""
    IMPL_CHANGED=0
    changed_paths "$REF_ID" "$TREE_ID" -z . > "${SNAP_DIR}/scope"
    while IFS= read -r -d '' CHANGED_ITEM; do
      for arg in "${MANIFEST_IMPL_PATHS[@]}"; do
        if match_glob "${CHANGED_ITEM#"$PREFIX"}" "${arg#:(glob)}"; then
          IMPL_CHANGED=1
          continue 2
        fi
      done
      for arg in ${MANIFEST_ALLOW_PATHS[@]+"${MANIFEST_ALLOW_PATHS[@]}"}; do
        if match_glob "${CHANGED_ITEM#"$PREFIX"}" "${arg#:(glob)}"; then
          continue 2
        fi
      done
      CHANGED+="${CHANGED:+$'\n'}${CHANGED_ITEM}"
    done < "${SNAP_DIR}/scope"
    SCOPE_STATUS="checked"
    if [ -n "$CHANGED" ] && [ "$ALLOW_HOST_ONLY" -eq 1 ] && [ "$IMPL_CHANGED" -eq 0 ]; then
      SCOPE_STATUS="host-only"
      echo "    Nothing under [volatile] impl_paths changed. Other changed files are accepted (--allow-host-only)."
    elif [ -n "$CHANGED" ]; then
      echo "ERROR [BOUNDARY_VIOLATION]: Files outside [volatile] impl_paths differ from ${REF_LABEL}:" >&2
      printf '%s\n' "$CHANGED" >&2
      echo "       Revert them, or have Phase A add generated files to .gitignore or [gates] allow_paths." >&2
      exit 1
    fi
  elif [ -n "$MANIFEST_PATH" ]; then
    echo "    WARN: No [volatile] impl_paths in manifest. Changes outside impl are NOT detected."
  fi
  require_clean_submodules
elif [ -n "$BASE_REV" ]; then
  echo "ERROR [ENV_ERROR]: --base requires a git repository with at least one commit." >&2
  exit 1
fi

# Gate settings are evaluated only after the boundary checks, so an edited manifest is reported as
# BOUNDARY_VIOLATION rather than as a configuration problem.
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

EFFECTIVE_CODEGRAPH_SCOPE=""
if [ -n "${CODEGRAPH_SCOPE+x}" ] && [ -n "${CODEGRAPH_SCOPE}" ]; then
  EFFECTIVE_CODEGRAPH_SCOPE="$CODEGRAPH_SCOPE"
elif [ -n "$MANIFEST_PATH" ]; then
  MANIFEST_SCOPE=$(toml_scalar "$MANIFEST_PATH" "gates" "codegraph_scope")
  if [ -n "$MANIFEST_SCOPE" ]; then
    EFFECTIVE_CODEGRAPH_SCOPE="$MANIFEST_SCOPE"
  else
    EFFECTIVE_CODEGRAPH_SCOPE="repo"
  fi
else
  EFFECTIVE_CODEGRAPH_SCOPE="repo"
fi

if [ "$EFFECTIVE_CODEGRAPH_SCOPE" != "repo" ] && [ "$EFFECTIVE_CODEGRAPH_SCOPE" != "slice" ]; then
  echo "ERROR [ENV_ERROR]: Invalid codegraph_scope '${EFFECTIVE_CODEGRAPH_SCOPE}'. Use 'repo' or 'slice'." >&2
  exit 1
fi

EFFECTIVE_CODEGRAPH_SCOPE_MODE=""
if [ -n "${CODEGRAPH_SCOPE_MODE+x}" ] && [ -n "${CODEGRAPH_SCOPE_MODE}" ]; then
  EFFECTIVE_CODEGRAPH_SCOPE_MODE="$CODEGRAPH_SCOPE_MODE"
elif [ -n "$MANIFEST_PATH" ]; then
  MANIFEST_SCOPE_MODE=$(toml_scalar "$MANIFEST_PATH" "gates" "codegraph_scope_mode")
  if [ -n "$MANIFEST_SCOPE_MODE" ]; then
    EFFECTIVE_CODEGRAPH_SCOPE_MODE="$MANIFEST_SCOPE_MODE"
  else
    EFFECTIVE_CODEGRAPH_SCOPE_MODE="intersecting"
  fi
else
  EFFECTIVE_CODEGRAPH_SCOPE_MODE="intersecting"
fi

if [ "$EFFECTIVE_CODEGRAPH_SCOPE_MODE" != "intersecting" ] && [ "$EFFECTIVE_CODEGRAPH_SCOPE_MODE" != "closed" ]; then
  echo "ERROR [ENV_ERROR]: Invalid codegraph_scope_mode '${EFFECTIVE_CODEGRAPH_SCOPE_MODE}'. Use 'intersecting' or 'closed'." >&2
  exit 1
fi

FORBID_STATUS="none"
if [ -n "$(printf '%s' "$EFFECTIVE_FORBID" | tr -d '; \t\r\n')" ]; then
  FORBID_STATUS="checked"
  FORBID_BLOCKER=""
  if [ "$EFFECTIVE_SKIP_CODEGRAPH" = "1" ]; then
    FORBID_BLOCKER="codegraphen is skipped (SKIP_CODEGRAPH=1 or [gates] skip_codegraph = true)"
  elif ! command -v codegraphen >/dev/null 2>&1; then
    FORBID_BLOCKER="codegraphen CLI not found in PATH"
  fi
  if [ -n "$FORBID_BLOCKER" ]; then
    if [ "${ALLOW_UNCHECKED_FORBID:-0}" != "1" ]; then
      echo "ERROR [ENV_ERROR]: Forbidden-call rules are declared but cannot be checked: ${FORBID_BLOCKER}." >&2
      echo "       Install/enable codegraphen, or set ALLOW_UNCHECKED_FORBID=1 to accept an unchecked run." >&2
      exit 1
    fi
    FORBID_STATUS="unchecked"
  fi
fi

MANIFEST_LINT_CMD=""
MANIFEST_TEST_CMD=""
if [ -n "$MANIFEST_PATH" ]; then
  MANIFEST_LINT_CMD=$(toml_scalar "$MANIFEST_PATH" "commands" "lint")
  MANIFEST_TEST_CMD=$(toml_scalar "$MANIFEST_PATH" "commands" "test")
fi

case "$LANG_MODE" in
  rust)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      if ! command -v cargo >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: cargo CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [2/4] Running cargo clippy (strict)..."
      cargo clippy --workspace --all-targets -- -D warnings
    fi
    if [ -n "$MANIFEST_TEST_CMD" ]; then
      echo "==> [3/4] Running custom test command..."
      bash -c "$MANIFEST_TEST_CMD"
    else
      if ! command -v cargo >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: cargo CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [3/4] Running conformance & unit tests..."
      TMP_TEST_OUT=$(mktemp)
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
    fi
    ;;
  ts)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      if ! command -v npx >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: npx CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [2/4] Running TypeScript typecheck..."
      npx tsc --noEmit
    fi
    if [ -n "$MANIFEST_TEST_CMD" ]; then
      echo "==> [3/4] Running custom test command..."
      bash -c "$MANIFEST_TEST_CMD"
    else
      if ! command -v npx >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: npx CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [3/4] Running Vitest conformance tests..."
      npx vitest run
    fi
    ;;
  python)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      echo "==> [2/4] Running Python lint/typecheck..."
      PY_CHECKED=0
      if command -v ruff >/dev/null 2>&1; then
        ruff check .
        PY_CHECKED=1
      fi
      if command -v pyright >/dev/null 2>&1; then
        pyright
        PY_CHECKED=1
      elif command -v mypy >/dev/null 2>&1; then
        mypy .
        PY_CHECKED=1
      fi
      if [ "$PY_CHECKED" -eq 0 ]; then
        echo "    INFO: No Python linter/typechecker (ruff/pyright/mypy) found in PATH. Skipping lint step."
      fi
    fi
    if [ -n "$MANIFEST_TEST_CMD" ]; then
      echo "==> [3/4] Running custom test command..."
      bash -c "$MANIFEST_TEST_CMD"
    else
      if ! command -v pytest >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: pytest CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [3/4] Running pytest conformance tests..."
      set +e
      pytest
      TEST_RC=$?
      set -e
      if [ "$TEST_RC" -eq 5 ]; then
        echo "ERROR [VERIFICATION_FAILURE]: 0 tests were executed (pytest collected 0 tests)!" >&2
        exit 1
      elif [ "$TEST_RC" -ne 0 ]; then
        exit "$TEST_RC"
      fi
    fi
    ;;
  go)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      if ! command -v go >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: go CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [2/4] Running go vet..."
      go vet ./...
    fi
    if [ -n "$MANIFEST_TEST_CMD" ]; then
      echo "==> [3/4] Running custom test command..."
      bash -c "$MANIFEST_TEST_CMD"
    else
      if ! command -v go >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: go CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [3/4] Running Go conformance & unit tests..."
      TMP_TEST_OUT=$(mktemp)
      set +e
      go test -v ./... 2>&1 | tee "$TMP_TEST_OUT"
      TEST_RC="${PIPESTATUS[0]}"
      set -e
      if [ "$TEST_RC" -ne 0 ]; then
        exit "$TEST_RC"
      fi
      TOTAL_PASSED=$(grep -c '^--- PASS:' "$TMP_TEST_OUT" || true)
      if [ "$TOTAL_PASSED" -eq 0 ]; then
        echo "ERROR [VERIFICATION_FAILURE]: 0 tests were executed! Ensure conformance tests are wired in *_test.go." >&2
        exit 1
      fi
      echo "    Verified total passed tests: $TOTAL_PASSED"
    fi
    ;;
  swift)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      if ! command -v swift >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: swift CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [2/4] Running swift build --build-tests..."
      swift build --build-tests
    fi
    if [ -n "$MANIFEST_TEST_CMD" ]; then
      echo "==> [3/4] Running custom test command..."
      bash -c "$MANIFEST_TEST_CMD"
    else
      if ! command -v swift >/dev/null 2>&1; then
        echo "ERROR [ENV_ERROR]: swift CLI not found in PATH." >&2
        exit 1
      fi
      echo "==> [3/4] Running Swift conformance & unit tests..."
      TMP_TEST_OUT=$(mktemp)
      set +e
      swift test 2>&1 | tee "$TMP_TEST_OUT"
      TEST_RC="${PIPESTATUS[0]}"
      set -e
      if [ "$TEST_RC" -ne 0 ]; then
        exit "$TEST_RC"
      fi
      TOTAL_PASSED=$(awk '
        /Executed [0-9]+ tests?,/ {
          for (i = 1; i <= NF; i++) {
            if ($i == "Executed" && (i + 1) <= NF) {
              n = $(i + 1) + 0
              if (n > xctest_max) xctest_max = n
            }
          }
        }
        /Test run with [0-9]+ tests?/ {
          for (i = 1; i <= NF; i++) {
            if ($i == "with" && (i + 1) <= NF && $(i + 2) ~ /^tests?/) {
              st_sum += $(i + 1) + 0
            }
          }
        }
        END { print xctest_max + st_sum + 0 }
      ' "$TMP_TEST_OUT")
      if [ "$TOTAL_PASSED" -eq 0 ]; then
        echo "ERROR [VERIFICATION_FAILURE]: 0 tests were executed! Ensure conformance tests are wired in Tests/." >&2
        exit 1
      fi
      echo "    Verified total passed tests: $TOTAL_PASSED"
    fi
    ;;
  custom)
    if [ -n "$MANIFEST_LINT_CMD" ]; then
      echo "==> [2/4] Running custom lint command..."
      bash -c "$MANIFEST_LINT_CMD"
    else
      echo "    INFO: No [commands] lint configured in manifest. Skipping lint step."
    fi
    if [ -z "$MANIFEST_TEST_CMD" ]; then
      echo "ERROR [ENV_ERROR]: lang='custom' requires [commands] test in bodd.toml." >&2
      exit 1
    fi
    echo "==> [3/4] Running custom test command..."
    bash -c "$MANIFEST_TEST_CMD"
    ;;
  *)
    echo "ERROR [ENV_ERROR]: Unknown language mode '$LANG_MODE'. Use 'rust', 'ts', 'python', 'go', 'swift', or 'custom'." >&2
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

  if [ "$EFFECTIVE_CODEGRAPH_SCOPE" = "slice" ]; then
    SLICE_PATTERNS=()
    if [ "${#MANIFEST_SCOPE_PATHS[@]}" -gt 0 ]; then
      for RAW_PAT in "${MANIFEST_SCOPE_PATHS[@]}"; do
        CLEAN_PAT="${RAW_PAT#:(glob)}"
        [ -z "$CLEAN_PAT" ] && continue
        [ "$CLEAN_PAT" = "bodd.toml" ] && continue
        SLICE_PATTERNS+=("$CLEAN_PAT")
      done
    else
      for RAW_PAT in "${SPEC_ARGS[@]}" "${MANIFEST_IMPL_PATHS[@]}"; do
        CLEAN_PAT="${RAW_PAT#:(glob)}"
        [ -z "$CLEAN_PAT" ] && continue
        [ "$CLEAN_PAT" = "bodd.toml" ] && continue
        SLICE_PATTERNS+=("$CLEAN_PAT")
      done
    fi

    if [ "${#SLICE_PATTERNS[@]}" -eq 0 ]; then
      echo "ERROR [ENV_ERROR]: codegraph_scope='slice' requires [gates] scope_paths or [boundary] spec_paths / [volatile] impl_paths." >&2
      exit 1
    fi

    PATH_FLAGS=()
    for SLICE_PAT in "${SLICE_PATTERNS[@]}"; do
      PATH_FLAGS+=(--path "$SLICE_PAT")
    done

    CYCLES_HAS_PATH=0
    if codegraphen cycles --help 2>&1 | grep -q -- '--path'; then
      CYCLES_HAS_PATH=1
    fi
    CYCLES_HAS_SCOPE_MODE=0
    if codegraphen cycles --help 2>&1 | grep -q -- '--scope-mode'; then
      CYCLES_HAS_SCOPE_MODE=1
    fi
    AUDIT_HAS_PATH=0
    if codegraphen audit --help 2>&1 | grep -q -- '--path'; then
      AUDIT_HAS_PATH=1
    fi
    AUDIT_HAS_SCOPE_MODE=0
    if codegraphen audit --help 2>&1 | grep -q -- '--scope-mode'; then
      AUDIT_HAS_SCOPE_MODE=1
    fi

    CYCLES_SCOPE_FLAGS=("${PATH_FLAGS[@]}")
    if [ "$CYCLES_HAS_SCOPE_MODE" -eq 1 ]; then
      CYCLES_SCOPE_FLAGS+=(--scope-mode "$EFFECTIVE_CODEGRAPH_SCOPE_MODE")
    fi
    AUDIT_SCOPE_FLAGS=("${PATH_FLAGS[@]}")
    if [ "$AUDIT_HAS_SCOPE_MODE" -eq 1 ]; then
      AUDIT_SCOPE_FLAGS+=(--scope-mode "$EFFECTIVE_CODEGRAPH_SCOPE_MODE")
    fi

    if [ "$CYCLES_HAS_PATH" -eq 1 ]; then
      echo "    INFO: Using native codegraphen --path scoping (codegraph_scope=slice, scope_mode=${EFFECTIVE_CODEGRAPH_SCOPE_MODE})."
      CYCLES_JSON=$(codegraphen cycles --repo . "${CYCLES_SCOPE_FLAGS[@]}" --json)
      CYCLES_COMPACT=$(printf '%s' "$CYCLES_JSON" | tr -d '[:space:]')
      if [ "$CYCLES_COMPACT" != "[]" ]; then
        echo "ERROR [VERIFICATION_FAILURE]: Directed dependency cycle intersecting slice detected by codegraphen!" >&2
        codegraphen cycles --repo . "${CYCLES_SCOPE_FLAGS[@]}" >&2
        exit 1
      fi
    else
      if [ "$EFFECTIVE_CODEGRAPH_SCOPE_MODE" = "closed" ]; then
        echo "    WARN: codegraph_scope_mode='closed' requires codegraphen v0.17.0+ native --scope-mode; falling back to intersecting cycle filtering." >&2
      fi
      CYCLES_JSON=$(codegraphen cycles --repo . --max-cycles 200 --json)
      TOTAL_CYCLES=0
      SLICE_CYCLES=0
      IGNORED_CYCLES=0
      MATCHING_LINES=()
      while IFS= read -r CYCLE_LINE; do
        [ -z "$CYCLE_LINE" ] && continue
        TOTAL_CYCLES=$((TOTAL_CYCLES + 1))
        IN_SLICE=0
        IFS=$'\t' read -r -a CYCLE_FILES <<< "$CYCLE_LINE"
        for CFILE in "${CYCLE_FILES[@]}"; do
          for SLICE_PAT in "${SLICE_PATTERNS[@]}"; do
            if match_glob "$CFILE" "$SLICE_PAT"; then
              IN_SLICE=1
              break 2
            fi
          done
        done
        if [ "$IN_SLICE" -eq 1 ]; then
          SLICE_CYCLES=$((SLICE_CYCLES + 1))
          MATCHING_LINES+=("${CYCLE_LINE//$'\t'/, }")
        else
          IGNORED_CYCLES=$((IGNORED_CYCLES + 1))
        fi
      done < <(printf '%s' "$CYCLES_JSON" | extract_cycle_paths)

      if [ "$SLICE_CYCLES" -gt 0 ]; then
        echo "ERROR [VERIFICATION_FAILURE]: Directed dependency cycle intersecting slice detected by codegraphen (${SLICE_CYCLES} cycle(s))!" >&2
        for MLINE in "${MATCHING_LINES[@]}"; do
          echo "    cycle files: $MLINE" >&2
        done
        exit 1
      fi
      if [ "$IGNORED_CYCLES" -gt 0 ]; then
        echo "    INFO: Ignored ${IGNORED_CYCLES} pre-existing out-of-slice cycle(s) (codegraph_scope=slice)."
      fi
      if [ "$TOTAL_CYCLES" -ge 200 ]; then
        echo "    WARN: codegraphen cycles reached --max-cycles 200 cap; slice-scoped cycle check may be incomplete until codegraphen supports native --path (see CAPHTECH/codegraphen#26)." >&2
      fi
    fi

    if [ "$AUDIT_HAS_PATH" -eq 1 ]; then
      AUDIT_JSON=$(codegraphen audit --repo . "${AUDIT_SCOPE_FLAGS[@]}" --json)
      if ! printf '%s' "$AUDIT_JSON" | grep -Eq '"layer_order_violations"[[:space:]]*:[[:space:]]*0([^0-9]|$)'; then
        echo "ERROR [VERIFICATION_FAILURE]: Layer order violation detected in slice by codegraphen audit!" >&2
        codegraphen audit --repo . "${AUDIT_SCOPE_FLAGS[@]}" >&2
        exit 1
      fi
      codegraphen audit --repo . "${AUDIT_SCOPE_FLAGS[@]}" | tail -n 5
    else
      AUDIT_JSON=$(codegraphen audit --repo . --json)
      LAYER_VIOLATIONS=$(printf '%s' "$AUDIT_JSON" | sed -n 's/.*"layer_order_violations"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1 || true)
      if [ -z "$LAYER_VIOLATIONS" ]; then
        LAYER_VIOLATIONS="unknown"
      fi
      echo "    INFO: codegraph_scope=slice: repo-wide layer_order_violations=${LAYER_VIOLATIONS} (non-blocking until codegraphen supports native --path; see CAPHTECH/codegraphen#26)."
    fi
  else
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
  fi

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

if [ -n "$TREE_ID" ]; then
  require_clean_submodules
  if ! END_TREE_ID=$(take_snapshot 2>"${SNAP_DIR}/err"); then
    echo "ERROR [ENV_ERROR]: Could not snapshot the working tree after the run:" >&2
    cat "${SNAP_DIR}/err" >&2
    exit 1
  fi
  if [ "$END_TREE_ID" != "$TREE_ID" ]; then
    if [ "${#SPEC_ARGS[@]}" -gt 0 ]; then
      CHANGED=$(changed_paths "$TREE_ID" "$END_TREE_ID" "${PATHSPECS[@]}")
      if [ -n "$CHANGED" ]; then
        echo "ERROR [BOUNDARY_VIOLATION]: Spec/boundary files changed while the gate was running:" >&2
        printf '%s\n' "$CHANGED" >&2
        exit 1
      fi
    fi
    echo "ERROR [VERIFICATION_FAILURE]: Files changed while the gate was running, so no single state was verified:" >&2
    changed_paths "$TREE_ID" "$END_TREE_ID" >&2
    echo "       Re-run the gate. If lint/test commands keep writing files, use check-only commands or git-ignore the output." >&2
    exit 1
  fi
fi

case "$BOUNDARY_STATUS" in
  base) echo "==> PASS: Boundary intact and all conformance tests succeeded." ;;
  uncommitted-only) echo "==> PASS: No uncommitted boundary edits and all conformance tests succeeded." ;;
  *) echo "==> PASS: All conformance tests succeeded (boundary NOT checked)." ;;
esac
echo "==> VERIFIED: tree=${TREE_ID:-unavailable} head=${HEAD_ID} base=${BASE_ID} boundary=${BOUNDARY_STATUS} scope=${SCOPE_STATUS} forbid=${FORBID_STATUS}"
