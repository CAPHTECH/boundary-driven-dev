# TypeScript Conformance Test Reference (Vitest)

Standard pattern for separating persistent files (`spec.ts`, `conformance.ts`) from the volatile implementation (`gen.impl.ts`) by filename inside a feature slice.

## Directory Layout
```text
src/features/<feature>/
├── spec.ts            # [Persistent] Types, Result type, Port interfaces, contract interface
├── conformance.ts     # [Persistent] Conformance test suite accepting any implementation factory
├── gen.impl.ts        # [Volatile] Implementation regenerated wholesale by the AI
└── gen.impl.test.ts   # [Persistent] One-line runner invoking conformance.ts
```

## `spec.ts`
```ts
export type Amount = number & { readonly __brand: "Amount" };

export type Result<T, E> =
  | { readonly ok: true; readonly value: T }
  | { readonly ok: false; readonly error: E };

export type DomainError = "OVERFLOW" | "NEGATIVE_AMOUNT";

/**
 * Contract:
 * - Precondition: input is a finite number.
 * - Postcondition: on success, the returned value is >= 0 and <= input.
 */
export interface Calculator {
  compute(input: Amount): Result<Amount, DomainError>;
}
```

## `conformance.ts`
```ts
import { describe, expect, it } from "vitest";
import type { Amount, Calculator } from "./spec";

export function runCalculatorConformance(
  name: string,
  create: () => Calculator
) {
  describe(`Calculator Conformance: ${name}`, () => {
    it("basic case: 100 -> 90", () => {
      const calc = create();
      const res = calc.compute(100 as Amount);
      expect(res).toEqual({ ok: true, value: 90 });
    });

    it("invariant: output is always >= 0 and <= input", () => {
      const calc = create();
      for (const v of [0, 1, 9, 10, 99, 1000, 1_000_000]) {
        const res = calc.compute(v as Amount);
        if (res.ok) {
          expect(res.value).toBeGreaterThanOrEqual(0);
          expect(res.value).toBeLessThanOrEqual(v);
        }
      }
    });

    it("error case: negative values return NEGATIVE_AMOUNT", () => {
      const calc = create();
      expect(calc.compute(-1 as Amount)).toEqual({
        ok: false,
        error: "NEGATIVE_AMOUNT",
      });
    });
  });
}
```

## `gen.impl.ts` (Phase A empty stub)
```ts
import type { Amount, Calculator, DomainError, Result } from "./spec";

export function createCalculator(): Calculator {
  return {
    compute(_input: Amount): Result<Amount, DomainError> {
      throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] Implement after rounding rules are finalized");
    },
  };
}
```

## `gen.impl.test.ts`
```ts
import { runCalculatorConformance } from "./conformance";
import { createCalculator } from "./gen.impl";

runCalculatorConformance("DefaultCalculator", createCalculator);
```

## Verification Command (Phase B)
Run from the target project root:
```bash
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
```
To combine this with forbidden call-path checks via `CODEGRAPH_FORBID`, see [codegraphen-integration.md](./references/codegraphen-integration.md).
