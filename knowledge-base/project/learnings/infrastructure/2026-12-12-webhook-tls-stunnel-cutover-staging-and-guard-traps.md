---
title: Webhook TLS 1.3 stunnel4 staging, Leg 1/2 target-anchor slots, and PR-1 expand-contract traps
date: 2026-12-12
category: infrastructure
tags: [stunnel4, tls, webhook, terraform, vector, cloud-init, expand-contract, guards, review]
issue: 13782
related_issues: [13780, 10136, 8385, 9342, 6964]
related_adrs: [ADR-231, ADR-294, ADR-343, ADR-346]
---

# Webhook TLS 1.3 stunnel4 staging, Leg 1/2 target-anchor slots, and PR-1 expand-contract traps

## Context

Implementing PR 1 (stage & prove inert) of `#13782` (`deploy.soleur.ai -> web-1:9443` private-network TLS 1.3 termination via `stunnel4` + `#8385` slice 3 extracting `workspaces_luks_recut`) exposed several subtle interactions between `stunnel4` defaults, Terraform HCL/target-list guards, `soleur-host-bootstrap.sh` test slicing, and GitHub PR-body parsing.

## Root Causes & Durable Solutions

1. **Copying `inngest-tls.conf` verbatim (`TIMEOUTidle = 60`, `syslog = no`) breaks synchronous webhooks and blinds Vector Sources 1 & 2:**
   - Synchronous hooks in `hooks.json.tmpl` (`include-command-output-in-response: true`) buffer stdout until exit (`inngest-doublefire-probe` ~90–98s, `inngest-rearm-reminders` `--max-time 120`), and `cloudflared`'s default `keepAliveTimeout` is `90s`. Setting `TIMEOUTidle = 60` drops valid hooks with 502 and races keep-alive reuse. Raise `TIMEOUTidle = 180` (`>= 150` pinned in `webhook-tls.test.sh`).
   - With `syslog = no`, `stunnel4` writes stderr to systemd journald at default `PRIORITY=6`, so excluding the unit from Vector Source 1 `include_units` drops 100% of daemon faults. Setting `syslog = yes` (with `foreground = yes` and `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX`) emits native syslog severities so `LOG_WARNING`/`LOG_ERR`/`LOG_CRIT` (`PRIORITY` 2–4) ship automatically via Vector Sources 1 & 2 while routine `LOG_NOTICE`/`LOG_INFO` (`5`/`6`) drop at source.
2. **Dynamic `ip_addresses = [for h in values(var.web_hosts) : h.private_ip]` + `prevent_destroy = true` deadlocks future roster changes:**
   - `tls_self_signed_cert.ip_addresses` is ForceNew. Combining a dynamic roster expression with `prevent_destroy = true` without `ignore_changes = [ip_addresses]` fails every per-merge Leg 1 plan when a web host is added or retired (`#6964`). Add `ignore_changes = [ip_addresses]` to `tls_self_signed_cert.webhook_tls` only.
3. **Leg 1 & Leg 2 `-target=` placement in `apply-web-platform-infra.yml` has pinned adjacency and tail anchors:**
   - Five alert drift guards (`bwrap-probe-rollback-alert.test.sh`, etc.) anchor their plan-step slice terminator on `-target=supabase_project.prd 2>&1 | tf_redact_random_ids`, and `terraform-target-parity.test.ts` (`#10136`) pins `inngest_redis_luks_key` adjacent to `TLS_FIVE` (`tls_private_key.inngest_link..doppler_secret.inngest_tls_ca`). Insert new Leg 1 targets *before* `random_password.inngest_redis_luks`.
   - `host-kernel-marker-delivery.test.sh` anchors its Leg 2 mutants on `-target=terraform_data.egress_gateway_web2 2>&1`. Insert new Leg 2 targets *before* `egress_gateway_web2`.
4. **Live-host `apt-get install` on Ubuntu 24.04 requires `needrestart` suppression and `Type=simple` services require readiness polling:**
   - Without `NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1` and `--no-install-recommends`, `apt-get install -y stunnel4` on live `web-1` can auto-restart `sshd`/`vector`/`webhook` mid-apply.
   - Immediately checking `ss -ltnH 'sport = :9443'` after `systemctl restart` on a `Type=simple` unit races `ExecStartPre` + `stunnel4` bind; poll with a bounded loop (`20 x 0.5s`) checking both `systemctl is-active` and exact `${WEB1_IP}:9443` bind before restarting the health timer.
5. **Expand-Contract PR 1 bodies must NEVER contain the literal string `Closes #<N>` (even inside backticks):**
   - GitHub parses `Closes #13782` anywhere in a PR body and links the issue for auto-close on merge, even when the sentence is describing a future PR 2. Use plain prose ("resolves `#13782` in follow-up PR 2") and verify GraphQL `closingIssuesReferences: []`.

## Session Errors

1. **Duplicate `edit_file` target in `server.tf`:** Target ending in `systemctl restart cron-egress-firewall.service` matched both `egress_gateway` and `egress_gateway_web2`.
   **Prevention:** Include the enclosing `resource "terraform_data" "<name>"` header or unique trailing block lines in every `edit_file` target on large Terraform files.
2. **Literal `10.0.1.10` in `webhook-tls.tf` comment:** Counted against `web-hosts-generic.test.sh` `IP_CEIL=292`.
   **Prevention:** Write `<web-1 private_ip>` in comments and `10.0.1.12` in all synthesized fixtures.
3. **Unescaped `%{http_code}` in Terraform `server.tf`:** Triggered `Invalid template control keyword "http_code"`; required `%%{http_code}`.
   **Prevention:** Always double-escape `%{...}` as `%%{...}` inside Terraform HCL strings and run `terraform validate` immediately after editing provisioners.
4. **`STAGE=webhook_tls_ca` placed before `STAGE=assert_baked` in `soleur-host-bootstrap.sh`:** Broke `soleur-host-bootstrap-observability.test.sh` PQ-2 sandbox slice (`mkdir /etc/soleur: Permission denied`).
   **Prevention:** Place new post-bake bootstrap stages after `STAGE=assert_baked` and run `soleur-host-bootstrap-observability.test.sh` immediately.
5. **Leg 1/Leg 2 `-target=` placement tripped `#10136`, `#9342`, and `host-kernel-marker-delivery` anchors:** Required two reorder rounds.
   **Prevention:** Never displace tail `-target=` lines (`supabase_project.prd`, `egress_gateway_web2`) or split `#10136`'s `inngest_redis_luks..inngest_tls_ca` block; place new Leg 1 targets before `random_password.inngest_redis_luks` and Leg 2 targets before `egress_gateway_web2`.
6. **Extra `"$1"` on `assert_fixture_dir()` root arm:** Triggered `SC2182` and `fixture-dir-operand-assert.test.sh` inline drift.
   **Prevention:** Copy `assert_fixture_dir()` byte-for-byte from `plugins/soleur/test/test-helpers.sh` and run `fixture-dir-operand-assert.test.sh` before committing.
7. **`! grep -q` under `set -e` in `soleur-host-bootstrap.sh` (`SC2251`):** Suppressed `errexit` so malformed `PRIVATE KEY` / `CA:TRUE` certs would not abort boot.
   **Prevention:** Use explicit `if cmd; then rm -f "$tmp"; exit 1; fi` under `set -e` and run `shellcheck` on every edited shell script before committing.
8. **Broad `lifecycle { prevent_destroy = true }` `edit_file` target in `webhook-tls.tf`:** Matched 4 resources instead of only `tls_self_signed_cert.webhook_tls`.
   **Prevention:** Include unique surrounding lines from the target resource block and always inspect `edit_file`'s replacement count.
9. **`TIMEOUTidle = 60` and `syslog = no` inherited from `inngest-tls.conf`:** Would have dropped 90–120s synchronous hooks and silenced stunnel faults in Vector Sources 1 & 2.
   **Prevention:** Audit every inherited config value against the new workload's max hook duration, upstream `keepAliveTimeout`, and Vector `PRIORITY` admission rules.
10. **Literal `` `Closes #13782` `` in PR 1 body prose:** GitHub parsed it as an auto-closing reference.
    **Prevention:** Never write `Closes/Fixes/Resolves #<N>` anywhere in a multi-PR staging PR body (even inside code spans), and verify `gh pr view --json closingIssuesReferences`.
