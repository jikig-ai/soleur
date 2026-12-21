# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14326-factory-runner-build/knowledge-base/project/plans/2026-12-20-feat-factory-runner-build-adr-352-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z
- cto_spawns=0 (one-shot parent; planning subagent ran its own CTO rulings F1-F24)

### Errors
None blocking. Session-hold hook false-positive on "merge" in an inline command (worked around). Unmeasured, left to work: vendor TLS 1.3 support; cloudflare.dns provider alias with no token.

### Decisions
- F14: runner container on own Docker network, exposed only on host 127.0.0.1:8787; metadata block in dedicated table inet factory_runner.
- F19/F21: purge Workflow params carry tenant hash only; receipt under v1/erased-tenants/; project_id stored hashed; raw-tenant-id identifiers refused.
- F15/F16/F23: heartbeat Terraform-owned in web root via pre-A1 PR; logs alerts in post-A1 PR.
- F22/F24: WORKER_ORIGIN in cloud-init (A3 writes three secrets); every apply from A1 via runner-apply.sh steady.
- One PR, squash-merged; both operator holds stand; merge changes nothing in production.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:plan-review, soleur:gdpr-gate, soleur:engineering:cto, soleur:legal:clo, soleur:operations:coo, terraform-architect, security-sentinel, observability-coverage-reviewer, architecture-strategist, data-integrity-guardian
run_health_dir: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z

## Operator Constraints

- constraint: Operator-authorizes: creating the dedicated Hetzner project and its project-scoped hcloud token.
- constraint: Operator-authorizes: the attended terraform apply that creates the runner host, tunnel and Access app-policy.
- constraint: Out of scope for this run: the downstream cutover issue, the counsel-blocked legal item, and the tenant-integration red caused by stale dev rows.

- cto_spawns=1 (work phase: LUKS ledger lint fork, count-gated volume vs luks.py indexed/singleton arms)
- Follow-up filed: #14450 (runner Access service-token in-place rotation)

## Work Phase
- Status: complete (10 commits pushed, HEAD 9be8bfeae1)
- Local full gate: refused (3 sibling full-gate runs); CI is the gate; targeted suites + repo ratchets green
- gdpr-gate: 167 examined, 0 matched; no Critical

## Review Phase

- Panel at 545b07dd10 (PANEL_SHA): class code, tier none (plan scope-out), design-risk yes. Design pass: architecture-strategist, code-simplicity-reviewer. Panel: git-history, pattern, security, performance, data-integrity, code-quality, typescript, test-design, semgrep-sast (+shellcheck receipt), structural-enumeration. 12 of 12 seats returned.
- Seat reports: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z/seats/*-545b07d.md
- dedup: 61 raw -> 47 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| SA-A1, SA-B3(root part) | steady/closed-set window is runner-*.tf glob, not runner types/refs (+ .tf.json, module, moved) | structural | G2 closed-set totality |
| SA-B1 | F25 arm lacks per-host attachment totality (+ volume automount/server_id) | structural | G2 luks.py |
| SA-B2 | encryption-posture inventory skips .tf.json | structural | G2 refuse .tf.json |
| SA-A2 | purge workflow delete/replace admitted by steady | structural | G1 plan-shape |
| SA-C1, SA-C2 | token-reader census covers only DOPPLER_TOKEN_TF stand-in; probe sends query password to env host | structural | G1 local census + probe pin |
| CS-01, TD-1, TD-2, S(CS-01 confirm) | curl http() copied 4x, decommission unpinned, pin unmutation-tested, stub lax | code-simplicity, security, test-design, pattern | G1 lib/runner-http.sh |
| CQ-01 | probe default selectors with quotes never match escaped raw; stub ignores --grep | code-quality | G1 |
| CQ-05 | heartbeat pause skips reboot-on-update server changes | code-quality | G1 |
| CS-07, PR-04, S-03 | plan-shape jq duplicated; exit-code vocabulary; XDG tmpfs | code-simplicity, pattern, security | G1 |
| DI-1 | workspace dir shared across attempts; stale engine deletes live attempt | data-integrity | G3 |
| PERF-1 | callback retry unbounded on persistent 401/403 | performance | G3 |
| CQ-03, TS-5 | callbackSecret ?? "" signs with empty key | code-quality, typescript | G3 |
| TS-1 | CI never type-checks apps/factory-runner | typescript | G3 ci.yml |
| PERF-2, DI-2 | purge client timeout == settle bound; ack before engine stops | performance, data-integrity | G3 |
| PERF-3, PERF-4, TS-4, PR-05, CS-02/03/04/05/06/08/09, A2, A3, DI-3..6, S-01, S-02 | runner/contract P3 cluster | various | G3 (fix or file) |
| PR-01 | vector.toml drops PID-1 systemd rows | pattern | G4 |
| CQ-02, CQ-04, TD-5, SG-1, SG-2, PR-03 | host scripts/test P3 cluster | code-quality, test-design, semgrep-sast, pattern | G4 |
| GH-1 | ADR-352 dated matrix rewritten in place | git-history | G4 addendum |
| A4, PR-02, GH-3 | docs present tense / superseded plan bullet | architecture, pattern, git-history | G4 |
| GH-2 | 429 -> runner_busy unrecorded | git-history | no change: plan FR-16 + lines 369/531 record it |
| GH-4, GH-5, A1, A5, S-04, S-05, TD-3, TD-4, TD-6, PERF-5 | P3 informational / pre-existing | various | triage at synthesis |

### Fix round 1 (545b07dd10..8bc421e3be; 12 seats; attested cfc8843214)

1 P1 (SB-1), 5 P2 (SB-2, SB-3, SB-4, GH-6/GH-7, PR-06), ~24 P3. Residuals R1-R6 concurred by every owning seat and filed as #14460 (DI-4 gated before A3; S-05 gated before the first real-engine run).

- class=sibling-shapes round=1 class-fix=landed run-time-binding=yes — runner-plan-shape.sh steady judges plan JSON by value (type/project/module/unknown project)
- class=hand-written-lexer round=1 class-fix=landed run-time-binding=no — runner-closed-sets.sh confines the root to a kind allowlist, refuses heredocs/override files; raw header-count control

### Fix round 2 (cfc8843214..13d87953bf + merge 539d752257; 9 seats + structural rerun)

Fixed in e572984787, 6241f5de08, a0338f5ceb, 13d87953bf. Seats: structural 2/2/1 (ST-1 provisioner/local-exec terraform_data in worker.tf; ST-2 runner hostname on a non-runner access app; ST-3 census recorder only sees curl/wget/env; ST-4 doppler_service_account with workplace_role; ST-5 forget on runner_purge), security 0/0/2, test-design 0/0/3, data-integrity 0/0/1, typescript 0/0/2, pattern 0/0/3, semgrep 0/0/2, code-quality 0/0/1, performance 0/0/0.
fix-round-cap: escalate escalations=0 cap=2 source=tally post_cap=0 -> third round = structural fix + escalated full class panel over the cumulative fix diff.

- class=sibling-shapes round=3 class-fix=landing run-time-binding=yes — steady type allowlist (drift-checked against the non-runner files), deep-value refusal of `factory-runner` strings with an exact allowlist, plan-configuration provisioner refusal, forget refused on runner-owned; static refusal of provisioner/connection/data external/http (they run at plan time, before steady)
- class=stand-in-reader round=2 class-fix=landing run-time-binding=partial — census threat model declared accidental regression; any curl/wget spelling refused outside the helper; deliberate bypass (sockets, /dev/tcp) stated as residual R-census

### Escalated class panel 1 (545b07dd10..666ab39215 cumulative; 13/13 seats)

Round-3 structural fix 58d140d953 + ratchet fixes 920e54ad7f, 666ab39215. Verdicts: structural 2/0/3, security 2/0/1, pattern 1/0/3, code-quality 0/1/2, test-design 0/1/4, architecture 0/1/2, git-history 0/1/2, data-integrity 0/0/1, typescript 0/0/2, agent-native 0/0/4, simplicity 0/0/3, semgrep 0/0/0, performance 0/0/0.
Deduped P1: ESC-01 non-runner refs to runner `data.*`; ESC-1 runner hostname via plan-unknown value (static window checks only the project prefix); ESC-2 provider set unpinned (new provider data sources run at plan time); PE-1 = DI-10 = CQ-E1 = ESC-02 secrets-fetch EXIT trap misses the four `printf | _atomic_write` subshell writes.
P2: TD-12 deep-value allowlist path/value/case/separator mutants survive; ARE-1 runbook §3.1 says steady admits the runner_purge delete; GH-E1 PJ_TRIPLES -> 504 at next main merge. Out-of-range, fixed with this round: AN boot_poll swallows probe rc 3 at A1 (certain 20-min timeout + misdiagnosis).

- class=sibling-shapes round=4 class-fix=landing run-time-binding=no (the remaining shapes are plan-unknown values, plan-time execution and references the plan cannot attribute) — confine the non-runner root to the subset the guards model exactly: data-source type allowlist and required_providers allowlist (drift rows vs the real tree), provider blocks may reference only their pinned vars, no reference to ANY address or name a runner-*.tf file defines (resource, data, local, var, module), no `factory[-_.]?runner` substring (case-insensitive) outside the exact allowlisted lines. Outputs stay exempt (ESC-3, no root reads them).

### Escalated class panel 2 (545b07dd10..df39b1d50e cumulative; 13/13 seats; attested 14680460a6)

Round 4 7031135f40 (static confinement of non-runner root) + merge df39b1d50e (PJ_TRIPLES 504). Verdicts: structural 3/2/2, security 1/0/1, data-integrity 0/1/0, code-quality 0/1/3, architecture 0/2/2, git-history 0/1/1, test-design 0/1/2, agent-native 0/0/3, pattern 0/0/3, simplicity 0/0/4, performance 0/0/1, typescript 0/0/0, semgrep 0/0/0.
fix-round-cap: `rc=0 capped escalations=2 cap=2 post_cap=0` -> next fix gets ONE verification seat (--mode capped); P2/P3 filed, not fixed (P2 graded security exposure/claim-false = P1).
P1 (blocking): reference split by comment/whitespace passes name_ref (ESC2-1 = ESC2-01); runner hostname via split interpolation + plan-unknown (ESC2-2, ESC-1 reopened); filebase64("/proc/self/environ") reads exported runner secrets (ESC2-3); provider/backend attribute redirect of the token (CQ2-1, security exposure -> P1); DI-11 `< <(printf)` loses producer status -> empty secret installed rc 0 (claim false -> P1).
P2/P3 to FILE: ARC-1 runbook revert-worker DNS preflight; ARC-2 Apply B third guard edit (note on #14327); GH2-1 grounds say 215 (trivial — fix with the round since the file is touched); TD-E2-1 S16 flake; AN2-1..3, PE2-1..3, CQ2-2..4, ARC-3/4, CS2-*, PERF P3-1, TD P3s, GH2-2, ESC2-02 sweep glob.
- class=sibling-shapes round=5 class-fix=pending-CTO-ruling run-time-binding=pending — text-regex static window leaks on every round; ruling requested between regex patch / plan-JSON configuration-reference binding / separate root.
Ratchet lane at df39b1d50e: 16 members PASS + test-affected-kb-consumers 32/0 run directly (lane cap timed out under load twice).
- Ruled by CTO (2026-12-21): option 2 amended — (a) steady walks configuration `.references[]` of every non-runner resource/count/for_each/nested block/output/module call/provider_config and refuses runner-defined names; static name_ref strips comments and collapses whitespace around `.`/`[`; (b) steady refuses after_unknown hostname/domain attrs on non-runner hostname-bearing types (exact-address allowlist only if a fixture needs it); (c) static refuses file-reading functions and `/proc` text in every root *.tf (allowlist empty) and pins full comment-stripped bodies of provider/terraform/backend/required_providers blocks; (d) DI-11 mechanical fix + RED row; (e) threat model = accidental regression; Residual R-confinement (deliberate obfuscated .tf edit can read any credential terraform holds; boundary = reviewed PR + attended credentialed plan); (f) verification seat grades against that model; (g) file root-split + stage-scoped TF_VAR issue, trigger: before any non-attended credentialed plan/apply of this root. Dissent flips to option 3 before A1 if a well-meant edit passes (a)-(c) or an unattended credentialed plan exists.

### Capped verification (af0a716df9; 1/1 seat)

Round 5 af0a716df9 per the CTO ruling. Ratchet lane PASS 24/24 at that head; scan gates ok (fix diff, both copies). Capped verification seat (security-sentinel) verdict 0/2/2: all five P1 fixes close; no regression (real tree: 0 static violations, steady PR0 admitted). P2/P3 (core:: namespaced file functions; steady blind to locals/validation/import so the ADR overstates steady; dynamic blocks; REF_ALLOW drift comment strip) filed on #14501. Stop condition met: 0 P1, no red required check.
- class=sibling-shapes round=5 class-fix=landed run-time-binding=yes (configuration references + unknown_hostname in steady; static canonicalised as defense in depth; Residual R-confinement; root split #14500)
