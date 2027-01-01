# Decision Challenges: #14331 PR C (Ref #14331, Ref #12158, Ref #9927, Ref #10390)

Branch `feat-one-shot-14331-pr-c-state-bucket`, draft PR `#15124`. Written during planning, `2027-01-01`.
Binding epic design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` and `#14331` CTO F12 ruling (`2026-12-31T13:42:49Z`).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| C1 `plugins/soleur/test/r2-state-move.test.sh` Guard 3 bucket filter when Sentry and rundevoo move to `soleur-terraform-state-pr-readable` | technical | Ruled by CTO agent, 2027-01-01: Option A — widen Guard 3 `BUCKETS` to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`, update line 2633 to `soleur-terraform-state-pr-readable`, keep `FLOOR = 13`, `SOLEUR_HOST` pin, `W6`/`W7`/`W-remote`, and `scripts/r2-state-move.sh` untouched - preserves `#14140` P4 legacy-index contract (`r2-p4-fence.test.sh` `Q1.count`) and `SOLEUR_HOST` coverage across all 13 backends with 0 CI cost. Dissent: Guard 3 alone no longer distinguishes the two buckets; bucket membership is enforced by `G9a`. |
| C2 ADR-320 decision 4 gate (`G9a`/`G9b`/`G9c`) placement inside `tests/scripts/test-infra-privileged-tier-census.sh` and widening `G1h` `state_roots` | technical | Ruled by CTO agent, 2027-01-01: Option A — add `G9a`/`G9b`/`G9c` inside `tests/scripts/test-infra-privileged-tier-census.sh`, widen `G1h` `STATE_WRITE_BUCKETS` to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`, and raise `CENSUS_ROWS`, `MUTANT_FLOOR` (exact), and `FLOOR` - shares single-source Tier-B policy engine and YAML/HCL parsers with 0 duplicate suites and stays well within shard leg 3's 86.7 s headroom. Dissent: grows a 9,620-line suite; if runtime later approaches critical path, split the mutation runner rather than the policy logic. |
| C3 `scripts/pr-stateless-plan.sh` `workspace = null` override and F9 `modules.json` `test.` anti-spoof disambiguation | technical | Ruled by CTO agent, 2027-01-01: Option A — emit `workspace = null` in `zz_pr_stateless_override.tf` and exempt `.Key \| startswith("test.")` in `.terraform/modules/modules.json` only when no `.Key == "test"` entry exists - closes both workspace state injection and `module "test"` child spoofing at root cause with ~5 ms cost and zero `.tftest.hcl` regressions. Dissent: a future root cannot simultaneously declare a production `module "test"` and a `.tftest.hcl` referencing an out-of-tree module. |
| C4 `G9b` closed allowlist scope in PR-readable roots (include `data` types and ban `module`/`.tf.json`/`*override*`) | technical | Ruled by CTO agent, 2027-01-01: Option A — allowlist both `resource` types (single-address `sentry_key.bastion_identity` only per CTO F12) and `data` types (`sentry_project`, `sentry_project_issue_stream_monitor` for Sentry; empty for rundevoo), and refuse `module`, `.tf.json`, `*override.tf*`, symlinks, submodules, and unterminated comments/heredocs (exempting non-symlink `.terraform/`) - closes every HCL path by which secrets could enter PR-readable state. Dissent: future refactoring into shared Terraform modules requires explicitly extending `G9b` or keeping both roots flat. |
| C5 Pre-merge drift verification bar for `apply-web-platform-infra.yml` on PR C merge | technical | Ruled by CTO agent, 2027-01-01: Option A — require a read-only Class R check confirming latest post-push-apply `scheduled-terraform-drift.yml` shows `0/0/0` for Sentry/rundevoo and only known non-targeted `#10835` host addresses for web-platform before executing O2 and asking for O2b merge go - ensures clean `0/0/0` cutover attribution at ~5 s read cost. Dissent: a transient drift failure or benign targeted diff pauses O2/PR C until accounted for. |
| O2a Execute step O2 before PR `#15124` merges | operator (production-mutating) | Authorize running step O2: pause `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `scheduled-terraform-drift.yml` during copy+swap, copy `web-platform/sentry/terraform.tfstate` and `rundevoo-run/terraform.tfstate` to `soleur-terraform-state-pr-readable` with full schema/pin/DSN-regex/`sha256`/PUT-ETag/2-key-totality/source-immutability proof, and swap `soleur/prd_terraform` `AWS_*` to staged Tier-A pair `6034323d` |
| O2b Re-enable PR-check workflows, verify pre-merge immutability, merge PR `#15124`, and re-enable drift | operator (production-mutating) | Authorize re-enabling `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` for required checks (`0/0/0`), proving pre-merge source ETag immutability and empty merge queue, merging PR `#15124` (triggers `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml`), re-enabling `scheduled-terraform-drift.yml`, and confirming `0/0/0` applies (split from C5) |

---

## Constraint-First Fix Ledger (Review Rounds 1–2, 2027-01-01)

- **G9a/G9b HCL2 parser/scrubber divergence:** `class=hand-written lexer round=2 class-fix=landed run-time-binding=no — static CI census only (R2 bucket ACLs separate Tier-A RO from Tier-B RW, but cannot inspect HCL resource/output types before apply)`. Structural choice: unified interpolation-aware `_g9_scrub_hcl` failing closed on heredoc-inside-interpolation (`<<` inside `${...}`/`%{...}`) and non-empty EOF stack, preserving template markers via `\x01` sentinel, + strict HCL2 subset confinement (refusing UTF-8 BOM, `\u`/`\U` escapes, PR-readable `/*` comments, non-allowlisted top-level blocks incl. `ephemeral`/`check`/`module` + direct `G9_MOD_OPEN` fallback, `provisioner`, unallowlisted `variable`/`output`, `count`/`for_each` on `sentry_key.bastion_identity`, auto-loaded var files/`.tofu*`, repo-wide `git ls-files` totality + submodule check, `(root, key)` backend pin, depth-0 `config` verification in `terraform_remote_state`, multiline header comment matching, `.tf.json` `%{` refusal, and `.github/` `-backend-config` bucket refusal). Accepted residual: dynamic runtime shell construction of `-backend-config` outside literal YAML.
- **G9c/G1h YAML AST & state-writer boundary:** `class=stand-in reader round=2 class-fix=landed run-time-binding=yes — Tier-A pair 6034323d is R2 read-only, and GitHub environment branch_pattern=main enforces env-secret binding at runtime`. Structural choice: recursive YAML AST scalar walker `_iter_yaml_scalars` on raw unescaped strings, case-insensitive `on:`/`jobs:` handling, full non-`jobs` workflow top scan, explicit trigger allowlist (`push`, `workflow_dispatch`, `schedule`, `pull_request`, `merge_group`, `workflow_call` with caller-trigger verification), `not parse_err`, normalized `uses: ./` local-action + all-regular-file non-loader action helper + symlink refusal, unified repo-wide `.tf`/`.tf.json` `root_buckets` for `G1h`, literal main-only Tier-B env in `G1h`, and quoted/normalized `-chdir`/`cd`/defaults/composite write-verb coverage. Accepted residual: dynamic runtime string concatenation in an external script.
- **Guard 4 `scripts/pr-stateless-plan.sh`:** `class=sibling shapes round=1 class-fix=landed run-time-binding=yes — terraform_closed strips all state creds; prepare_side + plan_side run terraform init/plan locally`. Structural choice: delete `terraform.tfstate.d/`, refuse `\u`/`\U` escapes in `.tf`/`.tf.json`, constrain `.tftest` `.Dir` inside root outside `.terraform/`, and emit sanitized `Key=Dir`/cause in `module_outside_dir`. Accepted residual: alternate state-reading data sources (`local_file`, `http`, `external`) and `fileexists()`/`try()` dynamic paths.
- **O2 pre-merge cutover & Sentry forensics scrub:** `class=gate text round=2 class-fix=landed run-time-binding=n/a`. Fixed Step 2/5 deadlock with pre-merge source ETag immutability + empty merge-queue verification and Step 3 schema/DSN/ETag/2-key totality checks; closed-allowlist `SENTRY_STATE_SCRUB_JQ` in `.github/workflows/apply-sentry-infra.yml` redacts `sentry_key.attributes.id`/`project_id`/`dsn`/`public`/`secret` and widened `SENTRY_SECRET_SENTINEL` catches secret and CSP DSNs.

---

## CTO Ruling Briefs (for batched spawn before `work`)

### Item C1: `plugins/soleur/test/r2-state-move.test.sh` Guard 3 bucket filter

- **Question:** When `apps/web-platform/infra/sentry/main.tf`, `infra/rundevoo-run/main.tf`, and `apps/web-platform/infra/main.tf` (`data.terraform_remote_state.sentry`) switch `bucket` from `soleur-terraform-state` to `soleur-terraform-state-pr-readable`, should `plugins/soleur/test/r2-state-move.test.sh` Guard 3 widen its `BUCKET` filter to `BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` (keeping `FLOOR = 13`, `SOLEUR_HOST` pin, and `scripts/r2-state-move.sh` untouched), OR should `scripts/r2-state-move.sh` remove the two keys from `SHARED_COPY_KEYS` and lower `FLOOR` from 13 to 11?
- **Evidence:**
  - `plugins/soleur/test/r2-state-move.test.sh:2459-2560` sets `BUCKET = "soleur-terraform-state"`, `FLOOR = 13`, and checks `set(keys) == set(copy) | set(native)` and `r[4] == host` (`SOLEUR_HOST`) for all matching rows.
  - `plugins/soleur/test/r2-state-move.test.sh:2633` asserts `^remote apps/web-platform/infra/main\.tf soleur-terraform-state web-platform/sentry/terraform\.tfstate`, and `W6` (line 2688), `W7` (line 2689), and `W-remote` (line 2694) mutate `infra/rundevoo-run/main.tf` and `data.terraform_remote_state.sentry`.
  - `scripts/r2-state-move.sh:74,79` (`SHARED_COPY_KEYS`) indexes all 9 `#13199` P4 keys for legacy-account T+30 verification/deletion until `#14140` closes; mutating its index array breaks P4 legacy index numbering.
- **Options and trade-offs:**
  - **Option A (assumed):** Widen Guard 3 in `r2-state-move.test.sh` to `BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` and update line 2633 to `soleur-terraform-state-pr-readable`, leaving `scripts/r2-state-move.sh` untouched. Preserves `SOLEUR_HOST` pinning on all 13 roots, keeps `W6`/`W7`/`W-remote` intact, and avoids touching `#13199` P4 legacy-deletion indices. Trade-off: Guard 3 no longer distinguishes which of the two buckets each key sits in — which `G9a` (Item C2) enforces strictly with exact set equality.
  - **Option B:** Lower `FLOOR` to 11 and remove Sentry/rundevoo from `SHARED_COPY_KEYS` in `scripts/r2-state-move.sh`. Breaks `#13199` P4 index stability and drops `SOLEUR_HOST` verification from `W6`/`W7`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option B:** `scripts/r2-state-move.sh` index-based P4 legacy-deletion contract (`#14140`) requires `SHARED_COPY_KEYS` indices 1–9 unchanged until legacy copies are deleted.

### Item C2: ADR-320 Decision 4 gate placement and `G1h` widening

- **Question:** Should the ADR-320 decision 4 gate (`G9a`/`G9b`/`G9c`) live inside `tests/scripts/test-infra-privileged-tier-census.sh` alongside widening `G1h` (`state_roots`) to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`, OR in a new standalone test suite registered in `scripts/test-all.sh`?
- **Evidence:**
  - CTO design ruling (`2026-12-28`, §7): "PR C carries it, inside a suite that a required check already runs: only the two roots may use the PR-readable bucket, they may contain only allow-listed resource types, and no job without a main-only environment may name a Tier-B state credential."
  - `tests/scripts/test-infra-privileged-tier-census.sh` is registered in `scripts/test-all.sh:7592` (required `test` check), already parses every workflow job, `TIER_B_ENVIRONMENTS`, `main_policy_envs`, every Terraform root, `root_bucket`, and `RES_OPEN`.
  - `tests/scripts/test-infra-privileged-tier-census.sh:232,778` currently sets `PRIV_STATE_BUCKET = "soleur-terraform-state"` and `state_roots = {r for r, b in root_bucket.items() if b == PRIV_STATE_BUCKET}`; switching Sentry and rundevoo drops them out of `G1h` unless `G1h` widens to `STATE_WRITE_BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`.
- **Options and trade-offs:**
  - **Option A (assumed):** Add `G9a`/`G9b`/`G9c` inside `tests/scripts/test-infra-privileged-tier-census.sh` and widen `G1h` `state_roots` to both buckets. Zero duplicate workflow/TF parsers, zero new `test-all.sh` / shard-weight registration churn, and directly reuses `_is_literal_tier_b(j)` + `G1d`/`G1d-bis` main-only policy proofs. Trade-off: adds rows to an already large (~9.6k-line) suite.
  - **Option B:** Create a separate `tests/scripts/test-adr-320-state-bucket-gate.sh` and register in `scripts/test-all.sh` + shard tables. Duplicates YAML/HCL parsing and Tier-B environment policy resolution, and still requires editing `test-infra-privileged-tier-census.sh` for `G1h`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** `test-infra-privileged-tier-census.sh` exceeding its `suite-durations.tsv` / CI shard runtime budget after adding `G9a`–`G9c` mutations (measure locally during Phase 3).

### Item C3: `scripts/pr-stateless-plan.sh` `workspace = null` override and F9 `modules.json` `test.` anti-spoof

- **Question:** For `scripts/pr-stateless-plan.sh`, confirm (a) adding `workspace = null` to the generated `data "terraform_remote_state" "sentry"` override block, and (b) in the post-`init` `.terraform/modules/modules.json` check (Ruling F9), exempting `.Key | startswith("test.")` ONLY when no `.Key == "test"` module entry exists in `.Modules`.
- **Evidence:**
  - Empirically tested with Terraform `v1.17.3`: `data "terraform_remote_state" "sentry" { workspace = "evil" ... }` reads `terraform.tfstate.d/evil/terraform.tfstate` without `workspace = null` and falls back to `defaults` with `workspace = null`.
  - Empirically tested with Terraform `v1.17.3`: a root declaring `module "test" { source = "./modules/test" }` whose child calls `module "evil" { source = "../../outside" }` produces `{"Key":"test","Dir":"modules/test"}` and `{"Key":"test.evil","Dir":"outside"}` in `.terraform/modules/modules.json`, whereas `tests/foo.tftest.hcl` `run "r"` produces `{"Key":"test.tests.foo.r","Dir":"outside"}` with no `Key == "test"` entry.
  - No planned root in the repo declares `module "test"` (`git grep 'source\s*=' apps/*/infra/*.tf infra/*/*.tf` confirmed only `./modules/git-data-userdata`).
- **Options and trade-offs:**
  - **Option A (assumed):** Emit `workspace = null` in `zz_pr_stateless_override.tf` AND exempt `Key | startswith("test.")` only when no `Key == "test"` entry exists in `modules.json`. Closes both the workspace leak and `module "test"` child spoofing while preserving `.tftest.hcl` compatibility.
  - **Option B:** Blanket `Key | startswith("test.")` exemption. Leaves a trivial bypass via `module "test"` -> child `module "evil"` pointing outside `modules/`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Any existing planned root simultaneously declaring a real `module "test"` AND a `.tftest.hcl` referencing an external test module (verified none exists).

### Item C4: `G9b` closed allowlist scope (`resource` + `data` + ban `module`/`.tf.json`/`*override*`)

- **Question:** Should `G9b` allowlist BOTH `resource` types (with exact single address `sentry_key.bastion_identity` per CTO F12) AND `data` types (`sentry_project`, `sentry_project_issue_stream_monitor` for Sentry; empty for rundevoo), and refuse `module`, `.tf.json`, `*override.tf*`, symlinks, and submodules inside both PR-readable roots, OR check `resource` types only?
- **Evidence:**
  - In Terraform, `data` source attributes are persisted verbatim in `terraform.tfstate`; a `data "doppler_secrets"` or `data "terraform_remote_state"` block in a PR-readable root would copy Tier-B secrets directly into `soleur-terraform-state-pr-readable`.
  - Complete inventory of `apps/web-platform/infra/sentry/` and `infra/rundevoo-run/` verified zero `module` blocks, zero `.tf.json` files, zero `*override*` files, and only two `data` blocks (`data.sentry_project.web_platform` and `data.sentry_project_issue_stream_monitor.web_platform` in Sentry; zero in rundevoo).
  - CTO F12 ruling (`2026-12-31T13:42:49Z`): "The ADR-320 gate allows `sentry_key` for this one address only, not for the whole type."
- **Options and trade-offs:**
  - **Option A (assumed):** Allowlist both `resource` and `data` blocks and refuse `module`/`.tf.json`/`*override*`/symlinks/submodules in both PR-readable roots. Closes every HCL path by which an unlisted secret could enter PR-readable state.
  - **Option B:** Check `resource` types only. Leaves `data` sources and child modules as silent escape hatches into `soleur-terraform-state-pr-readable`.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Either PR-readable root legitimately requiring a `module` or `.tf.json` file today (verified neither does).

### Item C5: Pre-merge drift verification bar for `apply-web-platform-infra.yml` on PR C merge

- **Question:** Because PR C edits `apps/web-platform/infra/main.tf` and `apps/web-platform/infra/r2-soleur-account.tf` (triggering `apply-web-platform-infra.yml` on merge to `main`), should the pre-merge gate require the latest `scheduled-terraform-drift.yml` run (started after the last push apply) to show `0/0/0` for Sentry and rundevoo and only the known `#10835` host addresses (zero targeted push-apply drift) for web-platform before asking the operator for the O2b merge go?
- **Evidence:**
  - `.github/workflows/apply-web-platform-infra.yml:22` triggers on `apps/web-platform/infra/**` (except excluded nested roots).
  - O1 drift run `53145224740` (`2027-01-01T13:29:38Z`) confirmed Sentry `0/0/0`, rundevoo `0/0/0`, and web-platform showing only the 4 known `#10835` host resources (bastion server/network/firewall + Inngest server — none targeted by push apply).
  - Mirrors PR B (`#14986`) CTO ruling F8 discipline.
- **Options and trade-offs:**
  - **Option A (assumed):** Verify the latest scheduled drift run (post last push apply) shows `0/0/0` on Sentry/rundevoo and only known non-targeted `#10835` host drift on web-platform before executing O2 + merging PR C; escalate to operator only if unexpected drift appears.
  - **Option B:** Merge without re-checking drift before O2. Risks applying an unexpected pending change on `apply-web-platform-infra.yml` right after O2.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** None; reading the latest drift run is a fast, read-only Class R check.
