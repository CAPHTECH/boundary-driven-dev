use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

use crate::{
    Amount, ApplyPlan, Clock, Coupon, CouponCode, CouponError, CouponRepository, CouponService,
    DiscountKind, Timestamp,
};

/// Deterministic owned clock fake for conformance tests.
#[derive(Clone)]
pub struct FakeClock {
    now: Rc<Cell<u64>>,
}

impl FakeClock {
    pub fn new(now: u64) -> Self {
        Self {
            now: Rc::new(Cell::new(now)),
        }
    }

    pub fn set_now(&self, now: u64) {
        self.now.set(now);
    }
}

impl Clock for FakeClock {
    fn now(&self) -> Timestamp {
        Timestamp(self.now.get())
    }
}

/// Deterministic owned repository fake backed by `Rc<RefCell<_>>` and `Rc<Cell<_>>`
/// so callers can pass `DefaultCouponService::new` directly without HRTB errors.
#[derive(Clone)]
pub struct FakeCouponRepo {
    coupons: Rc<RefCell<HashMap<CouponCode, Coupon>>>,
    increment_calls: Rc<Cell<u32>>,
}

impl FakeCouponRepo {
    pub fn new(coupons: impl IntoIterator<Item = Coupon>) -> Self {
        let map = coupons.into_iter().map(|c| (c.code.clone(), c)).collect();
        Self {
            coupons: Rc::new(RefCell::new(map)),
            increment_calls: Rc::new(Cell::new(0)),
        }
    }

    pub fn increment_calls(&self) -> u32 {
        self.increment_calls.get()
    }

    pub fn get(&self, code: &CouponCode) -> Option<Coupon> {
        self.coupons.borrow().get(code).cloned()
    }
}

impl CouponRepository for FakeCouponRepo {
    fn find(&self, code: &CouponCode) -> Option<Coupon> {
        self.coupons.borrow().get(code).cloned()
    }

    fn increment_usage(&self, code: &CouponCode) -> Result<(), CouponError> {
        self.increment_calls.set(self.increment_calls.get() + 1);
        let mut map = self.coupons.borrow_mut();
        let coupon = map.get_mut(code).ok_or(CouponError::NotFound)?;
        if coupon.current_uses >= coupon.max_uses {
            return Err(CouponError::UsageLimitReached);
        }
        coupon.current_uses += 1;
        Ok(())
    }
}

fn sample_coupon(
    code: &str,
    discount: DiscountKind,
    expires_at: u64,
    max_uses: u32,
    current_uses: u32,
) -> Coupon {
    Coupon {
        code: CouponCode::new(code),
        discount,
        expires_at: Timestamp(expires_at),
        max_uses,
        current_uses,
    }
}

/// Oracle: fixed discount subtracts verbatim when below order_total, and clamps to order_total
/// when discount exceeds order_total (final_total == 0, never underflows).
pub fn contract_fixed_discount_and_clamp<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("SAVE500");
    let repo = FakeCouponRepo::new([sample_coupon(
        "SAVE500",
        DiscountKind::Fixed(Amount(500)),
        1000,
        5,
        0,
    )]);
    let svc = make(FakeClock::new(100), repo);

    assert_eq!(
        svc.plan_apply(&code, Amount(1200)),
        Ok(ApplyPlan {
            code: code.clone(),
            order_total: Amount(1200),
            discount_amount: Amount(500),
            final_total: Amount(700),
        })
    );

    assert_eq!(
        svc.plan_apply(&code, Amount(300)),
        Ok(ApplyPlan {
            code,
            order_total: Amount(300),
            discount_amount: Amount(300),
            final_total: Amount(0),
        })
    );
}

/// Oracle: percentage discount uses floor rounding `floor(order_total * pct / 100)`
/// and handles large totals (including `u64::MAX`) without overflow.
pub fn contract_percent_discount_floor_rounding<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("PCT15");
    let code_full = CouponCode::new("PCT100");
    let code_zero = CouponCode::new("PCT0");
    let repo = FakeCouponRepo::new([
        sample_coupon("PCT15", DiscountKind::Percent(15), 1000, 10, 0),
        sample_coupon("PCT100", DiscountKind::Percent(100), 1000, 10, 0),
        sample_coupon("PCT0", DiscountKind::Percent(0), 1000, 10, 0),
    ]);
    let svc = make(FakeClock::new(100), repo);

    // floor(199 * 15 / 100) = floor(29.85) = 29
    assert_eq!(
        svc.plan_apply(&code, Amount(199)),
        Ok(ApplyPlan {
            code: code.clone(),
            order_total: Amount(199),
            discount_amount: Amount(29),
            final_total: Amount(170),
        })
    );

    // Overflow safety check on u64::MAX: floor(u64::MAX * 15 / 100)
    let expected_large_discount = ((u128::from(u64::MAX) * 15) / 100) as u64;
    assert_eq!(
        svc.plan_apply(&code, Amount(u64::MAX)),
        Ok(ApplyPlan {
            code,
            order_total: Amount(u64::MAX),
            discount_amount: Amount(expected_large_discount),
            final_total: Amount(u64::MAX - expected_large_discount),
        })
    );

    // 100% and 0% boundary values
    assert_eq!(
        svc.plan_apply(&code_full, Amount(420)).map(|p| p.final_total),
        Ok(Amount(0))
    );
    assert_eq!(
        svc.plan_apply(&code_zero, Amount(420)).map(|p| p.discount_amount),
        Ok(Amount(0))
    );
}

/// Oracle: expiry boundary is inclusive -- `now == expires_at` is valid,
/// `now == expires_at + 1` returns `CouponError::Expired`.
pub fn contract_expiry_inclusive_boundary<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("EXP");
    let clock = FakeClock::new(1000);
    let repo = FakeCouponRepo::new([sample_coupon(
        "EXP",
        DiscountKind::Fixed(Amount(100)),
        1000,
        5,
        0,
    )]);
    let svc = make(clock.clone(), repo);

    assert!(svc.plan_apply(&code, Amount(500)).is_ok());

    clock.set_now(1001);
    assert_eq!(svc.plan_apply(&code, Amount(500)), Err(CouponError::Expired));
}

/// Oracle: coupons with `current_uses >= max_uses` are rejected with `UsageLimitReached`.
pub fn contract_usage_limit_rejected<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("LIMIT");
    let repo = FakeCouponRepo::new([sample_coupon(
        "LIMIT",
        DiscountKind::Fixed(Amount(100)),
        1000,
        2,
        2,
    )]);
    let svc = make(FakeClock::new(100), repo);

    assert_eq!(
        svc.plan_apply(&code, Amount(500)),
        Err(CouponError::UsageLimitReached)
    );
}

/// Oracle: `plan_apply` is strictly read-only and never calls `increment_usage`.
pub fn contract_plan_apply_is_read_only<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("READONLY");
    let repo = FakeCouponRepo::new([sample_coupon(
        "READONLY",
        DiscountKind::Percent(10),
        1000,
        5,
        0,
    )]);
    let svc = make(FakeClock::new(100), repo.clone());

    assert!(svc.plan_apply(&code, Amount(1000)).is_ok());
    assert!(svc.plan_apply(&code, Amount(2000)).is_ok());
    assert_eq!(repo.increment_calls(), 0);
    assert_eq!(repo.get(&code).map(|c| c.current_uses), Some(0));
}

/// Oracle: `commit_apply` calls `increment_usage` once on `Ok` and zero times on `Err`
/// (including a second commit after reaching `max_uses`).
pub fn contract_commit_apply_increments_once_only_on_success<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("ONCE");
    let missing = CouponCode::new("MISSING");
    let repo = FakeCouponRepo::new([sample_coupon(
        "ONCE",
        DiscountKind::Fixed(Amount(250)),
        1000,
        1,
        0,
    )]);
    let svc = make(FakeClock::new(100), repo.clone());

    // Error path: missing coupon must not call increment_usage.
    assert_eq!(
        svc.commit_apply(&missing, Amount(1000)),
        Err(CouponError::NotFound)
    );
    assert_eq!(repo.increment_calls(), 0);

    // First commit succeeds and increments exactly once.
    assert_eq!(
        svc.commit_apply(&code, Amount(1000)).map(|p| p.final_total),
        Ok(Amount(750))
    );
    assert_eq!(repo.increment_calls(), 1);
    assert_eq!(repo.get(&code).map(|c| c.current_uses), Some(1));

    // Second commit fails at usage limit and does NOT call increment_usage again.
    assert_eq!(
        svc.commit_apply(&code, Amount(1000)),
        Err(CouponError::UsageLimitReached)
    );
    assert_eq!(repo.increment_calls(), 1);
}

/// Oracle: for every valid plan across fixed/percent discounts and varied totals,
/// `final_total + discount_amount == order_total` and `discount_amount <= order_total`.
pub fn contract_invariant_final_plus_discount_equals_total<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let fixed = CouponCode::new("FIX");
    let pct = CouponCode::new("PCT");
    let repo = FakeCouponRepo::new([
        sample_coupon("FIX", DiscountKind::Fixed(Amount(777)), 5000, 100, 0),
        sample_coupon("PCT", DiscountKind::Percent(33), 5000, 100, 0),
    ]);
    let svc = make(FakeClock::new(500), repo);

    for total in [0_u64, 1, 2, 99, 100, 777, 1_000, 999_999, u64::MAX] {
        for code in [&fixed, &pct] {
            if let Ok(plan) = svc.plan_apply(code, Amount(total)) {
                assert!(plan.discount_amount.0 <= plan.order_total.0);
                assert_eq!(
                    plan.final_total.0 + plan.discount_amount.0,
                    plan.order_total.0
                );
            }
        }
    }
}

/// Oracle: `DiscountKind::Percent(pct)` with `pct > 100` is rejected with `InvalidPercent(pct)`
/// without calling `increment_usage`.
pub fn contract_invalid_percent_rejected<S, F>(make: F)
where
    S: CouponService,
    F: Fn(FakeClock, FakeCouponRepo) -> S,
{
    let code = CouponCode::new("BADPCT");
    let repo = FakeCouponRepo::new([sample_coupon(
        "BADPCT",
        DiscountKind::Percent(101),
        1000,
        5,
        0,
    )]);
    let svc = make(FakeClock::new(100), repo.clone());

    assert_eq!(
        svc.plan_apply(&code, Amount(500)),
        Err(CouponError::InvalidPercent(101))
    );
    assert_eq!(
        svc.commit_apply(&code, Amount(500)),
        Err(CouponError::InvalidPercent(101))
    );
    assert_eq!(repo.increment_calls(), 0);
}
