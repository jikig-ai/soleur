# Decision Challenges — feat-cloud-harness-sandbox-eligibility (OpenCode adapter scope)

Plan: `knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md`

Technical rulings DC-2…DC-8 were ruled by `soleur:engineering:cto` on 2026-12-14 (one batched spawn, pipeline session); each confirmed the planner's safe/fail-closed assumed default. Operator rows are limited to scope/money/legal-risk/authorization categories.

| Item | Class | Ruling |
|---|---|---|
| DC-1: Spec Non-Goal supersession scope — OpenCode adapter only, or any harness adapter? | operator (scope) | Operator-directed in the brief: "this new scope deliberately supersedes that for OpenCode only, as the operator-selected first adapter". Recorded; Phase 0 amends `spec.md` accordingly. |
| DC-2: ADR-030 addendum (adopt drafted text) vs superseding ADR | technical | Ruled by CTO agent, 2026-12-14: adopt the drafted ADR-030 addendum for Model-1 per-tenant Soleur-owned keys via credential-injecting proxy when the first Model-1 route approaches enablement - drafting must not block synthetic-only adapter code. |
| DC-3: Customer-data enablement boundary — #9773 Stage 1 required, or measured equivalent acceptable? | technical | Ruled by CTO agent, 2026-12-14: no real tenant credential until #9773 Stage 1 lands or a CTO-recorded measured equivalent (per-tenant HOME/XDG, process boundary, sibling deny-read, gauntlet pass with positive controls) is evidenced - shared-HOME interim remains synthetic-only. |
| DC-4: Integration surface — `opencode run --format json` vs `opencode acp` vs resident `serve` | technical | Ruled by CTO agent, 2026-12-14: v1 uses `opencode run --standalone --format json -m provider/model#variant` - defer ACP and resident serve unless Phase 1/2 measurement proves run JSON events insufficient. |
| DC-5: Credential delivery per provider — proxy-stamped header vs process env + sandbox deny census | technical | Ruled by CTO agent, 2026-12-14: proxy-first via broker/proxy-stamped headers - process-env plus sandbox deny census permitted per provider only where gauntlet measurement proves that shape safe for that provider. |
| DC-6: Subscription-billed provider denial set — which provider ids? | technical | Ruled by CTO agent, 2026-12-14: enforce by empirically derived allowlist-by-route (denial set from Phase 1 clean-HOME probe, pinned by enumeration tests) - never a guessed provider-id blocklist. |
| DC-7: Custom-provider config for gauntlet stand-in (tenant config file vs recording proxy) | technical | Ruled by CTO agent, 2026-12-14: Phase 1 probes tenant opencode.json custom-provider config, falling back to a recording proxy if not verifiable - synthetic/decoy credentials only either way. |
| DC-8: PR split seam (Phase 0+1 / Phase 2+3 / enablement flips) | technical | Ruled by CTO agent, 2026-12-14: split PRs at the synthetic-only qualification boundary - lead may fold only if the gauntlet outcome is already known before Phase 2 coding begins. |
| DC-9: Spend/cap values per tenant for Model-1 routes | operator (money) | Founder hard caps are operator-set per tenant (existing Epic mechanism); this plan wires the pre-call check and invents no numbers. |
| DC-10: Sending vendor-confirmation letters / acting on replies | operator (legal-risk) | Letters already sent 2026-12-14 (register); replies are recorded in `vendor-confirmations/` by the operator/counsel channel. Plan code treats cell state as data and claims no eligibility. |
