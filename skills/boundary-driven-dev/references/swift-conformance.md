# Swift Conformance Test Reference (`swift test` & Isolated `swiftc`)

Two standard patterns for separating persistent Swift boundaries (`Spec` + `Conformance` + test runner) from volatile implementations (`Impl` / `Policy`):

- **Pattern A (SwiftPM Package)**: Uses the built-in `lang = "swift"` preset (`swift build --build-tests` and `swift test`).
- **Pattern B (Isolated Foundation-Only Slice in an App/Xcode Repo)**: Uses `lang = "custom"` with `swiftc -warnings-as-errors` to compile and verify a pure `import Foundation` slice in under a second—without pulling in CoreML, AppKit, UIKit, or heavy C/C++ frameworks.

Built-in guards in `reset_impl.sh` and `pre_tool_guard.sh` protect Swift PascalCase boundary conventions (`*Spec.swift`, `*Conformance*.swift`, `*Tests.swift`, `Tests/*`, `*/Tests/*`) while leaving volatile files (`*Policy.swift`, `*Impl.swift`) resettable.

---

## Pattern A: SwiftPM Package (`lang = "swift"`)

### Directory Layout
```text
Sources/
├── <Feature>Spec/
│   ├── <Feature>Spec.swift         # [Persistent] Domain types, errors, Port protocols, contract protocol
│   └── <Feature>Conformance.swift  # [Persistent] Conformance assertions accepting () -> Calculator
└── <Feature>Impl/
    └── <Feature>Impl.swift         # [Volatile] Implementation regenerated wholesale via reset_impl.sh
Tests/
└── <Feature>Tests/
    └── <Feature>ConformanceTests.swift # [Persistent] XCTest / Swift Testing runner
```

### `Sources/<Feature>Spec/<Feature>Spec.swift`
```swift
import Foundation

public enum CalcError: Error, Equatable {
    case negativeAmount
    case overflow
}

/// Domain contract.
/// Postcondition: on success, 0 <= result <= amount.
public protocol Calculator {
    func compute(amount: Int) throws -> Int
}
```

### `Sources/<Feature>Spec/<Feature>Conformance.swift`
```swift
import Foundation

public enum CalculatorConformance {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    public static func runAll(create: () -> Calculator) throws {
        // Oracle: 100 -> 90 per contract.
        let basic = try create().compute(amount: 100)
        guard basic == 90 else {
            throw Failure(description: "basic case: got \(basic), want 90")
        }

        // Oracle: output is always within 0...input.
        let calc = create()
        for value in [0, 1, 9, 10, 99, 1000, 1_000_000] {
            if let got = try? calc.compute(amount: value), got < 0 || got > value {
                throw Failure(description: "invariant violated for \(value): got \(got)")
            }
        }

        // Oracle: negative input throws CalcError.negativeAmount.
        do {
            _ = try create().compute(amount: -1)
            throw Failure(description: "negative input unexpectedly succeeded")
        } catch let err as CalcError where err == .negativeAmount {
            // Expected
        }
    }
}
```

### `Sources/<Feature>Impl/<Feature>Impl.swift` (Phase A empty stub)
```swift
import <Feature>Spec

public struct DefaultCalculator: Calculator {
    public init() {}

    public func compute(amount: Int) throws -> Int {
        fatalError("TODO: ASSUMPTION_NEEDED: [Q1] Finalize rounding rules before implementing")
    }
}
```

### `Tests/<Feature>Tests/<Feature>ConformanceTests.swift` (persistent runner)
```swift
import XCTest
import <Feature>Spec
import <Feature>Impl

final class CalculatorConformanceTests: XCTestCase {
    func testConformance() throws {
        try CalculatorConformance.runAll { DefaultCalculator() }
    }
}
```

### `bodd.toml` (SwiftPM)
```toml
lang = "swift"

[boundary]
spec_paths = [
  "Sources/*Spec/",
  "Tests/",
  "bodd.toml",
]

[volatile]
impl_paths = [
  "Sources/*Impl/",
]
```

### Verification Command (Phase B)
Run from the target project root:
```bash
# With bodd.toml at the project root
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh

# Without bodd.toml (explicit globs)
cd <project-root> && <skill-dir>/scripts/verify_boundary.sh swift "Sources/*Spec/" "Tests/"
```
`verify_boundary.sh` runs `swift build --build-tests` and `swift test`, counting both XCTest (`Executed N tests,`) and Swift Testing (`Test run with N tests`) outputs and rejecting 0-test runs.

---

## Pattern B: Isolated `Foundation`-Only Slice in an App/Xcode Repo

When extracting a stateful policy out of a large macOS/iOS controller (e.g., an IME, editor, or CoreML/AppKit app):

1. Keep `<Feature>Spec.swift`, `<Feature>Conformance.swift`, and `<Feature>Policy.swift` strictly `import Foundation`.
2. Isolate dictionaries, caches, `FileManager`, `Date()`, and framework APIs behind injected Port protocols (e.g., `protocol KnowledgePort`).
3. Compile and run the standalone conformance runner with `swiftc` in both `-Onone` and `-O` modes to catch optimizer-sensitive bugs and keep Phase B feedback under 1 second.
4. Set `codegraph_scope = "slice"` in `[gates]` so pre-existing cycles in the legacy host controller do not force `skip_codegraph = true`.

### Example `scripts/run_bodd_<feature>.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail
TMP_BIN=$(mktemp -d)
trap 'rm -rf "$TMP_BIN"' EXIT

FILES=(
  "Sources/<Feature>/<Feature>Spec.swift"
  "Sources/<Feature>/<Feature>Policy.swift"
  "Tests/<Feature>ConformanceMain.swift"
)

for OPT in -Onone -O; do
  swiftc "$OPT" -warnings-as-errors "${FILES[@]}" -o "$TMP_BIN/conformance"
  "$TMP_BIN/conformance"
done
```

### `bodd.toml` (Brownfield App Slice)
```toml
lang = "custom"

[boundary]
spec_paths = [
  "Sources/<Feature>/<Feature>Spec.swift",
  "Tests/<Feature>ConformanceMain.swift",
  "scripts/run_bodd_<feature>.sh",
  "bodd.toml",
]

[volatile]
impl_paths = [
  "Sources/<Feature>/<Feature>Policy.swift",
]

[commands]
test = "./scripts/run_bodd_<feature>.sh"

[gates]
codegraph_scope = "slice"
skip_codegraph = false
```

### Remember Phase C (Host Controller Wiring)
Passing the isolated `Foundation`-only conformance suite proves the policy logic is sound. It does **not** prove the host controller triggers the right Port methods at the right lifecycle hooks (e.g., normal commit vs. live commit vs. cancel/reset). Complete host wiring in **Phase C** with a minimal controller diff and an E2E or event-trace check.
