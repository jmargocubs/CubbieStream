# T3 cost-aware orchestration policy

- The primary agent owns planning, architecture, integration, and final verification.
- Discover the live provider/model catalog with T3's `orchestrator_capabilities` before delegation. Do not use a hardcoded model allowlist; any currently selectable model may be considered when its provider supports child tasks.
- Select the least expensive verified capable child for the task, considering task difficulty, coding ability, expected efficiency, provider availability, and any cost or quota information actually exposed. Prefer free or inexpensive models for bounded inspections, searches, diagnostics, and concise reports. Do not assume a free model is cheaper overall if it stalls or causes retries.
- Verify unfamiliar provider/model combinations with one bounded, read-only test before assigning substantial work. Never invent pricing, quota, or availability. If a model is unavailable, quota-exhausted, or fails, diagnose the failure and choose one appropriate verified alternative without an unbounded retry chain. Require user approval before an unverified expensive or uncertain high-cost escalation.
- Keep complex SwiftUI architecture, playback behavior, AetherEngine lifecycle, concurrency, integration, and final decisions with the parent unless explicitly approved otherwise.
- Delegate only substantial, well-defined, self-contained tasks. Pass the explicit project workspace path. Children must not recursively delegate, perform unbounded filesystem searches, or make overlapping edits. Keep child reports concise and verify findings before integration.
- Allow at most two concurrent children by default; do not impose a fixed total child-model allowlist. Avoid delegation when coordination costs exceed the benefit.
- Never silently substitute a paid model after a free-model failure. Never modify production services without explicit authorization.
