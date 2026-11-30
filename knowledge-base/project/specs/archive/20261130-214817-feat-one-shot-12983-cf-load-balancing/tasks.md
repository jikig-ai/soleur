# Tasks: re-enable Cloudflare Load Balancing (#12983)

lane: cross-domain
plan: knowledge-base/project/plans/2026-11-29-infra-re-enable-cloudflare-load-balancing-plan.md

**HOLD:** PR #13169 stays a draft with no auto-merge. No dispatch, secret, Doppler, Cloudflare or weight change. `Ref #12983` only.

## 1. Switch and drained default (tests first)

- [x] 1.1 tftest: replace `reject_load_balancing_enabled` with `lb_planned_with_web2_drained_by_default`; do not name the weight variable
- [x] 1.2 `lb-weight-gate.test.sh`: pin default 0, re-key V2 m1 to m3 as specified, F7/F8/F8m2 text
- [x] 1.3 `web-hosts-generic.test.sh`: default rows `{1,0}`, `{1,0,0}`; explicit `=1` rows `{1,1}`, `{1,1,0}`
- [x] 1.4 `variables.tf`: flag default true, no validation; weight default 0; comments (not the `cf_api_token` or Sentry DSN descriptions)
- [x] 1.5 `cloudflare-lb.tf`: comments only

## 2. Graders (tests first)

- [x] 2.1 Fixtures to `[0]`, parity rows, bare-address census, message-asserting refusal rows, raised floor
- [x] 2.2 GA literals to `[0]`; serve prefilter stays bare
- [x] 2.3 `cf_lb_gate_ga`: shared after-state helper, create / no-op / update-beside-LB-create, exact-2, content pins
- [x] 2.4 `cf_lb_gate_arm_allowed`; `cf_lb_gate_lb_enabled` text

## 3. Workflow wiring

- [x] 3.1 `lb_wiring_violations` key allowlists, third step literal, mutation rows
- [x] 3.2 Third gate step; comments

## 4. Soak probe

- [x] 4.1 `ga-lb-pool-soak-6027.test.sh` (copied tree, `curl` and `date` shims), registered in `scripts/test-all.sh`
- [x] 4.2 Account pin, anchor floor (no-leading-zero regex), pool `created_on` check; header text
- [x] 4.3 Sweeper comment

## 5. Records

- [x] 5.1 ADR-329, ADR-068, ADR-321, ADR-143, ADR-100 amendments
- [x] 5.2 Runbooks and post-mortem row per plan Phase 5.2, with the fresh-create section
- [x] 5.3 `model.c4`, regenerate `model.likec4.json`, C4 tests
- [x] 5.4 `expenses.md` rows, `verify_by` marker, `last_updated`; cost-model threshold computed

## 6. Verify

- [x] 6.1 Every Guard mutation row applied and seen red; suites green
- [x] 6.2 `mise x terraform@1.10.5 -- terraform test`
- [x] 6.3 AC 1 to 12; R7 read-only checks recorded on the PR; PR stays draft with the HOLD line
