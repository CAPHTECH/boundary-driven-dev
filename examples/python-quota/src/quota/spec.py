"""Persistent boundary: domain types, Ports, and QuotaService contract."""

from dataclasses import dataclass
from typing import Literal, Protocol

QuotaError = Literal[
    "UNKNOWN_TENANT",
    "INVALID_LIMIT",
    "INVALID_AMOUNT",
    "QUOTA_EXCEEDED",
]


@dataclass(frozen=True)
class UsageSnapshot:
    tenant_id: str
    used: int
    limit: int


@dataclass(frozen=True)
class Ok:
    value: UsageSnapshot


@dataclass(frozen=True)
class Err:
    error: QuotaError


Result = Ok | Err


class QuotaStore(Protocol):
    """Port abstracting tenant quota limit lookup and usage persistence."""

    def get_limit(self, tenant_id: str) -> int | None: ...

    def get_used(self, tenant_id: str) -> int: ...

    def add_used(self, tenant_id: str, delta: int) -> None: ...


class QuotaService(Protocol):
    """Persistent contract for tenant quota checks and consumption.

    Rules:
    - Unknown tenant returns Err("UNKNOWN_TENANT").
    - Negative quota limit returns Err("INVALID_LIMIT").
    - Negative amount returns Err("INVALID_AMOUNT"). (Zero amount is allowed.)
    - If current_used + amount > limit, returns Err("QUOTA_EXCEEDED").
    - Invariant on Ok: 0 <= value.used <= value.limit.
    - check_quota is strictly read-only and MUST NOT call QuotaStore.add_used.
    - consume calls QuotaStore.add_used(tenant_id, amount) exactly once on Ok
      (with the updated UsageSnapshot), and zero times on Err.
    """

    def check_quota(self, tenant_id: str, amount: int) -> Result: ...

    def consume(self, tenant_id: str, amount: int) -> Result: ...
