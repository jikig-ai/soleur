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
| S1 R2 endpoint | technical | Ruled by CTO agent, 2026-12-13: legacy-account endpoint host as a ruled member of r2-legacy-endpoint-shrink (CAPS.roots 11); moves with git-data-root-key in #13199. |
| S2 merge triggers | technical | Ruled by CTO agent, 2026-12-13: accept the release and push-apply triggers, state them in the PR body and merge go, and check zero pending drift first. |
