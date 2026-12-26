#!/usr/bin/env bash
set -euo pipefail

# Self-contained regression test suite for verify_boundary.sh and reset_impl.sh.
# Runs entirely inside a temporary directory and covers Rust, TypeScript, and
# optional codegraphen CODEGRAPH_FORBID gates.

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SKILL_DIR="${REPO_ROOT}/skills/boundary-driven-dev"
VERIFY="${SKILL_DIR}/scripts/verify_boundary.sh"
RESET="${SKILL_DIR}/scripts/reset_impl.sh"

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

echo "----------------------------------------"
printf 'Summary: %d passed, %d failed, %d skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
