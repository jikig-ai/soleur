---
feature: "#14081 PR 2a: peer fan-out client cutover to TLS 1.3 :9443"
issue: "#14081"
pr: "#14349"
branch: feat-one-shot-14081-peer-tls-pr2a
plan: knowledge-base/project/plans/archive/20261218-104957-2026-12-17-feat-14081-peer-tls-pr2a-client-cutover-plan.md
decisions: knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/decision-challenges.md
status: ready-for-work
---

# Tasks: #14081 PR 2a (Ref #14081, never Closes)

Rulings in force: R5, R6 as amended by C11, R8, F1, F2 as amended by C12, F3 reversed by C1, F4 as amended by C9, F5 as amended by C3, F6 as amended by C2, and C1-C14. "Edit N" and "Guard N" refer to the plan's sections.

## Phase 1: RED first (cq-write-failing-tests-before)

### 1.1 Census before editing

- [x] 1.1.1 `git grep -n 'SOLEUR_DEPLOY_PEERS=' apps/web-platform/infra/ci-deploy-test-0*.sh`: list every row that needs the CA fixture in scope.
- [x] 1.1.2 `git grep -n 'unreachable/rejected\|unreachable/HMAC-rejected\|accepted deploy' -- ':!*.md'`: confirm no test pins the strings that Edit 1 rewords.

### 1.2 Fan-out tests (ci-deploy-test-01/02/06)

- [x] 1.2.1 test-01: the curl mock's peer arm matches `https://*:9443/hooks/deploy-peer` and logs argv to `${MOCK_CURL_PEER_LOG:-/dev/null}`. Export a synthesized `SOLEUR_WEBHOOK_TLS_CA_FILE` fixture in the shared bootstrap.
- [x] 1.2.2 test-02: the first `assert_fanout_peers_state` row also asserts `.reason == "ok"`.
- [x] 1.2.3 test-06: export the fixture in the T-9795, `fo99_run`, `FO99_E` and T-9294 harnesses. Make T-9795's `logger() { :; }` a capturing stub. Update T-9795-1's argv pins (https, `:9443`, `--proto`, `--proto-redir`, `--tlsv1.3`, `--cacert`, no `-k`, no `:9000`) and the `via=https:9443` log pin.
- [x] 1.2.4 test-06 new rows: (a) CA absent, (b) CA symlink, (c) CA is a directory, (d) CA mode 000 with a root skip, (e) self-only no-op with no CA and no hooks.json, (f) the table-driven rc set, (g) 403/rc 0, 502/rc 56 and 202/rc 28, (h) the census. Use the capturing-`logger` stub mode.

### 1.3 Peer-read tests (cat-deploy-state.test.sh)

- [x] 1.3.1 `create_peer_curl_mock`: capture `https://*` and add the `<ip>.rc` file alongside `.status`/`.body`.
- [x] 1.3.2 Export the CA fixture right after `create_peer_curl_mock`. In the absent and symlink rows, point the variable at a bad path; never unset it.
- [x] 1.3.3 New rows: the table-driven `tls_error`/`unreachable` rcs with `curl_rc`; 200 with rc 63 gives `not_json`; rc-list literal parity across both scripts; CA absent means no curl, no `python3`, every slot `ca_missing` and exit 0; precedence rows; ARGV pins; the census row.
- [x] 1.3.4 Raise `MIN_ASSERTIONS` (>= 167) to the measured total and restate the arithmetic.

### 1.4 Release-gate tests (web-platform-release-peer-gate.test.sh)

- [x] 1.4.1 Pin the awk-extracted terminal arm set `{unsigned, ca_missing}`, the `web-1 deploy reason at budget` line and the deploy-job `::warning::peer fan-out degraded on web-1` (via `assert_job`).
- [x] 1.4.2 Add `prg_row` rows `ca_missing-dropped`, `tls_error-made-terminal`, `budget-reason-dropped` and `degraded-warning-dropped`, each with an ERE-escaped sed and a named want-arg. Set `rows_run -eq 11`.

### 1.5 Alert and cert tests (webhook-tls.test.sh)

- [x] 1.5.1 Rewrite g2.py Guard 2: the literal `${length(var.web_hosts)}` assert, the negative `host_name') = '` assert, and N=2 evaluation. Retarget the `_G2M` rows m2a, m1c, m2c, m3a and m3b. Add `toInt64(2)` and dropped-`count(DISTINCT` rows.
- [x] 1.5.2 Add the static postcondition row for `tls_self_signed_cert.webhook_tls` and its mutation.
- [x] 1.5.3 Set `FLOOR` (>= 176) to the measured count and restate the arithmetic.

### 1.6 Confirm RED

- [x] 1.6.1 Run every edited suite against the unmodified scripts, workflow, `.tf` files and test.ts. Record that each new row is red for its named reason.

## Phase 2: Scripts

- [x] 2.1 Edit 1 in `ci-deploy.sh` `fan_out_to_peers`, in this order: self filter, empty no-op, CA precheck, secret, sign, dial. The classifier puts the status line first, the accepted line ends `via=https:9443`, and the header comment is updated.
- [x] 2.2 Edit 1: reword the three `FAILED: <action> — a peer fan-out was NOT accepted` messages in `ci-deploy.sh` and the two `::error::` messages in `scripts/cutover-inngest.sh`. Keep "Do NOT SSH the host."
- [x] 2.3 Edit 2 in `cat-deploy-state.sh`: the `ca_ok` check before the secret read; gate the secret/HMAC block on it; the per-token `ca_missing` arm; an rc-first `_peer_fetch` with `curl_rc`; the header comment.
- [x] 2.4 Run `bash -n` and `shellcheck` on `ci-deploy.sh`, `cat-deploy-state.sh` and `cutover-inngest.sh`, then `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`.
- [x] 2.5 `bash apps/web-platform/infra/cat-deploy-state.test.sh` and the `ci-deploy.test.sh` entry point (every `ci-deploy-test-0*` part, including test-04) are green. Then run `web-hosts-generic.test.sh`; `IP_CEIL` and `KEY_CEIL` must be unchanged.

## Phase 3: Workflow, alert, cert, probe ratchet

- [x] 3.1 Edit 3 in `web-platform-release.yml`: the `case` arm `unsigned|ca_missing)`, a `LAST_REASON` capture and its budget line, the deploy-job `::warning::` in the `0)` arm, and the vocabulary comments.
- [x] 3.2 Edit 4 in `betterstack-logs-alerts.tf`: the probe_silent SQL, its comments and `incident_cause`; the peer_absent `incident_cause` sentence and its comment only.
- [x] 3.3 Edit 6: the `postcondition` in `tls_self_signed_cert.webhook_tls`'s `lifecycle`, and the amended `ignore_changes` comment. First run the open-question repro in a scratch dir with local state: a `terraform_data` with `ignore_changes = [input]` and the same postcondition, planned with an extra element, then with a `-target` of a sibling. If plan time does not evaluate it, fall back to a `check` block plus the static row, and record the fallback in decision-challenges.md.
- [x] 3.4 Edit 7: `BASELINE_DECLARED_PROBES` 121 -> 122, with the PLACEMENT/TRUTH/NO SUBSTITUTE comment.
- [x] 3.5 Run `web-platform-release-peer-gate.test.sh`, `webhook-tls.test.sh` and `betterstack-alert-structure.test.sh`; `terraform -chdir=apps/web-platform/infra init -backend=false && terraform -chdir=apps/web-platform/infra validate`; `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/preflight-discoverability-test.test.ts`; and `actionlint`.

## Phase 4: Docs, mutation proof, rollback dry run

- [x] 4.1 Edit 5, runbook: the probe_silent paragraph, the web-2 remediation lever, the `:9443` sentence and the rotation-before-web-3 line.
- [x] 4.2 Edit 5, `deploy-status-debugging.md`: the `.peers` URL, `ca_missing`, `tls_error`, `curl_rc`, and all four fan-out reason rows.
- [x] 4.3 Edit 5, ADR-346: append `## Peer Fan-out Client Cutover (#14081 PR 2a)` and add the superseded suffixes. The `grep -nE 'toInt64\(1\)|remains on .:9000'` sweep must be clean. The status is unchanged.
- [x] 4.4 Run each Guard 1 and Guard 2 mutation row on a scratch copy, and record the red output in `knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/mutation-evidence-ws-{a,b,d}.md`.
- [x] 4.5 Rollback dry run on a scratch branch: `git diff origin/main...HEAD | git apply -R`, every suite green, record, discard.
- [x] 4.6 `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bash plugins/soleur/test/c4-count-parity.test.sh`, and the three-dot `git diff --quiet origin/main...HEAD -- <PR 2b files>`.
- [x] 4.7 Review: `soleur:engineering:review:user-impact-reviewer` runs (CPO-6), and every finding is resolved.
- [ ] 4.8 Within 60 min before merge, the Better Stack health re-read shows both hosts (CPO-4). `gh pr view 14349 --json closingIssuesReferences` is `[]`, and the body says `Ref #14081`.

## Phase 5: Post-merge (automated reads, no SSH)

- [ ] 5.1 `apply-deploy-pipeline-fix.yml` is green for the merge SHA, with the web-1 parity and drift-plan steps passing. Re-dispatch and watch if the run was cancelled or failed.
- [ ] 5.2 `apply-web-platform-infra.yml` Leg 1 is green, with exactly three in-place webhook_tls updates. The exploration SQL read back through the API matches.
- [ ] 5.3 The first release created after the pipeline-fix apply has a green `verify-peer-deploy` and no `ca_missing`, `tls_error` or degraded warning. Re-dispatch and watch if the merge's release raced the apply (#14352).
- [ ] 5.4 Better Stack shows the `via=https:9443` accepted line from `soleur-web-platform`. Within 16 min, a `soleur-web-2` health row shows `peer_sessions=10.0.1.10:<n>` with n >= 1.
- [ ] 5.5 30 min after the apply, `soleur-webhook-tls-probe-silent-prd` has no open incident.
- [ ] 5.6 Post the PR 2a -> 2b entry-gate evidence comment on #14081, with run ids and row timestamps.
