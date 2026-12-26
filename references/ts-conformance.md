# TypeScript Conformance Test Reference (Vitest)

機能スライス内で「永続（`spec.ts`, `conformance.ts`）」と「揮発（`gen.impl.ts`）」をファイル名で分離する標準パターン。

## Directory Layout
```text
src/features/<feature>/
├── spec.ts            # 【永続】型、Result型、Port Interface、契約 Interface
├── conformance.ts     # 【永続】任意の実装ファクトリを受け取る契約テストスイート
├── gen.impl.ts        # 【揮発】AIが丸ごと再生成する実装
└── gen.impl.test.ts   # 【永続】conformance.ts を1行呼ぶだけのランナー
```

## `spec.ts`
```ts
export type Amount = number & { readonly __brand: "Amount" };

export type Result<T, E> =
  | { readonly ok: true; readonly value: T }
  | { readonly ok: false; readonly error: E };

export type DomainError = "OVERFLOW" | "NEGATIVE_AMOUNT";

/**
 * 契約:
 * - 事前条件: input は有限数
 * - 事後条件: 成功時、戻り値は 0 以上かつ input 以下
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
    it("基本ケース: 100 -> 90", () => {
      const calc = create();
      const res = calc.compute(100 as Amount);
      expect(res).toEqual({ ok: true, value: 90 });
    });

    it("不変条件: 出力は常に 0 以上かつ入力以下", () => {
      const calc = create();
      for (const v of [0, 1, 9, 10, 99, 1000, 1_000_000]) {
        const res = calc.compute(v as Amount);
        if (res.ok) {
          expect(res.value).toBeGreaterThanOrEqual(0);
          expect(res.value).toBeLessThanOrEqual(v);
        }
      }
    });

    it("異常系: 負の値は NEGATIVE_AMOUNT エラー", () => {
      const calc = create();
      expect(calc.compute(-1 as Amount)).toEqual({
        ok: false,
        error: "NEGATIVE_AMOUNT",
      });
    });
  });
}
```

## `gen.impl.ts` (Phase A の空スタブ)
```ts
import type { Amount, Calculator, DomainError, Result } from "./spec";

export function createCalculator(): Calculator {
  return {
    compute(_input: Amount): Result<Amount, DomainError> {
      throw new Error("TODO: ASSUMPTION_NEEDED: [Q1] 端数処理の仕様確定後に実装");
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

## 検証コマンド（Phase B）
対象プロジェクトルートをカレントディレクトリにして実行する：
```bash
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh ts "src/**/spec.ts" "src/**/conformance.ts" "src/**/*.impl.test.ts"
```
`CODEGRAPH_FORBID` による禁止呼び出し検証を組み合わせる場合は [codegraphen-integration.md](./codegraphen-integration.md) を参照。
