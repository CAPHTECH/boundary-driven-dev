# Python Conformance Test Reference (pytest)

Standard pattern for separating persistent boundary files (`spec.py`, `conformance.py`) from the volatile implementation (`impl.py`) and persistent test runner (`test_impl.py`).

## Directory Layout
```text
src/features/<feature>/
├── spec.py            # [Persistent] Frozen dataclasses, Result union, Protocol Ports, contract Protocol
├── conformance.py     # [Persistent] Conformance assertions accepting any implementation factory
└── impl.py            # [Volatile] Implementation regenerated wholesale via reset_impl.sh
tests/features/<feature>/
└── test_impl.py       # [Persistent] pytest runner invoking conformance.py
```

## `spec.py`
```python
from dataclasses import dataclass
from typing import Literal, Protocol

DomainError = Literal["OVERFLOW", "NEGATIVE_AMOUNT"]


@dataclass(frozen=True)
class Ok:
    value: int


@dataclass(frozen=True)
class Err:
    error: DomainError


Result = Ok | Err


class Calculator(Protocol):
    """Contract:
    - Precondition: input is an int.
    - Postcondition: on Ok, 0 <= value <= input.
    """

    def compute(self, amount: int) -> Result: ...
```

## `conformance.py`
```python
from collections.abc import Callable

from .spec import Calculator, Err, Ok


def check_basic_case(create: Callable[[], Calculator]) -> None:
    """Oracle: 100 -> 90 per contract."""
    assert create().compute(100) == Ok(90)


def check_invariant_bounds(create: Callable[[], Calculator]) -> None:
    """Oracle: output is always >= 0 and <= input."""
    calc = create()
    for v in (0, 1, 9, 10, 99, 1000, 1_000_000):
        res = calc.compute(v)
        if isinstance(res, Ok):
            assert 0 <= res.value <= v


def check_negative_rejected(create: Callable[[], Calculator]) -> None:
    """Oracle: negative values return NEGATIVE_AMOUNT."""
    assert create().compute(-1) == Err("NEGATIVE_AMOUNT")
```

## `impl.py` (Phase A empty stub)
```python
from .spec import Calculator, Result


class DefaultCalculator:
    def compute(self, _amount: int) -> Result:
        raise NotImplementedError("ASSUMPTION_NEEDED: [Q1] Finalize rounding rules before implementing")


def create_calculator() -> Calculator:
    return DefaultCalculator()
```

## `tests/features/<feature>/test_impl.py` (persistent runner)
```python
from src.features.feature import conformance
from src.features.feature.impl import create_calculator


def test_basic_case() -> None:
    conformance.check_basic_case(create_calculator)


def test_invariant_bounds() -> None:
    conformance.check_invariant_bounds(create_calculator)


def test_negative_rejected() -> None:
    conformance.check_negative_rejected(create_calculator)
```

## `bodd.toml`
```toml
lang = "python"

[boundary]
spec_paths = [
  "src/**/spec.py",
  "src/**/conformance.py",
  "tests/**/test_*.py",
]

[volatile]
impl_paths = [
  "src/**/impl.py",
]
```

## Verification Command (Phase B)
Run from the target project root:
```bash
# With bodd.toml at the project root
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh

# Without bodd.toml (explicit globs)
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh python "src/**/spec.py" "src/**/conformance.py" "tests/**/test_*.py"
```
To override `ruff` / `pyright` / `mypy` / `pytest`, set `[commands] lint` and `[commands] test` in `bodd.toml`.
