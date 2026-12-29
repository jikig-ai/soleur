---
title: "fix(infra): read the tunnel-verify origins from one terraform console expression"
type: fix
date: 2026-11-29
slug: fix-tunnel-origin-console-reads
branch: feat-one-shot-13149-tunnel-origin-console-reads
issue: 13149
closes: 13149
priority: p1
domain: engineering
lane: single-domain
brand_survival_threshold: aggregate pattern
---

# fix(infra): read the tunnel-verify origins from one terraform console expression

## Enhancement Summary

**Deepened on:** 2026-11-29. **Agents used:** soleur:engineering:cto, learnings-researcher,
test-design-reviewer, code-simplicity-reviewer (the surface needs no others). The change was
prototyped on a scratch copy against both real binaries.

1. The decode guard is `|| VAR=""`: `|| true` accepted a valid tuple followed by garbage.
2. The real-binary row uses values that differ from the stub's, so an unwired row cannot stay green;
   the floor counts those rows whenever terraform resolves.
3. Mutants must fail for their own reason (joint annotation, empty curl log), not merely non-zero.

Declined: a length check on the decoded tuple (the fixed two-member expression cannot yield three). Superseded by D6: the
encoding check refuses a third element (F8.0).

## Overview

`apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` pipes two expressions into one
`terraform console` and reads one answer per line. A piped console prints only the LAST result, so
`WEB1_IP` receives the registry endpoint, its anchored regex refuses it, and every per-merge apply
fails at "Verify tunnel ingress origins are live and origin-relative" and skips the stage after it.
Both test doubles answered two lines, so CI stayed green. The fix is one tuple expression decoded
with `jq`, doubles that print only the last result, and one row against the real binary.

## Research Insights

**Premise Validation.** #13149 open; run 46215948868 (push of 73904a4b4d) confirmed: job `apply`
failed at exactly that step, and the CI-SSH token check, the tunnel bridge, the web-2 forward and the
SSH-provisioned apply were skipped. The two-expression read is on `origin/main` since 19bd251d05.
#9421 and #12008 are open (Ref only). Collision check: the only hit is this branch's draft PR #13155.
PR #13006 still carries the older single-expression call as context and conflicts with `main` there
already; it can carry the tuple through its wrapper unchanged.

**Measured (2026-11-29, scratch root, no providers, no backend), identical on 1.10.5 and 1.17.2:**

| stdin to `terraform console` | stdout | rc |
|---|---|---|
| two expressions, one per line | second result only | 0 |
| two lines, either one invalid | empty | 1 |
| `jsonencode([var.web_hosts["web-1"].private_ip, local.registry_endpoint])` | `"[\"10.0.1.10\",\"10.0.1.30:5000\"]"` (one line, double-encoded) | 0 |

`jq -r 'fromjson[0]'` / `fromjson[1]` decodes it. With the `|| VAR=""` guards, each of these exited 1 on
the scratch copy: empty, bare string, two lines, `"[]"`, an object, the tuple followed by a junk line, a
bad IP with a good endpoint, a good IP with a bad endpoint. Local jq is 1.8.2 and the
runner's is older (1.7.1 in the 2026-11-27 learning); `fromjson[0]` is plain postfix indexing, and the
infra suite leg in CI is the oracle.

**Sweep for other piped multi-expression readers: none.** Every executed `console` call in the tree
(`git grep -nE '(terraform|\$\{?TF)[^|#]*\bconsole\b'` outside `knowledge-base/`) sends ONE expression:
`validate-infra-templates.sh`; `apply-deploy-pipeline-fix.yml`; `apply-web-platform-infra.yml` (two
sites, same expression); `host-image-coherence-preflight.sh`; `console()` in the three
`*-userdata-budget.sh` (each caller passes one local); `registry-render-delta.test.sh` and
`registry-host-replace-dispatch.yml` (through the budget script); the `templatefile(...)` renders in
`bastion*.test.sh`, `cloud-init-*.test.sh`, `kernel-currency.test.sh`, `inngest-boot-emitter.test.sh`;
`con`/`tfconsole` in `web-hosts-generic.test.sh` and `web-ghcr-deny.test.sh`;
`git-data-render-strip-parity.test.sh`; `web-{1,2}-host-key-local.test.sh`;
`web-zot-consumer-probe.test.sh`. `infra-validation.yml` has comments only. The two-answers
assumption lives in three places: the script, and the two doubles below.

**Learnings applied:** `test-failures/2026-09-02-my-fake-curl-put-the-seam-above-everything-the-vendor-validates.md`
and `test-failures/2026-09-25-gh-stub-must-mirror-real-cli-flags.md` (a double must not be more
permissive than the binary); `test-failures/2026-11-27-five-ci-red-classes-surfaced-by-one-merge-jq17-pool-flush-literal-names.md`
(runner jq differs from local); `workflow-patterns/2026-07-17-closes-after-apply-verify-every-ac-lineitem-against-live-state.md`.

**Baseline before any edit:** `verify-tunnel-ingress-origin-infradir.test.sh` OK;
`tests/scripts/test-argv-bearer-sweep.sh` 832 passed, 0 failed (about 3 minutes);
`tests/scripts/test-trio-baseline-census.sh` 603 passed, 0 failed.

**Property List.** P1: with the real binary and the right live config, the script passes. P2: any
unreadable or malformed origin value exits 1 before any network call. P3: a double cannot answer
more than the binary would.
**Cut List.** Two console sessions (buys only a per-value message; a joint message covers it). A
repo-wide lint for multi-expression readers (the sweep found no second instance).

## Hypotheses

The word "SSH" in the brief names a stage that never ran; this is not a connectivity failure. Root
cause is reproduced offline (table above). Layer status: L3 firewall allow-list, L3 DNS/routing, L7
TLS/proxy: not verified, and not needed, since the script exits before its first HTTP request
(run 46215948868 log: `got '10.0.1.30:5000'`). L7 application: the failing read is local `terraform
console`. The skipped stage's own connectivity is measured by the first non-skipped apply (D3), whose log names its
layer if it fails; no firewall, sshd or fail2ban change is proposed here.

## Files to Edit

1. `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` - the "Expected origins" block only
   (from its `# ONE console session` comment through the two regex guards). Nothing else moves, to keep
   the #13006 conflict at one hunk.

   ```bash
   # Piped `terraform console` prints only the LAST result (1.10.5 and 1.17.2, #13149), so both values ride ONE
   # expression: web-1's private IP (deploy./ssh.) and the zot endpoint (registry., zot-registry.tf
   # local.registry_endpoint). The answer is a JSON string holding a JSON array, so `fromjson` decodes it.
   CONSOLE_OUT=$(doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
     terraform console <<<'jsonencode([var.web_hosts["web-1"].private_ip, local.registry_endpoint])' 2>/dev/null) || CONSOLE_OUT=""
   WEB1_IP=$(jq -r 'fromjson[0]' <<<"$CONSOLE_OUT" 2>/dev/null) || WEB1_IP=""
   REGISTRY_ENDPOINT=$(jq -r 'fromjson[1]' <<<"$CONSOLE_OUT" 2>/dev/null) || REGISTRY_ENDPOINT=""
   if [[ ! "$WEB1_IP" =~ ^10\.0\.1\.[0-9]{1,3}$ || ! "$REGISTRY_ENDPOINT" =~ ^10\.0\.1\.[0-9]{1,3}:[0-9]{1,5}$ ]]; then
     echo "::error::could not resolve var.web_hosts[\"web-1\"].private_ip (got '${WEB1_IP}') and local.registry_endpoint (got '${REGISTRY_ENDPOINT}') via terraform console; one expression reads both, so either one can be the fault. Refusing to verify against an unknown origin — a blind check is worse than none."
     exit 1
   fi
   ```

   (Superseded by D6: the read now captures its rc, a nonzero rc blanks the answer, the answer must equal the encoding rebuilt
   from the two values, and the annotation grew. The amendment under the Guard Contract lists what is pinned.)

   Both regexes are byte-identical to today's. Never print `CONSOLE_OUT` itself. `|| VAR=""` (not `|| true`
   inside the substitution) is deliberate: jq prints the first document before failing on trailing junk, so
   `|| true` would accept a valid tuple followed by garbage (measured on a scratch copy; the `||` form
   refuses it). It also keeps `set -e` from exiting before the annotation. The scratch copy resolved both
   values through the real 1.10.5 and 1.17.2 binaries and exited 1 on every malformed answer tried.

2. `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`
   - Stub `terraform console`: read stdin line by line; map each KNOWN line (QUOTED `case` patterns, since
     `["web-1"]` globs) to its answer: the two single expressions and the tuple, double-encoded exactly as
     measured. Any unknown line: exit 1, empty stdout. Print only the LAST answer. `STUB_CONSOLE_RAW`, when
     SET (pass it with `${G3_CONSOLE_RAW+...}`, so an empty value still counts), replaces the answer. Use
     bash builtins; no grep/tr/jq stub or pipe into one (`.claude/hooks/grep-q-pipe-guard.test.sh` counts
     producer/stub pairs).
   - Real-binary rows: resolve `terraform` before any stub is on PATH. When `STUB_REAL_TF` is set, the
     `console` arm runs `exec env -i PATH="$PATH" HOME="$HOME" CHECKPOINT_DISABLE=1 "$STUB_REAL_TF" -chdir="$STUB_TFROOT" console`
     (the stub heredoc is quoted, so the root arrives by env). `tfroot` is one synthesized `.tf` with
     web-1 `10.0.1.77`, web-2 `10.0.1.78` and endpoint `10.0.1.88:5999`, all different from the stub's
     values; the config body is `cfg` output with the IP made a parameter (it hardcodes 10.0.1.12).
     Absent terraform: FAIL under `CI`; locally print a skip and CONTINUE with the other rows.
   - Rows and mutants per the Guard Contract. `G3_FLOOR` rises by the number of NEW unconditional rows;
     when terraform resolved, the real-binary row count is added on top, so deleting those rows reds in CI. (Built stricter: decided outside the block that holds them, and under CI.)

3. `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh` (the monolith was split by #13101 after this plan was written) - the `VT_DOPPLER` stub's `run)` arm: read stdin with
   builtins, exit 1 unless it equals the tuple expression, print the one double-encoded line; drop the
   "one per line" comment. No other row changes.

## Files to Create

None.

## User-Brand Impact

- **If this lands broken, the user experiences:** SSH-provisioned host configuration (fail2ban rules,
  hook and credential files) keeps not reaching the hosts serving app.soleur.ai; or, if the check were
  weakened, a wrong tunnel origin applies green and the deploy channel goes dark.
- **What passing this check re-enables:** the SSH stage runs `-auto-approve` with no saved plan, so the first
  non-skipped apply is expected to execute five replaces on live web hosts (a static read in #12931 comment 7255353832, not
  measured; a firewall or gateway that fails to reload would deny agent and cron egress): `cron_egress_firewall`, `luks_monitor_install`,
  `zot_consumer_probe_install`, `egress_gateway_web2` and `nonlocal_bind_sysctl_web2`. The broken check blocked that
  stage by accident, and this merge removes that block. On a push the only gate is the skip token, which every infra merge must
  carry until step 6 is green (comment 7256217726); the step 6 owner review gates only the manual rerun. A missing
  `[skip-web-platform-apply]` token here would make this merge that apply.
- **What the merge itself can do to a user:** it may cut a routine app release and deploy; a session open during the container
  swap can drop. The D7 checks in `session-state.md` run before and after.
- **If this leaks, the user's data is exposed via:** no new path; the two values are private-network
  addresses already printed in the run log, and no credential read changes.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the script is an operator-side post-apply gate that stays
  fail-closed, so no single user's data or money depends on it; it is not `none` because the skipped
  stage carries host hardening.

## Observability

```yaml
liveness_signal:
  what: "step 'Verify tunnel ingress origins are live and origin-relative' concludes success in apply-web-platform-infra.yml"
  cadence: "per merge touching apps/web-platform/infra/**"
  alert_target: "ops email from the notify-apply-failure job"
  configured_in: ".github/workflows/apply-web-platform-infra.yml (id: tunnel_verify)"
error_reporting:
  destination: "GitHub Actions ::error:: annotation plus the notify-apply-failure email"
  fail_loud: "the joint 'could not resolve ... via terraform console' annotation, exit 1"
failure_modes:
  - mode: "console answer missing, malformed or only one value"
    detection: "either anchored regex or the encoding check fails, or the console rc is nonzero; exit 1 before any HTTP request"
    alert_route: "apply job red, notify-apply-failure email"
  - mode: "a double drifts from the real binary again"
    detection: "real-binary row in verify-tunnel-ingress-origin-infradir.test.sh (infra-validation leg)"
    alert_route: "red infra-validation run on the PR"
logs:
  where: "GitHub Actions run log of apply-web-platform-infra.yml"
  retention: "repository Actions log retention"
discoverability_test:
  command: grep -c -F "via terraform console" apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh
  expected_output: "1"
```

## Guard Contract

### Guard 1 — tunnel-verify origin read

**Property.** No expected origin reaches the ingress comparison unless the real `terraform console`
produced that exact value for that exact expression.

**Assembly.** One chokepoint: `CONSOLE_OUT` is the only source of `WEB1_IP` and `REGISTRY_ENDPOINT`, and
the single condition after it (two regexes and the encoding check, D6) is the only exit to the rest of the script. On the test side the
chokepoints are the `console` arm of the infradir suite's `terraform` stub and the `run)` arm of the
sweep's `doppler` stub; every row reaches the read through one of them, and the real-binary row
replaces the first.

**Mutation matrix**

| # | Edit | Must go RED |
|---|---|---|
| M1 | restore the two-line herestring and the `sed -n 1p` / `2p` reads | joint or per-value annotation with `got '10.0.1.30:5000'` under the last-only double, `got '10.0.1.88:5999'` under the real binary; empty curl log both times |
| M2 | swap the decode indices (reorder); and, on the real binary, read `web-2` instead of `web-1` | the swap fails the regexes with both values named; the `web-2` read fails the ingress comparison |
| M3 | drop the IP half of the regex condition | the bad-IP row (IP position holds `10.0.1.30:5000`, endpoint good) no longer stops before curl |
| M4 | drop the endpoint half (second member after a compliant first) | the bad-endpoint row (`10.0.1.30`, IP good) no longer stops before curl |
| M5 (dispatch) | turn the block's `exit 1` into `exit 0`, anchored on the annotation line (an earlier `exit 1` is in a comment) | the empty-answer row sees rc 0 |

Each mutant row asserts its named observable, never just a non-zero exit (rc 127 or a broken `-chdir`
must not count).

**Harness rows.** H1 (checked by hand once, recorded in the PR): with the double answering two lines again,
M1's row reds because the pre-fix script turns green. H2: deleting the real-binary rows while terraform
resolves trips the raised floor. Must-PASS non-canonical: the real-binary row itself.

**Anchor.** The real `terraform` binary pinned by `TERRAFORM_VERSION` in infra-validation.yml; no file
in this diff can make it print two answers.

**Fail-closed rows (unconditional).** Console answer empty; plain string; two lines; the valid tuple followed by a junk line; bad IP with
good endpoint; good IP with bad endpoint: each exits non-zero, prints the joint annotation, and leaves
the curl log empty.

**Amended at review (D6).** The answer must also equal the encoding rebuilt from its two decoded values (rows F8, mutant M9; M6
drops the check too), a nonzero console rc refuses and is reported (F7, F7b, mutants M7 and M8), the block's exit is pinned
(mutant M10), each anchor has a row (F5, F9, F10, F10b), control characters are replaced in the echoed values (F11, M11), the console rc and byte count are printed (F1, F7, F7c),
both `doppler run` doubles pin their argv (M12 covers the infradir one), stderr stays out of the log (mutant M13), N1 ties the two names to the declared Terraform, and the floor is 66 with the
four real-binary rows counted outside their own block. R4 pins that a terraform warning on stdout stops the read: the
real root printed none in run 46215948868 (line 1 was the endpoint), so the stop is intended, and the annotation names it.

## Infrastructure (IaC)

No Terraform resource, variable, secret or host changes. Apply path: the merge triggers the existing
per-merge apply (`apps/web-platform/infra/**`), which re-runs the previously skipped stage.

> **Superseded 2026-11-29 (D3):** this merge carries `[skip-web-platform-apply]`, so no apply runs; the skipped stage is
> delivered by the #12931 step 6 reopen. The merge may still cut a routine app release and deploy (D7).

## Open Code-Review Overlap

None.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "one `terraform console` call per expression, or one tuple expression `jsonencode([...])` parsed with jq (check the double-encoded output on 1.10.5)" [brief] | Files to Edit 1 | mapped |
| 2 | "Any test double for the script must emit only the last result, as the real binary does." [brief] | Files to Edit 2, 3 | mapped |
| 3 | "Sweep for other piped multi-expression terraform console readers." [brief] | Research Insights sweep, AC5 | mapped |
| 4 | "Keep the script fail-closed." [brief] | Files to Edit 1, fail-closed rows | mapped |
| 5 | "verify that run post-merge by reading its run log only" [brief] | AC8 | mapped |
| 6 | "Closes #13149; Ref (never Closes) the retirement epic 9421 and issue 12008" [brief] | AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit 1 | asks 1, 4 | asked |
| Files to Edit 2, 3 (doubles) | ask 2 | asked |
| Real-binary row and mutants | "as the real binary does" | asked |
| Fail-closed rows | ask 4 | asked |

### Split Assessment

- Subsystems touched: 2 — apps/web-platform, tests
- Planned files: 3 | Estimated changed lines: 120
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Pre-merge:

- [x] AC1: the infradir suite's must-PASS row is RED on the unfixed script once the double is corrected (RED first), and GREEN after the script edit; the real-binary row passes on the local 1.10.5 and 1.17.2 binaries.
- [x] AC2: every Guard Contract row and fail-closed row behaves as listed; `bash apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh` ends `OK` with the raised `G3_FLOOR`.
- [x] AC3: `bash tests/scripts/test-argv-bearer-sweep.sh` reports 0 failed and exactly the driver's `EXPECTED_TESTS` (833 since #13101); `bash tests/scripts/test-trio-baseline-census.sh` reports 0 failed.
- [x] AC4: `bash .claude/hooks/grep-q-pipe-guard.test.sh` passes (row-count pin included), `bash -n` is clean on the three files, and `shellcheck` reports no new finding on the script.
- [x] AC5: `git grep -nE "console[^|]*<<<\\$'[^']*\\\\n" -- ':!knowledge-base' ':!apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh'` returns nothing (one hit before the edit: the bug; the suite is excluded because its M1 mutant restores that text), and the sweep list in Research Insights still holds at HEAD.
- [x] AC6: the diff outside `knowledge-base/` is exactly the three files above, and the script's hunk is confined to the "Expected origins" block.
- [x] AC7: PR #13155 body carries `Closes #13149`, `Ref #9421`, `Ref #12008`, the plan link, a `## Changelog` section and a statement that the merge can cut an app release and deploy (D7). Red Infra Validation from the inngest pin date ratchet (#12787) is pre-existing and not folded in. The #12931 merge hold in `session-state.md` was re-read on 2026-11-29 when the body was written; the re-read before arming is AC7b.
- [ ] AC7b: the #12931 merge hold is re-read before marking ready, arming auto-merge or queueing.

Post-merge (read-only):

> **Superseded 2026-11-29 (#12931 merge freeze):** the CTO ruling in issue comment 7254443759 lets this PR merge only if it
> triggers no apply (`Ref #12931`, `[skip-web-platform-apply]` alone on its line in the squash body, no `.tf`, no
> apply-deploy-pipeline-fix path). AC8 below is replaced by AC8b; the skipped SSH stage is delivered by the #12931 step 6
> reopen, not by this merge.

- [ ] AC8b: the push-triggered apply run for the merge SHA shows preflight only, every apply job skipped by the token. The live pass of the fixed script is the #12931 step 5 gate (run from main by that epic's session).
- [ ] AC8: the push-triggered apply run for the merge SHA is found with `gh run list --workflow apply-web-platform-infra.yml --event push --commit <merge-sha>` and read with `gh run view <id> --log`: the verify step concludes success with its three `ok: live ...` lines, and the SSH-provisioned apply step ran (or its skip cause is named). A failure at a later check of the same script (for example `SOLEUR_TUNNEL_VERIFY cause=...`) is a different defect: file it and report it. A repeat of "could not resolve" reopens #13149. No dispatch, no SSH, no secret read.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-11-29: one tuple expression decoded with `jq -r 'fromjson[0]'` / `[1]`, both the read and the decodes guarded so `set -e` cannot skip the annotation (built as `|| VAR=""`, stricter than the ruling's `|| true`), both anchored regexes kept, one joint error - one state load, one `doppler run`, ports to #13006's wrapper, and census rows do not change. Ruled by CTO agent, 2026-11-29: add the real-terraform row and make both doubles last-result-only - the doubles encoded the false behavior, so only the real binary proves the contract.

## Risks and Sharp Edges

- `set -e` with a failing `jq` inside `$(...)` would exit before the annotation; the `|| CONSOLE_RC=$?` on the read and the `|| VAR=""` on each decode are load-bearing.
- The tuple has not been evaluated against the real root from here (no live state read); run 46215948868 resolved the endpoint only, and neither value is sensitive.
- `trio-baseline.tsv` carries this script's rows with the date 2026-11-30; a PR that touches the script reds from 2026-12-01 (the date is inclusive); that is the #9294 ratchet, not this change.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails deepen-plan Phase 4.6.
