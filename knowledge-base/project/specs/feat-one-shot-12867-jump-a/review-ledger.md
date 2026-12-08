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
