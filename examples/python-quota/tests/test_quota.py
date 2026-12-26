"""Persistent unittest runner executing conformance checks against DefaultQuotaService."""

import sys
import unittest
from pathlib import Path

SRC_DIR = Path(__file__).resolve().parents[1] / "src"
if str(SRC_DIR) not in sys.path:
    sys.path.insert(0, str(SRC_DIR))

from quota import conformance  # noqa: E402
from quota.impl import create_quota_service  # noqa: E402


class QuotaConformanceTest(unittest.TestCase):
    def test_within_limit_allowed(self) -> None:
        conformance.check_within_limit_allowed(create_quota_service)

    def test_exact_limit_boundary(self) -> None:
        conformance.check_exact_limit_boundary(create_quota_service)

    def test_over_limit_rejected_without_write(self) -> None:
        conformance.check_over_limit_rejected_without_write(create_quota_service)

    def test_check_quota_is_read_only(self) -> None:
        conformance.check_check_quota_is_read_only(create_quota_service)

    def test_consume_mutates_once_only_on_success(self) -> None:
        conformance.check_consume_mutates_once_only_on_success(create_quota_service)

    def test_unknown_tenant_rejected(self) -> None:
        conformance.check_unknown_tenant_rejected(create_quota_service)

    def test_invalid_amount_and_limit_rejected(self) -> None:
        conformance.check_invalid_amount_and_limit_rejected(create_quota_service)

    def test_invariant_used_never_exceeds_limit(self) -> None:
        conformance.check_invariant_used_never_exceeds_limit(create_quota_service)


if __name__ == "__main__":
    unittest.main()
