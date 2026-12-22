#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project TransLite/TransLite.xcodeproj -scheme TransLite \
    -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath .build/LicenseSandbox -clonedSourcePackagesDirPath .build/DerivedData/SourcePackages \
    -skipPackageUpdates -quiet CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
    PRODUCT_BUNDLE_IDENTIFIER=com.translite.app.licensesandbox \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG LICENSE_SANDBOX' build
