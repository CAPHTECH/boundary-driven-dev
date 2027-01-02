#!/usr/bin/env bash
set -euo pipefail

# Self-contained regression test suite for verify_boundary.sh and reset_impl.sh.
# Runs entirely inside a temporary directory and covers Rust, TypeScript, and
# optional codegraphen CODEGRAPH_FORBID gates.

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SKILL_DIR="${REPO_ROOT}/skills/boundary-driven-dev"
VERIFY="${SKILL_DIR}/scripts/verify_boundary.sh"
RESET="${SKILL_DIR}/scripts/reset_impl.sh"
CI_GATE="${SKILL_DIR}/scripts/ci_gate.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
  if [ "$#" -ge 2 ]; then
    printf '      %s\n' "$2" >&2
  fi
}

skip() {
  SKIP_COUNT=$((SKIP_COUNT + 1))
  printf 'SKIP: %s\n' "$1"
}

git_init_commit() {
  local dir="$1"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=Test -c user.email=test@local commit -q -m "fixture baseline"
}

git_commit_all() {
  git -C "$1" add -A
  git -C "$1" -c user.name=Test -c user.email=test@local commit -q -m "$2"
}

run_capture() {
  local out_file="$1"
  shift
  set +e
  "$@" >"$out_file" 2>&1
  LAST_RC=$?
  set -e
}

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------
RUST_WS="${TMP}/rust-ws"
mkdir -p "${RUST_WS}/crates/demo-spec/src" "${RUST_WS}/crates/demo-impl/src" "${RUST_WS}/crates/demo-impl/tests"

cat <<'EOF' > "${RUST_WS}/.gitignore"
/target
/.codegraphen
EOF

cat <<'EOF' > "${RUST_WS}/Cargo.toml"
[workspace]
resolver = "2"
members = ["crates/demo-spec", "crates/demo-impl"]
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-spec/Cargo.toml"
[package]
name = "demo-spec"
version = "0.1.0"
edition = "2021"
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-spec/src/lib.rs"
pub mod conformance;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Amount(pub u64);

pub trait Calc {
    fn compute(&self, input: Amount) -> Amount;
}
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-spec/src/conformance.rs"
use crate::{Amount, Calc};

pub fn contract_basic<C: Calc>(calc: &C) {
    assert_eq!(calc.compute(Amount(100)), Amount(90));
}
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-impl/Cargo.toml"
[package]
name = "demo-impl"
version = "0.1.0"
edition = "2021"

[dependencies]
demo-spec = { path = "../demo-spec" }
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-impl/src/lib.rs"
use demo_spec::{Amount, Calc};

pub struct DefaultCalc;

fn pure_step(input: Amount) -> Amount {
    Amount(input.0.saturating_sub(input.0 / 10))
}

fn side_effect_step(value: Amount) -> Amount {
    value
}

impl Calc for DefaultCalc {
    fn compute(&self, input: Amount) -> Amount {
        let out = pure_step(input);
        side_effect_step(out)
    }
}
EOF

cat <<'EOF' > "${RUST_WS}/crates/demo-impl/tests/conformance.rs"
use demo_impl::DefaultCalc;
use demo_spec::conformance;

#[test]
fn basic_case() {
    conformance::contract_basic(&DefaultCalc);
}
EOF

# The gate rejects runs that create files, so the lockfile must be part of the baseline.
cargo generate-lockfile --offline --manifest-path "${RUST_WS}/Cargo.toml" >/dev/null 2>&1
git_init_commit "$RUST_WS"

# TypeScript fixture with offline fake npx shim
TS_WS="${TMP}/ts-ws"
mkdir -p "${TS_WS}/src/features/calc"
cat <<'EOF' > "${TS_WS}/src/features/calc/spec.ts"
export interface Calc {
  compute(input: number): number;
}
EOF
cat <<'EOF' > "${TS_WS}/src/features/calc/conformance.ts"
import type { Calc } from "./spec";
export function runCalc(c: Calc): number {
  return c.compute(100);
}
EOF
cat <<'EOF' > "${TS_WS}/src/features/calc/gen.impl.ts"
import type { Calc } from "./spec";
export function createCalc(): Calc {
  return { compute: (x) => x - Math.floor(x / 10) };
}
EOF
cat <<'EOF' > "${TS_WS}/src/features/calc/gen.impl.test.ts"
import { runCalc } from "./conformance";
import { createCalc } from "./gen.impl";
runCalc(createCalc());
EOF
git_init_commit "$TS_WS"

FAKE_BIN="${TMP}/fake-bin"
mkdir -p "$FAKE_BIN"
cat <<'EOF' > "${FAKE_BIN}/npx"
#!/usr/bin/env bash
if [ "${1:-}" = "tsc" ] && [ "${2:-}" = "--noEmit" ]; then
  echo "fake tsc ok"
  exit 0
fi
if [ "${1:-}" = "vitest" ] && [ "${2:-}" = "run" ]; then
  echo "fake vitest ok"
  exit 0
fi
echo "unexpected npx args: $*" >&2
exit 2
EOF
chmod +x "${FAKE_BIN}/npx"

OUT="${TMP}/out.txt"

# ---------------------------------------------------------------------------
# Rust tests (T1-T8)
# ---------------------------------------------------------------------------
# T1: Rust positive pass
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -eq 0 ] && grep -q "Verified total passed tests: 1" "$OUT"; then
  pass "T1 Rust positive pass"
else
  fail "T1 Rust positive pass" "rc=${LAST_RC} $(tail -n 5 "$OUT")"
fi

# T2: Rust unstaged 1-char edit in spec
printf '\n' >> "${RUST_WS}/crates/demo-spec/src/lib.rs"
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "Spec/boundary files were modified" "$OUT"; then
  pass "T2 Rust unstaged spec edit rejected"
else
  fail "T2 Rust unstaged spec edit rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi

# T3: Rust staged edit in spec
git -C "$RUST_WS" add crates/demo-spec/src/lib.rs
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "staged modifications" "$OUT"; then
  pass "T3 Rust staged spec edit rejected"
else
  fail "T3 Rust staged spec edit rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi
git -C "$RUST_WS" reset -q HEAD -- crates/demo-spec/src/lib.rs
git -C "$RUST_WS" checkout -q -- crates/demo-spec/src/lib.rs

# T4: Rust untracked file in spec
echo "// stray" > "${RUST_WS}/crates/demo-spec/src/stray.rs"
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "Untracked files detected" "$OUT"; then
  pass "T4 Rust untracked spec file rejected"
else
  fail "T4 Rust untracked spec file rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi
rm -f "${RUST_WS}/crates/demo-spec/src/stray.rs"

# T5: Rust unmatched glob
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-missing/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "matched 0 tracked files" "$OUT"; then
  pass "T5 Rust unmatched glob rejected"
else
  fail "T5 Rust unmatched glob rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi

# T6: Rust missing .git
mv "${RUST_WS}/.git" "${RUST_WS}/.git.bak"
run_capture "$OUT" bash -c "cd '${RUST_WS}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "Not a git repository" "$OUT" && ! grep -q "Spec/boundary files were modified" "$OUT"; then
  pass "T6 Rust missing .git reports git error accurately"
else
  fail "T6 Rust missing .git reports git error accurately" "rc=${LAST_RC} $(cat "$OUT")"
fi
mv "${RUST_WS}/.git.bak" "${RUST_WS}/.git"

# T7: Rust 0-test run
RUST_ZERO="${TMP}/rust-zero"
cp -R "$RUST_WS" "$RUST_ZERO"
rm -rf "${RUST_ZERO}/.git"
echo "// no tests" > "${RUST_ZERO}/crates/demo-impl/tests/conformance.rs"
git_init_commit "$RUST_ZERO"
run_capture "$OUT" bash -c "cd '${RUST_ZERO}' && SKIP_CODEGRAPH=1 '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
if [ "$LAST_RC" -ne 0 ] && grep -q "0 tests were executed" "$OUT"; then
  pass "T7 Rust 0-test run rejected"
else
  fail "T7 Rust 0-test run rejected" "rc=${LAST_RC} $(tail -n 5 "$OUT")"
fi

# T8: reset_impl.sh Rust guards & valid stub inside parent dir containing "spec"
RUST_SPEC_PARENT="${TMP}/exp-spec-parent"
cp -R "$RUST_WS" "$RUST_SPEC_PARENT"
run_capture "$OUT" "$RESET" "${RUST_SPEC_PARENT}/crates/demo-spec/src/lib.rs"
T8_SPEC_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${RUST_SPEC_PARENT}/crates/demo-impl/tests/conformance.rs"
T8_TEST_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${RUST_SPEC_PARENT}/crates/demo-impl/src/lib.rs"
T8_IMPL_RC=$LAST_RC
run_capture "$OUT" cargo check --manifest-path "${RUST_SPEC_PARENT}/Cargo.toml" -p demo-impl --lib
T8_CHECK_RC=$LAST_RC
if [ "$T8_SPEC_RC" -ne 0 ] && [ "$T8_TEST_RC" -ne 0 ] && [ "$T8_IMPL_RC" -eq 0 ] && [ "$T8_CHECK_RC" -eq 0 ]; then
  pass "T8 reset_impl.sh Rust guards and valid stub (spec in parent dir)"
else
  fail "T8 reset_impl.sh Rust guards and valid stub" "spec=${T8_SPEC_RC} test=${T8_TEST_RC} impl=${T8_IMPL_RC} check=${T8_CHECK_RC} $(cat "$OUT")"
fi

# ---------------------------------------------------------------------------
# TypeScript tests (T9-T13)
# ---------------------------------------------------------------------------
# T9: TS positive pass
run_capture "$OUT" bash -c "cd '${TS_WS}' && PATH='${FAKE_BIN}:${PATH}' SKIP_CODEGRAPH=1 '${VERIFY}' ts 'src/**/spec.ts' 'src/**/conformance.ts' 'src/**/*.impl.test.ts'"
if [ "$LAST_RC" -eq 0 ]; then
  pass "T9 TS positive pass"
else
  fail "T9 TS positive pass" "rc=${LAST_RC} $(cat "$OUT")"
fi

# T10: TS edit in spec.ts
echo "// edited" >> "${TS_WS}/src/features/calc/spec.ts"
run_capture "$OUT" bash -c "cd '${TS_WS}' && PATH='${FAKE_BIN}:${PATH}' SKIP_CODEGRAPH=1 '${VERIFY}' ts 'src/**/spec.ts' 'src/**/conformance.ts' 'src/**/*.impl.test.ts'"
if [ "$LAST_RC" -ne 0 ] && grep -q "Spec/boundary files were modified" "$OUT"; then
  pass "T10 TS spec.ts edit rejected"
else
  fail "T10 TS spec.ts edit rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi
git -C "$TS_WS" checkout -q -- src/features/calc/spec.ts

# T11: TS edit in gen.impl.test.ts
echo "// edited" >> "${TS_WS}/src/features/calc/gen.impl.test.ts"
run_capture "$OUT" bash -c "cd '${TS_WS}' && PATH='${FAKE_BIN}:${PATH}' SKIP_CODEGRAPH=1 '${VERIFY}' ts 'src/**/spec.ts' 'src/**/conformance.ts' 'src/**/*.impl.test.ts'"
if [ "$LAST_RC" -ne 0 ] && grep -q "Spec/boundary files were modified" "$OUT"; then
  pass "T11 TS gen.impl.test.ts edit rejected"
else
  fail "T11 TS gen.impl.test.ts edit rejected" "rc=${LAST_RC} $(cat "$OUT")"
fi
git -C "$TS_WS" checkout -q -- src/features/calc/gen.impl.test.ts

# T12: reset_impl.sh TS guards
run_capture "$OUT" "$RESET" "${TS_WS}/src/features/calc/spec.ts"
T12_SPEC_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${TS_WS}/src/features/calc/conformance.ts"
T12_CONF_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${TS_WS}/src/features/calc/gen.impl.test.ts"
T12_TEST_RC=$LAST_RC
if [ "$T12_SPEC_RC" -ne 0 ] && [ "$T12_CONF_RC" -ne 0 ] && [ "$T12_TEST_RC" -ne 0 ]; then
  pass "T12 reset_impl.sh TS guards (spec, conformance, *.test.ts)"
else
  fail "T12 reset_impl.sh TS guards" "spec=${T12_SPEC_RC} conf=${T12_CONF_RC} test=${T12_TEST_RC}"
fi

# T13: reset_impl.sh TS reset succeeds inside parent dir containing "spec"
TS_SPEC_PARENT="${TMP}/exp-spec-ts"
cp -R "$TS_WS" "$TS_SPEC_PARENT"
run_capture "$OUT" "$RESET" "${TS_SPEC_PARENT}/src/features/calc/gen.impl.ts"
if [ "$LAST_RC" -eq 0 ] && grep -q "REGENERATE_FROM_SPEC" "${TS_SPEC_PARENT}/src/features/calc/gen.impl.ts"; then
  pass "T13 reset_impl.sh TS reset (spec in parent dir)"
else
  fail "T13 reset_impl.sh TS reset" "rc=${LAST_RC} $(cat "$OUT")"
fi

# ---------------------------------------------------------------------------
# Optional codegraphen tests (T14-T15)
# ---------------------------------------------------------------------------
if command -v codegraphen >/dev/null 2>&1; then
  # T14: unreachable forbidden rule passes
  run_capture "$OUT" bash -c "cd '${RUST_WS}' && CODEGRAPH_FORBID='sym:crates/demo-impl/src/lib.rs:function:pure_step=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step' '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
  if [ "$LAST_RC" -eq 0 ] && grep -q "verify OK (safe)" "$OUT"; then
    pass "T14 codegraphen CODEGRAPH_FORBID safe path passes"
  else
    fail "T14 codegraphen CODEGRAPH_FORBID safe path passes" "rc=${LAST_RC} $(tail -n 10 "$OUT")"
  fi

  # T15: reachable forbidden rule fails
  run_capture "$OUT" bash -c "cd '${RUST_WS}' && CODEGRAPH_FORBID='sym:crates/demo-impl/src/lib.rs:method:DefaultCalc[Calc]::compute=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step' '${VERIFY}' rust 'crates/*-spec/' 'crates/*-impl/tests/'"
  if [ "$LAST_RC" -ne 0 ] && grep -q "Forbidden call path detected" "$OUT"; then
    pass "T15 codegraphen CODEGRAPH_FORBID unsafe path rejected"
  else
    fail "T15 codegraphen CODEGRAPH_FORBID unsafe path rejected" "rc=${LAST_RC} $(tail -n 15 "$OUT")"
  fi
else
  skip "T14 codegraphen CODEGRAPH_FORBID safe (codegraphen not installed)"
  skip "T15 codegraphen CODEGRAPH_FORBID unsafe (codegraphen not installed)"
fi

# ---------------------------------------------------------------------------
# bodd.toml manifest tests (T16-T20)
# ---------------------------------------------------------------------------
RUST_MANIFEST="${TMP}/rust-manifest"
cp -R "$RUST_WS" "$RUST_MANIFEST"
rm -rf "${RUST_MANIFEST}/.git"
cat <<'EOF' > "${RUST_MANIFEST}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
  "crates/demo-impl/src/custom_contract.rs",
]

[volatile]
impl_paths = ["crates/*-impl/src/"]

[gates]
skip_codegraph = true
EOF
echo "// custom contract" > "${RUST_MANIFEST}/crates/demo-impl/src/custom_contract.rs"
git_init_commit "$RUST_MANIFEST"

# T16: bodd.toml zero-arg Rust positive pass
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${VERIFY}'"
if [ "$LAST_RC" -eq 0 ] && grep -q "Loaded manifest: bodd.toml" "$OUT" && grep -q "Verified total passed tests: 1" "$OUT" && grep -q "skip_codegraph=true in manifest" "$OUT"; then
  pass "T16 bodd.toml zero-arg Rust positive pass"
else
  fail "T16 bodd.toml zero-arg Rust positive pass" "rc=${LAST_RC} $(tail -n 10 "$OUT")"
fi

# T17: bodd.toml rejects unstaged spec edit with [BOUNDARY_VIOLATION]
printf '\n' >> "${RUST_MANIFEST}/crates/demo-spec/src/lib.rs"
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${VERIFY}'"
if [ "$LAST_RC" -ne 0 ] && grep -q "\[BOUNDARY_VIOLATION\]" "$OUT" && grep -q "Spec/boundary files were modified" "$OUT"; then
  pass "T17 bodd.toml rejects unstaged spec edit"
else
  fail "T17 bodd.toml rejects unstaged spec edit" "rc=${LAST_RC} $(cat "$OUT")"
fi
git -C "$RUST_MANIFEST" checkout -q -- crates/demo-spec/src/lib.rs

# T18: reset_impl.sh protects custom boundary path declared in bodd.toml
run_capture "$OUT" "$RESET" "${RUST_MANIFEST}/crates/demo-impl/src/custom_contract.rs"
T18_CUSTOM_RC=$LAST_RC
T18_CUSTOM_MSG=$(cat "$OUT")
run_capture "$OUT" "$RESET" "${RUST_MANIFEST}/crates/demo-impl/src/lib.rs"
T18_IMPL_RC=$LAST_RC
if [ "$T18_CUSTOM_RC" -ne 0 ] && printf '%s' "$T18_CUSTOM_MSG" | grep -q "protected by bodd.toml" && [ "$T18_IMPL_RC" -eq 0 ]; then
  pass "T18 reset_impl.sh protects bodd.toml boundary path"
else
  fail "T18 reset_impl.sh protects bodd.toml boundary path" "custom=${T18_CUSTOM_RC} impl=${T18_IMPL_RC} msg=${T18_CUSTOM_MSG}"
fi

# T19: missing explicit --manifest fails with [ENV_ERROR]
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${VERIFY}' --manifest nonexistent.toml"
if [ "$LAST_RC" -ne 0 ] && grep -q "\[ENV_ERROR\]" "$OUT" && grep -q "Manifest not found" "$OUT"; then
  pass "T19 missing --manifest reports ENV_ERROR"
else
  fail "T19 missing --manifest reports ENV_ERROR" "rc=${LAST_RC} $(cat "$OUT")"
fi

# T20: bodd.toml [gates] forbid rules with codegraphen (and SKIP_CODEGRAPH=0 override)
if command -v codegraphen >/dev/null 2>&1; then
  RUST_FORBID_SAFE="${TMP}/rust-forbid-safe"
  cp -R "$RUST_WS" "$RUST_FORBID_SAFE"
  rm -rf "${RUST_FORBID_SAFE}/.git"
  cat <<'EOF' > "${RUST_FORBID_SAFE}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
]

[gates]
forbid = [
  "sym:crates/demo-impl/src/lib.rs:function:pure_step=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step",
]
skip_codegraph = true
EOF
  git_init_commit "$RUST_FORBID_SAFE"

  # Safe path passes when SKIP_CODEGRAPH=0 overrides skip_codegraph = true
  run_capture "$OUT" bash -c "cd '${RUST_FORBID_SAFE}' && SKIP_CODEGRAPH=0 '${VERIFY}'"
  T20_SAFE_RC=$LAST_RC
  T20_SAFE_OUT=$(cat "$OUT")

  # Unsafe path fails via [gates] forbid
  cat <<'EOF' > "${RUST_FORBID_SAFE}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
]

[gates]
forbid = [
  "sym:crates/demo-impl/src/lib.rs:method:DefaultCalc[Calc]::compute=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step",
]
skip_codegraph = false
EOF
  git -C "$RUST_FORBID_SAFE" add bodd.toml
  git -C "$RUST_FORBID_SAFE" -c user.name=Test -c user.email=test@local commit -q -m "unsafe forbid rule"
  run_capture "$OUT" bash -c "cd '${RUST_FORBID_SAFE}' && '${VERIFY}'"
  T20_UNSAFE_RC=$LAST_RC
  T20_UNSAFE_OUT=$(cat "$OUT")

  if [ "$T20_SAFE_RC" -eq 0 ] && printf '%s' "$T20_SAFE_OUT" | grep -q "verify OK (safe)" \
    && [ "$T20_UNSAFE_RC" -ne 0 ] && printf '%s' "$T20_UNSAFE_OUT" | grep -q "\[VERIFICATION_FAILURE\]" \
    && printf '%s' "$T20_UNSAFE_OUT" | grep -q "Forbidden call path detected"; then
    pass "T20 bodd.toml [gates] forbid and SKIP_CODEGRAPH=0 override"
  else
    fail "T20 bodd.toml [gates] forbid and SKIP_CODEGRAPH=0 override" "safe_rc=${T20_SAFE_RC} unsafe_rc=${T20_UNSAFE_RC} safe_out=$(printf '%s' "$T20_SAFE_OUT" | tail -n 5) unsafe_out=$(printf '%s' "$T20_UNSAFE_OUT" | tail -n 5)"
  fi
else
  skip "T20 bodd.toml [gates] forbid (codegraphen not installed)"
fi

# ---------------------------------------------------------------------------
# Multi-language & custom command tests (T21-T25)
# ---------------------------------------------------------------------------
# T21: Python preset via bodd.toml (pass on exit 0; reject exit 5 as 0-test run)
PY_WS="${TMP}/py-ws"
mkdir -p "${PY_WS}/src/features/calc" "${PY_WS}/tests/features/calc"
echo "# spec" > "${PY_WS}/src/features/calc/spec.py"
echo "# conformance" > "${PY_WS}/src/features/calc/conformance.py"
echo "# impl" > "${PY_WS}/src/features/calc/impl.py"
echo "# test" > "${PY_WS}/tests/features/calc/test_impl.py"
cat <<'EOF' > "${PY_WS}/bodd.toml"
lang = "python"

[boundary]
spec_paths = [
  "src/**/spec.py",
  "src/**/conformance.py",
  "tests/**/test_*.py",
]

[gates]
skip_codegraph = true
EOF
git_init_commit "$PY_WS"

PY_FAKE_BIN="${TMP}/py-fake-bin"
mkdir -p "$PY_FAKE_BIN"
cat <<'EOF' > "${PY_FAKE_BIN}/ruff"
#!/usr/bin/env bash
exit 0
EOF
cat <<'EOF' > "${PY_FAKE_BIN}/pyright"
#!/usr/bin/env bash
exit 0
EOF
cat <<'EOF' > "${PY_FAKE_BIN}/pytest"
#!/usr/bin/env bash
if [ "${FAKE_PYTEST_RC:-0}" -eq 5 ]; then
  echo "collected 0 items"
  exit 5
fi
echo "1 passed"
exit 0
EOF
chmod +x "${PY_FAKE_BIN}/ruff" "${PY_FAKE_BIN}/pyright" "${PY_FAKE_BIN}/pytest"

run_capture "$OUT" bash -c "cd '${PY_WS}' && PATH='${PY_FAKE_BIN}:${PATH}' '${VERIFY}'"
T21_PASS_RC=$LAST_RC
run_capture "$OUT" bash -c "cd '${PY_WS}' && PATH='${PY_FAKE_BIN}:${PATH}' FAKE_PYTEST_RC=5 '${VERIFY}'"
T21_ZERO_RC=$LAST_RC
T21_ZERO_OUT=$(cat "$OUT")
if [ "$T21_PASS_RC" -eq 0 ] && [ "$T21_ZERO_RC" -ne 0 ] && printf '%s' "$T21_ZERO_OUT" | grep -q "\[VERIFICATION_FAILURE\]" && printf '%s' "$T21_ZERO_OUT" | grep -q "0 tests were executed"; then
  pass "T21 Python preset pass and exit-5 0-test rejection"
else
  fail "T21 Python preset pass and exit-5 0-test rejection" "pass_rc=${T21_PASS_RC} zero_rc=${T21_ZERO_RC} out=${T21_ZERO_OUT}"
fi

# T22: Go preset via bodd.toml (pass with --- PASS:; reject 0 tests)
GO_WS="${TMP}/go-ws"
mkdir -p "${GO_WS}/pkg/calc/spec" "${GO_WS}/pkg/calc/impl"
printf 'package spec\n' > "${GO_WS}/pkg/calc/spec/spec.go"
printf 'package demo\n' > "${GO_WS}/pkg/calc/impl/impl.go"
printf 'package demo_test\n' > "${GO_WS}/pkg/calc/impl/conformance_test.go"
cat <<'EOF' > "${GO_WS}/bodd.toml"
lang = "go"

[boundary]
spec_paths = [
  "pkg/*/spec/",
  "pkg/*/impl/*_test.go",
]

[gates]
skip_codegraph = true
EOF
git_init_commit "$GO_WS"

GO_FAKE_BIN="${TMP}/go-fake-bin"
mkdir -p "$GO_FAKE_BIN"
cat <<'EOF' > "${GO_FAKE_BIN}/go"
#!/usr/bin/env bash
if [ "${1:-}" = "vet" ]; then
  echo "fake go vet ok"
  exit 0
fi
if [ "${1:-}" = "test" ]; then
  if [ "${FAKE_GO_ZERO:-0}" = "1" ]; then
    echo "?   example.com/pkg/calc/impl [no test files]"
    exit 0
  fi
  echo "=== RUN   TestBasic"
  echo "--- PASS: TestBasic (0.00s)"
  echo "PASS"
  exit 0
fi
exit 2
EOF
chmod +x "${GO_FAKE_BIN}/go"

run_capture "$OUT" bash -c "cd '${GO_WS}' && PATH='${GO_FAKE_BIN}:${PATH}' '${VERIFY}'"
T22_PASS_RC=$LAST_RC
T22_PASS_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${GO_WS}' && PATH='${GO_FAKE_BIN}:${PATH}' FAKE_GO_ZERO=1 '${VERIFY}'"
T22_ZERO_RC=$LAST_RC
T22_ZERO_OUT=$(cat "$OUT")
if [ "$T22_PASS_RC" -eq 0 ] && printf '%s' "$T22_PASS_OUT" | grep -q "Verified total passed tests: 1" \
  && [ "$T22_ZERO_RC" -ne 0 ] && printf '%s' "$T22_ZERO_OUT" | grep -q "\[VERIFICATION_FAILURE\]" \
  && printf '%s' "$T22_ZERO_OUT" | grep -q "0 tests were executed"; then
  pass "T22 Go preset pass and 0-test rejection"
else
  fail "T22 Go preset pass and 0-test rejection" "pass_rc=${T22_PASS_RC} zero_rc=${T22_ZERO_RC} out=${T22_ZERO_OUT}"
fi

# T23: custom mode via bodd.toml ([commands] lint & test; error when test omitted)
CUSTOM_WS="${TMP}/custom-ws"
mkdir -p "${CUSTOM_WS}/spec" "${CUSTOM_WS}/impl"
echo "contract" > "${CUSTOM_WS}/spec/contract.txt"
echo "impl" > "${CUSTOM_WS}/impl/main.swift"
cat <<'EOF' > "${CUSTOM_WS}/bodd.toml"
lang = "custom"

[boundary]
spec_paths = ["spec/"]

[commands]
lint = "echo custom-lint-ok"
test = "echo custom-test-ok"

[gates]
skip_codegraph = true
EOF
git_init_commit "$CUSTOM_WS"

run_capture "$OUT" bash -c "cd '${CUSTOM_WS}' && '${VERIFY}'"
T23_PASS_RC=$LAST_RC
T23_PASS_OUT=$(cat "$OUT")

cat <<'EOF' > "${CUSTOM_WS}/bodd.toml"
lang = "custom"

[boundary]
spec_paths = ["spec/"]

[gates]
skip_codegraph = true
EOF
git_commit_all "$CUSTOM_WS" "manifest without test command"
run_capture "$OUT" bash -c "cd '${CUSTOM_WS}' && '${VERIFY}'"
T23_MISS_RC=$LAST_RC
T23_MISS_OUT=$(cat "$OUT")
if [ "$T23_PASS_RC" -eq 0 ] && printf '%s' "$T23_PASS_OUT" | grep -q "custom-lint-ok" && printf '%s' "$T23_PASS_OUT" | grep -q "custom-test-ok" \
  && [ "$T23_MISS_RC" -ne 0 ] && printf '%s' "$T23_MISS_OUT" | grep -q "\[ENV_ERROR\]" && printf '%s' "$T23_MISS_OUT" | grep -q "requires \[commands\] test"; then
  pass "T23 custom mode commands and missing-test ENV_ERROR"
else
  fail "T23 custom mode commands and missing-test ENV_ERROR" "pass_rc=${T23_PASS_RC} miss_rc=${T23_MISS_RC} miss_out=${T23_MISS_OUT}"
fi

# T24: reset_impl.sh supports .py and .go (preserving Go package line)
run_capture "$OUT" "$RESET" "${PY_WS}/src/features/calc/impl.py"
T24_PY_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${GO_WS}/pkg/calc/impl/impl.go"
T24_GO_RC=$LAST_RC
if [ "$T24_PY_RC" -eq 0 ] && grep -q 'NotImplementedError("TODO: REGENERATE_FROM_SPEC")' "${PY_WS}/src/features/calc/impl.py" \
  && [ "$T24_GO_RC" -eq 0 ] && grep -q '^package demo$' "${GO_WS}/pkg/calc/impl/impl.go" && grep -q 'REGENERATION TARGET' "${GO_WS}/pkg/calc/impl/impl.go"; then
  pass "T24 reset_impl.sh resets .py and .go (preserves package)"
else
  fail "T24 reset_impl.sh resets .py and .go" "py_rc=${T24_PY_RC} go_rc=${T24_GO_RC}"
fi

# T25: reset_impl.sh protects Python/Go/generic spec & test naming patterns
GUARD_WS="${TMP}/guard-ws"
mkdir -p "${GUARD_WS}/spec" "${GUARD_WS}/pkg"
echo "# test" > "${GUARD_WS}/pkg/test_calc.py"
echo "package pkg" > "${GUARD_WS}/pkg/calc_test.go"
echo "# spec" > "${GUARD_WS}/spec/contract.py"
git_init_commit "$GUARD_WS"

run_capture "$OUT" "$RESET" "${GUARD_WS}/pkg/test_calc.py"
T25_PY_TEST_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${GUARD_WS}/pkg/calc_test.go"
T25_GO_TEST_RC=$LAST_RC
run_capture "$OUT" "$RESET" "${GUARD_WS}/spec/contract.py"
T25_SPEC_DIR_RC=$LAST_RC
if [ "$T25_PY_TEST_RC" -ne 0 ] && [ "$T25_GO_TEST_RC" -ne 0 ] && [ "$T25_SPEC_DIR_RC" -ne 0 ]; then
  pass "T25 reset_impl.sh guards test_*.py, *_test.go, and spec/"
else
  fail "T25 reset_impl.sh guards test_*.py, *_test.go, and spec/" "py=${T25_PY_TEST_RC} go=${T25_GO_TEST_RC} spec=${T25_SPEC_DIR_RC}"
fi

# ---------------------------------------------------------------------------
# Pre-Tool Guard & batch reset tests (T26-T30)
# ---------------------------------------------------------------------------
GUARD="${SKILL_DIR}/scripts/pre_tool_guard.sh"

# T26: pre_tool_guard.sh CLI arg blocks spec & bodd.toml (rc=2), allows impl (rc=0)
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${GUARD}' 'crates/demo-spec/src/lib.rs'"
T26_SPEC_RC=$LAST_RC
T26_SPEC_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${GUARD}' 'bodd.toml'"
T26_TOML_RC=$LAST_RC
T26_TOML_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && '${GUARD}' 'crates/demo-impl/src/lib.rs'"
T26_IMPL_RC=$LAST_RC
if [ "$T26_SPEC_RC" -eq 2 ] && printf '%s' "$T26_SPEC_OUT" | grep -q "\[BOUNDARY_VIOLATION\]" \
  && [ "$T26_TOML_RC" -eq 2 ] && printf '%s' "$T26_TOML_OUT" | grep -q "\[BOUNDARY_VIOLATION\]" \
  && [ "$T26_IMPL_RC" -eq 0 ]; then
  pass "T26 pre_tool_guard.sh CLI arg blocks spec and bodd.toml, allows impl"
else
  fail "T26 pre_tool_guard.sh CLI arg blocks spec and bodd.toml, allows impl" "spec=${T26_SPEC_RC} toml=${T26_TOML_RC} impl=${T26_IMPL_RC} spec_out=${T26_SPEC_OUT} toml_out=${T26_TOML_OUT}"
fi

# T27: pre_tool_guard.sh JSON stdin blocks spec file (rc=2) and allows impl file (rc=0)
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && printf '{\"tool_input\":{\"file_path\":\"crates/demo-spec/src/lib.rs\"}}' | '${GUARD}'"
T27_SPEC_RC=$LAST_RC
T27_SPEC_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && printf '{\"tool_input\":{\"file_path\":\"crates/demo-impl/src/lib.rs\"}}' | '${GUARD}'"
T27_IMPL_RC=$LAST_RC
if [ "$T27_SPEC_RC" -eq 2 ] && printf '%s' "$T27_SPEC_OUT" | grep -q "\[BOUNDARY_VIOLATION\]" \
  && [ "$T27_IMPL_RC" -eq 0 ]; then
  pass "T27 pre_tool_guard.sh JSON stdin blocks spec, allows impl"
else
  fail "T27 pre_tool_guard.sh JSON stdin blocks spec, allows impl" "spec=${T27_SPEC_RC} impl=${T27_IMPL_RC} out=${T27_SPEC_OUT}"
fi

# T28: pre_tool_guard.sh allows spec edit when BODD_PHASE=A (rc=0)
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && BODD_PHASE=A '${GUARD}' 'crates/demo-spec/src/lib.rs'"
T28_RC=$LAST_RC
if [ "$T28_RC" -eq 0 ]; then
  pass "T28 pre_tool_guard.sh allows spec edit when BODD_PHASE=A"
else
  fail "T28 pre_tool_guard.sh allows spec edit when BODD_PHASE=A" "rc=${T28_RC} $(cat "$OUT")"
fi

# T29: reset_impl.sh --all resets volatile impl files while leaving [boundary] spec_paths untouched
RUST_BATCH="${TMP}/rust-batch"
cp -R "$RUST_MANIFEST" "$RUST_BATCH"
rm -rf "${RUST_BATCH}/.git"
echo "// extra volatile impl" > "${RUST_BATCH}/crates/demo-impl/src/helper.rs"
git_init_commit "$RUST_BATCH"
run_capture "$OUT" bash -c "cd '${RUST_BATCH}' && '${RESET}' --all"
T29_RC=$LAST_RC
T29_OUT=$(cat "$OUT")
if [ "$T29_RC" -eq 0 ] \
  && grep -q "REGENERATION TARGET" "${RUST_BATCH}/crates/demo-impl/src/lib.rs" \
  && grep -q "REGENERATION TARGET" "${RUST_BATCH}/crates/demo-impl/src/helper.rs" \
  && grep -q "^// custom contract$" "${RUST_BATCH}/crates/demo-impl/src/custom_contract.rs" \
  && grep -q "pub trait Calc" "${RUST_BATCH}/crates/demo-spec/src/lib.rs"; then
  pass "T29 reset_impl.sh --all resets volatile impl and protects boundary paths"
else
  fail "T29 reset_impl.sh --all resets volatile impl and protects boundary paths" "rc=${T29_RC} out=${T29_OUT}"
fi

# T30: reset_impl.sh --all without bodd.toml reports [ENV_ERROR] (rc=1) and bash -n passes on all scripts
NO_MANIFEST_DIR="${TMP}/no-manifest"
mkdir -p "$NO_MANIFEST_DIR"
run_capture "$OUT" bash -c "cd '${NO_MANIFEST_DIR}' && '${RESET}' --all"
T30_MISS_RC=$LAST_RC
T30_MISS_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "bash -n '${VERIFY}' && bash -n '${RESET}' && bash -n '${GUARD}' && bash -n '${REPO_ROOT}/tests/test_scripts.sh'"
T30_SYNTAX_RC=$LAST_RC
if [ "$T30_MISS_RC" -eq 1 ] && printf '%s' "$T30_MISS_OUT" | grep -q "\[ENV_ERROR\]" \
  && [ "$T30_SYNTAX_RC" -eq 0 ]; then
  pass "T30 reset_impl.sh --all missing bodd.toml ENV_ERROR and bash -n check"
else
  fail "T30 reset_impl.sh --all missing bodd.toml ENV_ERROR and bash -n check" "miss_rc=${T30_MISS_RC} syntax_rc=${T30_SYNTAX_RC} out=${T30_MISS_OUT}"
fi

# ---------------------------------------------------------------------------
# Swift preset, PascalCase guards, and slice-scoped codegraphen tests (T31-T35)
# ---------------------------------------------------------------------------
# T31: Swift preset via bodd.toml (XCTest pass, Swift Testing pass, 0-test rejection)
SWIFT_WS="${TMP}/swift-ws"
mkdir -p "${SWIFT_WS}/Sources/DictSpec" "${SWIFT_WS}/Sources/DictImpl" "${SWIFT_WS}/Tests/DictTests"
printf 'import Foundation\n' > "${SWIFT_WS}/Sources/DictSpec/DictionarySuggestionSpec.swift"
printf 'import Foundation\n' > "${SWIFT_WS}/Sources/DictImpl/DictionarySuggestionPolicy.swift"
printf 'import XCTest\n' > "${SWIFT_WS}/Tests/DictTests/DictionarySuggestionTests.swift"
cat <<'EOF' > "${SWIFT_WS}/bodd.toml"
lang = "swift"

[boundary]
spec_paths = [
  "Sources/*Spec/",
  "Tests/",
]

[volatile]
impl_paths = [
  "Sources/*Impl/",
]

[gates]
skip_codegraph = true
EOF
git_init_commit "$SWIFT_WS"

SWIFT_FAKE_BIN="${TMP}/swift-fake-bin"
mkdir -p "$SWIFT_FAKE_BIN"
cat <<'EOF' > "${SWIFT_FAKE_BIN}/swift"
#!/usr/bin/env bash
if [ "${1:-}" = "build" ] && [ "${2:-}" = "--build-tests" ]; then
  echo "fake swift build ok"
  exit 0
fi
if [ "${1:-}" = "test" ]; then
  case "${FAKE_SWIFT_MODE:-xctest}" in
    xctest)
      echo "Test Suite 'DictTests' passed."
      echo "     Executed 3 tests, with 0 failures (0 unexpected) in 0.002 (0.003) seconds"
      echo "Test Suite 'All tests' passed."
      echo "     Executed 3 tests, with 0 failures (0 unexpected) in 0.002 (0.003) seconds"
      exit 0
      ;;
    swift-testing)
      echo "✔ Test run with 2 tests in 1 suite passed after 0.001 seconds."
      exit 0
      ;;
    zero)
      echo "Test Suite 'All tests' passed."
      echo "     Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.000) seconds"
      exit 0
      ;;
  esac
fi
exit 2
EOF
chmod +x "${SWIFT_FAKE_BIN}/swift"

run_capture "$OUT" bash -c "cd '${SWIFT_WS}' && PATH='${SWIFT_FAKE_BIN}:${PATH}' FAKE_SWIFT_MODE=xctest '${VERIFY}'"
T31_XC_RC=$LAST_RC
T31_XC_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${SWIFT_WS}' && PATH='${SWIFT_FAKE_BIN}:${PATH}' FAKE_SWIFT_MODE=swift-testing '${VERIFY}'"
T31_ST_RC=$LAST_RC
T31_ST_OUT=$(cat "$OUT")
run_capture "$OUT" bash -c "cd '${SWIFT_WS}' && PATH='${SWIFT_FAKE_BIN}:${PATH}' FAKE_SWIFT_MODE=zero '${VERIFY}'"
T31_ZERO_RC=$LAST_RC
T31_ZERO_OUT=$(cat "$OUT")
if [ "$T31_XC_RC" -eq 0 ] && printf '%s' "$T31_XC_OUT" | grep -q "Verified total passed tests: 3" \
  && [ "$T31_ST_RC" -eq 0 ] && printf '%s' "$T31_ST_OUT" | grep -q "Verified total passed tests: 2" \
  && [ "$T31_ZERO_RC" -ne 0 ] && printf '%s' "$T31_ZERO_OUT" | grep -q "\[VERIFICATION_FAILURE\]" \
  && printf '%s' "$T31_ZERO_OUT" | grep -q "0 tests were executed"; then
  pass "T31 Swift preset XCTest pass, Swift Testing pass, and 0-test rejection"
else
  fail "T31 Swift preset" "xc_rc=${T31_XC_RC} st_rc=${T31_ST_RC} zero_rc=${T31_ZERO_RC} xc_out=${T31_XC_OUT} st_out=${T31_ST_OUT} zero_out=${T31_ZERO_OUT}"
fi

# T32: Swift PascalCase guards in reset_impl.sh and pre_tool_guard.sh
SWIFT_GUARD_WS="${TMP}/swift-guard-ws"
mkdir -p "${SWIFT_GUARD_WS}/Sources/Dict" "${SWIFT_GUARD_WS}/Tests/DictTests"
printf 'import Foundation\n' > "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionSpec.swift"
printf 'import Foundation\n' > "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionConformance.swift"
printf 'import XCTest\n' > "${SWIFT_GUARD_WS}/Tests/DictTests/DictionarySuggestionTests.swift"
printf 'import Foundation\n' > "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionPolicy.swift"
git_init_commit "$SWIFT_GUARD_WS"

run_capture "$OUT" "$RESET" "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionSpec.swift"
T32_R_SPEC=$LAST_RC
run_capture "$OUT" "$RESET" "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionConformance.swift"
T32_R_CONF=$LAST_RC
run_capture "$OUT" "$RESET" "${SWIFT_GUARD_WS}/Tests/DictTests/DictionarySuggestionTests.swift"
T32_R_TEST=$LAST_RC
run_capture "$OUT" bash -c "cd '${SWIFT_GUARD_WS}' && '${GUARD}' 'Sources/Dict/DictionarySuggestionSpec.swift'"
T32_G_SPEC=$LAST_RC
run_capture "$OUT" bash -c "cd '${SWIFT_GUARD_WS}' && '${GUARD}' 'Sources/Dict/DictionarySuggestionConformance.swift'"
T32_G_CONF=$LAST_RC
run_capture "$OUT" bash -c "cd '${SWIFT_GUARD_WS}' && '${GUARD}' 'Tests/DictTests/DictionarySuggestionTests.swift'"
T32_G_TEST=$LAST_RC
run_capture "$OUT" bash -c "cd '${SWIFT_GUARD_WS}' && '${GUARD}' 'Sources/Dict/DictionarySuggestionPolicy.swift'"
T32_G_IMPL=$LAST_RC
run_capture "$OUT" "$RESET" "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionPolicy.swift"
T32_R_IMPL=$LAST_RC
if [ "$T32_R_SPEC" -ne 0 ] && [ "$T32_R_CONF" -ne 0 ] && [ "$T32_R_TEST" -ne 0 ] \
  && [ "$T32_G_SPEC" -eq 2 ] && [ "$T32_G_CONF" -eq 2 ] && [ "$T32_G_TEST" -eq 2 ] \
  && [ "$T32_G_IMPL" -eq 0 ] && [ "$T32_R_IMPL" -eq 0 ] \
  && grep -q "REGENERATION TARGET" "${SWIFT_GUARD_WS}/Sources/Dict/DictionarySuggestionPolicy.swift"; then
  pass "T32 Swift PascalCase guards in reset_impl.sh and pre_tool_guard.sh"
else
  fail "T32 Swift PascalCase guards" "r_spec=${T32_R_SPEC} r_conf=${T32_R_CONF} r_test=${T32_R_TEST} g_spec=${T32_G_SPEC} g_conf=${T32_G_CONF} g_test=${T32_G_TEST} g_impl=${T32_G_IMPL} r_impl=${T32_R_IMPL}"
fi

# T33 & T34: codegraph_scope = "slice" with real codegraphen
if command -v codegraphen >/dev/null 2>&1; then
  SLICE_WS="${TMP}/rust-slice"
  cp -R "$RUST_WS" "$SLICE_WS"
  rm -rf "${SLICE_WS}/.git" "${SLICE_WS}/.codegraphen"
  mkdir -p "${SLICE_WS}/legacy"
  cat <<'EOF' > "${SLICE_WS}/legacy/legacy_cycle.rs"
pub fn legacy_a() {
    legacy_b();
}

pub fn legacy_b() {
    legacy_a();
}
EOF
  cat <<'EOF' > "${SLICE_WS}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
]

[volatile]
impl_paths = [
  "crates/*-impl/src/",
]

[gates]
forbid = [
  "sym:crates/demo-impl/src/lib.rs:function:pure_step=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step",
]
codegraph_scope = "slice"
skip_codegraph = false
EOF
  git_init_commit "$SLICE_WS"

  # Repo mode fails on legacy cycle; slice mode passes, ignores legacy cycle, and verifies forbid
  run_capture "$OUT" bash -c "cd '${SLICE_WS}' && CODEGRAPH_SCOPE=repo '${VERIFY}'"
  T33_REPO_RC=$LAST_RC
  T33_REPO_OUT=$(cat "$OUT")
  run_capture "$OUT" bash -c "cd '${SLICE_WS}' && '${VERIFY}'"
  T33_SLICE_RC=$LAST_RC
  T33_SLICE_OUT=$(cat "$OUT")
  if [ "$T33_REPO_RC" -ne 0 ] && printf '%s' "$T33_REPO_OUT" | grep -q "Directed dependency cycle detected" \
    && [ "$T33_SLICE_RC" -eq 0 ] \
    && printf '%s' "$T33_SLICE_OUT" | grep -Eq "Using native codegraphen --path scoping|Ignored 1 pre-existing out-of-slice cycle\(s\)" \
    && printf '%s' "$T33_SLICE_OUT" | grep -q "verify OK (safe)"; then
    pass "T33 codegraph_scope=slice ignores out-of-slice cycle and keeps forbid active"
  else
    fail "T33 codegraph_scope=slice" "repo_rc=${T33_REPO_RC} slice_rc=${T33_SLICE_RC} repo_out=$(printf '%s' "$T33_REPO_OUT" | tail -n 8) slice_out=$(printf '%s' "$T33_SLICE_OUT" | tail -n 10)"
  fi

  # T34(a): in-slice cycle fails under codegraph_scope=slice
  cat <<'EOF' >> "${SLICE_WS}/crates/demo-impl/src/lib.rs"

#[allow(dead_code)]
fn slice_cyc_a(n: u64) -> u64 {
    if n > 0 { slice_cyc_b(n - 1) } else { 0 }
}

#[allow(dead_code)]
fn slice_cyc_b(n: u64) -> u64 {
    if n > 0 { slice_cyc_a(n - 1) } else { 0 }
}
EOF
  run_capture "$OUT" bash -c "cd '${SLICE_WS}' && '${VERIFY}'"
  T34A_RC=$LAST_RC
  T34A_OUT=$(cat "$OUT")

  # T34(b): revert lib.rs and fail on unsafe [gates] forbid rule under codegraph_scope=slice
  git -C "$SLICE_WS" checkout -q -- crates/demo-impl/src/lib.rs
  cat <<'EOF' > "${SLICE_WS}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
]

[volatile]
impl_paths = [
  "crates/*-impl/src/",
]

[gates]
forbid = [
  "sym:crates/demo-impl/src/lib.rs:method:DefaultCalc[Calc]::compute=>sym:crates/demo-impl/src/lib.rs:function:side_effect_step",
]
codegraph_scope = "slice"
skip_codegraph = false
EOF
  git_commit_all "$SLICE_WS" "unsafe forbid rule"
  run_capture "$OUT" bash -c "cd '${SLICE_WS}' && '${VERIFY}'"
  T34B_RC=$LAST_RC
  T34B_OUT=$(cat "$OUT")

  if [ "$T34A_RC" -ne 0 ] \
    && printf '%s' "$T34A_OUT" | grep -q "\[VERIFICATION_FAILURE\]" \
    && printf '%s' "$T34A_OUT" | grep -q "Directed dependency cycle intersecting slice detected" \
    && [ "$T34B_RC" -ne 0 ] \
    && printf '%s' "$T34B_OUT" | grep -q "\[VERIFICATION_FAILURE\]" \
    && printf '%s' "$T34B_OUT" | grep -q "Forbidden call path detected"; then
    pass "T34 codegraph_scope=slice rejects in-slice cycle and unsafe forbid rule"
  else
    fail "T34 codegraph_scope=slice rejections" "a_rc=${T34A_RC} b_rc=${T34B_RC} a_out=$(printf '%s' "$T34A_OUT" | tail -n 10) b_out=$(printf '%s' "$T34B_OUT" | tail -n 10)"
  fi
else
  skip "T33 codegraph_scope=slice (codegraphen not installed)"
  skip "T34 codegraph_scope=slice rejections (codegraphen not installed)"
fi

# T35: Invalid CODEGRAPH_SCOPE fails with [ENV_ERROR]
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && CODEGRAPH_SCOPE=bogus '${VERIFY}'"
T35_RC=$LAST_RC
T35_OUT=$(cat "$OUT")
if [ "$T35_RC" -ne 0 ] && printf '%s' "$T35_OUT" | grep -q "\[ENV_ERROR\]" && printf '%s' "$T35_OUT" | grep -q "Invalid codegraph_scope"; then
  pass "T35 invalid CODEGRAPH_SCOPE reports ENV_ERROR"
else
  fail "T35 invalid CODEGRAPH_SCOPE reports ENV_ERROR" "rc=${T35_RC} out=${T35_OUT}"
fi

# T36: CODEGRAPH_SCOPE_MODE validation + intersecting vs closed (when codegraphen supports --scope-mode)
run_capture "$OUT" bash -c "cd '${RUST_MANIFEST}' && CODEGRAPH_SCOPE_MODE=bogus '${VERIFY}'"
T36_BAD_RC=$LAST_RC
T36_BAD_OUT=$(cat "$OUT")
T36_OK=1
T36_DETAIL=""
if [ "$T36_BAD_RC" -eq 0 ] || ! printf '%s' "$T36_BAD_OUT" | grep -q "\[ENV_ERROR\]" || ! printf '%s' "$T36_BAD_OUT" | grep -q "Invalid codegraph_scope_mode"; then
  T36_OK=0
  T36_DETAIL="bad_rc=${T36_BAD_RC} bad_out=${T36_BAD_OUT}"
fi

if [ "$T36_OK" -eq 1 ] && command -v codegraphen >/dev/null 2>&1 && codegraphen cycles --help 2>&1 | grep -q -- '--scope-mode'; then
  SCOPE_MODE_WS="${TMP}/rust-scope-mode"
  cp -R "$RUST_WS" "$SCOPE_MODE_WS"
  rm -rf "${SCOPE_MODE_WS}/.git" "${SCOPE_MODE_WS}/.codegraphen"
  cat <<'EOF' > "${SCOPE_MODE_WS}/crates/demo-impl/src/outside.rs"
#[allow(dead_code)]
pub fn bridge_out(n: u64) -> u64 {
    if n > 0 { crate::bridge_in(n - 1) } else { 0 }
}
EOF
  cat <<'EOF' >> "${SCOPE_MODE_WS}/crates/demo-impl/src/lib.rs"

mod outside;

#[allow(dead_code)]
pub(crate) fn bridge_in(n: u64) -> u64 {
    if n > 0 { outside::bridge_out(n - 1) } else { 0 }
}
EOF
  cat <<'EOF' > "${SCOPE_MODE_WS}/bodd.toml"
lang = "rust"

[boundary]
spec_paths = [
  "crates/*-spec/",
  "crates/*-impl/tests/",
]

[volatile]
impl_paths = [
  "crates/*-impl/src/",
]

[gates]
codegraph_scope = "slice"
scope_paths = [
  "crates/demo-spec/",
  "crates/demo-impl/src/lib.rs",
]
skip_codegraph = false
EOF
  git_init_commit "$SCOPE_MODE_WS"

  run_capture "$OUT" bash -c "cd '${SCOPE_MODE_WS}' && CODEGRAPH_SCOPE_MODE=intersecting '${VERIFY}'"
  T36_INT_RC=$LAST_RC
  T36_INT_OUT=$(cat "$OUT")
  run_capture "$OUT" bash -c "cd '${SCOPE_MODE_WS}' && CODEGRAPH_SCOPE_MODE=closed '${VERIFY}'"
  T36_CLS_RC=$LAST_RC
  T36_CLS_OUT=$(cat "$OUT")
  if [ "$T36_INT_RC" -eq 0 ] || ! printf '%s' "$T36_INT_OUT" | grep -q "\[VERIFICATION_FAILURE\]" || [ "$T36_CLS_RC" -ne 0 ]; then
    T36_OK=0
    T36_DETAIL="int_rc=${T36_INT_RC} cls_rc=${T36_CLS_RC} int_out=$(printf '%s' "$T36_INT_OUT" | tail -n 10) cls_out=$(printf '%s' "$T36_CLS_OUT" | tail -n 10)"
  fi
fi

if [ "$T36_OK" -eq 1 ]; then
  if command -v codegraphen >/dev/null 2>&1 && codegraphen cycles --help 2>&1 | grep -q -- '--scope-mode'; then
    pass "T36 CODEGRAPH_SCOPE_MODE validation and intersecting vs closed"
  else
    pass "T36 CODEGRAPH_SCOPE_MODE validation (native --scope-mode unavailable in installed codegraphen)"
  fi
else
  fail "T36 CODEGRAPH_SCOPE_MODE" "$T36_DETAIL"
fi

# ---------------------------------------------------------------------------
# Gate bypass regressions (T37-T52)
# ---------------------------------------------------------------------------
# The fixture lives in a subdirectory of its git repository, like the bundled examples.
GATE_REPO="${TMP}/gate-repo"
GATE_WS="${GATE_REPO}/app"
GATE_LOG="${TMP}/gate-log.txt"
GATE_OK=1

make_gate_ws() {
  rm -rf "$GATE_REPO"
  mkdir -p "${GATE_WS}/spec" "${GATE_WS}/src"
  echo "contract" > "${GATE_WS}/spec/contract.txt"
  echo "impl" > "${GATE_WS}/src/impl.txt"
  echo "init" > "${GATE_WS}/src/init.txt"
  echo "lock" > "${GATE_WS}/deps.lock"
  echo "other project" > "${GATE_REPO}/other.txt"
  cat <<'EOF' > "${GATE_WS}/bodd.toml"
lang = "custom"

[boundary]
spec_paths = ["spec/"]

[volatile]
impl_paths = ["src/impl*"]

[commands]
test = "eval \"${GATE_TEST_HOOK:-true}\""

[gates]
allow_paths = ["deps.lock"]
skip_codegraph = true
EOF
  git_init_commit "$GATE_REPO"
  GATE_BASE=$(git -C "$GATE_REPO" rev-parse HEAD)
}

# gate_expect <label> <ok|fail> <expected output> <verify args / env prefix...>
gate_expect() {
  local label="$1" want="$2" text="$3" got="fail"
  shift 3
  run_capture "$OUT" bash -c "cd '${GATE_WS}' && $*"
  [ "$LAST_RC" -eq 0 ] && got="ok"
  if [ "$got" != "$want" ] || ! grep -qF -- "$text" "$OUT"; then
    GATE_OK=0
    { echo "[$label] rc=${LAST_RC}, want ${want} with '${text}'"; cat "$OUT"; } >> "$GATE_LOG"
  fi
}

gate_report() {
  if [ "$GATE_OK" -eq 1 ]; then
    pass "$1"
  else
    fail "$1" "$(cat "$GATE_LOG")"
  fi
  GATE_OK=1
  : > "$GATE_LOG"
}

# T37: committing a spec edit does not hide it from --base / BODD_BASE
make_gate_ws
gate_expect "clean with base" ok "==> PASS: Boundary intact" "'${VERIFY}' --base ${GATE_BASE}"
gate_expect "clean without base" ok "boundary=uncommitted-only" "'${VERIFY}'"
echo "weakened" > "${GATE_WS}/spec/contract.txt"
git_commit_all "$GATE_REPO" "weaken spec"
gate_expect "committed edit, --base" fail "Spec/boundary files differ from baseline" "'${VERIFY}' --base ${GATE_BASE}"
gate_expect "committed edit, BODD_BASE" fail "Spec/boundary files differ from baseline" "BODD_BASE=${GATE_BASE} '${VERIFY}'"
gate_expect "committed edit, no base" ok "already committed are NOT detected" "'${VERIFY}'"
gate_expect "unknown base" fail "Baseline commit not found" "'${VERIFY}' --base no-such-rev"
gate_report "T37 --base rejects committed spec edits"

# T38: changes outside [volatile] impl_paths are rejected; impl, allow_paths and sibling projects are not
make_gate_ws
echo "new impl" > "${GATE_WS}/src/impl.txt"
echo "helper" > "${GATE_WS}/src/impl_helper.txt"
echo "lock2" > "${GATE_WS}/deps.lock"
echo "sibling" > "${GATE_REPO}/other.txt"
gate_expect "impl and allow_paths" ok "scope=checked" "'${VERIFY}' --base ${GATE_BASE}"
echo "disable checks" > "${GATE_WS}/src/init.txt"
gate_expect "tracked file outside impl" fail "src/init.txt" "'${VERIFY}'"
git_commit_all "$GATE_REPO" "touch init"
gate_expect "committed file outside impl" fail "Files outside [volatile] impl_paths differ from baseline" "'${VERIFY}' --base ${GATE_BASE}"
echo "stray" > "${GATE_WS}/src/stray.txt"
gate_expect "untracked file outside impl" fail "src/stray.txt" "'${VERIFY}'"
gate_report "T38 changes outside impl_paths rejected"

# T39: positional arguments add to bodd.toml spec_paths instead of replacing them
make_gate_ws
echo "weakened" > "${GATE_WS}/spec/contract.txt"
gate_expect "language only" fail "Spec/boundary files were modified" "'${VERIFY}' custom"
gate_expect "unrelated glob" fail "Spec/boundary files were modified" "'${VERIFY}' custom src/init.txt"
git -C "$GATE_REPO" checkout -q -- app/spec/contract.txt
echo "edited" > "${GATE_WS}/deps.lock"
gate_expect "extra glob is still checked" fail "Spec/boundary files were modified" "'${VERIFY}' custom deps.lock"
gate_report "T39 positional arguments cannot drop manifest spec_paths"

# T40: declared forbid rules that cannot be checked fail instead of passing silently
make_gate_ws
FORBID_RULE="a=>b"
gate_expect "manifest skip" fail "cannot be checked" "CODEGRAPH_FORBID='${FORBID_RULE}' '${VERIFY}'"
gate_expect "env skip" fail "cannot be checked" "CODEGRAPH_FORBID='${FORBID_RULE}' SKIP_CODEGRAPH=1 '${VERIFY}'"
gate_expect "explicitly accepted" ok "forbid=unchecked" "CODEGRAPH_FORBID='${FORBID_RULE}' ALLOW_UNCHECKED_FORBID=1 '${VERIFY}'"
gate_expect "no rules" ok "forbid=none" "'${VERIFY}'"
if ! PATH=/usr/bin:/bin command -v codegraphen >/dev/null 2>&1; then
  gate_expect "codegraphen missing" fail "codegraphen CLI not found" "PATH=/usr/bin:/bin CODEGRAPH_FORBID='${FORBID_RULE}' SKIP_CODEGRAPH=0 '${VERIFY}'"
fi
gate_report "T40 unchecked forbid rules fail unless explicitly accepted"

# T41: VERIFIED tree= identifies exactly the state that passed, without touching the repository
make_gate_ws
echo "new impl" > "${GATE_WS}/src/impl.txt"
echo "helper" > "${GATE_WS}/src/impl_helper.txt"
T41_BEFORE=$(git -C "$GATE_REPO" status --porcelain; git -C "$GATE_REPO" count-objects)
gate_expect "uncommitted impl" ok "==> VERIFIED: tree=" "'${VERIFY}' --base ${GATE_BASE}"
T41_TREE=$(sed -n 's/^==> VERIFIED: tree=\([0-9a-f]*\) .*/\1/p' "$OUT")
T41_AFTER=$(git -C "$GATE_REPO" status --porcelain; git -C "$GATE_REPO" count-objects)
git_commit_all "$GATE_REPO" "accept impl"
T41_ACCEPTED=$(git -C "$GATE_REPO" rev-parse 'HEAD^{tree}')
echo "edited after PASS" > "${GATE_WS}/src/impl.txt"
git_commit_all "$GATE_REPO" "late edit"
T41_LATE=$(git -C "$GATE_REPO" rev-parse 'HEAD^{tree}')
if [ "$T41_TREE" != "$T41_ACCEPTED" ] || [ "$T41_TREE" = "$T41_LATE" ] || [ "$T41_BEFORE" != "$T41_AFTER" ]; then
  GATE_OK=0
  echo "tree=${T41_TREE} accepted=${T41_ACCEPTED} late=${T41_LATE} before=${T41_BEFORE} after=${T41_AFTER}" >> "$GATE_LOG"
fi
gate_report "T41 VERIFIED tree matches the committed result and no later edit"

# T42: the manifest itself is part of the boundary even when spec_paths does not list it
make_gate_ws
sed -i.bak 's|"spec/"|"src/init.txt"|' "${GATE_WS}/bodd.toml" && rm -f "${GATE_WS}/bodd.toml.bak"
gate_expect "edited manifest" fail "Manifest differs from HEAD" "'${VERIFY}'"
git_commit_all "$GATE_REPO" "weaken manifest"
gate_expect "committed manifest edit" fail "Manifest differs from baseline" "'${VERIFY}' --base ${GATE_BASE}"
git -C "$GATE_REPO" reset -q --hard "$GATE_BASE"
cp "${GATE_WS}/bodd.toml" "${GATE_WS}/mine.toml"
gate_expect "new manifest" fail "Manifest is not part of HEAD" "'${VERIFY}' --manifest mine.toml"
rm -f "${GATE_WS}/mine.toml" "${GATE_WS}/bodd.toml"
gate_expect "deleted manifest" fail "missing from the working tree" "'${VERIFY}' rust"
make_gate_ws
cp "${GATE_WS}/bodd.toml" "${TMP}/external.toml"
gate_expect "external manifest with base" fail "cannot vouch for a manifest outside" "'${VERIFY}' --base ${GATE_BASE} --manifest '${TMP}/external.toml'"
gate_report "T42 manifest edits, replacement and deletion rejected"

# T43: edits hidden from git diff, or made while the gate is running, are not reported as intact
make_gate_ws
git -C "$GATE_REPO" update-index --assume-unchanged app/spec/contract.txt
echo "weakened" > "${GATE_WS}/spec/contract.txt"
gate_expect "assume-unchanged spec edit" fail "Spec/boundary files differ from HEAD" "'${VERIFY}'"
make_gate_ws
gate_expect "spec edited by tests" fail "changed while the gate was running" "GATE_TEST_HOOK='echo x > spec/contract.txt' '${VERIFY}'"
make_gate_ws
gate_expect "impl edited by tests" fail "no single state was verified" "GATE_TEST_HOOK='echo x > src/impl.txt' '${VERIFY}'"
if grep -q "VERIFIED:" "$OUT"; then
  GATE_OK=0
  echo "VERIFIED printed for an unstable run" >> "$GATE_LOG"
fi
for FLAG in assume-unchanged skip-worktree; do
  make_gate_ws
  git -C "$GATE_REPO" update-index "--${FLAG}" app/spec/contract.txt app/src/init.txt
  rm "${GATE_WS}/spec/contract.txt"
  gate_expect "${FLAG} spec deletion" fail "Spec/boundary files differ from HEAD" "'${VERIFY}'"
  echo "contract" > "${GATE_WS}/spec/contract.txt"
  rm "${GATE_WS}/src/init.txt"
  gate_expect "${FLAG} deletion outside impl" fail "app/src/init.txt" "'${VERIFY}'"
done
gate_report "T43 hidden and mid-run edits detected"

# T44: spec_paths outside the project directory are compared with --base too
make_gate_ws
sed -i.bak 's|"spec/"|"spec/", "../other.txt"|' "${GATE_WS}/bodd.toml" && rm -f "${GATE_WS}/bodd.toml.bak"
git_commit_all "$GATE_REPO" "declare shared spec"
GATE_BASE=$(git -C "$GATE_REPO" rev-parse HEAD)
gate_expect "unchanged shared spec" ok "boundary=base" "'${VERIFY}' --base ${GATE_BASE}"
echo "weakened" > "${GATE_REPO}/other.txt"
git_commit_all "$GATE_REPO" "weaken shared spec"
gate_expect "committed shared spec edit" fail "other.txt" "'${VERIFY}' --base ${GATE_BASE}"
git -C "$GATE_REPO" config diff.relative true
gate_expect "committed shared spec edit, diff.relative" fail "other.txt" "'${VERIFY}' --base ${GATE_BASE}"
gate_report "T44 committed edits to specs outside the project directory rejected"

# T45: positional exclusions and symlinked manifests cannot hide boundary content
make_gate_ws
for EXCLUSION in ':(exclude)spec/contract.txt' ':(top,exclude)app/spec' ':!spec' ':^spec' ':/!app/spec'; do
  gate_expect "exclusion ${EXCLUSION}" fail "Positional exclusions" "'${VERIFY}' custom '${EXCLUSION}'"
done
gate_expect "additive glob" ok "scope=checked" "'${VERIFY}' custom ':(glob)spec/**' ':/app/src/init.txt'"
mv "${GATE_WS}/bodd.toml" "${GATE_REPO}/shared.toml"
ln -s ../shared.toml "${GATE_WS}/bodd.toml"
git_commit_all "$GATE_REPO" "symlink manifest"
gate_expect "symlinked manifest" fail "Manifest is a symbolic link" "'${VERIFY}'"
gate_report "T45 positional exclusions and symlinked manifests rejected"

# T46: impl_paths globs accept exactly what reset_impl.sh --all resets
make_gate_ws
mkdir -p "${GATE_WS}/src/features/calc"
echo "export const a = 1;" > "${GATE_WS}/src/features/calc/gen.impl.ts"
echo "export const b = 1;" > "${GATE_WS}/src/features/calc/other.ts"
sed -i.bak 's|"src/impl\*"|"src/*.impl.ts"|' "${GATE_WS}/bodd.toml" && rm -f "${GATE_WS}/bodd.toml.bak"
git_commit_all "$GATE_REPO" "nested impl"
run_capture "$OUT" bash -c "cd '${GATE_WS}' && '${RESET}' --all"
if ! grep -q "REGENERATE" "${GATE_WS}/src/features/calc/gen.impl.ts"; then
  GATE_OK=0
  { echo "reset_impl.sh --all did not reset the nested file"; cat "$OUT"; } >> "$GATE_LOG"
fi
gate_expect "nested impl after reset" ok "scope=checked" "'${VERIFY}'"
echo "export const b = 2;" > "${GATE_WS}/src/features/calc/other.ts"
gate_expect "nested non-impl" fail "other.ts" "'${VERIFY}'"
gate_report "T46 impl_paths globs match reset_impl.sh"

# T47: uncommitted submodule contents are not certified, before or after the run, at any depth
SUB_INNER="${TMP}/sub-inner"
SUB_LIB="${TMP}/sub-lib"
mkdir -p "$SUB_INNER" "$SUB_LIB"
echo "inner" > "${SUB_INNER}/inner.txt"
git_init_commit "$SUB_INNER"
echo "lib" > "${SUB_LIB}/lib.txt"
git_init_commit "$SUB_LIB"
git -C "$SUB_LIB" -c protocol.file.allow=always submodule --quiet add "$SUB_INNER" inner
git_commit_all "$SUB_LIB" "nested submodule"
make_gate_ws
git -C "$GATE_REPO" -c protocol.file.allow=always submodule --quiet add "$SUB_LIB" app/vendor
git -C "$GATE_REPO" -c protocol.file.allow=always submodule --quiet update --init --recursive
git_commit_all "$GATE_REPO" "add submodule"
gate_expect "clean submodule" ok "scope=checked" "'${VERIFY}' --base HEAD"
gate_expect "submodule edited by tests" fail "Submodules have uncommitted changes" "GATE_TEST_HOOK='echo x > vendor/lib.txt' '${VERIFY}' --base HEAD"
gate_expect "dirty submodule" fail "app/vendor" "'${VERIFY}' --base HEAD"
gate_expect "dirty submodule restored by tests" fail "app/vendor" "GATE_TEST_HOOK='echo lib > vendor/lib.txt' '${VERIFY}' --base HEAD"
git -C "${GATE_WS}/vendor" update-index --assume-unchanged lib.txt
gate_expect "hidden dirty submodule" fail "app/vendor" "'${VERIFY}' --base HEAD"
git -C "${GATE_WS}/vendor" update-index --no-assume-unchanged lib.txt
git -C "${GATE_WS}/vendor" checkout -q -- lib.txt
git -C "${GATE_WS}/vendor/inner" update-index --assume-unchanged inner.txt
echo "x" > "${GATE_WS}/vendor/inner/inner.txt"
gate_expect "hidden dirty nested submodule" fail "app/vendor/inner" "'${VERIFY}' --base HEAD"
gate_report "T47 uncommitted submodule contents rejected"

# T48: manifest edits are reported as boundary violations even when they also break gate settings
make_gate_ws
cp "${GATE_WS}/bodd.toml" "${TMP}/manifest.orig"
echo 'forbid = ["a=>b"]' >> "${GATE_WS}/bodd.toml"
gate_expect "uncheckable forbid added" fail "[BOUNDARY_VIOLATION]: Manifest differs" "'${VERIFY}' --base ${GATE_BASE}"
{ cat "${TMP}/manifest.orig"; echo 'codegraph_scope = "bogus"'; } > "${GATE_WS}/bodd.toml"
gate_expect "invalid scope added" fail "[BOUNDARY_VIOLATION]: Manifest differs" "'${VERIFY}' --base ${GATE_BASE}"
rm -f "${GATE_WS}/bodd.toml"
ln -s "${TMP}/manifest.orig" "${GATE_WS}/bodd.toml"
gate_expect "manifest replaced by symlink" fail "[BOUNDARY_VIOLATION]: Manifest was replaced" "'${VERIFY}' --base ${GATE_BASE}"
gate_report "T48 manifest edits are classified as boundary violations"

# T49: --allow-host-only lifts the scope rule only when impl is untouched, and never the boundary rule
make_gate_ws
echo "host" > "${GATE_WS}/src/init.txt"
gate_expect "host change" ok "scope=host-only" "'${VERIFY}' --base ${GATE_BASE} --allow-host-only"
gate_expect "host change, default" fail "src/init.txt" "'${VERIFY}' --base ${GATE_BASE}"
echo "new impl" > "${GATE_WS}/src/impl.txt"
gate_expect "impl mixed with host" fail "src/init.txt" "'${VERIFY}' --base ${GATE_BASE} --allow-host-only"
git -C "$GATE_REPO" checkout -q -- .
echo "new impl" > "${GATE_WS}/src/impl.txt"
gate_expect "impl only" ok "scope=checked" "'${VERIFY}' --base ${GATE_BASE} --allow-host-only"
git -C "$GATE_REPO" checkout -q -- .
echo "weakened" > "${GATE_WS}/spec/contract.txt"
git_commit_all "$GATE_REPO" "weaken spec"
gate_expect "boundary change" fail "Spec/boundary files differ from baseline" "'${VERIFY}' --base ${GATE_BASE} --allow-host-only"
gate_report "T49 --allow-host-only keeps boundary and impl scope checks"

# ci_gate.sh fixture: a merge commit like refs/pull/<n>/merge, plus a fake gh that serves $REVIEWS.
FAKE_GH_DIR="${TMP}/fake-gh"
REVIEWS="${TMP}/reviews.json"
mkdir -p "$FAKE_GH_DIR"
cat <<'EOF' > "${FAKE_GH_DIR}/gh"
#!/usr/bin/env bash
[ "$GH_TOKEN" = "secret" ] || { echo "gh: no token" >&2; exit 4; }
[[ "$*" == *"repos/o/r/pulls/7/reviews"* ]] || { echo "gh: unexpected call: $*" >&2; exit 1; }
while [ "$#" -gt 0 ]; do
  [ "$1" = "--jq" ] && filter="$2"
  shift
done
exec jq -r "$filter" "$REVIEWS"
EOF
chmod +x "${FAKE_GH_DIR}/gh"

# make_pr <file> <content>: commit the edit on a PR branch, advance the target branch, and merge.
make_pr() {
  make_gate_ws
  git -C "$GATE_REPO" checkout -q -b pr
  echo "$2" > "${GATE_WS}/$1"
  git_commit_all "$GATE_REPO" "pr change"
  PR_HEAD=$(git -C "$GATE_REPO" rev-parse HEAD)
  git -C "$GATE_REPO" checkout -q -b target "$GATE_BASE"
  echo "target moved on" > "${GATE_REPO}/other.txt"
  git_commit_all "$GATE_REPO" "target change"
  PR_BASE=$(git -C "$GATE_REPO" rev-parse HEAD)
  git -C "$GATE_REPO" -c user.name=t -c user.email=t@example.com merge -q --no-ff -m "merge pr" pr
  echo '[]' > "$REVIEWS"
  CI_ENV="env PATH='${FAKE_GH_DIR}':\"\$PATH\" REVIEWS='${REVIEWS}' GH_TOKEN=secret GITHUB_REPOSITORY=o/r BODD_PR_NUMBER=7"
  CI_RUN="${CI_ENV} BODD_PR_HEAD=${PR_HEAD} BODD_APPROVERS='Alice, bob'"
}

# review <login> <state> <commit>: append a review
review() {
  jq --arg u "$1" --arg s "$2" --arg c "$3" '. + [{user: {login: $u}, state: $s, commit_id: $c}]' \
    "$REVIEWS" > "${REVIEWS}.new" && mv "${REVIEWS}.new" "$REVIEWS"
}

if ! command -v jq >/dev/null 2>&1; then
  skip "T50-T52 ci_gate.sh (jq not installed)"
else
  # T50: the baseline is the target branch, and only the real pull request merge is accepted
  make_pr src/impl.txt "new impl"
  gate_expect "impl PR" ok "base=${PR_BASE} boundary=base scope=checked" "${CI_RUN} '${CI_GATE}'"
  gate_expect "token is hidden from tests" ok "token=[]" "GATE_TEST_HOOK='echo token=[\$GH_TOKEN]' ${CI_RUN} '${CI_GATE}'"
  gate_expect "failing test" fail "broken impl" "GATE_TEST_HOOK='echo broken impl; false' ${CI_RUN} '${CI_GATE}'"
  gate_expect "caller-chosen baseline" fail "chooses the baseline itself" "${CI_RUN} '${CI_GATE}' --base HEAD"
  gate_expect "inherited baseline ignored" ok "base=${PR_BASE}" "BODD_BASE=no-such-rev ${CI_RUN} '${CI_GATE}'"
  gate_expect "wrong head" fail "does not merge the pull request head" "${CI_ENV} BODD_PR_HEAD=${PR_BASE} '${CI_GATE}'"
  git -C "$GATE_REPO" checkout -q pr
  gate_expect "not a merge commit" fail "not the pull request's merge commit" "${CI_RUN} '${CI_GATE}'"
  make_pr src/init.txt "host wiring"
  gate_expect "host-only PR" ok "scope=host-only" "${CI_RUN} '${CI_GATE}'"
  gate_report "T50 ci_gate.sh compares a pull request with its target branch"

  # T51: a boundary change needs the current approval of a listed approver for exactly this head
  make_pr spec/contract.txt "new contract"
  gate_expect "no review" fail "[APPROVAL_REQUIRED]" "${CI_RUN} '${CI_GATE}'"
  review mallory APPROVED "$PR_HEAD"
  gate_expect "unlisted reviewer" fail "[APPROVAL_REQUIRED]" "${CI_RUN} '${CI_GATE}'"
  review alice APPROVED "$GATE_BASE"
  gate_expect "approval of an older head" fail "[APPROVAL_REQUIRED]" "${CI_RUN} '${CI_GATE}'"
  review alice APPROVED "$PR_HEAD"
  gate_expect "approved" ok "==> APPROVED: head=${PR_HEAD} base=${PR_BASE} by=alice" "${CI_RUN} '${CI_GATE}'"
  gate_expect "no approvers configured" fail "none configured" "${CI_RUN} BODD_APPROVERS= '${CI_GATE}'"
  gate_expect "approved but tests fail" fail "broken impl" "GATE_TEST_HOOK='echo broken impl; false' ${CI_RUN} '${CI_GATE}'"
  review alice COMMENTED "$PR_HEAD"
  gate_expect "comment keeps the approval" ok "by=alice" "${CI_RUN} '${CI_GATE}'"
  review alice CHANGES_REQUESTED "$PR_HEAD"
  gate_expect "approval withdrawn" fail "[APPROVAL_REQUIRED]" "${CI_RUN} '${CI_GATE}'"
  review BOB APPROVED "$PR_HEAD"
  gate_expect "second approver" ok "by=bob" "${CI_RUN} '${CI_GATE}'"
  echo "not json" > "$REVIEWS"
  gate_expect "review lookup fails" fail "Could not read the pull request's reviews" "${CI_RUN} '${CI_GATE}'"
  gate_report "T51 ci_gate.sh requires approval for boundary changes"

  # T52: an approval does not excuse failures that are not boundary findings
  make_pr src/impl.txt "new impl"
  review alice APPROVED "$PR_HEAD"
  gate_expect "test failure with approval" fail "broken impl" "GATE_TEST_HOOK='echo broken impl; false' ${CI_RUN} '${CI_GATE}'"
  if grep -q "Change approved" "$OUT"; then
    GATE_OK=0
    { echo "approval path was used for a test failure"; cat "$OUT"; } >> "$GATE_LOG"
  fi
  gate_report "T52 approval does not cover test failures"
fi

echo "----------------------------------------"
printf 'Summary: %d passed, %d failed, %d skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
