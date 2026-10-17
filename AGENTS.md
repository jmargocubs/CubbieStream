# T3 cost-aware orchestration policy

- Optimize for the lowest total cost of producing correct, maintainable, production-quality code — not simply the lowest per-token price.
- The primary agent owns planning, architecture, integration, and final verification.
- Discover the live provider/model catalog with T3's `orchestrator_capabilities` before delegation. Do not use a hardcoded model allowlist; any currently selectable model may be considered when its provider supports child tasks.
- Select from the live catalog considering task complexity, model strengths, price, and recent agent performance. Free models remain preferred for bounded tasks when their demonstrated reliability is sufficient. Prefer free or inexpensive models for inspections, searches, diagnostics, and concise reports.
- Allow inexpensive paid subagents when they offer a meaningful advantage in Swift/SwiftUI implementation quality, reliability, completion speed, or reduced rework. Do not repeatedly retry an underperforming free model when a reliable inexpensive paid alternative is available.
- Reserve stronger reasoning models for architecture, difficult concurrency, playback, integration, and final review. Avoid expensive model escalation without a clear benefit. Require user approval before an unverified expensive or uncertain high-cost escalation.
- Verify unfamiliar provider/model combinations with one bounded, read-only test before assigning substantial work. Never invent pricing, quota, or availability. If a model is unavailable, quota-exhausted, or fails, diagnose the failure and choose one appropriate verified alternative without an unbounded retry chain.
- Keep complex SwiftUI architecture, playback behavior, AetherEngine lifecycle, concurrency, integration, and final decisions with the parent unless explicitly approved otherwise.
- Delegate only substantial, well-defined, self-contained tasks. Pass the explicit project workspace path. Children must not recursively delegate, perform unbounded filesystem searches, or make overlapping edits. Keep child reports concise and verify findings before integration. Avoid unnecessary repeated audits.
- Allow at most two concurrent children by default; do not impose a fixed total child-model allowlist. Avoid delegation when coordination costs exceed the benefit.
- Report model choices and significant usage or cost tradeoffs concisely. Never modify production services without explicit authorization.

# Autonomous mission execution

- For an approved mission, proceed automatically with the agent's recommended plan, task breakdown, model selection, delegation, implementation, coding, testing, local builds, and IPA generation. Do not present approval questions for these routine steps, and never ask for approval merely to follow your own recommended option.
- Allowed: bounded retries; choosing suitable alternative child models automatically, including inexpensive paid models when a free model underperforms or a paid option clearly reduces total cost of correct delivery. Not allowed: expensive or uncertain high-cost escalation without clear benefit and, when unverified, without user approval.
- After successful verification, automatically create focused Git commits and push normally (fast-forward) to the existing private CubbieStream repository on origin/main.
- Ask the user only for: genuinely ambiguous product decisions, unexpected significant paid usage, destructive changes, production infrastructure changes, authentication requiring user interaction, or actions outside the mission's scope.
- Never bypass T3's actual permission or security controls; if the platform requires approval, request it normally.
- Preserve all existing playback, IPTV, and production safety instructions, the two-concurrent-children limit, no recursive delegation, explicit workspace paths, no overlapping edits, and parent-owned final integration and verification.
