---
name: kyro-debug
description: "Explicit-only debugging for the Kyro iOS app. Use only when the user invokes /kyro-debug or $kyro-debug. Not for feature work, UI polish, or an IPA build."
user-invocable: true
disable-model-invocation: true
metadata:
  short-description: Explicit-only Kyro debugging
---

# Kyro debug

Apply this only after an explicit `/kyro-debug` or `$kyro-debug` invocation. Otherwise stop without editing.

Write the symptom, the last evidence that still holds, and the smallest check that can falsify the current guess. Read the owning type before editing it.

A repeated artwork flash is not, by itself, a reason to change cache or decode code. Device-only behavior stays unverified until a device check. Say which check passed and which surface was not run.

Do not build an IPA unless the user asks. The diagnostic build is `./scripts/build-diagnostic-ipa.sh`; capture notes are in `docs/artwork-device-check.md`. Keep fixtures and logs free of tokens and account data.
