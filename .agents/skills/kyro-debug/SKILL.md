---
name: kyro-debug
description: "Use for Kyro debugging, crashes, playback failures, and API failures. Not for ordinary feature work, UI polish, tests, or an IPA build."
user-invocable: true
metadata:
  short-description: Kyro debugging, crashes, playback, and API failures
---

# Kyro debug

Use this skill for debugging, crashes, playback failures, and API failures. For SwiftUI implementation or test/build verification, use the matching Kyro skill instead.

Write the symptom, the last evidence that still holds, and the smallest check that can falsify the current guess. Read the owning type before editing it.

A repeated artwork flash is not, by itself, a reason to change cache or decode code. Device-only behavior stays unverified until a device check. Say which check passed and which surface was not run.

Do not build an IPA unless the user asks. The diagnostic build is `./scripts/build-diagnostic-ipa.sh`; capture notes are in `docs/artwork-device-check.md`. Keep fixtures and logs free of tokens and account data.
