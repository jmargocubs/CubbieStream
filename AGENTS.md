# Kyro model routing, delegation, and skill activation

## Model routing

- Optimize for minimum total premium-model usage while maintaining correctness. For every nontrivial task, first consider whether bounded work can be delegated to `opencode/opencode/deepseek-v4.1-flash-free` before spending premium-model tokens.
- Keep architecture, security-sensitive decisions, complex integration, and final review on the premium parent.
- The default main engineer is `codex/gpt-6-luna` for ordinary engineering, tests, and debugging. The parent owns planning, architecture decisions, integration, and final verification.
- Use `claudeAgent/claude-sonnet-5-5` for normal SwiftUI implementation and UI polish. Use `claudeAgent/claude-opus-5-5` for the hardest coding tasks, complex SwiftUI architecture, major refactors, and difficult bugs.
- Route sensitive authentication, Keychain, concurrency, and server architecture work to `codex/gpt-6-sol`.
- Reserve `codex/gpt-6-astra` for exceptional escalation when Luna, Sol, Sonnet, and Opus have demonstrably failed or an unusually high-stakes reasoning task requires it. Do not escalate speculatively.
- For bounded independent child tasks, prefer `opencode/opencode/deepseek-v4.1-flash-free`; use `opencode/opencode/glm-5.3-flash-free` as the backup. `antigravity/gemini-3.8-flash-low` and `opencode/opencode/gemini-3.5-flash-lite` are additional alternatives when their capabilities fit. These are exact provider-instance/model pairs from the live T3 catalog; recheck availability before use. Prefer DeepSeek for repository inventories, API contract checks, test-gap analysis, documentation, and simple isolated fixes; it is a default for such work, not an exclusive choice for low-cost delegation.
- Prefer the cheapest model with demonstrated ability for the task. Correctness and reduced rework take priority over the lowest per-call price. Consider capable free models first, then other inexpensive models available through OpenCode Go, including paid ones, when they offer a better balance of capability, reliability, and usage. Choose by expected total cost, task difficulty, available usage, and likelihood of successful completion. Use stronger models such as Claude Sonnet, Claude Opus, Codex Luna, or Codex Sol when complexity or risk justifies it, and avoid repeatedly retrying difficult work with weak models when that would cost more overall. Do not assume a model's price, free status, quota, or billing source from its name or from another product's direct-use price list; check available model routing and usage information when possible. Mark unverified T3 billing UNKNOWN.
- Before delegation, call T3 `orchestrator_capabilities`. Use only currently listed providers and models whose provider supports child tasks. Catalog availability does not prove successful execution, quota, quality, or cost.

## Delegation and escalation

- Do not delegate trivial work, tightly coupled steps, or work where coordination costs exceed the benefit. Use shell searches, compiler output, logs, and targeted tests before model investigation.
- Limit parallel children to two. Give each child an explicit workspace path, named files or bounded question, and concise deliverable. Prohibit recursive delegation, unbounded searches, and overlapping edits. Children must return evidence and must not own final integration.
- Do not make an expensive model repeat a child's investigation. Verify the decisive evidence once in the parent, then integrate and run only the relevant checks.
- On a transient child failure, retry once. If the model is unavailable, quota-limited, or demonstrably insufficient, choose one suitable backup. Escalate further only when evidence shows the cheaper model failed; stop after one escalation and report remaining uncertainty. Never run an unbounded retry chain.
- Keep complex playback behavior, AetherEngine lifecycle, concurrency, authentication decisions, shared architecture, integration, and final review under parent ownership. Delegate only isolated analysis unless the user explicitly approves more.
- Separate latency gains from token or credit savings: parallel children may finish sooner while using more total inference. Do not spawn children just to meet a routing rule.

## Risk-based code review

- Optimize for minimum total model usage without compromising correctness. Every coding agent must inspect its final diff, run relevant available checks, and verify the exact files being committed.
- Low risk: documentation, isolated tests, and straightforward UI changes may be committed and pushed by the implementing agent after successful verification.
- Medium risk: playback UI, gestures, media controls, and provider-specific changes should receive a bounded independent review when the change is nontrivial or automated verification is incomplete. Prefer the cheapest capable reviewer.
- High risk: authentication, credentials, Keychain migration, playback-session concurrency, persistent data migrations, security boundaries, and major architectural changes require independent review by a sufficiently capable model before committing or pushing.
- The reviewer must inspect only the relevant diff and surrounding contracts, identify actionable defects, and avoid repeating the implementation investigation.
- Reviewers may recommend changes but must not modify code unless explicitly assigned.
- If a required review cannot be completed, stop before committing or pushing and report the blocker.
- Do not require a premium-model review solely because the implementing agent is a free or inexpensive model. Review based on change risk, not model identity.

## Automatic skill routing

- For a SwiftUI, layout, view-state, or animation task, select and load only `.agents/skills/kyro-swiftui/SKILL.md` before acting.
- For debugging, crashes, playback, or API failures, select and load only `.agents/skills/kyro-debug/SKILL.md` before acting.
- For tests, builds, or regression verification, select and load only `.agents/skills/kyro-test/SKILL.md` before acting.
- For mixed tasks, load the one skill matching the primary requested work. Load another only when the task contains a distinct required workstream covered by it. Do not load all Kyro skills by default.
- These routing rules are the reliable fallback if native implicit skill selection does not occur. Skill frontmatter and `agents/openai.yaml` must remain consistent and enable model invocation for automatic selection. Do not claim a skill was loaded unless its `SKILL.md` instructions were actually read.

## Resource and safety limits

- This project is developed on an Apple M2 MacBook Air with 8 GB RAM. Run one Xcode build or simulator-heavy job at a time; prefer captured build output for child analysis and avoid parallel local builds or multiple simulators.
- Report model choices and material usage tradeoffs concisely. Never invent pricing, quota, or availability. Never modify production services without explicit authorization.

# Autonomous mission execution

- For an approved mission, proceed automatically with the agent's recommended plan, task breakdown, model selection, implementation, and relevant testing. Delegate only under the routing and scope rules above. Build locally or generate an IPA only when the task requires it. Do not present approval questions for routine in-scope steps.
- Allowed: bounded retries; choosing suitable alternative child models automatically, including inexpensive paid models when a free model underperforms or a paid option clearly reduces total cost of correct delivery. Not allowed: expensive or uncertain high-cost escalation without clear benefit and, when unverified, without user approval.
- After successful verification, automatically create focused Git commits and push normally (fast-forward) to the existing private CubbieStream repository on origin/main.
- Ask the user only for: genuinely ambiguous product decisions, unexpected significant paid usage, destructive changes, production infrastructure changes, authentication requiring user interaction, or actions outside the mission's scope.
- Never bypass T3's actual permission or security controls; if the platform requires approval, request it normally.
- Preserve all existing playback, IPTV, and production safety instructions, the two-concurrent-children limit, no recursive delegation, explicit workspace paths, no overlapping edits, and parent-owned final integration and verification.
- Stop-command gate: When the user instructs you to stop tests, builds, or retries, launch no further such command. Preserve current work and report status using existing results only; a new build or test requires fresh explicit authorization.

# iPhone IPA Build & Delivery Policy

1. Default delivery: Whenever an agent builds a Kyro IPA, the expected deliverable is the actual `.ipa` file attached natively to the current T3 chat conversation, accessible from T3 on the user's iPhone for installation through Feather.
2. Never substitute a filesystem link: A Markdown link to `/Users/.../Downloads/CubbieStream.ipa`, a `file://` URL, or a plain local path is NOT a valid iPhone delivery method.
3. Reuse the established workflow: Before building, inspect the existing project's documented artifact-delivery workflow and available T3 attachment capabilities. Reuse the known working method rather than inventing another delivery system.
4. No unnecessary rebuilds: If an IPA has already been successfully built and validated, reuse that exact artifact when fixing attachment or delivery problems. Do not rebuild solely to attach it.
5. Validate before delivery: Verify the Release configuration, physical iPhoneOS arm64 target, correct app identity, IPA archive integrity, bundled frameworks, and unsigned status for Feather.
6. Safe replacement: Replace `/Users/paolazanetti/Downloads/CubbieStream.ipa` only after the new IPA passes validation. Never overwrite a valid previous IPA with a failed build.
7. Honest attachment reporting: Explicitly report whether a native chat attachment was actually created and accessible. Never claim successful delivery merely because an IPA exists on the Mac.
8. Attachment failure: If native attachment is unavailable, investigate the supported T3 delivery mechanism with bounded, read-only checks. Report the precise blocker and shortest supported next step. Do not invent attachment APIs, alter T3 internals, or create unapproved hosting services.
9. Preserve development state: IPA delivery tasks must not create Git worktrees, discard uncommitted changes, commit, push, or modify production Silo/VPS services without explicit approval.
10. Efficiency: Prefer the cheapest capable model, reuse existing validated artifacts, avoid redundant builds, and stop once delivery is verified or a genuine blocker is established.
11. Completion gate: A Release IPA task is not complete until the native T3 attachment workflow succeeds and the uploaded file's size and SHA-256 match the built IPA. A local Downloads path is never completed delivery; if attachment fails, report the blocker explicitly instead of claiming completion.

## Known working T3 attachment workflow

- `t3_attachment_prepare_upload` (`type: "file"`, name, MIME type, exact `sizeBytes`) returns an `attachmentId` and a `relativeUrl`.
- POST the exact bytes to that `relativeUrl` on the local T3 HTTP origin (`http://127.0.0.1:3773`; confirm the listening port if it changed). A `204` confirms the upload.
- `t3_thread_send_attachments` with the returned `attachmentId` plus matching name/MIME/size creates the native chat attachment. Verify the stored copy's size and SHA-256 against the built IPA.
- The upload URL is single-use and expires; prepare a fresh upload per delivery attempt.

## Required final build report

Every IPA build must report:

- Build configuration and result
- IPA location and file size
- Validation result
- Native T3 attachment: Delivered / Not available / Failed
- Any remaining installation or device-testing limitations
