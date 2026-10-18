---
name: kyro-swiftui
description: "Use for Kyro SwiftUI screens, layouts, view-state changes, animations, and UI polish. Do not use for playback debugging, tests, builds, or artwork-cache work."
user-invocable: true
metadata:
  short-description: Kyro SwiftUI screens and UI polish
---

# Kyro SwiftUI

Use this skill for SwiftUI screens, layouts, view-state changes, animations, and UI polish. For playback/debugging, tests, or build verification, use the matching Kyro skill instead.

iOS 18+ SwiftUI in `CubbieStreamPlayerLab`. One app target. Do not add packages, targets, or a second design system.

## Visuals

Black Orchid lives only in `CubbieStreamPlayerLab/App/KyroTheme.swift`. Use `KyroTheme` colors, `TypeScale`, and `Motion`. `KyroMonogram` already scales with `@ScaledMetric`. Keep the wordmark "KYRO".

Polish means tighter hierarchy, spacing, and states inside that theme. It does not mean a new palette, web fonts, cards-inside-cards, or a marketing layout. System navigation, safe areas, and Dynamic Type stay.

## Edits

Change the view that owns the surface. Leave AetherEngine, Picture in Picture, IPTV, the mini-player contract, and the artwork pipeline untouched while editing a view.

Match the surrounding Swift style. Keep view state in the existing view models. Do not rebuild an IPA from this skill.
