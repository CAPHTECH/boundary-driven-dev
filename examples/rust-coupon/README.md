# rust-coupon

Two-crate Cargo workspace example demonstrating **Boundary-Driven Development (BoDD)** with physical `*-spec` / `*-impl` separation, explicit conformance tests, a `codegraphen` forbidden call-path gate, and an optional declarative `xiryu` workflow spec.

## Layout

- `crates/coupon-spec/` (persistent): domain types (`Amount`, `Timestamp`, `CouponCode`, `DiscountKind`, `Coupon`, `ApplyPlan`, `CouponError`), Ports (`Clock`, `CouponRepository`), contract trait (`CouponService`), owned `Clone` fakes (`FakeClock`, `FakeCouponRepo`), and 8 Oracle-commented conformance tests.
- `crates/coupon-impl/src/lib.rs` (volatile): `DefaultCouponService<C, R>` implementation using overflow-safe `u128` percentage math with zero `unwrap` / `expect` / `panic!`.
- `crates/coupon-impl/tests/conformance.rs` (persistent): explicit `#[test]` functions wired to `DefaultCouponService::new` (no `macro_rules!`, keeping call edges visible to `codegraphen`).
- `spec/coupon_workflow.dsl` (persistent): declarative `xiryu` workflow spec modeling single-use coupon planning (read-only) and commit (no double-apply).
- `bodd.toml` (persistent): BoDD manifest configuring `spec_paths`, `impl_paths`, and the `[gates] forbid` rule preventing `plan_apply` from reaching `CouponRepository::increment_usage`.

## Run Tests

```bash
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
```

## Verify Boundary (Phase B)

After committing Phase A baseline files, run from this directory:

```bash
../../skills/boundary-driven-dev/scripts/verify_boundary.sh
```

> **Note (subdirectory inside a monorepo):** `codegraphen` indexes paths relative to the enclosing git root. In this repository, `bodd.toml` uses the `examples/rust-coupon/` prefix in `[gates] forbid` (drop that prefix if copying this crate into a standalone git repository). Also, if `examples/rust-coupon/.codegraphen/index.db` has not been seeded yet, run `codegraphen sync --repo . --db .codegraphen/index.db --json` once before `verify_boundary.sh`.

To verify the optional declarative workflow spec with `xiryu`:

```bash
xiryu check --domain workflow spec/coupon_workflow.dsl
```
