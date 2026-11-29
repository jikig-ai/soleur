# Decision challenges: feat-one-shot-13113-bastion-heartbeat

Plan: `knowledge-base/project/plans/2026-11-29-feat-bastion-better-stack-heartbeat-plan.md`

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Q1. Where the heartbeat lives and which apply creates it | technical | Ruled by CTO agent, 2026-11-29: `uptime-alerts.tf`, per-merge `-target`, born paused, not in `bastion-resources.txt` - it must exist before any destroy, and parity forbids a list member in the per-merge apply |
| Q2. Does "widen the list and both gates" mean the list? | technical | Ruled by CTO agent, 2026-11-29: no list change; no-op passes, every other action is refused and pinned by fixtures, both ABORT lines gain a hint, a static test pins the `user_data` reference - `out_of_scope` already refuses them, as the registry gate does |
| Q3. URL delivery | technical | Ruled by CTO agent, 2026-11-29: baked into a 0600 root file, curl through stdin config, URL-shape precondition - registry precedent; the URL only spoofs beats |
| Q4. Beat semantics and numbers | technical | Ruled by CTO agent, 2026-11-29: `/fail` when stale; 60 s timer, period 60, grace 1200, threshold 2700 s, stamp in `/proc/uptime` seconds - withholding would look like host death. #12867 revisits grace |
| Q5. Is the first ping or the new hostname optional at boot? | technical | Ruled by CTO agent, 2026-11-29: ping is not a readiness check; the hostname is a mandatory row - an optional row breaks "a failed lookup never empties the set" |
| Q6. Kernel marker transport | technical | Ruled by CTO agent, 2026-11-29: role row printed `source-not-read`, no marker in this PR, tracked issue with the ratchet kept - the shared ingest token fails ADR-198 leg 3. Re-ruled after the provider schema read: confirmed, descoping stands. `logtail_source` exists but its `token` prints in public plan text (ADR-218, #8124); git-data's out-of-band mint is compliant but needs an owner go and a Doppler value before merge. `source-not-read` becomes `none` (R5) |
| Q6b. The brief and the issue comment ask for the kernel marker and for BOTH census exemptions to go; the plan ships the role row, removes one exemption and tracks the rest | operator (scope) | Default in the plan: the CTO's narrowing (Q6), because the only transports available now break ADR-198 or ADR-218. To deliver the full ask instead, the owner authorizes a bastion-only Better Stack Logs source (minted out of band, as git-data's was), after which the emitter and a second-source reader are built here |
| Q7. Shared collector or bastion-own emitter | technical | Ruled by CTO agent, 2026-11-29: no emitter now; bastion-own with a parity test when it lands - a shared render couples web edits to bastion replaces |
| Q8. How the parity test resolves a replace route | technical | Ruled by CTO agent, 2026-11-29: choice-scoped resolution over parsed `run:` strings, one local `uses:` hop, `!=` refused - the bastion's `-replace` lives in its callee |
| Q9. `arming_pending` and the closing keyword | technical | Ruled by CTO agent, 2026-11-29: `{tracking_issue: 13113, expires: "2027-02-15"}`, `Ref #13113`, record PR closes it - Done-when needs a visible ping |
| Q10. Split the PR? | technical | Ruled by CTO agent, 2026-11-29: one PR - the rows depend on each other |
| Merge freeze on `apps/web-platform/infra/**` (#12931) | operator (priority) | Not asked: the PR stays unqueued until both reads in "Merge Hold" print. Only a typed lift on #12931 naming #13154 ends the hold early |
| Q11. Merge safety | technical | Ruled by CTO agent, 2026-11-29: safe once the freeze lifts, if the heartbeat is confirmed before any bastion dispatch and the #12879 AC13 rehearsal runs before the merge or after that confirmation |
| Q12. Cadence probe role set | technical | Ruled by CTO agent, 2026-11-29: `IGNORED_ROLES` now, tied to the ratchet by a test, flips with the marker issue or #12867 - REQUIRED needs an owner-set cadence |
| Q13. Encryption ledger | technical | Ruled by CTO agent, 2026-11-29: amend the same store row, same expiry, add one connection row - a baked URL trips its `reevaluate_when` |
| (i) Soft-fail the heartbeat's allowlist row? (advisor consult) | technical | Ruled by CTO agent, 2026-11-29: no, mandatory - a refresh soft-fail drops the last good address; a later-reboot lookup failure kills nothing. Flips on one `egress_load` death naming this host |
| (ii) Make the timer enable non-fatal? (advisor consult) | technical | Ruled by CTO agent, 2026-11-29: no, fatal - template or systemd fault, same class as the `bastion-egress.timer` enable |
| Missing stamp after reboot (advisor consult) | technical | Ruled by CTO agent, 2026-11-29: at uptime <= 2700 s send nothing and exit 75; above it `/fail`; malformed or future `/fail` at once - `After=` covers a normal reboot only |
| R1. Conditional ABORT hint | technical | Ruled by CTO agent, 2026-11-29: dropped, amends Q2 - both gates already print the address; remedy goes to the runbook |
| R2. Terraform URL precondition | technical | Ruled by CTO agent, 2026-11-29: dropped, amends Q3 - no heartbeat here has one; the script refuses a bad shape |
| R3. Number of `/fail` reasons | technical | Ruled by CTO agent, 2026-11-29: one, `age_s=<n or unknown>` - the property is stale versus dead |
| R4. Trim Guards 2 and 3 | technical | Ruled by CTO agent, 2026-11-29: yes, conditional on a scratch mutation showing existing coverage - the arms are address-agnostic |
| R5. Reader decode branch | technical | Ruled by CTO agent, 2026-11-29: none - `bastion` with host `-` already reads unknown/none |
| R6. Non-fatal first beat at boot | technical | Ruled by CTO agent, 2026-11-29: yes, warning only on failure - a failed arm is otherwise undiagnosable |
| R7. Job `if` forms accepted by the resolver | technical | Ruled by CTO agent, 2026-11-29: the two real forms, whole-`if` anchored - token matching accepts `!(...)` and `&& false` |
| R8. Stamp path | technical | Ruled by CTO agent, 2026-11-29: `/run/bastion-egress.ok` - nothing creates `/run/soleur` |
| R9. Forced-stale case in the boot rehearsal | technical | Ruled by CTO agent, 2026-11-29: removed - containers share host uptime; the fake-curl suite covers it |
| Deepen: exit codes differ from R6 and the missing-stamp ruling (75 and bare curl rc became 101-106), and the unit gains sandbox directives | technical | Ruled by CTO agent, 2026-11-29: confirm codes 101-106 and every directive, with one amendment: exit 0 only when curl rc is 0 and the code is 2xx, and rc 0 with a code outside 2xx-5xx exits 107 - measured under systemd 255 and curl 8.5.0, an answer 600 with rc 0 read as success |
| Review F1. Split the egress set so only root reaches Better Stack? | technical | Ruled by CTO agent, 2026-11-29: yes, `soleur_egress_beat`, one batch, die before nft if either list is empty; a shared address still reaches `_apt` (header residual) |
| Review F2. Deny the metadata address in the beat unit? | technical | Ruled by CTO agent, 2026-11-29: yes, `IPAddressDeny=169.254.169.254/32`, defence in depth; pinned, no rehearsal probe. Drop it and record why if the rehearsal's beat rows go red |
| Review F3. Should a delivered `/fail` exit non-zero? | technical | Ruled by CTO agent, 2026-11-29: no, exit 0 stays; runbook text, and the stamp is read before the uptime. Flips if one boot sends `/fail` before arming |
| Review F4. Keep the `uptime <= 2700` bound on the missing-stamp silence? | technical | Ruled by CTO agent, 2026-11-29: yes |
| Review F5. Cut the fd reader, the cadence tie, Guard 2 rows or Guard 3 (simplicity seat)? | technical | Ruled by CTO agent, 2026-11-29: cut nothing. Dissent recorded: the simplicity seat holds that Guard 3's clauses duplicate sibling suites. Flips per clause when a committed row shows a named non-Guard-3 test red on the live mutation |
| Review F6. Redact heartbeat URLs in plan output? | technical | Ruled by CTO agent, 2026-11-29: yes, one expression in `tf-redact-random-ids.sh`; it does not rotate the 17 existing URLs |
| Review F7. Run-summary wording | technical | Ruled by CTO agent, 2026-11-29: state-independent, with the status command; AC11 and D5 amended |
| Review F8. How far to pin the dynamic nft batch | technical | Ruled by CTO agent, 2026-11-29: the whole `nft -f -` text exactly, plus a `port set` widener in the lint; extra skuids and `add element` in the baseline were to stay a residual with one issue; review's filing gate (a fix under 100 lines is made inline) replaced the issue with an exact pin of the rendered baseline |
| Review F9. Remedy for a persisting `/fail` | technical | Ruled by CTO agent, 2026-11-29: check the four names, the status pages and a sibling beat first; replace only when all pass and it persists for two more refreshes, because a fresh host dies at `egress_load` on an upstream fault |
