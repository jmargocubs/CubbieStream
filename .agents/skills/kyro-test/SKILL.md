---
name: kyro-test
description: "Explicit-only focused checks for the Kyro iOS app. Use only when the user invokes /kyro-test or $kyro-test. Not for release builds or device installs."
user-invocable: true
disable-model-invocation: true
metadata:
  short-description: Explicit-only Kyro test checks
---

# Kyro tests

Apply this only after an explicit `/kyro-test` or `$kyro-test` invocation. Otherwise stop without editing.

`Tests/` holds standalone `@main` programs. There is no XCTest target. Compile the test with the production Swift files it names, then run the binary. Use fixture hosts such as `fixture.invalid` and `example.test`.

```sh
xcrun swiftc -parse-as-library -o /tmp/kyro-artwork-request-key \
  Tests/ArtworkRequestKeyTests.swift \
  CubbieStreamPlayerLab/Domain/ArtworkRequestKey.swift \
  && /tmp/kyro-artwork-request-key
```

Add every file the test references. A SwiftUI test also needs the iOS or macOS SDK that provides SwiftUI. A passing check does not replace `./scripts/build-ipa.sh` or a device pass. Do not start either from this skill unless the user asks.
