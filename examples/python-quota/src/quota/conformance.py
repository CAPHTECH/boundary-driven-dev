"""Persistent conformance checks for any QuotaService implementation."""

from collections.abc import Callable

from .spec import Err, Ok, QuotaService, UsageSnapshot


class FakeQuotaStore:
    """Deterministic in-memory fake implementing QuotaStore."""

    def __init__(
        self,
        limits: dict[str, int] | None = None,
        used: dict[str, int] | None = None,
    ) -> None:
        self._limits: dict[str, int] = dict(limits or {})
        self._used: dict[str, int] = dict(used or {})
        self.write_calls: int = 0

    def get_limit(self, tenant_id: str) -> int | None:
        return self._limits.get(tenant_id)

    def get_used(self, tenant_id: str) -> int:
        return self._used.get(tenant_id, 0)

    def add_used(self, tenant_id: str, delta: int) -> None:
        self.write_calls += 1
        self._used[tenant_id] = self._used.get(tenant_id, 0) + delta


ServiceFactory = Callable[[FakeQuotaStore], QuotaService]


def check_within_limit_allowed(make: ServiceFactory) -> None:
    """Oracle: requesting an amount strictly below remaining quota returns Ok with projected usage."""
    store = FakeQuotaStore(limits={"acme": 100}, used={"acme": 20})
    svc = make(store)

    res = svc.consume("acme", 30)
    assert res == Ok(UsageSnapshot(tenant_id="acme", used=50, limit=100))
    assert store.get_used("acme") == 50


def check_exact_limit_boundary(make: ServiceFactory) -> None:
    """Oracle: consuming up to used + amount == limit is inclusive and succeeds."""
    store = FakeQuotaStore(limits={"acme": 100}, used={"acme": 75})
    svc = make(store)

    assert svc.check_quota("acme", 25) == Ok(
        UsageSnapshot(tenant_id="acme", used=100, limit=100)
    )
    assert svc.consume("acme", 25) == Ok(
        UsageSnapshot(tenant_id="acme", used=100, limit=100)
    )
    assert store.get_used("acme") == 100


def check_over_limit_rejected_without_write(make: ServiceFactory) -> None:
    """Oracle: used + amount > limit returns QUOTA_EXCEEDED and never writes to the store."""
    store = FakeQuotaStore(limits={"acme": 100}, used={"acme": 75})
    svc = make(store)

    assert svc.check_quota("acme", 26) == Err("QUOTA_EXCEEDED")
    assert svc.consume("acme", 26) == Err("QUOTA_EXCEEDED")
    assert store.write_calls == 0
    assert store.get_used("acme") == 75


def check_check_quota_is_read_only(make: ServiceFactory) -> None:
    """Oracle: check_quota never calls add_used, even when quota is available."""
    store = FakeQuotaStore(limits={"acme": 50}, used={"acme": 10})
    svc = make(store)

    assert svc.check_quota("acme", 10) == Ok(
        UsageSnapshot(tenant_id="acme", used=20, limit=50)
    )
    assert svc.check_quota("acme", 40) == Ok(
        UsageSnapshot(tenant_id="acme", used=50, limit=50)
    )
    assert store.write_calls == 0
    assert store.get_used("acme") == 10


def check_consume_mutates_once_only_on_success(make: ServiceFactory) -> None:
    """Oracle: consume writes once on Ok and zero times on Err across sequential calls."""
    store = FakeQuotaStore(limits={"acme": 10}, used={"acme": 0})
    svc = make(store)

    assert svc.consume("acme", 6) == Ok(
        UsageSnapshot(tenant_id="acme", used=6, limit=10)
    )
    assert store.write_calls == 1

    # Second call exceeds remaining quota (4) and must not write again.
    assert svc.consume("acme", 5) == Err("QUOTA_EXCEEDED")
    assert store.write_calls == 1

    # Zero-amount consume is valid and still follows the Ok contract.
    assert svc.consume("acme", 0) == Ok(
        UsageSnapshot(tenant_id="acme", used=6, limit=10)
    )
    assert store.write_calls == 2


def check_unknown_tenant_rejected(make: ServiceFactory) -> None:
    """Oracle: missing tenant returns UNKNOWN_TENANT without writing."""
    store = FakeQuotaStore(limits={"known": 10})
    svc = make(store)

    assert svc.check_quota("missing", 1) == Err("UNKNOWN_TENANT")
    assert svc.consume("missing", 1) == Err("UNKNOWN_TENANT")
    assert store.write_calls == 0


def check_invalid_amount_and_limit_rejected(make: ServiceFactory) -> None:
    """Oracle: negative amounts return INVALID_AMOUNT and negative limits return INVALID_LIMIT."""
    store = FakeQuotaStore(limits={"acme": 50, "broken": -1}, used={"acme": 0, "broken": 0})
    svc = make(store)

    assert svc.check_quota("acme", -5) == Err("INVALID_AMOUNT")
    assert svc.consume("acme", -1) == Err("INVALID_AMOUNT")
    assert svc.check_quota("broken", 0) == Err("INVALID_LIMIT")
    assert svc.consume("broken", 0) == Err("INVALID_LIMIT")
    assert store.write_calls == 0


def check_invariant_used_never_exceeds_limit(make: ServiceFactory) -> None:
    """Oracle: on every Ok result, 0 <= snapshot.used <= snapshot.limit."""
    store = FakeQuotaStore(limits={"t": 20}, used={"t": 0})
    svc = make(store)

    for amount in (0, 1, 3, 5, 7, 11, 20, 21, -1):
        res = svc.consume("t", amount)
        if isinstance(res, Ok):
            assert 0 <= res.value.used <= res.value.limit
    assert 0 <= store.get_used("t") <= 20
