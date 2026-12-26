use coupon_spec::{
    Amount, ApplyPlan, Clock, CouponCode, CouponError, CouponRepository, CouponService,
    DiscountKind,
};

/// Disposable default implementation of `CouponService`.
pub struct DefaultCouponService<C, R> {
    clock: C,
    repo: R,
}

impl<C, R> DefaultCouponService<C, R> {
    pub fn new(clock: C, repo: R) -> Self {
        Self { clock, repo }
    }
}

fn compute_discount(kind: DiscountKind, order_total: Amount) -> Result<Amount, CouponError> {
    match kind {
        DiscountKind::Fixed(amount) => Ok(Amount(amount.0.min(order_total.0))),
        DiscountKind::Percent(pct) => {
            if pct > 100 {
                return Err(CouponError::InvalidPercent(pct));
            }
            let raw = (u128::from(order_total.0) * u128::from(pct)) / 100;
            let discount = match u64::try_from(raw) {
                Ok(val) => val.min(order_total.0),
                Err(_) => order_total.0,
            };
            Ok(Amount(discount))
        }
    }
}

impl<C: Clock, R: CouponRepository> CouponService for DefaultCouponService<C, R> {
    fn plan_apply(
        &self,
        code: &CouponCode,
        order_total: Amount,
    ) -> Result<ApplyPlan, CouponError> {
        let coupon = self.repo.find(code).ok_or(CouponError::NotFound)?;
        if self.clock.now().0 > coupon.expires_at.0 {
            return Err(CouponError::Expired);
        }
        if coupon.current_uses >= coupon.max_uses {
            return Err(CouponError::UsageLimitReached);
        }

        let discount_amount = compute_discount(coupon.discount, order_total)?;
        let final_total = Amount(order_total.0.saturating_sub(discount_amount.0));

        Ok(ApplyPlan {
            code: coupon.code,
            order_total,
            discount_amount,
            final_total,
        })
    }

    fn commit_apply(
        &self,
        code: &CouponCode,
        order_total: Amount,
    ) -> Result<ApplyPlan, CouponError> {
        let plan = self.plan_apply(code, order_total)?;
        self.repo.increment_usage(code)?;
        Ok(plan)
    }
}
