# Tasks: feat-one-shot-14503-token-rotation-rehearsal

- [x] T1: Update `apps/factory-orchestrator/infra/runner-access.tf` with `client_secret_version = 2` and `previous_client_secret_expires_at = "2027-01-01T00:00:00Z"`
- [x] T2: Update `apps/factory-orchestrator/infra/tests/runner-stages.tftest.hcl` baseline with `hcloud_token_factory = null` and `cf_api_token_dns_edit = null`; verify under exported `TF_VAR_*`
- [x] T3: Apply queued #14503 wording fixes in `adr-344-factory-runner-tunnel-cutover.md`, `cloudflare-service-token-rotation.md`, `plan-sharp-edges.md`, and `2026-12-26-a-first-match-repair-table-read-a-missing-line-as-nothing-happened.md`
- [x] T4: Run `terraform fmt -check -recursive`, `main.test.sh`, `terraform test` (1.10 and 1.11 dirs), and `runner-scripts.test.sh`
- [ ] T5: Run `soleur:review` panel + CTO domain ruling, resolve findings, post `Review-Evidence:` comment
- [ ] T6: Archive KB artifacts, run repo-wide guards + token sweep + ratchet lane, mark PR #15156 ready, arm auto-merge, poll to `MERGED`, run `soleur:postmerge`
