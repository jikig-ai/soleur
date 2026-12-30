## Design ruling for #14331

Ruled by CTO agent, 2026-12-28 (read-only, on main `19a5a7861e`). `.tf` paths are under `apps/web-platform/infra/`.

### 1. Path: remove the branch-readable read on the shared state bucket

The Tier-A pair loses its read on `soleur-terraform-state` completely. Only two states move, to a new bucket `soleur-terraform-state-pr-readable`: `web-platform/sentry` and `rundevoo-run`, because two required pull-request checks plan against them. Tier A gets a new Object Read pair for that bucket only, under the same `AWS_*` names, and the old pair is revoked. The web-platform state does not move, and no resource is evicted under ADR-320 2a or 2b.

- Evicting only the tokens leaves about 30 other generated secrets in the same state, among them the Redis LUKS passphrase and the TLS, signing and event keys.
- Moving only the web-platform state leaves the factory-orchestrator state readable (7 `random_password`, 2 Access service tokens).
- The two moved states add little: Tier A already holds the matching Sentry and Cloudflare tokens. Both can be rebuilt by import. The web-platform state cannot.

**Dissent:** this adds a fourth class of state bucket. Without the two pre-merge destroy checks, removing the read alone would be simpler.

### 2. Pull-request plan

- `infra-validation.yml` job `plan` compares base and head without state for every root that is not on the PR-readable bucket. It posts addresses added, addresses removed and names of changed attributes, never values or plan JSON. If a cold plan cannot evaluate a root, that root gets `terraform validate` plus a static address list, never a state read.
- `sentry-destroy-required` and `rundevoo-destroy-required` keep their full plan and gate.
- `plan` is not a required check. The two destroy checks are (ruleset 14145388).

**Dissent:** a change that forces a replace no longer shows before merge. The apply on main stops it, but main is then red.

### 3. Rotation, only after the old Tier-A pair is proven dead

1. The Tier-A state pair (this is the closure itself).
2. The Tier-B `TF_STATE_AWS_*` pair, which must cover both buckets.
3. `inngest_cutover_write`, by rename with `create_before_destroy`, then its relay.
4. `inngest_flip_read`, in the same PR, then its relay.
5. `inngest` and `inngest_flip`, both replaced inside the #14370 host replace. Never replace either alone: the running host would lose its credential.

Not rotated in this work:

- **LUKS passphrase:** it opens the only copy of the queue and has no rotation route today. Handle it under #9927 after #14370, by adding and proving a second key slot. Never `-replace` the `random_password`.
- **Signing and event keys:** the same values are in `soleur/prd`, so new ones would be branch-readable at once.
- **TLS key and Redis password:** a mistimed change breaks the link or the running host.

**Dissent:** anyone who copied the boot or flip token earlier can use it until #14370 runs. Evidence of actual use would bring the host replace forward.

### 4. "Finished before #14370"

All of these are recorded here before that dispatch, and by 2027-03-13:

- [ ] The old Tier-A pair is refused everywhere. The new one gets 403 on the shared and privileged buckets and 200 on the PR-readable one.
- [ ] The Sentry, rundevoo and web-platform applies each show 0/0/0 after the move.
- [ ] `inngest_cutover_write` and `inngest_flip_read` are rotated and relayed, and the old tokens are gone from Doppler.
- [ ] PR E is merged, and a `plan_only` rehearsal shows both host tokens replaced with the gate passing.
- [ ] The close criterion of #14370 names the two host-token rotations.
- [ ] The follow-up issues of section 8 are filed.

Only the `inngest` and `inngest_flip` rotations may ride on the #14370 dispatch. If #14370 has not run by 2027-03-13, the two old host tokens go to the owner as a dated acceptance.

### 5. The other 11 `doppler_service_token` resources

All 11 fall under ADR-320 decision 1. The path closes the state route for all of them. They are not rotated here.

| Address | After closure |
|---|---|
| `registry`, `webhook_tls_web` | closed |
| `workspaces_luks_fresh_boot` | token closed; recorded as unused |
| `git_data`, `workspaces_luks_fresh_boot_web` | token closed; config still readable through the drift map |
| `web_probes` | token closed; config still readable through `DOPPLER_TOKEN_PRD` |
| `workspaces_luks`, `workspaces_luks_marker_write`, `web_arm_write`, `kb_drift`, `token_drift` | still readable through their own repo secret |

### 6. Order of work

| Step | Contents | Owner's typed go |
|---|---|---|
| PR A | Stateless PR plan; both token relays and the keyward preflight read state with the Tier-B pair; the write relay moves out of the archive; ADR-241 and ADR-320 amendments | no |
| PR B | The empty PR-readable bucket, with `prevent_destroy` | no |
| O1 | Mint both pairs; store and canary the Tier-B one | yes |
| O2 | Pause the Sentry and rundevoo applies and the drift run; copy both states; prove equal sha256, lineage and serial; swap the Tier-A pair | yes |
| PR C | Backend literals of both roots and the web root's Sentry state reader; the ADR-320 gate. Same sitting as O2 | yes |
| O3 | Revoke the old Tier-A pair, then the old Tier-B pair | yes |
| PR D | Rename the two CI tokens (2 added, 2 destroyed) | yes |
| O4 | Both relays, straight after PR D | yes, one per relay stage |
| PR E | Both host tokens in the host-replace dispatch, required by its gate; ADR status changes | no for the merge; yes for the `plan_only` dispatch |

- O2: prove the copy before PR C merges. A missing Sentry output falls back to an empty DSN, which could change the bastion's boot data.
- O3: first check whether `SOLEUR_R2_STATE_*` (cf-sandbox-trial) is the same token as the old Tier-B pair.
- PR D: `[ack-destroy]` releases every pending delete in the push, so follow the queue rule.
- #13118 and #13430 follow PR E.

### 7. Gate for ADR-320 decision 4

PR C carries it, inside a suite that a required check already runs: only the two roots may use the PR-readable bucket, they may contain only allow-listed resource types, and no job without a main-only environment may name a Tier-B state credential. ADR-320 becomes `adopting` in PR C. In PR E, after the O3 proof, it becomes `accepted` and ADR-241 R2 is closed.

### 8. What a branch can still read afterwards

- Every `soleur` config through `DOPPLER_TOKEN_DRIFT_MAP` (own issue).
- `soleur/prd` through `DOPPLER_TOKEN_PRD` and its siblings (own issue; the signing and event key rotation belongs there).
- Values exposed in state before the closure stay known to anyone who copied them (own issue: rotate or not, value by value).
- The legacy copies stay until #14140. The #13199 record says both legacy key pairs were revoked and refused on 2026-12-15; this was not re-probed.

### Not verified

- Whether a cold plan of the web-platform root succeeds. PR A measures it.
- Whether `SOLEUR_R2_STATE_*` equals the Tier-B pair.
- The destroy order in the combined host and token replace.
- Whether anyone ever copied an exposed value.

Ref #12158, Ref #9927, Ref #10390, Ref #14370
