# Decision challenges: CI key custody move (#13786, Ref #12867)

Technical forks raised while planning, each ruled by the CTO agent (binding). No technical question goes to the owner.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Q1 sequencing | technical | Ruled by CTO agent, 2026-12-13: plan and draft now off main, not stacked; nothing merges before #14048; key-set acts only in the web-1 window after #14049 and before J-d. |
| Q2 delegation | technical | Ruled by CTO agent, 2026-12-13: no delegable act; minting the narrow read token is Operator-reserved. |
| A1-A7 design amendments | technical | Ruled by CTO agent, 2026-12-13: M1-M4 split; committed ci-ssh-key.pub via file(); new root is a guarded site; R11 re-pointed to the .pub hash; web-2 via SSH, one bastion rebuild; names soleur-ci-ssh/prd and DOPPLER_TOKEN_CI_SSH. |
| F1-F7 M1 shape | technical | Ruled by CTO agent, 2026-12-13: dispatch-only typed confirm in web-platform-infra-apply; postcondition anchored on path.module; reuse Tier-A cf_api_token (residual on #9294); KEY_ROOTS rows; privileged bucket pair only; directory and state key as planned. |
| R1 re-mint path | technical | Ruled by CTO agent, 2026-12-13: a remint job ships in M3 in infra-privileged, token-only actions; prevent_destroy leaves the token in M3; duration 8760h set in M1. |
| R2 pre-cutover proof | technical | Ruled by CTO agent, 2026-12-13: M2 adds the optional bridge input and a new-credential probe arm; green in all three environments gates the M3 merge. |
| R3 M2 split | technical | Ruled by CTO agent, 2026-12-13: M2 does not split; log markers in M1 and a no-change dispatch after M2. |
| R4 M3 rollback | technical | Ruled by CTO agent, 2026-12-13: writer (d) removal and the bastion rebuild move to M4 so M3 is a plain revert. |
| R5 validate job | technical | Ruled by CTO agent, 2026-12-13: keep the single job; a job outside the environment cannot plan. |
| R6 anchored re-mint refusal | technical | Ruled by CTO agent, 2026-12-13: ships in M1, inert until the .pub is committed; verdicts ci_ssh_key_remint_refused and use_remint_arm. |
| R7 M4 evidence | technical | Ruled by CTO agent, 2026-12-13: the new-credential probe stands in for workspaces-luks-cutover first green; add no-inflight-run scheduled-terraform-drift.yml. |
| S1 R2 endpoint | technical | Ruled by CTO agent, 2026-12-14: Soleur-account endpoint host, the same as git-data-root-key since #14068; not a shrink-test member, CAPS.roots stays 10 - #13199 step 11 made the shared GIT_DATA_ROOT_STATE_AWS_* pair a Soleur-account token and step 8 revoked the legacy pair, so the 2026-12-13 legacy-host ruling (superseded) would fail at init. Dissent: keep a baseline slot so a rollback stays green; rejected, no legacy credential remains. |
| S2 merge triggers | technical | Ruled by CTO agent, 2026-12-13: accept the release and push-apply triggers, state them in the PR body and merge go, and check zero pending drift first. |

## Plan-review round 2

| Item | Class | Ruling |
|---|---|---|
| D1 M4 evidence | technical | Ruled by CTO agent, 2026-12-13: per-environment new-credential probe after M3, one green main push apply, one green scheduled luks-verify after M3; never dispatch a destructive mode for evidence; run gates unchanged. |
| E1 remint vs Access policy | technical | Ruled by CTO agent, 2026-12-13: the new root owns its own non_identity policy (precedence 2) on the existing ssh application, including its own token by reference; remint admits update on it; M2 token-id list dropped; M4 destroys the old token and policy. |
| E2 key roll apply path | technical | Ruled by CTO agent, 2026-12-13: root_authorized_keys becomes for_each over web-1/web-2 in apply-deploy-pipeline-fix.yml with accept/retire lists; M2 appends, M4 retires; triggered by merges via push paths. |
| E3 merge precondition | technical | Ruled by CTO agent, 2026-12-13: M1 merge needs jump-flip-preflight later-act GO; M2-M4 merges and key-set acts need jump_holder_verdict clear and committed holder web-1, recorded under Class R Checks. |
| E4 probe coverage | technical | Ruled by CTO agent, 2026-12-13: new-credential arm proves web-1 root login, web-2 root login via ProxyJump, git-data banner and host key; via-web-2 arm not dispatched between M3 and the bastion rebuild. |
| E5 window end | technical | Ruled by CTO agent, 2026-12-13: pre-act checks plus an M2 suite row that is red when the committed holder is bastion while a roll is in progress; J-d plan gated on M4. |
| E6 key secret restore | technical | Ruled by CTO agent, 2026-12-13: restore job in M3 (create/update of the key secret only, key no-op); M2 verdict ci_ssh_key_secret_missing. |
| E7 inert M1 checks | technical | Ruled by CTO agent, 2026-12-13: anchored refusal and postcondition move to M2 with the .pub; M1 first apply stays inside the web-1 window under the gate. |
| E8 short-circuit | technical | Ruled by CTO agent, 2026-12-13: moot after E7; use try(file(p), null) if a conditional read is ever needed. |
| E9 approvals | technical | Ruled by CTO agent, 2026-12-13: hold 3 wording kept, detail added; one go may name the three probes; hold-1 second dispatch dropped; every dispatch needs a typed go; hold 2 bootstrap script mints and sets the token without printing it. |
| Z1 policy scope | technical | Ruled by CTO agent, 2026-12-13: (work phase) the ssh application and the existing policy are zone-scoped (`tunnel.tf` `zone_id = var.cf_zone_id`), so the new policy is zone-scoped too; add non-sensitive `cf_zone_id` with the main root's two validations, read by one more explicit masked `doppler secrets get CF_ZONE_ID`; a committed literal was rejected (the zone moved once, #12931); reading the old root's output was rejected (state coupling). `duration` ForceNew in provider 4.52.7: unverified (amended 2026-12-13, review V3: `terraform providers schema -json` has no ForceNew field, so it cannot show it). M3 settles it before `remint`, from the v4.52.7 schema source or a recorded plan showing update in-place; until then `prevent_destroy` makes a replacing change fail closed at plan. |
| V1 stale ssh application id | technical | Ruled by CTO agent, 2026-12-13: (review, architecture-strategist dissent from E1) AMEND in M1. The main root's `cloudflare_zero_trust_access_application.ssh` gets `prevent_destroy` (a replace would delete this root's precedence-2 policy; the id has changed once before, 7230394c… in the #6538 baseline). `ci-ssh-key-root/access.tf` reads `data.cloudflare_zero_trust_access_application.ssh` (zone_id, domain `ssh.soleur.ai`) at plan time, and the policy's precondition is now `data…ssh.id == local.ssh_access_application_id`, replacing the UUID-shape check; the literal stays as the reviewed boundary. The suite's adopt census admits exactly that one data block. M4 moves the application into this root or keeps the guard. |
| V2 KEY_ROOTS literal | technical | Ruled by CTO agent, 2026-12-13: (review, code-simplicity dissent from F1–F7) UPHOLD. The hand-kept list pins where the CI key may live; a derived check would admit a third key-holding root with no reviewed edit. The sweep's default-deny gates applies, not custody. |
| V3 `duration` ForceNew evidence | technical | Ruled by CTO agent, 2026-12-13: (review, code-quality dissent on Z1's evidence) AMEND. Marked unverified and moved to M3 (Z1 row amended above). |

## Review findings not applied

- Devex review 8 (one root manifest that every registry derives from): not widened into M1. Filed as #14106 after a duplicate search (2026-12-13).
- Simplicity review F12, second half (exempt M1's first apply from the web-1 window): kept as ruled in E7; the window costs hours.
