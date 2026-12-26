"""Volatile default implementation of QuotaService."""

from .spec import Err, Ok, QuotaService, QuotaStore, Result, UsageSnapshot


class DefaultQuotaService:
    """Disposable implementation backed by an injected QuotaStore Port."""

    def __init__(self, store: QuotaStore) -> None:
        self._store = store

    def check_quota(self, tenant_id: str, amount: int) -> Result:
        if amount < 0:
            return Err("INVALID_AMOUNT")

        limit = self._store.get_limit(tenant_id)
        if limit is None:
            return Err("UNKNOWN_TENANT")
        if limit < 0:
            return Err("INVALID_LIMIT")

        used = self._store.get_used(tenant_id)
        projected = used + amount
        if projected > limit:
            return Err("QUOTA_EXCEEDED")

        return Ok(UsageSnapshot(tenant_id=tenant_id, used=projected, limit=limit))

    def consume(self, tenant_id: str, amount: int) -> Result:
        res = self.check_quota(tenant_id, amount)
        if isinstance(res, Err):
            return res

        self._store.add_used(tenant_id, amount)
        return res


def create_quota_service(store: QuotaStore) -> QuotaService:
    return DefaultQuotaService(store)
