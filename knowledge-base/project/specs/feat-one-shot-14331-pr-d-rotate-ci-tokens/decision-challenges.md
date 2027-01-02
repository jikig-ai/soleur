# Decision Challenges: #14331 PR D (Ref #14331, Ref #12158, Ref #9927, Ref #10390)

Branch `feat-one-shot-14331-pr-d-rotate-ci-tokens`, draft PR `#15155`. Written during planning, `2027-01-02`.
Binding epic design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` (§§3, 4, 6).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 Guard 3 (`inngest-host-replace-preflight.test.sh`) and D2-2 (`cutover-inngest-workflow.test.sh`) update to admit `lifecycle { create_before_destroy = true }` and pin `-2027-01-02` token names | technical | pending - assumed: Option A — replace the coarse `*lifecycle*` ban in `inngest-host-replace-preflight.test.sh:458` and grep check in `cutover-inngest-workflow.test.sh:4666` with tokenized HCL checks (`scripts/lint-doppler-description-length.py`) requiring exact `name = "inngest-ci-flip-read-2027-01-02"` / `"inngest-cutover-write-2027-01-02"` and a single `lifecycle { create_before_destroy = true }` block (refusing missing `lifecycle`, `create_before_destroy = false`, `ignore_changes`, `prevent_destroy`, extra lifecycle attributes, or duplicate `lifecycle` blocks), with full mutation rows and exact floor bumps |
| D2 Token naming convention (`-2027-01-02` suffix) and keeping both standing O4 relay scripts untouched | technical | pending - assumed: Option A — adopt `<original-name>-2027-01-02` (`inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02`) matching `workspaces-luks.tf` (`workspaces-luks-boot-2026-09-24`) and `web-probe-read-token.tf` (`web-probes-read-2026-09-24`), and leave `relay-inngest-write-token.sh` and `relay-inngest-flip-read-token.sh` untouched (both bind only to Terraform output names and resource addresses, and `relay-inngest-flip-read-token.test.sh:1029` pins the family-name impact prefix) |
| O-D1 Authorization to merge PR `#15155` with `[ack-destroy]` after queue-rule verification, followed by Step O4 relays | operator (production-mutating) | Authorize merging PR `#15155` (`#14331` PR D) with `[ack-destroy]` once queue-rule and clean-apply Class R checks pass (triggers `apply-web-platform-infra.yml` push apply `2 added, 0 changed, 2 destroyed` on Doppler `soleur-inngest/prd`, temporarily invalidating the GitHub environment secret and Tier-B flip-read copy until Step O4 runs straight after in the same sitting, with separate per-stage harness approvals on each relay's `--apply --plan-digest`) |

---

## CTO Ruling Briefs (for batched spawn before `work`)

### Item D1: Updating `inngest-host-replace-preflight.test.sh` Guard 3 (`VIOL:lifecycle` / `VIOL:token-name`) and `cutover-inngest-workflow.test.sh` D2-2 check

- **Question:** Because CTO ruling `2026-12-28` §3 requires rotating `doppler_service_token.inngest_flip_read` and `doppler_service_token.inngest_cutover_write` by ForceNew `name` rename with `lifecycle { create_before_destroy = true }`, should we (Option A) replace the coarse `*lifecycle*|*ignore_changes*` ban in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh:458` and the grep check in `apps/web-platform/infra/cutover-inngest-workflow.test.sh:4666` with tokenized HCL checks (`scripts/lint-doppler-description-length.py`) that REQUIRE exact `name = "<orig>-2027-01-02"` and a single `lifecycle { create_before_destroy = true }` block while refusing `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or duplicate `lifecycle` blocks — OR (Option B) narrow `VIOL:lifecycle` to `*ignore_changes*` only and relax `VIOL:token-name` to a prefix regex?
- **Guard history (`git log -S 'VIOL:lifecycle'`):**
  - Introduced in commit `f4c1812fed` (`#12133`, `chore(infra): retire the arm, reflush and luks-cutover Inngest ops and fail the host-replace preflight closed`) with comment `# ignore_changes would hide drift of this token's access or scope from the plan.` and mutant `g3m11` (`lifecycle { ignore_changes = [name] }`). No other commit has modified `VIOL:lifecycle`.
  - `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` is in `PROMOTED_FILES` of `scripts/guard-vacuity-floor.test.sh` (`MIN_ASSERTIONS=128`, `MIN_MUTANTS=118`, `MIN_CONTROL_ROWS=19`).
  - `apps/web-platform/infra/cutover-inngest-workflow.test.sh:4666` checks `name    = "inngest-cutover-write"` and `access  = "read/write"` (`_EXACT_FLOOR=1111`).
  - Precedent for tokenized `create_before_destroy = true` enforcement: `apps/web-platform/infra/web-probes-token-rotation.test.sh:314-354` (Guard 2, importing `tokenize` from `scripts/lint-doppler-description-length.py`).
- **Options and trade-offs:**
  - **Option A (assumed):** Exact `-2027-01-02` name pins + tokenized HCL check requiring exactly one `lifecycle { create_before_destroy = true }` block and rejecting `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, any extra attribute/nested block, or any second `lifecycle` block, with full mutation battery (`g3m11`, `g3m11b`–`g3m11e`, `g3m13`, `g3m13b`, `ok.g3c`, plus mirror rows in `cutover-inngest-workflow.test.sh`). Strictly stronger than the prior guard: preserves the full `ignore_changes` defense while pinning `create_before_destroy` against accidental deletion. Trade-off: any future rotation updates the two exact date strings in the tests alongside the `.tf` files (intentional review friction on ForceNew token renames).
  - **Option B:** Check only `*ignore_changes*` and allow prefix regex `inngest-ci-flip-read(-[0-9]{4}-[0-9]{2}-[0-9]{2})?`. Weaker: allows silent deletion of `create_before_destroy = true` or addition of `prevent_destroy = true` (breaking future rotations) or unreviewed name edits.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Any legitimate need for a second lifecycle attribute (e.g., `precondition` or `replace_triggered_by`) on either CI token resource today (verified none exists).

### Item D2: Token naming convention (`-2027-01-02`) and keeping O4 relay scripts untouched

- **Question:** Should the renamed Doppler token `name` attributes follow the repo's `<original-name>-YYYY-MM-DD` convention (`inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02`) while leaving `apps/web-platform/infra/scripts/relay-inngest-write-token.sh` and `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` untouched (Option A), OR also edit the `# SOLEUR-STAGE` impact text and comments of both owner-gated relay scripts (Option B)?
- **Evidence:**
  - Repo precedents: `apps/web-platform/infra/workspaces-luks.tf:150` (`"workspaces-luks-boot-2026-09-24"`) and `apps/web-platform/infra/web-probe-read-token.tf:64` (`"web-probes-read-2026-09-24"`).
  - `apps/web-platform/infra/scripts/relay-inngest-write-token.sh:174-175,471` binds only to `TF_OUTPUT="inngest_cutover_write_token"` and `resource "doppler_service_token" "inngest_cutover_write"`.
  - `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh:153` binds only to `TF_OUTPUT="inngest_flip_read_token"`; `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh:1029` pins `SOLEUR_BOOTSTRAP_IMPACT stage=relay-tierb-secret text=Copies the inngest-ci-flip-read`.
- **Options and trade-offs:**
  - **Option A (assumed):** Use `"inngest-cutover-write-2027-01-02"` and `"inngest-ci-flip-read-2027-01-02"`, and keep both relay scripts untouched (their impact prose names the logical token family, zero runtime dependency on the Doppler `name` attribute, zero churn on owner-gated scripts or relay tests).
  - **Option B:** Edit both relay scripts and `relay-inngest-flip-read-token.test.sh:1029` to embed `-2027-01-02`, forcing future rotations to churn owner-gated operator scripts every time.
- **Brand-survival threshold:** `single-user incident`
- **Facts that would DISQUALIFY Option A:** Either relay script reading or matching the Doppler token `name` attribute at runtime (verified by full file read: neither does).
