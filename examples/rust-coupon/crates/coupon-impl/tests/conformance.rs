use coupon_impl::DefaultCouponService;
use coupon_spec::conformance;

#[test]
fn fixed_discount_and_clamp() {
    conformance::contract_fixed_discount_and_clamp(DefaultCouponService::new);
}

#[test]
fn percent_discount_floor_rounding() {
    conformance::contract_percent_discount_floor_rounding(DefaultCouponService::new);
}

#[test]
fn expiry_inclusive_boundary() {
    conformance::contract_expiry_inclusive_boundary(DefaultCouponService::new);
}

#[test]
fn usage_limit_rejected() {
    conformance::contract_usage_limit_rejected(DefaultCouponService::new);
}

#[test]
fn plan_apply_is_read_only() {
    conformance::contract_plan_apply_is_read_only(DefaultCouponService::new);
}

#[test]
fn commit_apply_increments_once_only_on_success() {
    conformance::contract_commit_apply_increments_once_only_on_success(DefaultCouponService::new);
}

#[test]
fn invariant_final_plus_discount_equals_total() {
    conformance::contract_invariant_final_plus_discount_equals_total(DefaultCouponService::new);
}

#[test]
fn invalid_percent_rejected() {
    conformance::contract_invalid_percent_rejected(DefaultCouponService::new);
}
