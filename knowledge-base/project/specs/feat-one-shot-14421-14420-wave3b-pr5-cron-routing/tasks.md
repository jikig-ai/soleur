# Tasks: Wave 3B PR 5 (`#14421`, `#14420`) and `cron-repo-binding-recheck` Sentry Routing

Derived from `knowledge-base/project/plans/2026-12-25-feat-wave-3b-pr5-lint-advisories-cron-routing-plan.md` (`lane: cross-domain`, branch `feat-one-shot-14421-14420-wave3b-pr5-cron-routing`, PR `#14704`).

## Phase 1: Workstream A — Remediate 10 Legacy Infra-Lint Findings (`#14421`)

- [ ] 1.1 Remediate `knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md` in place
  - [ ] 1.1.1 Wrap line 269 (Risk #5 abnormal-exit lease recovery note) in a paired dated `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — ... -->` … `<!-- lint-infra-ignore end -->` region without moving the file (path pinned by `scripts/lib/test-affected-paths.sh:3314`)
- [ ] 1.2 Remediate `knowledge-base/project/plans/2026-05-18-feat-soleur-ai-uptime-alerting-plan.md` in place
  - [ ] 1.2.1 Insert a concise dated historical callout under the top heading noting `.github/workflows/apply-sentry-infra.yml` full-root auto-apply and ADR-328 Better Stack migration (zero `ACTOR_RES` + `IMPERATIVE_RES` co-occurrence across adjacent non-blank lines)
  - [ ] 1.2.2 Wrap lines `L58`, `L223`, `L267`, `L310–L312`, and `L317` in 5 tight dated `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — ... -->` … `<!-- lint-infra-ignore end -->` regions without moving the file (path cited by `apps/web-platform/infra/uptime-alerts.tf:10`)
- [ ] 1.3 Remediate `knowledge-base/engineering/architecture/decisions/ADR-036-github-app-webhook-as-second-multi-source-ingress.md` in place
  - [ ] 1.3.1 Wrap line 50 only in a paired dated `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — ... -->` … `<!-- lint-infra-ignore end -->` region without altering historical headings or decision prose
  - [ ] 1.3.2 Append `## Amendment 2026-12-25 — automated webhook-secret rotation & advisory routine retirement (#14421, Ref #14420)` recording `.github/workflows/key-rotate.yml` / `scripts/key-rotate.sh` (ADR-317), `/api/webhooks/github-customer` (ADR-350), and `#14420` retirement (zero lint hits in new prose)
- [ ] 1.4 Remediate `knowledge-base/engineering/architecture/decisions/ADR-038-team-workspace-multi-user-organizations-and-workspace-members.md` in place
  - [ ] 1.4.1 Wrap lines 25 and 126 individually in paired dated `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — ... -->` … `<!-- lint-infra-ignore end -->` regions without altering historical headings or decision prose
- [ ] 1.5 Verify Workstream A
  - [ ] 1.5.1 Confirm `git diff origin/main...HEAD -- scripts/lint-infra-no-human-steps.py` is empty
  - [ ] 1.5.2 Run `python3 scripts/lint-infra-no-human-steps.py && bash scripts/lint-infra-no-human-steps.test.sh` and confirm both exit `0`

## Phase 2: Workstream B — Retire Inactive `security.cve_alert` / Advisory Routines (`#14420`, Ref `#13980`)

- [ ] 2.1 Remove dead Inngest dispatch and event strategy
  - [ ] 2.1.1 Update `apps/web-platform/server/inngest/functions/github-event-strategies.ts`: remove `"security.cve_alert"` from `GitHubActionClass` and `GITHUB_EVENT_STRATEGIES`, remove `"security"` from `OwningDomain`, and update header/field docstrings (`4` → `3`, drop `security`)
  - [ ] 2.1.2 Update `apps/web-platform/server/inngest/functions/github-on-event.ts`: remove `{ event: "security.cve_alert" }` from `triggers`, remove `case "security.cve_alert"` from `deriveSourceRef` and `extractRawPreview`, update comments (`3 active GitHub event classes`), preserve `byok-audit-writer-sweep` and `resolveKeyOwnerThenLease`, and leave zero unused imports/vars
- [ ] 2.2 Remove dead leader prompt and clean spawn comments
  - [ ] 2.2.1 Delete `apps/web-platform/server/inngest/leader-prompts/security.cve_alert.ts`
  - [ ] 2.2.2 Remove `"security.cve_alert"` from `LeaderActionClass` in `apps/web-platform/server/inngest/leader-prompts/constants.ts`
  - [ ] 2.2.3 Remove `securityCveAlert` import and `"security.cve_alert"` map entry in `apps/web-platform/server/inngest/leader-prompts/index.ts` and update comment (`Exactly 5 classes` → `4`)
  - [ ] 2.2.4 Remove stale `cve` / `security.cve_alert` comment references (`~L444-447` and `~L1034`) in `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts`, leaving `!leaderModule` fail-closed guard (`leader_class_disabled`) unchanged
- [ ] 2.3 Fail-close scope-grant write and resolution boundaries (zero `.tsx` edits)
  - [ ] 2.3.1 Update `apps/web-platform/server/scope-grants/action-class-map.ts`: keep all 16 entries in `ACTION_CLASSES`, `ACTION_CLASS_DEFAULTS`, and `ACTION_CLASS_CATEGORY`; export `RETIRED_ACTION_CLASSES: ReadonlySet<ActionClass> = new Set(["security.cve_alert"])` and `isRetiredActionClass(ac: ActionClass): boolean` with TSDoc (zero imports, zero `process.env`)
  - [ ] 2.3.2 Update `apps/web-platform/server/scope-grants/is-granted.ts`: import `isRetiredActionClass` from `./action-class-map` (do NOT re-export it), compose `isDenied(actionClass: ActionClass)` over `ACTION_CLASS_DENYLIST.has(actionClass) || isRetiredActionClass(actionClass)` while keeping `ACTION_CLASS_DENYLIST: ReadonlySet<ActionClass>` and `isDenied(actionClass: ActionClass)` signatures intact, and add concise comment distinguishing temporary emergency denylist vs permanent retirement
  - [ ] 2.3.3 Update `apps/web-platform/app/api/scope-grants/grant/route.ts`: import `isRetiredActionClass` directly from `@/server/scope-grants/action-class-map` and return HTTP `410` `{ error: "action_class_retired" }` immediately after `isKnownActionClass(actionClass)` when `isRetiredActionClass(actionClass)` is true; leave `app/api/scope-grants/revoke/route.ts` and `app/api/dashboard/today/[id]/send/route.ts` untouched
  - [ ] 2.3.4 Update `apps/web-platform/lib/messages/action-class-copy.ts`: update ONLY `ACTION_CLASS_COPY["security.cve_alert"].description` to `"Retired: GitHub advisory and secret-scanning routines are inactive under the least-privilege customer GitHub App."` (≤200 chars, one sentence; keep `title` and `category` unchanged)
- [ ] 2.4 Write and update unit & route regression tests (RED → GREEN)
  - [ ] 2.4.1 Update `apps/web-platform/test/server/inngest/github-event-strategies.test.ts` (3 active classes, `isKnownGitHubActionClass("security.cve_alert") === false`)
  - [ ] 2.4.2 Update `apps/web-platform/test/server/inngest/github-on-event.test.ts` (add regression test asserting `"security.cve_alert"` deadletters at `schema-gate` with `unknown_action_class=security.cve_alert` and zero DB/BYOK/binding calls)
  - [ ] 2.4.3 Update `apps/web-platform/test/server/inngest/leader-prompts/prompt-version-stability.test.ts` (header/comment `5` → `4`, `EXPECTED_CLASSES` 4 entries, drop `security.cve_alert` model assertion)
  - [ ] 2.4.4 Update `apps/web-platform/test/server/inngest/leader-prompts/tool-surface.test.ts` (remove `"security.cve_alert"` from `ALLOWED_TOOLS`)
  - [ ] 2.4.5 Update `apps/web-platform/test/server/inngest/leader-prompts/untrusted-envelope.test.ts` (remove `"security.cve_alert"` from BOTH `THIRD_PARTY_CLASSES` at `L18` AND `it.each` at `L83`)
  - [ ] 2.4.6 Update `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` (add regression test with bound-workspace fixture asserting `actionClass: "security.cve_alert"` returns `{ acknowledged: false, failureReason: "leader_class_disabled" }` with zero Anthropic/GitHub calls)
  - [ ] 2.4.7 Create `apps/web-platform/test/server/scope-grants/grant-retired-class.test.ts` (keep `is-granted` and `action-class-map` unmocked; assert `isDenied("security.cve_alert") === true`, `isGranted(...) === null` with zero Supabase `.from("scope_grants")` calls, `POST /api/scope-grants/grant` → `410 action_class_retired` with zero RPC calls, and `POST /api/scope-grants/revoke` → `200` invoking `revoke_action_class`)
- [ ] 2.5 Update architecture, runbook, and internal legal/compliance records (merge-conditioned; zero `docs/legal/*` edits)
  - [ ] 2.5.1 Amend `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` with `## Amendment 2026-12-25 (Ref #14420 — Retirement of Ops-Only GitHub Advisory & Secret-Scanning Routines)` (CTO ruling, code/WORM boundary, affected users = `0` external Design Partners / dogfood `jikig-ai` only, native Dependabot/Secret Scanning substitute, ≥3 partner re-entry trigger, pending owner close approval)
  - [ ] 2.5.2 Update `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md` (`#### Which Inngest events carry a user reference`, `~L638`) to list the 3 active GitHub action classes, cite `/api/webhooks/github-customer`, and note `security.cve_alert` retired under `#14420`
  - [ ] 2.5.3 Update `knowledge-base/legal/article-30-register.md` with append-only, merge-conditioned (`conditioned on merge; void if unmerged`), symbol-citing `Superseded`/`Amended` markers in `PA-17` `(b)`/`(g)(9)` and `PA-22` `(b)`
  - [ ] 2.5.4 Update `knowledge-base/legal/art-22-assessments/PA-22.md` with a concise append-only, merge-conditioned `Amended / Superseded` addendum covering `Q1`, `Q3`, and `Re-evaluate when` for retired `security.cve_alert`
  - [ ] 2.5.5 Update `knowledge-base/legal/data-processing-agreements/anthropic.md` (`## Activities in scope` `PA-22` bullet only, merge-conditioned; leave frontmatter `zero_retention_amendment: unsigned` and all other sections untouched)
  - [ ] 2.5.6 Update `knowledge-base/legal/compliance-posture.md` (concise 2–3 line merge-conditioned top HTML audit comment + `Article 30 Register (RoPA)` `Last Updated` cell `2026-12-25`; leave `## Vendor DPA Status` rows untouched)

## Phase 3: Workstream C — Route `cron_repo_binding_recheck` into `cron_monitor_failure` (`#14378` PR 2)

- [ ] 3.1 Update `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`
  - [ ] 3.1.1 Remove `cron_repo_binding_recheck` and its comment block (`L67-71`) from `local.cron_monitor_alert_unrouted`
  - [ ] 3.1.2 Insert `sentry_cron_monitor.cron_repo_binding_recheck.id,` in `LC_ALL=C` sorted order inside `sentry_alert.cron_monitor_failure.monitor_ids` between `cron_kb_template_health.id` and `cron_workspace_sync_health.id` (25 → 26 elements)
- [ ] 3.2 Update `apps/web-platform/infra/sentry/alert-reference.json`
  - [ ] 3.2.1 Append `"2970385"` into `cron-monitor-failure.detectorIds` (25 → 26 sorted strings) and normalize with `jq -S`
- [ ] 3.3 Update `apps/web-platform/infra/sentry/cron-monitors.tf`
  - [ ] 3.3.1 Replace the pending two-PR comment (`L1043-1044`) with strictly declared-tense routing prose citing `cron-monitor-alerts.tf`, `Ref #13980`, and `apply-sentry-infra.yml` on merge
- [ ] 3.4 Update `apps/web-platform/infra/sentry/README.md`
  - [ ] 3.4.1 Add one strictly declared-tense sentence under `### Periodic repo-binding re-verification (#14378)` (`L498-503`) without modifying monitor (`32`) or alert (`75`) counts

## Phase 4: Verification, Follow-Up Issues & Ship Hygiene

- [ ] 4.1 Run local verification gates and affected suites
  - [ ] 4.1.1 Run targeted Vitest suites in `apps/web-platform/`: `github-event-strategies.test.ts`, `github-on-event.test.ts`, `prompt-version-stability.test.ts`, `tool-surface.test.ts`, `untrusted-envelope.test.ts`, `agent-on-spawn-requested-leader-loop.test.ts`, `grant-retired-class.test.ts`, `action-class-copy.test.ts`, `action-class-exhaustive.test.ts`, `action-class-typed-literals.test.ts`, `byok-lease-mode-wiring.test.ts`, `github-app-manifest-parity.test.ts`, `send-route.test.ts`, `send-route.replay.test.ts`, `send-route.spawn.test.ts`, `sentry-cron-monitor-routing-parity.test.ts`, `sentry-repo-indeterminate-alert-op-contract.test.ts`, `eslint-config.test.ts`
  - [ ] 4.1.2 Run Next.js typecheck in `apps/web-platform/`: `npx next typegen && ./node_modules/.bin/tsc --noEmit`
  - [ ] 4.1.3 Run Terraform static validation in `apps/web-platform/infra/sentry/`: `terraform fmt -check && terraform init -backend=false -input=false && terraform validate`
  - [ ] 4.1.4 Run repo lint & parity scripts: `python3 scripts/lint-infra-no-human-steps.py`, `bash scripts/lint-infra-no-human-steps.test.sh`, `bash apps/web-platform/scripts/sentry-monitors-audit.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/check-pa-22.sh`, `python3 scripts/lint-subprocessors-parity.py`, `python3 scripts/lint-encryption-posture.py`, `bash plugins/soleur/skills/constraint-scaffold/test/boundary.test.sh`, and `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`
  - [ ] 4.1.5 Re-run `soleur:gdpr-gate` at work Phase 2 exit over the final diff
  - [ ] 4.1.6 Verify zero prohibited diffs against merge-base (`origin/main...HEAD`): `scripts/lint-infra-no-human-steps.py`, `apps/web-platform/infra/github-app-customer-manifest.json`, `apps/web-platform/infra/github-app-manifest.json`, `*.tsx`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/`, `knowledge-base/legal/article-30-2-register.md`, `knowledge-base/legal/customer-dpa-register.md`, `apps/web-platform/server/github/gate-a-binding-records.json`, and `apps/web-platform/infra/sentry/alert-reference.json` discoverability check (`grep -F -c '"2970385"' apps/web-platform/infra/sentry/alert-reference.json` → `1`)
- [ ] 4.2 File the two deferred follow-up GitHub issues (Milestone `Phase 4: Validate + Scale`, citing `Ref #13980`, `Ref #14420`)
  - [ ] 4.2.1 Follow-up 1 (pre-Partner-#1 gate): hide/remove retired `security.cve_alert` from BOTH `Settings -> Scope Grants` AND `RuntimeExplainerBanner` before Partner `#1` logs in (noting `ScopeGrantRow` `"Failed to save (410)"` + pre-existing `text-soleur-text-danger` dead token; labels: `domain/product`, `domain/engineering`, `priority/p2-medium`, `type/chore`, `deferred-scope-out`)
  - [ ] 4.2.2 Follow-up 2 (internal ops hygiene, NOT a Partner `#1` blocker): remove unused `repository_advisories: read`, `secret_scanning_alerts: read`, `repository_advisory`, and `secret_scanning_alert` from live `soleur-ai` and `apps/web-platform/infra/github-app-manifest.json` in lockstep (labels: `domain/engineering`, `priority/p3-low`, `type/chore`, `deferred-scope-out`)
- [ ] 4.3 Ship-time archival, label sequencing, and CI checks
  - [ ] 4.3.1 Do NOT run `archive-kb.sh` blindly; explicitly `git mv` ONLY PR `#14704`'s own plan (`knowledge-base/project/plans/2026-12-25-feat-wave-3b-pr5-lint-advisories-cron-routing-plan.md`) and spec dir (`knowledge-base/project/specs/feat-one-shot-14421-14420-wave3b-pr5-cron-routing`) into `archive/` with timestamp prefixes
  - [ ] 4.3.2 Run `git grep -E '\]\(\.\.?/'` on the archived plan/spec files and bump any escaping relative markdown link by one `../`
  - [ ] 4.3.3 Verify the exact set of non-archive `AMT` rows under `knowledge-base/project/{specs,plans,brainstorms}` equals ONLY the two `knowledge-base/project/plans/2026-05-*.md` files, and verify `git diff --diff-filter=D origin/main...HEAD -- 'knowledge-base/project/plans/2026-05-*.md'` is empty
  - [ ] 4.3.4 Verify `alert-reference.json` against latest `origin/main` before ready, apply `gh pr edit 14704 --add-label kb-archive-exempt` BEFORE `gh pr ready 14704`, confirm zero `[ack-destroy]` token in commits, and use `Closes #14421`, `Ref #14420`, `Ref #13980` plus a 1-line owner confirmation prompt on `#14420` in the PR body
  - [ ] 4.3.5 Confirm CI's required `test` check, `guards-ruleset`, and `sentry-destroy-required` (`scripts/sentry-alert-reference-gate.sh`) all pass on the pushed PR head; pass `SOLEUR_SKIP_KB_ARCHIVE_GATE=1` locally on `gh pr merge`
  - [ ] 4.3.6 Post-merge verification: confirm BOTH `.github/workflows/apply-sentry-infra.yml` (1 in-place update on `sentry_alert.cron_monitor_failure` + 1 expected pre-apply Class A notice) AND `.github/workflows/apply-web-platform-infra.yml` (0-change no-op), confirm `.github/workflows/web-platform-release.yml` rollout, and run the read-only Sentry live workflow check (`has_recheck: true`, `count: 26`)
