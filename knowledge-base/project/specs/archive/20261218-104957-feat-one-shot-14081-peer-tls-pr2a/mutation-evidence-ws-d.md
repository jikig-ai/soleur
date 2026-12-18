# Mutation evidence, workstream D: N-host `webhook_tls_probe_silent` and the cert SAN postcondition (#14081 PR 2a)

Measured 2026-12-17 in the `feat-one-shot-14081-peer-tls-pr2a` worktree. This workstream covers tasks 1.5, 3.2 and 3.3, plus the tf and test parts of task 3.5. It implements plan Edit 4, Edit 6 and Guard 4.

Files changed:

- `apps/web-platform/infra/betterstack-logs-alerts.tf`
- `apps/web-platform/infra/webhook-tls.tf`
- `apps/web-platform/infra/webhook-tls.test.sh`

## 1. Open question (plan Edit 6): does a postcondition run at plan time on a no-op resource held by `ignore_changes`?

**Answer, measured: yes.** On a no-op plan, `self` is the planned value. Under `ignore_changes` that is the prior state's attribute, never the config's. The postcondition is evaluated whenever the resource is in the plan graph. It is skipped only when `-target` leaves the resource out.

**Decision: ship the `postcondition` exactly as the plan prescribes (CTO C6).** No `check` fallback is needed. C6 had already rejected a `check` block because it only warns.

### Repro

The repro used scratch directories under `/var/tmp` (`mktemp -d`) with local state only. It needed no credentials. It never touched the real root, its state or its backend.

- **Repro A** (`/var/tmp/pc-repro.QfwwvO`): a builtin `terraform_data.cert`.
  - `input = [for h in values(var.web_hosts) : h.private_ip]`. An optional `cert_ips_override` variable can decouple the config value from the roster.
  - `lifecycle { ignore_changes = [input]; postcondition { condition = alltrue([for h in values(var.web_hosts) : contains(self.input, h.private_ip)]) } }`.
  - A sibling `terraform_data.sibling`.
- **Repro B** (`/var/tmp/pc-repro-tls.dvUWzv`): the production shape, a real `hashicorp/tls` v4.4.2 `tls_self_signed_cert.c`.
  - `ip_addresses = [for h in values(var.web_hosts) : h.private_ip]`.
  - `ignore_changes = [ip_addresses]` and the same postcondition over `self.ip_addresses`.
  - A sibling `terraform_data`. The root pins `tls ~> 4.0`.

Each repro was applied first with web-1 (10.0.1.10) and web-2 (10.0.1.11). Every step was then run under Terraform 1.10.5 (the `TERRAFORM_VERSION` of `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml`) and again under 1.17.3. Both versions gave the same result at every step.

| Step | Repro A (`terraform_data`) | Repro B (`tls_self_signed_cert`) |
|---|---|---|
| plan, roster + web-3 (10.0.1.12); the stored value lacks it | rc 1, `Resource postcondition failed` | rc 1, `Resource postcondition failed` |
| plan, web-1 retired; the stored value is a superset | rc 0, `No changes` | rc 0, `No changes` |
| plan, roster + web-3, `-target=<sibling>` | rc 0, `No changes` (not evaluated) | rc 0, `No changes` (not evaluated) |
| plan, roster + web-3, `-target=<the cert>` | rc 1, postcondition failed | rc 1, postcondition failed |
| plan, roster + web-3, `-refresh=false` | rc 1, postcondition failed | rc 1, postcondition failed |
| apply, roster + web-3 | rc 1, postcondition failed | rc 1, postcondition failed |
| roster two hosts, config `input` lacks 10.0.1.10, state has it | rc 0, `No changes` (passes) | n/a |
| roster + web-3, config `input` has 10.0.1.12, state lacks it | rc 1, postcondition failed | n/a |

The last two rows of Repro A pin down what `self` refers to. When the config omits an IP that the state holds, the condition passes. When the config adds an IP that the state lacks, it fails. So `self` is the state-derived planned value, which is exactly the drift `ignore_changes` hides.

What this means for the real root:

- **Leg 1** of `apply-web-platform-infra.yml` lists `-target=tls_self_signed_cert.webhook_tls`, so it evaluates the condition.
- **The untargeted post-apply drift plan** in `apply-deploy-pipeline-fix.yml` evaluates it too.
- **A plan that targets only other resources** does not evaluate it. Those are the Leg-2+ `-target` sets that omit the cert, and they behave like the `-target=<sibling>` row.
- **Today the condition holds**, because both roster IPs are in the stored SANs (PR 1's verify legs). The plan diff for this block is therefore empty.

## 2. Guard 4 mutation matrix (in-suite `_G2M` / T4c rows)

Each mutated copy was run through `g2.py` or `g2p.py`. A `diff` confirmed that every SQL mutant landed inside `webhook_tls_probe_silent_sql`, at lines 1637-1641, after the local at line 1636. None landed in `egress_gw_probe_silent_sql`, which carries the same scalar.

| # | Row | Mutation | Result | First assertion that fired |
|---|---|---|---|---|
| 1 | m2a | re-add `AND JSONExtractString(raw, 'host_name') = 'soleur-web-platform'` | RED | no host_name equality conjunct (negative assert) |
| 2 | m1c | `toInt64(${length(var.web_hosts)})` -> `toInt64(1)` | RED | roster literal assert |
| 3 | m2c | drop the `SYSLOG_IDENTIFIER` conjunct | RED | SYSLOG_IDENTIFIER must equal LOG_TAG |
| 4 | m3a | drop `greatest(..., 0)` | RED | scalar shape assert |
| 4 | m3b | drop the `toInt64` casts | RED | roster literal assert (the cast on N is gone) |
| 5 | m1a / m1b / m4 / m5 / mh2 | `lower_than` / `trigger` / alert `-target` deleted / both blocks renamed / SQL local emptied | RED x5 | operator / on_missing_data / missing Leg-1 -target / floor / SQL non-empty |
| 5 | row 6 | compliant duplicate plus mutated first alert | RED | (unchanged row, still green in the suite) |
| 6 | m1d | hard-code `toInt64(2)` | RED | roster literal assert |
| 7 | pcd | delete the cert `postcondition` | RED | T4c: the cert lifecycle must carry a postcondition |
| 7+ | pcc | comment out the cert `postcondition` | RED | T4c (the check reads the file with comments stripped) |
| H(a) | ha | keep the literal, drop `count(DISTINCT` | RED | scalar shape assert |
| H(b) | H1 | SQL reflowed onto one line, attributes shuffled | PASS (must pass) | n/a |

### Defence in depth

The evaluation layer also goes red on its own. In a scratch copy of `g2.py` with the five static asserts removed (literal, shape, negative host_name, SYSLOG_IDENTIFIER, startsWith):

- m2a reds on "a healthy two-host window must read 0".
- m2b reds on "a refusal-only window must read 2".
- m2c reds on "a doppler row quoting the marker must not count for web-2".
- The unmutated `.tf` stays green under that copy.

## 3. Real-file mutation proof

For each row: back up the pristine file with `cp`, copy the mutant over the real file, run `bash apps/web-platform/infra/webhook-tls.test.sh`, restore with `cp`, then `diff -q` against the pristine copy. Every restore diffed clean. After the loop, `diff` showed both files identical to their pristine backups.

| Mutant | File | Suite rc | Summary | Guard row that went red |
|---|---|---|---|---|
| m2a | betterstack-logs-alerts.tf | 1 | 180 passed, 3 failed | T4a: no host_name equality conjunct |
| m1c | betterstack-logs-alerts.tf | 1 | 177 passed, 6 failed | T4a: roster literal |
| m2c | betterstack-logs-alerts.tf | 1 | 181 passed, 2 failed | T4a: SYSLOG_IDENTIFIER must equal LOG_TAG |
| m3a | betterstack-logs-alerts.tf | 1 | 177 passed, 6 failed | T4a: scalar shape |
| m3b | betterstack-logs-alerts.tf | 1 | 177 passed, 6 failed | T4a: roster literal |
| m1a | betterstack-logs-alerts.tf | 1 | 181 passed, 2 failed | T4a: operator must be higher_than |
| m1b | betterstack-logs-alerts.tf | 1 | 181 passed, 2 failed | T4a: on_missing_data must be treat_as_zero |
| m5 | betterstack-logs-alerts.tf | 1 | 176 passed, 7 failed | T4a: floor (zero blocks) |
| mh2 | betterstack-logs-alerts.tf | 1 | 176 passed, 7 failed | T4a: SQL non-empty |
| m1d | betterstack-logs-alerts.tf | 1 | 177 passed, 6 failed | T4a: roster literal |
| ha | betterstack-logs-alerts.tf | 1 | 177 passed, 6 failed | T4a: scalar shape |
| pcd | webhook-tls.tf | 1 | 180 passed, 3 failed | T4c: the cert lifecycle must carry a postcondition |

`m4` mutates `.github/workflows/apply-web-platform-infra.yml`, which is outside this workstream's files, and row 6 is a composite of two edits. Both were proven on scratch copies only (section 2), never on the real file.

## 4. RED, GREEN and FLOOR

**RED.** The new suite was run against the unmodified `.tf` files: rc 1, 174 passed, 9 failed, 183 cases. The failing rows were:

- T4a (roster literal)
- m3a, m3b and ha (not caught, because the old SQL lacks the new scalar text)
- H1
- the F4 LOG_TAG row
- T4c, pcd and pcc

**GREEN.** After implementation: rc 0, 183 passed, 0 failed (183 cases, floor 183).

**FLOOR.** It moved from 176 to 183:

- +4 `_G2M` rows (m1c, m1d, m2c, ha), giving 180;
- +1 T4c, giving 181;
- +2 T4c mutants (pcd, pcc), giving 183.
