# J-a review ledger (PANEL_SHA 1ec57879c9, 2026-12-08)

Seats: design-simplicity, design-architecture, git-history, pattern, security, performance, data-integrity,
agent-native, code-quality, test-design (partial: weekly rate limit), structural, semgrep-sast, user-impact,
observability (14 of 14 spawned; test-design incomplete). CTO rulings on dissents: cto-review-rulings-2026-12-08.md.
Full seat reports: /var/tmp/ja-run/review/<seat>.md (not committed).

Status legend: TODO / FIXED <sha> / FILED #N / REJECTED <why>.

## CI reds at 1ec57879c9
| # | Item | Status |
|---|---|---|
| C1 | lint-shell-trace-credential-refusal Rule D: scripts/lib/tunnel-config-read.sh:50 TUNNEL_ID/TUNNEL_ACCOUNT_ID not seen as pinned (`${VAR:-}` spelling) | TODO |
| C2r | luks-monitor-install.test.sh rc=124 at its 360 s bound (leg 2/4). Local 333 s PASS 187/0; suite untouched; timing under load | watch next CI |
| C3 | bastion-ssh-host-key.test.sh "no key line"; plan precondition; draft `test` aggregator | expected (T2 hold) |

## Deduplicated findings (P1/P2 first; seats in brackets)
| # | Sev | Finding | Status |
|---|---|---|---|
| 1 | P2 | fixture-relative-assert baseline red: jump-dial-probe.sh:57 `>> "$s"` site has no row [git-history] | TODO |
| 2 | P2 | jump-holder.test.sh exits 2 without terraform; CI test-scripts has none -> `test` red at ready [pattern] | TODO |
| 3 | P2 | bridge-run-bodies.test.sh flaky: no-op sleep stub races listener; fixed ports 2222/2231/2232; /tmp/cloudflared.log [performance, test-design] | TODO |
| 4 | P2 | C2 (and R10) refuse a real zero-change plan (`resource_changes` absent, TF 1.17) as unreadable; C-norc row encodes wrong shape [data-integrity, test-design] | TODO |
| 5 | P2 | jump_holder_verdict: only exact `ssh://10.0.1.70:22` is bastion-live; any other value -> clear (C2/DR-1 fail open) [data-integrity, security] | TODO |
| 6 | P2 | jump-dial.sh classifies "no matching host key type" as unreachable, not hostkey_mismatch (AP-021) [architecture] | TODO |
| 7 | P2 | Terraform-mode forward check is banner-only; removed authenticated pre-plan web-2 probe (#9151/#9534) [architecture, git-history] | TODO |
| 8 | P2 | "no forward_down in log" always matches (composite run bodies are echoed); acceptance/runbook need positive `forward_up` [observability] | TODO |
| 9 | P2 | forward_down/auth_denied carry no cause; teardown shreds forward log unprinted [observability, agent-native] | TODO |
| 10 | P2 | jump_holder_verdict discards loader stderr/rc; all faults -> live-unreadable; ABORT always prescribes drain [observability, agent-native] | TODO |
| 11 | P2 | up-check before the CF Access liveness gate hides `ci_ssh_access_denied` + its remedy (3 runbooks key on it) [agent-native] | TODO |
| 12 | P2 | probe: jump failure -> bridge fails first, no SOLEUR_JUMP_DIAL line; runbook mapping wrong [agent-native, observability] | TODO |
| 13 | P2 | C2 runbook/ci-ssh-key.tf rotation recipe gates a nonexistent tfplan then applies an unsaved -replace; plan.json with secrets in repo root, not ignored; ssh-stage.tfplan not ignored [agent-native, pattern, code-quality, security, architecture] | TODO |
| 14 | P2 | up-check worst case 6x90+50 = 590 s vs 39 s slack; `timeout 90` per dial [performance] | TODO |
| 15 | P2 | runbook: probe verdict=FAIL has no revert/next step; luks-verify cron not held; merge freeze unenforced [user-impact] | TODO |
| 16 | P1 | C2 sweep blind to `VAR=x terraform apply`, `timeout N terraform apply`, `tofu apply`, `$TF apply` [structural, inferred] | TODO verify |
| 17 | P1 | C2 sweep: subshell `( cd … && terraform apply )`/pushd and `working-directory: ${{ inputs.* }}` unresolved, silently uncounted [structural, inferred] | TODO verify |
| 18 | P1 | scripts/key-rotate.sh, scripts/inngest-key-rotate.sh apply apps/web-platform/infra without C2; outside sweep and R4 list [structural] | TODO verify |
| 19 | P2 | sweep ignores continue-on-error / if: always() on gate/apply steps; MIN_SITES floor is only a loss floor [structural] | TODO |
| 20 | P2 | Guard 2 (no-tofu-ssh) root-login arm literal only; no `cloudflared access` arm [structural] | TODO |
| 21 | P2 | DR-1 sweep marks only literal `-replace=hcloud_server.bastion`; ForceNew via user_data/image/ssh_keys unmarked [structural] | TODO |
| D1 | CTO | Delete bastion_replace_host_key_refusal + TOCTOU re-call + their rows; keep R10-1/2/3/5 with new text | TODO |
| D2 | CTO | var.jump_holder -> tunnel.tf local; drop validation/R12/override tftests; required_version back to >= 1.7 | TODO |
| D4 | CTO | Generator holder set = TARGETS web rows + bastion; web-2 legal holder; git-data/web-9 holder_unknown | TODO |
| K | P3 | keepalive 15x4 = 60 s (main: none in bash mode; 30x6 on web-2 forward) kills luks cutover / remote-exec on 60-180 s stall [architecture, user-impact, performance] | TODO |

P3s not listed above are in the seat reports; triaged at fix time (fix inline if <=100 lines/<=4 files in touched subsystem, else file).
