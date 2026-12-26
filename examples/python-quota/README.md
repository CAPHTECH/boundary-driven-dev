# python-quota

Minimal pure-stdlib Python example demonstrating **Boundary-Driven Development (BoDD)** with `Protocol`-based Ports, frozen dataclass results, Oracle-commented conformance checks, and a disposable implementation.

## Layout

- `src/quota/spec.py` (persistent): `QuotaError`, `UsageSnapshot`, `Ok` / `Err` result union, `QuotaStore` Port, and `QuotaService` contract.
- `src/quota/conformance.py` (persistent): `FakeQuotaStore` and Oracle-commented conformance checks parameterized over a service factory.
- `src/quota/impl.py` (volatile): `DefaultQuotaService` implementation and `create_quota_service` factory.
- `tests/test_quota.py` (persistent): stdlib `unittest` runner wired to `create_quota_service` (no `pytest` or third-party packages required).
- `bodd.toml` (persistent): BoDD manifest using `lang = "custom"` so verification runs `python3 -m unittest discover -s tests -v` directly.

## Run Tests

```bash
python3 -m unittest discover -s tests -v
```

## Verify Boundary (Phase B)

After committing Phase A baseline files, run from this directory:

```bash
../../skills/boundary-driven-dev/scripts/verify_boundary.sh
```

Note: `skip_codegraph = true` is set in `bodd.toml` because this minimal example focuses on stdlib Python conformance verification via `bodd.toml` `[commands] test`.
