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

The partial revert per the plan's Rollback recipe was built in a scratch detached worktree on 25526e35f7. It restored from
1c60db1657: `tunnel.tf`, the verify script, `tunnel-config-read.sh`, their fixtures, `bastion-connector-origins.lock`, the
ledger, ADR-346, ADR-343 and C4. It also set the bastion origin row in `bastion.tf` back to `:9000`. The alert pair,
workflow and bootstrap hunks were kept.

| Check | Result |
|---|---|
| `verify-tunnel-ingress-origin-infradir.test.sh` | OK |
| `betterstack-alert-structure.test.sh` | 110/110 (floor 110) |
| `webhook-tls.test.sh` | 85/85 (floor 85) |
| `bastion.test.sh` | 466/466 |
| `bastion-origins-holder-swap.test.sh` | 23/23 |
| `tunnel-origin-request-types.test.sh` / `tunnel-origin-relative-ingress.test.sh` | 5/5 / OK |
| `terraform validate` / `terraform test` | ok / 41 passed, 0 failed |

The ready revert branch is `revert-13782-cutover-partial` (0a1ce621c7, pushed). Because CI runs only on PRs, rebase it
onto `main` after PR 2b merges and open its PR only if an incident calls for it.

The rehearsal turned up a flake in this branch's own Guard 4 test. G4.2's 1-day "expiring" anchor passed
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
