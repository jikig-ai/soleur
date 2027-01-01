# Decision Challenges: #14331 pre-O3 prep (Ref #14331)

Branch `feat-one-shot-14331-pre-o3-prep`. Written during planning, 2026-12-31.
Binding epic design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` and `#14331` comment `8254961990`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| P1 `scripts/capture-bastion-host-key.sh` Tier-B credential acquisition (self-contained fetch vs ambient-only) | technical | Ruled by CTO agent, 2026-12-31: Option A self-contained Tier-B TF_STATE_AWS_* fetch via doppler-read.sh get with xtrace refusal exit 78 and ambient AWS_*/TF_CLI_ARGS*/TF_WORKSPACE scrub - removes the bastion.tf:179 opaque rc 1 recovery footgun and passes all CI censuses; Dissent: expands capture-bastion-host-key.sh to hold Tier-B read/write state keys in env (mitigated by xtrace refusal, CI refusal, env scrub, no echo, read-only tf verbs) |
| P2 `scripts/lib/doppler-read.sh` mode `tf` handling for O3 | technical | Ruled by CTO agent, 2026-12-31: Option A keep tf execution byte-identical, clarify header comment for caller-supplied Tier-B AWS_* contract, and add ambient AWS_* preservation test row - preserves all 4 CI callers under Tier-A DOPPLER_TOKEN and bridge-run-bodies.test.sh C2; Dissent: mode tf remains a footgun for future operator-local callers if they omit Tier-B AWS_* (mitigated by header doc, P1 pattern, and tfapply mode) |
| P3 3rd state bucket slot/token naming in `r2-luks-header-move.sh` and `r2-cla-evidence-move.sh` + leaving historical `r2-soleur-account-move-13199.md` untouched | technical | Ruled by CTO agent, 2026-12-31: Option A add TFSTATE_PR_READABLE_BUCKET, slot tfstate-pr-readable, and say() token target=soleur-tfstate-pr-readable to both move scripts and bump LH_FLOOR 131->133 and CLA_FLOOR 1160->1162 while leaving historical r2-soleur-account-move-13199.md untouched - closes cross-bucket isolation blind spot symmetrically without rewriting completed P6 prose; Dissent: readers of r2-soleur-account-move-13199.md see 5-target in prose while the script probes 6 negative targets (harmless) |
| P4 `apply-rundevoo-infra.yml` push-apply trigger on merge (creating `infra/rundevoo-run/.pr-plan-skip` and editing `infra/rundevoo-run/README.md`) | technical | Ruled by CTO agent, 2026-12-31: Option A merge normally without [skip-rundevoo-apply], conditioned on PR check rundevoo-destroy-required proving a 0/0/0 plan - preserves declared=>applied invariant and avoids normalizing emergency kill-switch use; Dissent: if rundevoo-destroy-required reports any non-0/0/0 drift or an active rundevoo.run incident starts, halt before merge |

---

## CTO Ruling Briefs (for batched spawn before `work`)

### Item P1: `scripts/capture-bastion-host-key.sh` Tier-B credential acquisition

- **Question:** Should `scripts/capture-bastion-host-key.sh` fetch `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd` itself (via `"$DOPPLER_READ" get`, with xtrace refusal exit 78 and scrubbing ambient `AWS_SESSION_TOKEN`/`AWS_PROFILE`/`AWS_DEFAULT_PROFILE`/`TF_WORKSPACE`/`TF_CLI_ARGS*`), OR remain ambient-only (expecting the operator to wrap the call in `doppler run -p soleur-infra-privileged -c prd`)?
- **Evidence:**
  - `scripts/capture-bastion-host-key.sh:78,89` calls `bash "$DOPPLER_READ" tf console` and `bash "$DOPPLER_READ" tf output -raw bastion_ssh_host_key_fingerprint`.
  - `scripts/lib/doppler-read.sh:98-115` (`tf` mode) runs `doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"`, which never exports bare `AWS_*`.
  - `knowledge-base/engineering/operations/runbooks/bastion-host.md:466-470` records that on 2026-12-09 running `capture-bastion-host-key.sh` directly failed with opaque `console read failed (rc 1, from doppler or terraform)` because no bare `AWS_*` pair was present; `bastion.tf:179` precondition error tells the operator to run `bash scripts/capture-bastion-host-key.sh --expect-fingerprint <published fingerprint>` directly.
  - `scripts/lib/doppler-read.sh:167-172` (`tfapply`) and both PR A relays (`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh:369-374`, `relay-inngest-write-token.sh`) fetch `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` directly.
  - `scripts/capture-bastion-host-key.sh:43-45` refuses under `CI`/`GITHUB_ACTIONS` and is never called from any workflow. `scripts/lib/doppler-read.sh:206` explicitly permits `get` on Tier-B projects for operator-local scripts.
- **Options and trade-offs:**
  - **Option A (assumed):** Self-contained Tier-B fetch inside `capture-bastion-host-key.sh` via `"$DOPPLER_READ" get soleur-infra-privileged prd TF_STATE_AWS_*` + xtrace refusal (`exit 78`) + clean env (`env -u AWS_SESSION_TOKEN ...`). Eliminates the 2026-12-09 footgun and overrides any stale Tier-A wrapper. Trade-off: `capture-bastion-host-key.sh` now touches Tier-B credentials directly (mitigated by xtrace refusal, no echo, CI refusal, and hermetic tests).
  - **Option B:** Keep ambient-only and only update comments/refusal wording. Smaller diff, but running the exact command printed in `bastion.tf:179` still fails with opaque `rc 1` unless wrapped, and a stale Tier-A wrapper would 403 silently as `rc 1`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option B:** Any CI census (`test-infra-privileged-tier-census.sh` or `test-cf-account-migration-scope.sh`) or hook refusing `doppler-read.sh get soleur-infra-privileged` in `scripts/capture-bastion-host-key.sh` would disqualify Option A instead; verified via `git grep` that neither census scans `scripts/capture-bastion-host-key.sh` (it is not invoked by any workflow).

### Item P2: `scripts/lib/doppler-read.sh` mode `tf` handling for O3

- **Question:** Should `scripts/lib/doppler-read.sh` mode `tf` keep its execution unchanged (`exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"`) and receive only a header comment + behavioral test pinning ambient `AWS_*` preservation, OR fetch `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` inside mode `tf`?
- **Evidence:**
  - Complete repo caller audit (`git grep 'doppler-read\.sh"*\s\+tf\b'`):
    - `.github/actions/cf-tunnel-ssh-bridge/action.yml:422`
    - `.github/workflows/apply-deploy-pipeline-fix.yml:359,717,866,962,2542`
    - `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh:61,81`
    - `scripts/inngest-key-rotate.sh:452`
    - `scripts/capture-bastion-host-key.sh:78,89` (migrated in P1)
  - All 4 CI callers run after `./.github/actions/infra-credentials` exports `TF_STATE_AWS_*` to `AWS_*` in `$GITHUB_ENV` (`.github/actions/infra-credentials/action.yml:1235-1246`), and their steps bind Tier-A `DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}` (`soleur/prd_terraform` only — no access to `soleur-infra-privileged/prd`).
  - `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh:1009` pins the exact `exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"` line.
- **Options and trade-offs:**
  - **Option A (assumed):** Keep `tf` execution byte-identical, clarify header comment (callers supply Tier-B `AWS_*` in env; `--name-transformer tf-var` never supplies bare `AWS_*`), add behavioral test in `scripts/lib/doppler-read.test.sh`.
  - **Option B:** Fetch `TF_STATE_AWS_*` inside `tf` mode. Would break all 4 CI callers (their `DOPPLER_TOKEN` cannot read `soleur-infra-privileged/prd`) and fail `bridge-run-bodies.test.sh` `C2`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Discovery of any caller invoking `doppler-read.sh tf` without Tier-B `AWS_*` already exported (none found after `capture-bastion-host-key.sh` is moved in P1).

### Item P3: 3rd state bucket slot/token naming in `r2-luks-header-move.sh` and `r2-cla-evidence-move.sh`

- **Question:** Confirm the closed-grammar `target=` token (`target=soleur-tfstate-pr-readable`), `s3_req` slot (`tfstate-pr-readable`), and constant (`TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"`) for both R2 move scripts, and confirm leaving historical P5/P6 runbook prose in `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` untouched.
- **Evidence:**
  - `scripts/r2-luks-header-move.sh:54-55,80,395,1012` uses `TFSTATE_PRIV_BUCKET="soleur-terraform-state-privileged"`, slot `tfstate-priv`, `say()` token `target=soleur-tfstate-priv`.
  - `scripts/r2-cla-evidence-move.sh:67-68,119,610,2429` uses the exact same naming convention.
  - `git grep` confirms zero external tests or scripts parse `4-target`/`5-target` or the `target=` list of either script (`LH29`/`CE37` check dispatch subcommand names only; `test-web1-g2-restore-evidence-gate.sh` checks `restore-proof` only; `test-cf-account-migration-scope.sh` does not reference them).
  - `r2-soleur-account-move-13199.md:1775,1972` mentions `5-target` in completed P6 procedure notes and is outside the brief's target file list.
- **Options and trade-offs:**
  - **Option A (assumed):** Use `TFSTATE_PR_READABLE_BUCKET` / `tfstate-pr-readable` / `target=soleur-tfstate-pr-readable` in both move scripts + update both suites (`reset_r2`, `LH17`/`CE30b`, `LH_FLOOR` `131` → `133`, `CLA_FLOOR` `1160` → `1162`), and leave `r2-soleur-account-move-13199.md` untouched.
  - **Option B:** Also edit `r2-soleur-account-move-13199.md` lines 1775 & 1972 from `5-target` to `6-target`. Risks rewriting historical P6 evidence text and widens the PR beyond the scoped file list.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Any test asserting parity between `r2-soleur-account-move-13199.md`'s target count string and `r2-cla-evidence-move.sh` (verified none exists).

### Item P4: `apply-rundevoo-infra.yml` push-apply trigger on merge

- **Question:** Creating `infra/rundevoo-run/.pr-plan-skip` and editing `infra/rundevoo-run/README.md` (and `bootstrap.sh` comment) matches `.github/workflows/apply-rundevoo-infra.yml`'s `push` trigger (`infra/rundevoo-run/**`). Should this PR merge normally without `[skip-rundevoo-apply]` (conditioned on PR check `rundevoo-destroy-required` planning `0/0/0`), OR carry `[skip-rundevoo-apply]` in its commit message?
- **Evidence:**
  - `.github/workflows/apply-rundevoo-infra.yml:46` triggers on `push` to `main` for `infra/rundevoo-run/**` and also runs required PR check `rundevoo-destroy-required` on `pull_request` for `infra/rundevoo-run/**`.
  - Zero `.tf` files in `infra/rundevoo-run/` change in this PR, so `rundevoo-destroy-required` proves a `0/0/0` plan on the PR before merge.
  - `.github/workflows/apply-rundevoo-infra.yml:22,108` provides `[skip-rundevoo-apply]` as an emergency kill switch.
- **Options and trade-offs:**
  - **Option A (assumed):** Merge normally without `[skip-rundevoo-apply]`, conditioned on `rundevoo-destroy-required` planning `0/0/0` on the PR (if any drift appears, stop before merge). Matches PR B (`#14986`) norm and avoids unnecessary kill-switch usage.
  - **Option B:** Put `[skip-rundevoo-apply]` in a commit message to skip the no-op post-merge apply entirely. Slightly faster post-merge, but exercises a kill-switch path when no destroy or hazard is present.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** `rundevoo-destroy-required` on the PR reporting any planned create, update, or destroy (non-`0/0/0`), or an active incident on `rundevoo.run` at merge time.
