# Go Conformance Test Reference (`go test`)

Standard pattern for separating persistent boundary packages (`spec/`) from the volatile implementation (`impl/impl.go`) and persistent test runner (`impl/conformance_test.go`).

## Directory Layout
```text
pkg/<feature>/
├── spec/
│   ├── spec.go            # [Persistent] Domain types, sentinel errors, Port interfaces, contract interface
│   └── conformance.go     # [Persistent] Conformance suite accepting func() Calculator
└── impl/
    ├── impl.go            # [Volatile] Implementation regenerated wholesale via reset_impl.sh
    └── conformance_test.go # [Persistent] go test runner invoking spec.RunCalculatorConformance
```

## `pkg/<feature>/spec/spec.go`
```go
package spec

import "errors"

var (
	ErrOverflow       = errors.New("overflow")
	ErrNegativeAmount = errors.New("negative amount")
)

// Calculator defines the domain contract.
// Postcondition: on nil error, 0 <= result <= amount.
type Calculator interface {
	Compute(amount int64) (int64, error)
}
```

## `pkg/<feature>/spec/conformance.go`
```go
package spec

import (
	"errors"
	"testing"
)

func RunCalculatorConformance(t *testing.T, create func() Calculator) {
	t.Helper()

	t.Run("basic case", func(t *testing.T) {
		// Oracle: 100 -> 90 per contract.
		got, err := create().Compute(100)
		if err != nil || got != 90 {
			t.Fatalf("got (%d, %v), want (90, nil)", got, err)
		}
	})

	t.Run("invariant bounds", func(t *testing.T) {
		// Oracle: output is always >= 0 and <= input.
		calc := create()
		for _, v := range []int64{0, 1, 9, 10, 99, 1000, 1_000_000} {
			got, err := calc.Compute(v)
			if err == nil && (got < 0 || got > v) {
				t.Fatalf("invariant violated for %d: got %d", v, got)
			}
		}
	})

	t.Run("negative rejected", func(t *testing.T) {
		// Oracle: negative values return ErrNegativeAmount.
		_, err := create().Compute(-1)
		if !errors.Is(err, ErrNegativeAmount) {
			t.Fatalf("got err %v, want ErrNegativeAmount", err)
		}
	})
}
```

## `pkg/<feature>/impl/impl.go` (Phase A empty stub)
```go
package impl

import "example.com/project/pkg/feature/spec"

type defaultCalculator struct{}

func NewCalculator() spec.Calculator {
	return &defaultCalculator{}
}

func (c *defaultCalculator) Compute(_ int64) (int64, error) {
	panic("TODO: ASSUMPTION_NEEDED: [Q1] Finalize rounding rules before implementing")
}
```

## `pkg/<feature>/impl/conformance_test.go` (persistent runner)
```go
package impl_test

import (
	"testing"

	"example.com/project/pkg/feature/impl"
	"example.com/project/pkg/feature/spec"
)

func TestCalculatorConformance(t *testing.T) {
	spec.RunCalculatorConformance(t, impl.NewCalculator)
}
```

## `bodd.toml`
```toml
lang = "go"

[boundary]
spec_paths = [
  "pkg/*/spec/",
  "pkg/*/impl/*_test.go",
]

[volatile]
impl_paths = [
  "pkg/*/impl/",
]
```

## Verification Command (Phase B)
Run from the target project root:
```bash
# With bodd.toml at the project root
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh

# Without bodd.toml (explicit globs)
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh go "pkg/*/spec/" "pkg/*/impl/*_test.go"
```
To override `go vet` / `go test`, set `[commands] lint` and `[commands] test` in `bodd.toml`.
