# Tasks: feat-one-shot-13971-rotation-runbook-hmac-phases

Plan: `knowledge-base/project/plans/2026-12-11-docs-cf-token-rotation-runbook-ip-filter-hmac-phases-plan.md`. One file edited: `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`. Docs only; no production act.

## 1. Setup

- 1.1 Re-read the runbook (it may have moved) and the pinned test `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` lines 684-900 (`## Rotation Procedures` pins).
- 1.2 Re-derive the facts the text cites: `hooks.json.tmpl` `deploy-status` (GET, 403 mismatch), `scripts/lib/bearer-curl.sh` signatures, `tunnel.tf` `deploy.` ingress pin, `server.tf` `webhook_secret_generation = "0"`.

## 2. Core edits (runbook only)

- 2.1 Routine step 1: add the client-IP restriction paragraph (both `curl -4` and `curl -6` trace URLs, /64, `tokens/verify` does not enforce the filter, step 2 is the real check).
- 2.2 Refusal table: extend the `token-read-unreadable` row with the `http=401` IP-filter hint.
- 2.3 Step 6: replace the last sentence with the "vendor-attested, not independently probed" evidence list and the "client id counts as rotated" statement (flip condition, recourse).
- 2.4 Step 7: add the closing evidence sentence; keep the `**Post-expiry canary.**` heading.
- 2.5 Rewrite the webhook section: intro, where-each-name-lives table, labels, freeze, Phase 0 retain block, Phase A (stage block, one-line bump PR, delivery check, probe P=A), Phase B (compare block, promote W=1/2/3 block, bump PR, canary-status, one release, rollback sentence), Phase C (delete `_NEXT`, names check, bump PR, probe P=C, delete retained file, lift freeze), probe block, the three limits.

## 3. Verification (local; nothing touches production)

- 3.1 `bash -n` and `shellcheck -s bash` on every added fenced block.
- 3.2 Stub-harness run of the blocks as pasted (scratch dir, not committed): no value in output or argv; retain refuses a second run; W ordering guards; probe C prints 403/200.
- 3.3 `bash apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh`, `bash tests/scripts/test-trio-baseline-census.sh`, `bash apps/web-platform/infra/webhook-dual-secret-render.test.sh` exit 0.
- 3.4 `git diff --name-only origin/main...HEAD` is the runbook plus `knowledge-base/project/{plans,specs}/` only; `webhook_secret_generation = "0"` unchanged.

## 4. Ship

- 4.1 PR body: `Ref #9294`, `Closes #13971`; include the decision rows from `decision-challenges.md`.
- 4.2 CI green (ci-is-the-gate); no post-merge operator step.

- 2.6 Include the deepen-plan hardening in the webhook section: symlink/ownership/exclusive-create guards in the retain block, W=2/W=3 order guards, origin/main library load in the probe, resume-by-observed-state table, probe outcome table, union delivery rule, full freeze text; state that steps 6/7 read `previous_client_secret_expires_at` from the step-3 `--apply` output recorded on #9294.
