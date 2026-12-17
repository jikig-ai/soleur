# Decision Challenges — `feat-one-shot-14038-workerd-fetch-redirect-error`

Branch: `feat-one-shot-14038-workerd-fetch-redirect-error`
Tracking issues: `Ref #14038`, `Ref #14053` (both remain **OPEN**; zero auto-close keywords)
Date: `2026-12-17`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 workerd outbound `fetch({ redirect: "error" })` TypeError fix (`compatibility_flags = ["fetch_redirect_error"]` keeping `compatibility_date = "2026-11-01"` vs bumping `compatibility_date >= "2026-12-22"` vs weakening Worker fetch redirect mode) | technical | Ruled by CTO agent, 2026-12-17: Adopt Option A — add `compatibility_flags = ["fetch_redirect_error"]` to `cloudflare_workers_script.factory_orchestrator` in `apps/factory-orchestrator/infra/worker.tf` while keeping `compatibility_date = "2026-11-01"` - fixes DR-5 (`erase_status_503`) and DR-7 (`erased_cb_500`) immediately on 2026-12-17 without future-date API rejection (2026-12-22 is in the future), avoids bundling unrelated `workerd` runtime changes, and preserves SSRF and credential-forwarding protection across all five outbound `fetch(..., { redirect: "error" })` call sites. |
| T2 whether `cloudflare_workers_script.factory_dispatch_sink` (`apps/factory-orchestrator/infra/dispatch-sink.tf`) needs `compatibility_flags` | technical | Ruled by CTO agent, 2026-12-17: Adopt Option A — leave `dispatch-sink.tf` untouched with no `compatibility_flags`, preserve the closed 9-attribute `SINK_SCRIPT_ATTRS` allowlist in `apps/factory-orchestrator/infra/main.test.sh`, and pin that omission with a negative mutation test - `worker/src/dispatch-sink.ts` makes zero outbound `fetch()` calls and is a disposable Gate 2 fixture retired at Gate 3. |
| T3 closed-set HCL AST guard, negative mutation suite, `.tftest.hcl` assertion shape, and `README.md` Doppler apply provenance | technical | Ruled by CTO agent, 2026-12-17: Adopt Option A — add `ORCH_SCRIPT_ATTRS` (closed 11-attribute allowlist on `factory_orchestrator`, symmetric with `SINK_SCRIPT_ATTRS`) and exact literal list equality `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` in `apps/factory-orchestrator/infra/main.test.sh` with negative mutations `M77`..`M84`; pin `compatibility_flags == toset(["fetch_redirect_error"])` and `compatibility_date == "2026-11-01"` inside `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`; document Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) plus read-only `soleur/dev` apply provenance in `apps/factory-orchestrator/README.md` by name only while keeping `ADR-166` offline honesty boundary intact - prevents silent addition of broad or contradictory runtime flags (`nodejs_compat`, `no_fetch_redirect_error`) and verifies both HCL literal hygiene and Cloudflare v5.30 `set(string)` schema typing. |
| T4 future live staging Terraform reconciliation and live Gate 3 DR drill re-run after this offline PR merges | operator (production-mutating) | Authorize executing the staging Terraform reconciliation (sourcing Tier-B credentials from `soleur-infra-privileged/prd` and dev Supabase credentials from `soleur/dev`) and re-running `live-staging-dr-drill.ts --live` after this offline PR merges (split from T1; zero live cloud, Doppler, or Terraform mutations run in this PR). |

## CPO Plan-Time Brand-Survival Sign-Off (2026-12-17)

- **Verdict:** `APPROVED WITH CONDITIONS` (conditions C1–C4 folded into the plan before `soleur:work`).
- **Brand-survival threshold:** `single-user incident` (`requires_cpo_signoff: true`; review-time `soleur:engineering:review:user-impact-reviewer` required).
- **Product/UX Gate tier:** `NONE` (pure offline staging Terraform HCL, tests, and `README.md`; zero UI-surface files modified).
- **Folded conditions:**
  - **C1:** Enumerate concrete user roles, R2/Supabase/production artifacts, failure vectors, mitigations, and the `dispatch-sink.tf` scope-out justification in `## User-Brand Impact`.
  - **C2:** Preserve the `ADR-166` honesty boundary in the plan and `apps/factory-orchestrator/README.md`: merging this offline PR fixes IaC only and does not remediate live staging DR-5/DR-7 until a separately authorized apply and live drill run; `PA-42` remains `NOT LIVE` for customer data; `docs/legal/*` remains untouched.
  - **C3:** Document `soleur-infra-privileged/prd` and `soleur/dev` apply provenance using config/variable names only (never secret values), with an explicit warning never to source from `soleur/prd` and preserving per-command `hr-menu-option-ack-not-prod-write-auth` authorization.
  - **C4:** Pin `brand_survival_threshold: single-user incident` + `requires_cpo_signoff: true` in plan frontmatter, run `soleur:gdpr-gate` at plan §2.7 and work Phase 2 exit, and keep `#14038` and `#14053` **OPEN** (`Ref #14038`, `Ref #14053` only; zero auto-close keywords).
