# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-02-feat-bastion-host-edit-pr-b-hostkey-proof-plan.md
- Status: complete
- cto_spawns=2 (stage-3/per-line ruling with one continuation amendment; planner's F1-F4 batch)

### Errors
- Collision pre-check exit 10 named #13417 (session A, since merged) and #13428 (this PR); neither touched.
- IaC write-guard blocked a prose systemctl/etc-systemd path; reworded.
- technical-ruling-gate failed on misplaced plan-author rows and operator category spelling; fixed, 16 rows pass.
- Planner left BASELINE_DECLARED_PROBES unbumped (G1 red); bumped 104 -> 105 in Phase 0 like PR A does.

### Decisions
- Stage 3: #12880 decided (7338248949); host-key proof design ruled on #12880 (7360545736, amended 7360579857).
- B0 withdrawn (PR A #13376 already base64gzip); #13414 lands before B.
- Phase 0 now (files outside PR A's diff); Phases 1-6 after PR A merges and B rebases.
- F1-F4 ruled by CTO in planning (heartbeat /fail paging, one connector input row, gate refuses without armed marker, Requires nftables / Wants bastion-egress).
- Earliest merge 2026-12-16T01:41:49Z; merge and replace each need the owner's typed go.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, soleur:product:cpo, gdpr-gate, review seats (see plan).

## Work Phase (Phase 0 only)
- Status: Phase 0 complete (2c81bed8f4, 80e32d35fa, pushed); Phases 1-6 blocked on #13376 merging and #13414 landing.
- Suites: mutation 53/0, parity 9/0 (both rc 1 before the script existed); 13/13 SUT mutants killed;
  bastion.test.sh 225/0 here and 272/0 at #13376 head 575cdacff0; web-hosts-generic 79/0.
- Spike: nftables 1.0.9 header prints `priority filter`; sandboxed read and bootcmd unit deferred (need systemd PID 1).
- Deviation (recorded in plan): unknown script mode exits 64; verdict file 0644.
- Not run: review, compound, ship, merge (held by design).

## Work Phase (Phases 1-4, 2026-12-05)
- Commits: ec5eeccb35, 7873051735 (pushed); d69ab0c889, 61727431f4 (LOCAL, not pushed: the rehearsal suite's render map lacks the five new template inputs, so a push would red CI until 3.2 lands).
- Green: bastion.test.sh 388/0 (floor 386+2*NFT); tftest bastion-jump-locals 5/5; terraform-target-parity 470/0; cloud-init-user-data-size 88/0; heartbeat-reprovision-parity 49/0; soleur-host-bootstrap-observability 169/0; guard-vacuity-floor 32/0 (proof suites promoted); web-hosts-generic (IP_CEIL 318).
- Next: 3.2 bastion-runcmd-rehearsal.test.sh (render() inputs, scripts_raw + B1 sha256 now four scripts incl. bastion-hostkey-proof.sh, ssh_masked -> ssh_hostkey/ssh_listen literals at the selftest rows, HEALTHY_TRAIL/REBOOT_TRAIL, healthy_rk, rows B1 B1-C ORD HK RL RB RB-G RB-M F1 SL B2 JF; reboot rows as successive restarts of ONE container). Open risk: Match block end-of-include on OpenSSH 9.6, verify with sshd -T -C in B1. Then 3.3, 5.x, 6.x, 7.x.

## Work Phase (3.2, 5.2, 5.3, 6.x, 2026-12-05 continued)
- Measured design fix: a bootcmd `mask` of ssh.socket alone leaves ssh.service.requires/ssh.socket (its RequiredBy=), so every ssh.service start fails "Unit ssh.socket is masked" and every healthy boot dies at ssh_listen (first rehearsal run). bootcmd now unmasks, disables --now and masks ssh.socket each boot (disable ignores a masked unit, measured); lint BOOT_SOCKET + bastion.test.sh G1-8b pin it.
- Measured: RB-G's refusals stop at StartLimitBurst (5) with the unit failed and Result=exit-code (never start-limit-hit); the assert reads refusals == burst and the start-limit journal line.
- Rehearsal harness: jf.sh puts B on the host-side veths (container arp_ignore=1); predicate before_fatal (+3 self-tests) for SL/SL-G; STATIC 116, MIN 237.
- Template: the ready event's detail now carries ssh_socket_at_bootcmd=<state> (the plan promised it; nothing read the file).
- Green: bastion.test.sh 389/0 (floor 387+2*NFT); rehearsal static arm 116/0; run 2 231/234 (the 3 reds fixed above); size 88/0 (stored 25,648 B, model 24,604, bracket 26,100/22,600); ledger lint PASS + suite 139/0; c4-count-parity PASS. ORD fact: ssh_after_bootcmd=yes unit=cloud-init.service.
- Open: vitest C4 suites (worktree lacks vitest); full rehearsal run 3; rebase on main; push; review.

## Operator Constraints
- No SSH. No git stash. Ref #12867, never Closes. Do not touch #13417, PR A (#13376/#13157) or the grace PR. No bastion replace dispatch.
- Every production dispatch needs the owner's typed go naming the exact command.
- Do not merge B before the 14-day/50-execution window (2026-12-16T01:41:49Z) and the grace PR merged; then soleur:review and the owner's merge go naming push apply, app release and production deploy.
- Suites run detached with exit-code files.
