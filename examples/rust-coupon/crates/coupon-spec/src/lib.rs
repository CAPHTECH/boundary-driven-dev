pub mod conformance;

/// Monetary amount in minor units (e.g., cents or yen).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Amount(pub u64);

/// Unix timestamp in seconds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Timestamp(pub u64);

/// Unique identifier for a coupon.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct CouponCode(pub String);

impl CouponCode {
    pub fn new(code: impl Into<String>) -> Self {
        Self(code.into())
    }
}

/// Discount calculation rule attached to a coupon.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiscountKind {
    /// Subtracts a fixed amount, clamped to the order total.
    Fixed(Amount),
    /// Subtracts a whole-number percentage in `0..=100`, floor-rounded and clamped to the order total.
    Percent(u8),
}

/// Coupon metadata and current redemption count.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Coupon {
    pub code: CouponCode,
    pub discount: DiscountKind,
    pub expires_at: Timestamp,
    pub max_uses: u32,
    pub current_uses: u32,
}

/// Output of applying a coupon to an order total.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyPlan {
    pub code: CouponCode,
    pub order_total: Amount,
    pub discount_amount: Amount,
    pub final_total: Amount,
}

/// Typed domain errors for coupon planning and commitment.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CouponError {
    NotFound,
    Expired,
    UsageLimitReached,
    InvalidPercent(u8),
}

/// Port providing the current time.
pub trait Clock {
    fn now(&self) -> Timestamp;
}

/// Port providing coupon lookup and usage recording.
pub trait CouponRepository {
    fn find(&self, code: &CouponCode) -> Option<Coupon>;
    fn increment_usage(&self, code: &CouponCode) -> Result<(), CouponError>;
}

/// Persistent contract for coupon discount planning and commitment.
pub trait CouponService {
    /// Pure read-only planning.
    ///
    /// - Valid iff the coupon exists, `now <= expires_at`, `current_uses < max_uses`,
    ///   and for `DiscountKind::Percent(pct)`, `pct <= 100`.
    /// - `Fixed(amount)` discount is clamped to `order_total`.
    /// - `Percent(pct)` discount is `floor(order_total * pct / 100)` without overflow,
    ///   clamped to `order_total`.
    /// - Postcondition on `Ok`: `plan.final_total.0 + plan.discount_amount.0 == order_total.0`.
    /// - Side effect constraint: MUST NOT mutate `CouponRepository` (never calls `increment_usage`).
    fn plan_apply(&self, code: &CouponCode, order_total: Amount)
        -> Result<ApplyPlan, CouponError>;

    /// Validates via `plan_apply` and commits usage.
    ///
    /// - On `Ok(plan)`: calls `CouponRepository::increment_usage` exactly once.
    /// - On `Err(err)`: calls `CouponRepository::increment_usage` zero times.
    fn commit_apply(
        &self,
        code: &CouponCode,
        order_total: Amount,
    ) -> Result<ApplyPlan, CouponError>;
}
