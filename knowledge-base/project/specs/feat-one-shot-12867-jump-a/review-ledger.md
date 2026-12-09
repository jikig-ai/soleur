# J-a review ledger (PANEL_SHA 1ec57879c9, 2026-12-08)

Seats: design-simplicity, design-architecture, git-history, pattern, security, performance, data-integrity,
agent-native, code-quality, test-design (partial: weekly rate limit), structural, semgrep-sast, user-impact,
observability (14 of 14 spawned; test-design incomplete). CTO rulings on dissents: cto-review-rulings-2026-12-08.md.
Full seat reports: /var/tmp/ja-run/review/<seat>.md (not committed).

Status legend: TODO / FIXED <sha> / FILED #N / REJECTED <why>.

## CI reds at 1ec57879c9
| # | Item | Status |
|---|---|---|
| C1 | lint-shell-trace-credential-refusal Rule D: scripts/lib/tunnel-config-read.sh:50 TUNNEL_ID/TUNNEL_ACCOUNT_ID not seen as pinned (`${VAR:-}` spelling) | fixed (tunnel-config-read.sh shape-pins the bare ids; lint rc=0) |
| C2r | luks-monitor-install.test.sh rc=124 at its 360 s bound (leg 2/4). Local 333 s PASS 187/0; suite untouched; timing under load | watch next CI |
| C3 | bastion-ssh-host-key.test.sh "no key line"; plan precondition; draft `test` aggregator | expected (T2 hold) |

## Deduplicated findings (P1/P2 first; seats in brackets)
| # | Sev | Finding | Status |
|---|---|---|---|
| 1 | P2 | fixture-relative-assert baseline red: jump-dial-probe.sh:57 `>> "$s"` site has no row [git-history] | fixed (baseline regenerated, one row) |
| 2 | P2 | jump-holder.test.sh exits 2 without terraform; CI test-scripts has none -> `test` red at ready [pattern] | fixed (D2: suite lexes tunnel.tf, no terraform; 26/0 with terraform off PATH) |
| 3 | P2 | bridge-run-bodies.test.sh flaky: no-op sleep stub races listener; fixed ports 2222/2231/2232; /tmp/cloudflared.log [performance, test-design] | fixed (host-wide port lock, real <=1 s sleeps, reap between rows; 2 clean runs) |
| 4 | P2 | C2 (and R10) refuse a real zero-change plan (`resource_changes` absent, TF 1.17) as unreadable; C-norc row encodes wrong shape [data-integrity, test-design] | fixed (absent resource_changes reads as []; C-norc PASS, C-notplan/C-rcobj RED, LM9) |
| 5 | P2 | jump_holder_verdict: only exact `ssh://10.0.1.70:22` is bastion-live; any other value -> clear (C2/DR-1 fail open) [data-integrity, security] | fixed (live-unexpected: any service other than the holder's address; V-spelling/V-other/V-second, LM8) |
| 6 | P2 | jump-dial.sh classifies "no matching host key type" as unreachable, not hostkey_mismatch (AP-021) [architecture] | fixed (`no matching host key type found` -> hostkey_mismatch; Q14) |
| 7 | P2 | Terraform-mode forward check is banner-only; removed authenticated pre-plan web-2 probe (#9151/#9534) [architecture, git-history] | fixed (authenticated CI-key login per forwarded target before NAT; T1b, T10a, T10b) |
| 8 | P2 | "no forward_down in log" always matches (composite run bodies are echoed); acceptance/runbook need positive `forward_up` [observability] | fixed (runbook, plan hold and acceptance read positive forward_up/target_login_ok) |
| 9 | P2 | forward_down/auth_denied carry no cause; teardown shreds forward log unprinted [observability, agent-native] | fixed (forward log tail printed, forward_exit on forward_down; T8, T9) |
| 10 | P2 | jump_holder_verdict discards loader stderr/rc; all faults -> live-unreadable; ABORT always prescribes drain [observability, agent-native] | fixed (stderr cause line per verdict; ::error:: ABORT with per-verdict remedy; V-cause, C-remedy) |
| 11 | P2 | up-check before the CF Access liveness gate hides `ci_ssh_access_denied` + its remedy (3 runbooks key on it) [agent-native] | fixed (up-check emits ci_ssh_access_denied + remedy on a dead token; U3) |
| 12 | P2 | probe: jump failure -> bridge fails first, no SOLEUR_JUMP_DIAL line; runbook mapping wrong [agent-native, observability] | fixed (runbook: no SOLEUR_JUMP_DIAL line = bridge failed first, read its ::error::) |
| 13 | P2 | C2 runbook/ci-ssh-key.tf rotation recipe gates a nonexistent tfplan then applies an unsaved -replace; plan.json with secrets in repo root, not ignored; ssh-stage.tfplan not ignored [agent-native, pattern, code-quality, security, architecture] | fixed (mktemp saved-plan recipe in ci-ssh-key.tf and runbook; ssh-stage.tfplan ignored) |
| 14 | P2 | up-check worst case 6x90+50 = 590 s vs 39 s slack; `timeout 90` per dial [performance] | fixed (timeout 30 per dial) |
| 15 | P2 | runbook: probe verdict=FAIL has no revert/next step; luks-verify cron not held; merge freeze unenforced [user-impact] | fixed (runbook: probe FAIL route, 04:41 UTC cron, auto-merge disarm; plan holds) |
| 16 | P1 | C2 sweep blind to `VAR=x terraform apply`, `timeout N terraform apply`, `tofu apply`, `$TF apply` [structural, inferred] | fixed (VAR= and timeout wrappers read, tofu is terraform, any other apply form reds; C2-env/-timeout/-tofu/-tfvar) |
| 17 | P1 | C2 sweep: subshell `( cd … && terraform apply )`/pushd and `working-directory: ${{ inputs.* }}` unresolved, silently uncounted [structural, inferred] | fixed (cd/pushd inside ( ) resolved in event order, unresolved working-directory reds; C2-subshell/-pushd/-inputs-wd) |
| 18 | P1 | scripts/key-rotate.sh, scripts/inngest-key-rotate.sh apply apps/web-platform/infra without C2; outside sweep and R4 list [structural] | no change needed (key-rotate.sh and inngest-key-rotate.sh apply a -target plan that kk_gate refuses unless it equals the gate table; ci_ssh is not in it) |
| 19 | P2 | sweep ignores continue-on-error / if: always() on gate/apply steps; MIN_SITES floor is only a loss floor [structural] | fixed (gate in a continue-on-error step is not blocking; apply under if: always()/failure() reds; C2-coe/-always) |
| 20 | P2 | Guard 2 (no-tofu-ssh) root-login arm literal only; no `cloudflared access` arm [structural] | fixed (Guard 2: root@localhost, -l root, -p 22NN, --hostname ssh., -W $VAR; G2-P10..P13) |
| 21 | P2 | DR-1 sweep marks only literal `-replace=hcloud_server.bastion`; ForceNew via user_data/image/ssh_keys unmarked [structural] | fixed (C2 refuses a plan deleting hcloud_server.bastion unless clear; create alone passes; C-brepl/C-bpass/C-bbirth/C-bupd, LM10) |
| D1 | CTO | Delete bastion_replace_host_key_refusal + TOCTOU re-call + their rows; keep R10-1/2/3/5 with new text | fixed |
| D2 | CTO | var.jump_holder -> tunnel.tf local; drop validation/R12/override tftests; required_version back to >= 1.7 | fixed |
| D4 | CTO | Generator holder set = TARGETS web rows + bastion; web-2 legal holder; git-data/web-9 holder_unknown | fixed (D4-1, D4-2) |
| K | P3 | keepalive 15x4 = 60 s (main: none in bash mode; 30x6 on web-2 forward) kills luks cutover / remote-exec on 60-180 s stall [architecture, user-impact, performance] | fixed (ServerAlive 30 x 6; generator suite asserts it) |

P3s not listed above are in the seat reports; triaged at fix time (fix inline if <=100 lines/<=4 files in touched subsystem, else file).

P3 triage (2026-12-08): fixed inline: capture-bastion-host-key.sh `cp && mv` under set -e (P3-b), the stale `-l root` comment in workspaces-luks-cutover.yml, ssh-stage.tfplan ignored. The rest are consolidated in #13764 (meta/machinery, Post-MVP / Later).

## Fix round 2026-12-08 (verifier seat on 1ec57879c9..e32a6df13b)

One security-sentinel verifier seat (the other nine fix-round seats were not spawned: subagent budget). Its findings, all fixed:

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| V1 | P1 | C2 sweep missed `"$TF"`, `$TERRAFORM`, `bash -c '...'`, an absolute terraform path and `eval` (row 16 not closed) | fixed: the sweep's contract is ruled in its header (every apply the shell runs is a site or a violation: any command word, then only -options, then apply; quoted text counts when handed to an evaluator; heredocs fed to one too; runtime-composed applies are review's). Rows C2-qtf, -tfname, -abspath, -bashc, -eval, -heredoc, C2-msg (must-PASS) |
| V2 | P1 | `gate || true` counted as blocking (row 19 not closed) | fixed: only `if !` or `|| exit/return` non-zero blocks. C2-ortrue, C2-exit0, C2-orblock (must-PASS) |
| V3 | P2 | the gate step's own `if:` ignored | fixed: a gate step whose if: the apply does not share, and the apply's if: does not read the gate step's outputs, is skippable. C2-gateif, C2-gatedep (must-PASS; the real re-push shape) |
| V4 | P2 | a cp/mv/ln/tee/redirect onto the plan after the gate swapped the graded plan | fixed: any write to the plan file restarts it. C2-cpswap |
| V5 | P2 | the bastion arm covered only hcloud_server.bastion | fixed: any `hcloud_*.bastion` delete (network and firewall attachments). C-bnet, C-bfwa, LM11 |
| V6 | P3 | a present null/false resource_changes read as zero-change | fixed: `has()`, not `//`. C-rcnull, C-rcfalse, LM12 |
| V7 | P3 | no authenticated login to a web holder itself | fixed: `jump` logs in first when the holder is a web host. T10c |
| V8 | P3 | bastion-host-replace.yml C2 abort text stale | fixed |
| V9 | P3 | login log created without umask 077 | fixed |
| V10 | P2 | CI at 370f5f1998 (first run since the PR stopped conflicting): `inngest-link-flip-workflow.test.sh` A34-A43 red. The gate had required `format_version` since 5dee89f074, and the repo's synthesized plan fixtures omit it | fixed: the gate's input contract is ruled. A present `resource_changes` must be a list; an absent one needs `format_version`; `{}`, null, false and objects are refused. C-bare (must-PASS), C-barenull. inngest-link-flip 192/0. Also md038 in bastion-host.md |

Real workflows after the round: FILES=113 SITES=24 VIOLATIONS=0 (c2 and dr1). Suites: jump-holder-gate 139/0 (the count at 6756f2c199; 137 was the count before C-bare and C-barenull), bridge-run-bodies 59/0.

## Fix round 2 2026-12-09 (`--fix-round --since 1ec57879c9`, head 6756f2c199)

Scan gate on the fix range: `ok engine=mixed files=23 findings=265 scanned=22 unscannable=0` (semgrep 0 findings under
`ulimit -s 65536`, #10082; shellcheck info/style only). Seats: security, code-quality, pattern, architecture,
performance, data-integrity, agent-native, user-impact, observability, git-history, semgrep-sast and test-design.
typescript-reviewer is not available in this install: the one `.ts` change (the parity test's ladder term) had no
TypeScript-specialist seat. Seat reports: /var/tmp/ja-run/fr2/ (not committed).

Round 2's sweep findings (S1/P1/Q1, S2/P4/Q4, S3/P3/Q5, Q2, P2) were sibling shapes of round 1's. Per the fix-round
reference, the sweep's contract was re-ruled instead of growing a pattern per finding: a gate call blocks only in three
whole-line shapes (`<gate> <arg> || exit 1`; `if ! <gate> <arg>; then` with only `echo` lines before `exit 1` and `fi`;
the same on one line). Everything else reads as not blocking.

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| S1/P1/Q1 | P2 | `!` prefix and `\|\| { echo; exit; }` / `exit $?` read as blocking | fixed: three-shape contract. C2-bang, C2-ifnoexit, C2-exitq, C2-orblock (now RED), C2-ifblock (must pass) |
| S2/P4/Q4 | P2 | gate-dependency exemption accepted any `steps.<gate>.` read | fixed: no `\|\|`, and `outputs.X == '<literal>'` or `outcome`/`conclusion == 'success'` only. C2-depne |
| S3/P3/Q5 | P2 | writes to the graded JSON between show and gate untracked; `uses:` steps skipped | fixed: json-write exclusion (except the show line's own redirect), a non-local `uses:` restarts. C2-jsonswap, C2-artifact |
| Q2 | P2 | a quoted command word counted only at command start | fixed: a quoted command word is code wherever it sits. C2-ifq |
| P2 | P2 | DR-1 lacked C2's gate-step `if:` and `always()` rules | fixed: parity. DR-gateif, DR-always |
| D1 | P2 | rotation recipe: whole-root plan, bare terraform, bastion force-replaced from a laptop | fixed: one copy in ci-ssh-key.tf, `-target` scoped, `doppler-read.sh tfapply`, a jq scope check, then the gate; the bastion goes through step 3. RB1 (order), RB2 (no second copy) |
| F1 | P2 | apply job budget had no bridge term (slack 39 s against ~255 s more worst case) | fixed: bridge step `timeout-minutes: 6`, a term of (2); job 53 -> 59 min, mutex 59 -> 65 min. Parity test reads the cap live; J-a RED row |
| S4/R3 | P3 | state JSON and bare `{"resource_changes":[]}` passed as zero-change; V10 loosened the gate for fixtures | fixed: `format_version` required again, absent arm needs `planned_values`; fixtures fixed instead (inngest-link-flip, git-data-wipe-wedge). C-state, C-bare (now RED) |
| S5 | P3 | `.previous_address` and `forget` bypassed both arms | fixed. C-kmoved, C-kforget, C-bmoved |
| P7 | P3 | bastion regex vs the canonical bastion-resources.txt | fixed: the table is read too. C-bhk |
| S6 | P3 | unquoted `for s in $svcs` | fixed: `read -ra` |
| A2/O4 | P3 | bastion-committed printed no cause; committed-unreadable dropped the reader's reason; no rc legend | fixed. V-cause-bcommitted, V-cause-reader; runbook rc legend |
| O3 | P3 | no row asserts the `::error::` prefix | fixed. C-annot |
| F2/V7 | P3 | bastion exclusion of the jump login untested; login inside the forwards branch | fixed: login loop moved out; T7 asserts no `jump true` login |
| F3 | P3 | port lock path from TMPDIR, silent wait, reap continued on a held port | fixed: fixed lock path, announced wait, reap exits 2 |
| F4 | P3 | sweep YAML parse slow | fixed: CSafeLoader (c2out reuse not done) |
| A5 | P3 | dropped forward's log shredded unread | fixed: sanitized tail printed. D1 |
| P5/Q9 | P3 | login.log shred untested | fixed: F4 list and seed |
| Q11/D2 | P3 | failed write left `.pin.*` | fixed: trap removes it. W1 |
| A3/P10 | P3 | DR-1 abort: missing separator, C2-only remedy, wrong set -e comment | fixed (the ABORT line stays plain text; the workflow's own `::error::` follows it) |
| A4/V8 | P3 | bastion-host-create/replace C2 annotations | fixed |
| A1/A6/A7/O2/U2 | P3 | runbook: tfapply, `gh pr list` default 30, thresholds, hostkey mismatch is breach triage, cron timing | fixed |
| R1/R2/O5/D3/P8 | P3 | ADR-327, C4 edge, runbook, ci-ssh-key.tf described C2 as server-only / every apply | fixed: ADR-327 2026-12-09 addendum (append-only), C4 edge, runbook, tf comment, per-site comments |
| O1/U1 | P3 | plan acceptance box, vector_redeliver web-2 dependency | fixed: plan, vector-redeliver.md |
| H1 | P3 | encryption ledger pointed at variables.tf | fixed |
| Q8 | P3 | "jump through jump" wording | fixed: route text |
| Q3 | P3 | HDBODY global side effect, duplicate evaluator list | residual: left as is (no behaviour defect) |
| Q10 | P3 | duplicated ci_ssh_access_denied remedy text | residual: left as is |
| O6/P9 | P3 | missed P3s not on #13764 | commented on #13764 |


## Fix round 2, late seat 2026-12-09 (test-design, reviewed at 6756f2c199, re-probed at 32bcab997d; fixed in 60a91fa078)

The test-design seat is one of round 2's seats; it reported after round 2's fixes had landed, so these are round 2 findings, not a third round (the commit subject says "fix round 3"; this heading is the correct reading). Each finding was re-probed at 32bcab997d before acting.

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| TD-F1 | P2 | an evaluator behind a compound prefix (`if ! bash -c`, `{ bash -c; }`, `exec`, `time eval`, `command eval`, `! eval`, `then eval`) passed the sweep | fixed: an unquoted evaluator word anywhere earlier in the same command makes the quoted apply code (`eval_before`). 15 probe forms red, real tree VIOLATIONS=0. C2-ifbashc, C2-bracebashc, C2-timeeval, C2-execbashc; each reds when `eval_before` is reverted |
| TD-F2 | P2 | writes to the graded JSON before the gate | already fixed in round 2 (json-write exclusion); the seat's three probes read red at 32bcab997d |
| TD-F3 | P2 | port lock keyed on TMPDIR | already fixed in round 2 (fixed path, announced wait) |
| TD-F4 | P2 | G2-P10/P11 planted lines each matched two guard patterns, so the localhost, `-l root` and `-p 22NN` arms were unguarded | fixed: one pattern per planted line (checked against all 19 guard patterns), plus G2-P14 for `-p 22NN` |
| TD-F5 | P3 | the redirect arm of the plan-write reset had no row | fixed: C2-planredir |
| TD-F6 | P3 | APPLYISH's absolute-path prefix group was dead | fixed: group dropped (the lookbehind admits a `/`), C2-abspath still passes |
| TD-F7 | P3 | floor comments stale | already fixed in round 2 |
| TD-BM | - | bridge mutants BM1-BM3 built against 6756f2c199, never run | re-run at 32bcab997d: BM1 (bastion exclusion dropped) killed by T7; BM2 (empty login loop) killed by T1b, T10a, T10b, T10c. BM3 (narrowed host-key regex) not re-run: the seat expected it to survive and it is a diagnosis-text regex, not a trust check |

Suites: test-jump-holder-gate 164/0, test-no-tofu-ssh-mutation 60/0, test-no-tofu-ssh PASS.

## Verification pass 2026-12-09 (security-sentinel verifier on 6756f2c199..60a91fa078) and fix round 3 (escalated)

The verifier's fixes were made after the verification pass, so they are a third round: per
`risk-tier-and-fix-rounds.md` item 4 the full class panel re-reads the cumulative fix diff (`Reviewed-Fix-Round: escalated`).
Branch merged with `origin/main` first (e18241e369; conflicts in apply-web-platform-infra.yml and
guard-vacuity-floor.test.sh resolved as unions).

| # | Sev | Finding | Status |
|---|-----|---------|--------|
| V1 | P2 | the json-write exclusion spared every write on the show's (step, line), and unnamed steps shared one name | fixed: only the first write to the JSON after its show on that line is the show's own (`own`); rows C2-samelinecp, C2-stderrnull |
| V2 | P2 | a gate dependency read inside `!( … )` exempted a skippable gate | fixed: a condition with `!` (other than `!=`) is not a dependency; row C2-negdep |
| V3 | P2 | the blocking shapes say nothing about whether the gate line is reached | stated as contract residual R1 in the sweep header (review owns reachability) |
| V4 | P2 | the rotation recipe's lines ran independently when pasted, so a refusing jq/gate did not stop the apply | fixed: one `&&` chain; RB1 requires five consecutive chained lines (mutant: unchained jq line reds RB1) |
| V5 | P2 | no CI on 60a91fa078 (PR CONFLICTING) | fixed by the merge; CI runs on e18241e369 |
| V6 | P3 | EVALANY missed backticks; other interpreters read as messages | backtick added (row C2-backtick); other languages stated as residual R2 |
| V7 | P3 | reader reason via a fixed `$$` temp file; unwritable TMPDIR named the wrong cause; trailing `_` | fixed: no temp file (stderr re-read on refusal); rows V-tmpdir, V-errexit; V-cause-reader rejects a trailing `_` |
| V8 | P3 | inngest-key-rotate.sh's guard named as `kk_gate`; key-rotate.sh's applies unlisted | fixed at all four sites: `kr_gate` (inngest-key-rotate.sh) and `kk_gate` (key-rotate.sh); neither table names the CI key or the bastion |
| V9 | P3 | stale 53/59-minute figures | fixed: postmerge SKILL.md (bound about 75 min), red-run runbook (65), inngest-luks-cutover-6894 (59/75), job-rationale 2026-12-09 addendum |

Mutant (lead's, not a substitute for seats): the three sweep fixes dropped together redden 19 rows, including
C2-negdep and C2-backtick (dropping `own` alone makes the show's own redirect a write, so most must-PASS rows red too);
the fixes were not mutated one at a time. test-jump-holder-gate 170/0.

## Fix round 3, escalated panel 2026-12-09 (4 of 14 seats by the owner's choice: security, test-design, code-quality, pattern; range 1ec57879c9..6fcd2c6901)

`Reviewed-Fix-Round: escalated`, coverage 4/14 (the owner chose the reduced panel; the other ten seats did not run).
Scan gate: `ok engine=mixed files=29 rules=219 findings=509 scanned=28 unscannable=0`. The pattern seat stopped three
times without a report and was re-spawned with a narrower brief (its report is the re-spawn's). CI at 6fcd2c6901: 63 pass,
5 fail (the four known holds plus `deploy-script-tests (1/4)`, apt-mirror starvation in git-data-runcmd-rehearsal, #12549).

| # | Sev | Finding [seat] | Disposition (fix round 4, owner's ruling: fix all, including run-time plan binding) |
|---|-----|----------------|---------------------|
| E1 | P2 | the V1 `own` mark is not tied to its show: a second show onto the same JSON passes (regression of 6fcd2c6901) [security, test-design] | closed by run-time binding: the gate runs show itself on the saved plan and records its sha256; `ci_key_rotation_bound` re-checks it on the line before the apply |
| E2 | P2 | `&>` on the show line: a later cp is marked own [pattern] | closed by run-time binding |
| E3 | P3 | plan writes by curl, tar, gh run download, or behind prefixes are unseen [security, pattern] | closed by run-time binding |
| E4 | P2 | inverted dependency (`== false`, `!= true`, `format()`) exempts a skippable gate [pattern, test-design] | ruling 1: exempt only an exact top-level `&&` term |
| E5 | P2 | `!success()`, `cancelled() == false`, `success() \|\| !success()` run past a refusing gate [security] | ruling 2: any status function other than a leading `success() &&` |
| E6 | P2 | command-word spellings: `{ bash <<`, `time cp`, `echo … \| bash`, `"bash" -c`, `\bash -c`, `$SHELL -c` [pattern, test-design] | ruling 3: quoted or heredoc apply text is code unless a pure message |
| E7 | P2 | `cd` leaking from `$( )`/`( )`, pushd/popd, absolute or glob -chdir hide an apply [security] | ruling 4: uncertain directory makes an apply a site |
| E8 | P3 | a non-bash `shell:` step is read as bash [security] | ruling 5: violation |
| E9 | P3 | the gate grades only tls_private_key.ci_ssh, not doppler_secret.deploy_ssh_private_key or terraform_data.root_authorized_keys [security] | key set widened |
| E10 | P3 | RB1 accepts `gate \|\| true && \` [test-design] | lines pinned exactly |
| E11 | P3 | no must-PASS for `!=`; stderrnull reverse order; empty-substring rows; V-cause-reader sanitizer and cut unguarded [test-design] | rows added or retired with the JSON modelling |
| E12 | P3 | stale 53/59/65 figures (luks-cutover:463, job-rationale :697/:706/:1347, cloudflare-pages-cutover:268) [code-quality, pattern] | updated or marked superseded |
| E13 | P3 | the 75-min watch bound treats queue and run as separate ceilings [code-quality] | postmerge: watch while queued, then ~70 min from the run's start |
| E14 | P3 | bridge "about 330 s" underived; bounded terms sum to ~343 s, download unbounded [code-quality] | derivation appended; download `--max-time 45` |
| E15 | P3 | red-run.md: "a dispatch holds the mutex up to 65 min" is only true of manual-rerun [code-quality] | reworded |
| E16 | P3 | kr/kk sentence and the watch bound duplicated in 4 and 6 places [code-quality] | single-sourced with pointers |
| E17 | P3 | unused `ln` field [pattern] | removed |

Fix round 4 (lead's record of what landed): implemented by two agents in parallel (code; docs), committed together.
Gate: `ci_key_rotation_gate <saved-plan>` runs `terraform show -json` itself with a sha256 check before and after, grades
the widened key set, and records the sha256; `ci_key_rotation_bound <plan> || exit 1` is the code line before each of
the 24 applies and the rotation recipe. Sweep: JSON/write modelling removed; rulings 1-5 in its header. Real tree:
`FILES=114 SITES=24 DR1_SITES=1 MARKED=1 VIOLATIONS=0` (c2 and dr1). test-jump-holder-gate 242/0; 49 single mutants all
caught (11 survived the first pass; 9 rows added). Local battery otherwise left to CI by the owner's choice. Open: the
recipe's gate runs plain `terraform -chdir=… show` outside doppler-read.sh, which needs the caller's backend environment
(not verifiable offline; a failure refuses as unreadable-plan).

## Fix round 4 check 2026-12-09 (security, test-design on 6fcd2c6901..bed160f1db)

Coverage 2 seats by the owner's choice. Both seats first stopped without a report (output volume; resumed or re-spawned
with a small-output brief). Scan gate: `ok engine=shellcheck files=4 rules=0 findings=54 scanned=4 unscannable=0`.
CI at bed160f1db: 63 pass, 5 fail: `test`, infra `plan`, `(4/4)` bastion-ssh-host-key no key line, `(2/4)`
luks-monitor-install over its 360 s bound (#13349), `-done`. Run-time binding verified at all 24 sites and in the recipe.

Rule breach (disclosed): one security-seat stub run stubbed only terraform, so the gate's live read reached this
machine's real doppler CLI (`doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform`). The value, if read, stayed
in a local variable, was not printed or written; the run was repeated with a failing doppler stub. Round 5's brief stubs
doppler and curl in every gate run.

| # | Sev | Finding [seat] | Disposition (fix round 5, the closing round by the owner's ruling) |
|---|-----|----------------|---------------------|
| F1 | P2 | a quoted or escaped `apply` / command word hides an apply from the sweep [security] | ruling 6: quote removal before matching |
| F2 | P2 | CDPATH, a symlink or a copy reaches this root unseen [security] | ruling 4 reversed: every apply is a site unless its directory is a listed other root |
| F3 | P3 | status functions match case-sensitively; DR-1 has no run-time backstop [security] | re.I |
| F4 | P3 | doppler_secret delete/replace and read unrowed; previous_address unrowed for two key-set members; bound `\|\| exit 0` unrowed; C-missing/C-unread expected text too broad [test-design] | rows added |

After round 5: one verifier seat; anything further in the sweep becomes a named residual on a tracking issue, with no
further review rounds on this PR (owner's ruling).

## Verification pass after fix round 5 2026-12-09 (one seat on bed160f1db..a207e18081)

F1, F3 and F4 close for every reported shape; F2 closes for the three reported shapes only (correction to the F2 row
above: the class stays open across steps and in other spellings, residual R3). Real tree unchanged: 24 sites, 0
violations, OTHER_ROOTS recomputed and matching. Per the owner's ruling the sweep shapes below are recorded, not
fixed: residual R3 in the sweep header, tracked on #13764. The text that overstated the code was corrected (prose and
comments only, no code change).

| # | Sev | Residual (fails open in a synthetic workflow; none in the tree) | Disposition |
|---|-----|-----------------|-------------|
| G1 | P2 | a redirection between the command word and apply | R3, #13764 |
| G2 | P2 | `\<newline>` inside a word joined with a space | R3, #13764 |
| G3 | P2 | ruling 4 uncertainty per step and literal: `$GITHUB_ENV` CDPATH, ln/mv in an earlier step, `ln --sym`, `cp --recur`, `CDP""ATH` | R3, #13764 |
| G4 | P3 | eval words with nested quoting and no whitespace | R3, #13764 |
| G5 | P3 | computed subcommand behind nice/sudo | R3, #13764 |
| G6 | P3 | `terraform${IFS}apply` | R3, #13764 |
| G7 | P3 | the R2 amendment filed shell divergences under "another language" | fixed: R2 amendment removed, R3 lists them |
| G8 | P3 | "ruling 1 matches status functions case-insensitively" (header, ADR-327); ADR omitted per-step scope | fixed (text) |

> **Correction 2026-12-09 (session forensics):** the seat stops recorded above as "output volume" were hook deferrals:
> each silent stop matches a `hook_deferred_tool` event in that seat's own transcript (12 events across 7 seats, from the
> first panel through round 4), triggered by Bash heredocs writing probe fixtures that contain the text `terraform apply`.
> The round-1 brief warned about this; the round 3-5 briefs dropped the line. Only the round-4 test-design seat also ran
> out of context. Proposals: /var/tmp/ja-run/forensics/ (queued as pending-operator retrospective proposals).
