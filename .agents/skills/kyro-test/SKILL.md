---
name: kyro-test
description: "Use for Kyro unit-test investigation, focused tests, builds, and regression verification. Not for release builds or device installs unless requested."
user-invocable: true
metadata:
  short-description: Kyro tests, builds, and regression verification
---

# Kyro tests

Use this skill for unit-test investigation, focused tests, builds, and regression verification. For SwiftUI implementation or diagnosis of a runtime failure, use the matching Kyro skill instead.

`Tests/` holds standalone `@main` programs. There is no XCTest target. Compile the test with the production Swift files it names, then run the binary. Use fixture hosts such as `fixture.invalid` and `example.test`.

```sh
xcrun swiftc -parse-as-library -o /tmp/kyro-artwork-request-key \
  Tests/ArtworkRequestKeyTests.swift \
  CubbieStreamPlayerLab/Domain/ArtworkRequestKey.swift \
  && /tmp/kyro-artwork-request-key
```

Add every file the test references. A SwiftUI test also needs the iOS or macOS SDK that provides SwiftUI. A passing check does not replace `./scripts/build-ipa.sh` or a device pass. Do not start either from this skill unless the user asks.
