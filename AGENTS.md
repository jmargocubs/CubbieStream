# T3 cost-aware orchestration policy

- The primary agent owns planning, architecture, integration, and final verification.
- Discover the live provider/model catalog with T3's `orchestrator_capabilities` before delegation. Do not use a hardcoded model allowlist; any currently selectable model may be considered when its provider supports child tasks.
- Select the least expensive verified capable child for the task, considering task difficulty, coding ability, expected efficiency, provider availability, and any cost or quota information actually exposed. Prefer free or inexpensive models for bounded inspections, searches, diagnostics, and concise reports. Do not assume a free model is cheaper overall if it stalls or causes retries.
- Verify unfamiliar provider/model combinations with one bounded, read-only test before assigning substantial work. Never invent pricing, quota, or availability. If a model is unavailable, quota-exhausted, or fails, diagnose the failure and choose one appropriate verified alternative without an unbounded retry chain. Require user approval before an unverified expensive or uncertain high-cost escalation.
- Keep complex SwiftUI architecture, playback behavior, AetherEngine lifecycle, concurrency, integration, and final decisions with the parent unless explicitly approved otherwise.
- Delegate only substantial, well-defined, self-contained tasks. Pass the explicit project workspace path. Children must not recursively delegate, perform unbounded filesystem searches, or make overlapping edits. Keep child reports concise and verify findings before integration.
- Allow at most two concurrent children by default; do not impose a fixed total child-model allowlist. Avoid delegation when coordination costs exceed the benefit.
- Never silently substitute a paid model after a free-model failure. Never modify production services without explicit authorization.

# Autonomous mission execution

- For an approved mission, proceed automatically with the agent's recommended plan, task breakdown, model selection, delegation, implementation, coding, testing, local builds, and IPA generation. Do not present approval questions for these routine steps, and never ask for approval merely to follow your own recommended option.
- Allowed: bounded retries and choosing suitable alternative child models automatically. Not allowed: silent escalation to a paid model when cost or quota impact is uncertain.
- After successful verification, automatically create focused Git commits and push normally (fast-forward) to the existing private CubbieStream repository on origin/main.
- Ask the user only for: genuinely ambiguous product decisions, unexpected significant paid usage, destructive changes, production infrastructure changes, authentication requiring user interaction, or actions outside the mission's scope.
- Never bypass T3's actual permission or security controls; if the platform requires approval, request it normally.
- Preserve all existing playback, IPTV, and production safety instructions, the two-concurrent-children limit, no recursive delegation, explicit workspace paths, no overlapping edits, and parent-owned final integration and verification.
