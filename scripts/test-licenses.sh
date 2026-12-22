#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -D LICENSE_TESTS TransLite/TransLite/LicenseManager.swift tests/LicenseTests.swift -o .build/license-tests
.build/license-tests
swiftc -D LICENSE_TESTS -D IMPORTED_LIFETIME TransLite/TransLite/LicenseManager.swift tests/LicenseTests.swift -o .build/imported-license-tests
.build/imported-license-tests
