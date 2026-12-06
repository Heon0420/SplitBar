#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# The Command Line Tools SDK omits XCTest. Use the same tests via a small assertion harness.
mkdir -p .build/core-tests
python3 - <<'PY'
import re
p='Tests/TwinSnapCoreTests/GeometryTests.swift'
names=re.findall(r'func (test\w+)\(\)',open(p).read())
body='import Foundation\nlet suite = GeometryTests()\n'
for name in names:
    body+=f'suite.{name}()\nprint("Completed: {name}")\n'
body+=f'print("{len(names)} tests, \\(assertions) assertions, \\(failures) failures")\nexit(failures == 0 ? 0 : 1)\n'
open('.build/core-tests/main.swift','w').write(body)
PY
swiftc -D STANDALONE_TEST Sources/TwinSnapCore/*.swift Tests/TwinSnapCoreTests/GeometryTests.swift .build/core-tests/main.swift -o .build/core-tests/run
.build/core-tests/run
