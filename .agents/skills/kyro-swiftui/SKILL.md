---
name: kyro-swiftui
description: "Explicit-only SwiftUI edits and UI polish for the Kyro iOS app. Use only when the user invokes /kyro-swiftui or $kyro-swiftui. Not for playback bugs, tests, builds, or artwork-cache work."
user-invocable: true
disable-model-invocation: true
metadata:
  short-description: Explicit-only Kyro SwiftUI edits
---

# Kyro SwiftUI

Apply this only after an explicit `/kyro-swiftui` or `$kyro-swiftui` invocation. Otherwise stop without editing.

iOS 18+ SwiftUI in `CubbieStreamPlayerLab`. One app target. Do not add packages, targets, or a second design system.

## Visuals

Black Orchid lives only in `CubbieStreamPlayerLab/App/KyroTheme.swift`. Use `KyroTheme` colors, `TypeScale`, and `Motion`. `KyroMonogram` already scales with `@ScaledMetric`. Keep the wordmark "KYRO".

Polish means tighter hierarchy, spacing, and states inside that theme. It does not mean a new palette, web fonts, cards-inside-cards, or a marketing layout. System navigation, safe areas, and Dynamic Type stay.

## Edits

Change the view that owns the surface. Leave AetherEngine, Picture in Picture, IPTV, the mini-player contract, and the artwork pipeline untouched while editing a view.

Match the surrounding Swift style. Keep view state in the existing view models. Do not rebuild an IPA from this skill.
