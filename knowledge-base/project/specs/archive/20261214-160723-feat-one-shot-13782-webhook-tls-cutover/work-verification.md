# PR 2b work-phase verification (tasks 1.5, 3.3, 5.4, 5.5)

Date: 2026-12-13. Local runs on the branch head after merging PR 2a (#14086) from `origin/main`.

## 1.5 Precondition red-before-green

`terraform test -filter=tests/bastion-jump-locals.tftest.hcl` on a copy of HEAD gave 16/16. The `tunnel.tf` precondition
was then reverted to `trimprefix(local.tunnel_origin_deploy, "http://")`, and `run "accept_web2_and_bastion"` failed with
`Resource precondition failed` (10 passed, 1 failed, 5 skipped).

## 3.3 Bastion template and size pins

`bastion.test.sh` 466/466. `bun test` on `cloud-init-user-data-size.test.ts` and `terraform-target-parity.test.ts`
(`BASTION_TPL_KEYS` includes `bastion_webhook_tls_ca_b64`): 717 passed, 0 failed.

## 5.4 Hygiene

- `web-hosts-generic.test.sh`: 87/87.
- `lint-shell-trace-credential-refusal.py`: OK, with the baseline unchanged.
- `lint-infra-no-human-steps.py --changed --base origin/main`: OK, 9 files scanned.
- `shellcheck` on `bastion-connector.sh`, `verify-tunnel-ingress-origin.sh`, `soleur-host-bootstrap.sh`,
  `tunnel-config-read.sh` and `soleur-webhook-tls.sh`: only info-level SC1003/SC1091, the same set `origin/main` has.
  The one warning is SC2174 on `soleur-host-bootstrap.sh` (`mkdir -m 700 -p /run/soleur-stage-detail.d`), which is also
  present on `origin/main`. This PR does not change that line.

## 5.5 Rollback rehearsal

The partial revert per the plan's Rollback recipe (as amended by review round 2, R2) was rehearsed on the review head
f36a1b44db on 2026-12-14 as `revert-13782-cutover-partial` = 54a1568b1f (one commit on f36a1b44db, replacing the
first rehearsal's 0a1ce621c7, which branched before review round 1). Later review rounds moved the head, so the branch
is re-cut as the last step before the PR goes ready, as one commit on the final head; that re-cut's SHA, parent and
battery results are in the PR #14073 body, not here, because a record in the tree would move the head it names. What
it does:

- Restores whole from 1c60db1657: `tunnel.tf`, the verify script, `scripts/lib/tunnel-config-read.sh` and their suites
  and fixtures, `bastion-connector-origins.lock`, the ledger rows, ADR-346 (back to `adopting`), ADR-343, C4 and the
  argv-bearer fixture.
- Reverts only the bastion `:9443` origin row in `bastion.tf` and the `why=no_tls_origin` hunk of
  `bastion-connector.sh` (with its test rows). The bastion CA write and the probe's anchor checks stay.
- Removes D13 consistently (job timeout 61 back to 59, the mutex sums, the parity term and tests, the rationale
  addendum, the postmerge watch bound 72 back to 70).
- Sets `paused = true` on `logtail_exploration_alert.webhook_tls_peer_absent` (Guard 2b expects it), so a revert does
  not page forever. `webhook_tls_probe_silent`, the fail-closed bootstrap and PR 2a stay.

| Check (on the re-cut, after the rebase where it touched the suite) | Result |
|---|---|
| `verify-tunnel-ingress-origin-infradir.test.sh` | OK |
| `tunnel-origin-request-types.test.sh` / `tunnel-origin-relative-ingress.test.sh` | 5/5 / OK |
| `bastion.test.sh` / `bastion-connector.test.sh` / `bastion-runcmd-rehearsal.test.sh` | 466 / 40 / 250 passed |
| `bastion-origins-holder-swap.test.sh` | 23/23 |
| `webhook-tls.test.sh` / `betterstack-alert-structure.test.sh` | 115/115 / 110/110 |
| `inngest-cutover-flip-silent-alert.test.sh` / `web-hosts-generic.test.sh` | 170/170 / 87 (KEY_CEIL back to 436) |
| `guard-vacuity-floor.test.sh` / `lint-encryption-posture.test.sh` / repo-sweep | 32 / 394 / PASS |
| `test-argv-bearer-sweep` / bun parity + workflow-file-size | 831 / 627 passed |
| `terraform fmt -check` / `validate` / `test` | 0 / valid / 41 passed |

Residual closed in review round 4: `webhook_tls_terminator_ip` now takes the host with
`regex("^[a-z]+://([^:/]+)", local.tunnel_origin_deploy)[0]`, so it reads the IP on both the `https://` origin and the
restored `http://` one (Guard 2b checks both shapes). The table above is the f36a1b44db rehearsal; the final re-cut
re-runs the same battery and reports it in the PR body.

The D14 verify gate stays on the revert. Because CI runs only on PRs, move the one revert commit onto `main` after PR 2b
merges with `git rebase --onto origin/main revert-13782-cutover-partial~1 revert-13782-cutover-partial` (main
squash-merges, so a plain rebase replays every PR commit), and open its PR only if an incident calls for it.

The first rehearsal (0a1ce621c7, before review round 1) turned up a flake in this branch's own Guard 4 test. G4.2's 1-day "expiring" anchor passed
`-checkend 86400` when it was checked within its mint second (OpenSSL 4.1.1), and the suite exited 1. Fixed in
25526e35f7, with 39/39 on three consecutive runs.

## Review round 1: the new verify checks against the live config shape

The review-round checks (first-match walk, config-level `originRequest`, one JSON line per deploy rule) had not run
against production. On 2026-12-14 the live config of tunnel `soleur-web-platform` was read through
`tunnel_config_read` (GET `cfd_tunnel/<id>/configurations`, read-only, token on curl's stdin). It is still the
pre-cutover config: `deploy.` → `http://<web-1>:9000` with no `originRequest`, `ssh.`, `registry.` (whose
`originRequest` carries every provider default: `caPool ""`, `proxyType ""`, `bastionMode false`, `http2Origin false`,
`noTLSVerify false`, `originServerName ""`, `httpHostHeader ""`), a catch-all, and a config-level `originRequest` of
`{}`. With the deploy rule rewritten to its post-cutover form (service `https://<web-1>:9443`, the registry rule's
defaults with `caPool` set to the anchor path), the helpers return: deploy `caPool` = the anchor path, the other five
keys `false`/`""`; config-level every key `absent`; one deploy rule; the first match is rule 0, the deploy rule. Every
value is in the allowed set, so a correct cutover config passes these checks.
