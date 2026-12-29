---
title: Encryption posture is a design-time default, enforced by a resolvable-evidence ledger
status: accepted
date: 2026-07-24
related: [6588]
related_adrs: [ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn, ADR-117, ADR-119, ADR-129, ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract]
brand_survival_threshold: single-user incident
---

# ADR-140: Encryption posture is a design-time default, enforced by a resolvable-evidence ledger

## Context

`hcloud_volume.workspaces` (web-1 `/mnt/data`) was provisioned as plaintext `ext4` while
`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` told data subjects it
was LUKS-encrypted (#6588). The gap survived for weeks for two structural reasons: nothing at
design time forced the encryption decision to be made and recorded, and nothing mechanical ever
compared the claim against reality — the legal docs were prose, the volume was a block device,
and no artifact joined them. Closing it cost a multi-day cutover: a sole-copy-data write freeze,
an operator-accepted irreversible discard of a 27-minute stranded-write window, and a separate
latent `readyz` peer-gate bug fix (#6879) before the cutover could even certify.

The goal here is that no future Soleur user — nor Soleur itself — repeats that. Encryption
posture (at-rest **and** in-transit) needs the same standing, mechanically-verified default that
observability, GDPR, and IaC routing already have.

## Decision

### The gate is three layers, not one

| Layer | Where | What it asserts | Blocking? |
|---|---|---|---|
| **Design** | `plan` §2.11 + `deepen-plan` §4.10 | The decision was *made and recorded* (a `## Encryption Posture` block: `at_rest` / `in_transit` / `exception`) | Halts the pipeline |
| **Static (Layer A)** | `scripts/lint-encryption-posture.py` → CI required check + `preflight` Check 12 | Every store/connection in the repo has a ledger row **whose cited evidence resolves to real code** | Required check |
| **Live (Layer B)** | `apps/web-platform/server/inngest/functions/cron-encryption-posture-reconcile.ts` → `.github/workflows/scheduled-encryption-posture-reconcile.yml` | The **actual** provider/host state matches the ledger | Fails the schedule → files an issue |

**A declaration-only gate (design + ledger, no live probe) is rejected.** It reproduces #6588
exactly: the legal docs *declared* LUKS while the volume was ext4. A gate that only reads the
repo — even a repo containing a ledger — is still, ultimately, a set of claims about itself. The
incident being encoded against was precisely a claim-vs-reality divergence, so Layer B (the live
reconcile) is mandatory, not optional polish.

### Evidence must be mechanically resolvable, never asserted, and never keyed by name similarity

For each store class, the ledger row names a citation and Layer A **resolves** it against real
code — an unresolvable or absent citation is a FAIL, not a warning. Critically, resolution is
never a name- or mount-path-similarity join. The namespace is adversarial by construction:
`hcloud_volume.workspaces` (plaintext, the #6588 volume) sits beside
`hcloud_volume.workspaces_luks` (LUKS, mapper `workspaces`) — under any string-similarity join,
`/dev/mapper/workspaces` matches the plaintext `workspaces` at least as well as its encrypted
sibling, so a row claiming `mechanism: luks` on the plaintext volume while citing its sibling's
apparatus would false-PASS, certifying the exact volume this feature exists to catch.

Every `hcloud_volume` ledger row therefore carries a `device_binding`: the Terraform resource
address of the volume **and** the `hcloud_volume_attachment` that carries it. The detector
reaches the LUKS citation chain **from that attachment** (attachment → host cloud-init/bootstrap/
cutover for that host → the `cryptsetup` site on that host) — never from a name match. This is
what makes "resolvable evidence" a real property rather than a grep that happens to pass today.

### The exception path is a ledger row, never a suppression comment

There is no silencing mechanism — no `# noqa`, no `--skip` flag, no `SKIP_*` env var, no
allowlist file. The only way past the gate for a genuinely plaintext store or an unverified
connection is a ledger row with `mechanism: plaintext-exception` (or `cert_verification: off`)
carrying a named `justification`, a `tracking_issue` (`^#[0-9]+$` — required, never silenced),
`reevaluate_when`, and a hard clock: `expires_on` (≤90 days from acceptance), enforced by Layer A
offline (date arithmetic only, no network, no issue-state dependency). An expired exception FAILs
the required check. Renewal is a dated, reviewable ledger diff — never a comment edit.
`tracking_issue` state (`CLOSED` while the exception is still live) is checked by Layer B and
demoted to a warning: rewarding "leave the tracking issue open forever" with a hard FAIL would
make routine backlog-draining break the gate, but a closed issue on a live exception is still a
signal worth surfacing.

### Layer A is hermetic and offline

The static detector runs with no network access and no credentials — `terraform state list`,
`git grep`, and file reads only. This is asserted, not just intended: the sweep is run under a
simulated shallow checkout and with no network reachable, and must produce the identical verdict
as a full clone with network access. Hermeticity is what makes Layer A safe to run as a required
check on every PR, including forks and bot PRs, without provisioning infra credentials into CI.

### Layer B uses the Inngest-dispatch hybrid, not a bespoke GitHub Actions cron

53 Inngest cron functions exist against 10 `.github/workflows/scheduled-*.yml` crons — Inngest is
the canonical scheduled-work path
([ADR-033](./ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn.md)), and
a `.claude/hooks/new-scheduled-cron-prefer-inngest.sh` PreToolUse hook denies a bare new
`scheduled-*.yml` carrying a `schedule:`/`cron:` directive. An earlier draft of this design argued
a circularity exemption for a bespoke GitHub Actions cron: Layer B needs credential-heavy infra
tokens (Hetzner, Cloudflare, Supabase, Better Stack) that must not be parked on the app host, and
— the argument went — a verifier hosted on Inngest's own durable-queue substrate
(`hcloud_volume.inngest_redis`) would go dark exactly when that substrate is the problem. **That
circularity argument was unsound**: a plaintext AOF does not crash Inngest — the correlation
between "the volume Layer B audits is plaintext" and "Inngest is unavailable" is approximately
zero, not one. The residual risk is Inngest-trigger *availability*, not a load-bearing dependency,
and it is already covered by the existing `scheduled-inngest-health.yml` heartbeat.

ADR-033's own scope note is explicit on this point and names the correct shape directly:

> For a **credential-heavy infra cron** whose execution *must* stay in an ephemeral runner (e.g.
> `scheduled-terraform-drift`: terraform binary + R2/AWS/Doppler `prd_terraform` cloud-admin creds
> that must NOT be parked on the long-lived app host), Option C is the *correct* shape — only goal
> (a) "kill GHA scheduling jitter" applies; goal (b) "move execution in-process" is actively
> harmful. **Do not mis-cite this rejection as a blanket ban on Inngest→workflow_dispatch.**

Layer B therefore adopts the **Inngest-dispatch hybrid**:
`cron-encryption-posture-reconcile.ts` owns the schedule and dispatches
`scheduled-encryption-posture-reconcile.yml`, which keeps `on: workflow_dispatch:` only (no
`schedule:`/`cron:` directive) — so the `prefer-inngest` hook never fires, and no override hatch
or in-file justification block is needed. This is the same shape `cron-terraform-drift.ts` already
uses for the terraform-drift cron.

## Alternatives Considered

| Option | Why rejected |
|---|---|
| **An `AGENTS.md` `hr-*` hard rule** | Two independent, measured blockers. **Budget:** `B_ALWAYS = 22900/23000` (≈100 bytes headroom); an index pointer line costs ≈50-60 bytes, leaving ≈40 — the next sibling PR would trip `[REJECT]` and block every commit. **Loader-class infeasibility (decisive):** this rule's trigger surface spans `*.tf` (→ `infra` class → loads `core + rest`) **and** `plugins/*/skills/*/SKILL.md` (→ `.md` → `docs-only` class → loads `core + docs-only`). A rule that must fire on both could only live in the always-loaded sidecar, which had zero room; placing it in the code/infra sidecar would have made it a silent no-op on its own `docs-only` trigger. *(Void since ADR-151 — see Amendment below.)* The insight is domain-scoped (infra/data-design turns only), so it routes into the owning skills and agents (`terraform-architect`, `platform-strategist`, `provision-hetzner`, `provision-cloudflare`) instead. |
| **An attribute-presence detector (`encrypted = true`)** | Structurally impossible for the stack in use: there is no `hcloud_volume` `encrypted` attribute (`hetznercloud/hcloud` v1.63.0, `.terraform.lock.hcl`; verbatim in `apps/web-platform/infra/workspaces-luks.tf` §SHARP EDGE and `git-data-luks.tf`). Such a detector would either be unpassable for every Hetzner volume, or — worse — satisfiable by a comment, which is the exact false-assurance shape the whole feature exists to prevent. |
| **A declaration-only gate (design + ledger, no live probe)** | Reproduces #6588 exactly: the legal docs *declared* LUKS while the volume was ext4. A gate that never checks live state cannot catch a claim/reality divergence — only a Layer B live reconcile can. |
| **Layer B as a bare GitHub Actions cron, with the `prefer-inngest` hook overridden** | The circularity argument for exempting Layer B from Inngest was unsound (see Decision, above) — a plaintext AOF does not crash Inngest. ADR-033's own scope note already names the correct shape (Inngest-dispatch → `workflow_dispatch`-only workflow) for exactly this class of credential-heavy infra cron; using the hook's override hatch here would have been citing a rejection that does not apply. |
| **Resolving `mechanism: luks` evidence by name/mount-path similarity** | Adversarial by construction: `hcloud_volume.workspaces` (plaintext) and `hcloud_volume.workspaces_luks` (encrypted) share a mapper name (`workspaces`) under any similarity join, so a row on the plaintext volume citing its sibling's apparatus would false-PASS — certifying the exact volume the feature exists to catch. Evidence must be reached via `device_binding` (the volume's own `hcloud_volume_attachment`), never a name match. |
| **`git merge-base`-scoped lint (new-entrants only)** | Goes vacuous on a `fetch-depth: 1` checkout and again after its own PR merges. The committed ledger provides "don't re-litigate accepted debt" without the history dependency. |
| **Advisory (non-required) CI job** | At a `single-user incident` brand-survival threshold, an advisory gate is no gate. Layer A is promoted to a required check via a byte-consistent coupling of edits in the same PR — see the **#6901 Amendment** below, which corrects this to a **five-site** coupling (not three) and pins the integration_id shape. *(Armed through the `test` aggregator on 2026-09-23 — see the addendum at the end.)* |

## Consequences

- Every persistent store and cross-component connection introduced from this point forward
  carries a declared, mechanically-verified encryption posture from the first commit — the
  design gate halts before HCL is even generated (`platform-strategist`'s Decision Framework,
  `terraform-architect`'s generation defaults) and Layer A blocks merge if the declaration's
  evidence does not resolve.
- The ledger (`scripts/encryption-posture-ledger.json`) is the single join between "what the
  code does" and "what is publicly claimed" (`disclosed_as`) — the exact join #6588 lacked. A
  `plaintext-exception` or `cert_verification: off` row whose `disclosed_as` anchor resolves to
  text asserting encryption is itself a Layer A FAIL.
- This ADR remediates nothing by itself: no existing store's encryption posture changes as part
  of landing the gate. Findings from the one-time audit that seeded the ledger are tracked as
  separate issues, cross-linked `Ref #6588`, never `Closes #6588`.
- A future infra cron needing credential-heavy, ephemeral-runner execution has a named precedent
  (this ADR + `cron-terraform-drift.ts`) instead of re-litigating the Inngest-vs-GitHub-Actions
  question from scratch.

## C4 impact

`platform.infra.workspacesVolume`'s description and the `hetzner -> workspacesVolume`
relationship in `model.c4` are corrected in the same change (see `views.c4`/`model.c4` edits) to
reflect the 2026-07-23 LUKS cutover rather than the pre-cutover plaintext state — otherwise the
model itself would carry the same claim-vs-reality gap this ADR closes. No new container, actor,
or system is introduced; `inngest` (`model.c4:188`) already models the container Layer B's
dispatch function runs in.

## Amendment (2026-07-24, #6901)

*(Route not taken: the sweep was armed through the `test` aggregator instead — see the 2026-09-23 addendum at the end.)*

Promoting the Layer A repo-sweep to a **required** check is a **five-site** byte-consistent
coupling, not the three coupled edits the alternatives table above states. The two omitted sites
are part of the #6049 synthetic-check drift-proof chain, bound byte-for-byte to the first three by
`plugins/soleur/test/required-checks-canonical-parity.test.sh`:

1. `.github/workflows/ci.yml` — the standalone `encryption-posture` job (extracted from
   `lint-bot-statuses` in #6901; already landed so the context begins to soak).
2. `scripts/required-checks.txt` — add the `encryption-posture` context.
3. `infra/github/ruleset-ci-required.tf` — add the `required_check` block and amend the ABI-count
   comment.
4. `scripts/ci-required-ruleset-canonical-required-status-checks.json` — the parity SSOT; the
   parity test asserts set-equality (⊆ and ⊇) with `required-checks.txt`, so 2 and 4 must land
   byte-consistent or the test reds.
5. `.github/actions/bot-pr-with-synthetic-checks/action.yml` — the synthetic-check adjudication;
   `CHECK_NAMES` is derived from `required-checks.txt`, so adding the name there auto-includes it,
   sound only while the sweep's scan surface (`encryption-posture-ledger.json` + `*.tf`/infra
   evidence) stays disjoint from the action's `ALLOWED_PATHS`.

**Integration_id shape.** The required-check must pin `integration_id 15368` (the GitHub Actions
app, which posts the `ci.yml` `run:` job's check-run) **and add** the context name to
`required-checks.txt` — the sound-by-unreachability fabrication precedent (`rule-body-lint` /
`sentry-destroy-required`). This is **not** CodeQL's OMIT-name + non-15368 shape: a `required_check`
pinned to a non-15368 id is never satisfied by a `run:` job's 15368 check-run, so GitHub would hold
every PR at `Expected — Waiting` forever (the CodeQL match mechanism in reverse).

**Measure-then-arm (ADR-117).** Arm only after the standalone `encryption-posture` context has
soaked a green streak across diverse PRs; the concrete N is a tunable recorded in the arming
tracking issue, deliberately **not** in this ADR (an ADR records the decision *shape*, not a
threshold). Residual risk: the parity test validates that the two files *agree*, not that 15368 is
the *correct* id — the arming PR must confirm with a live post-apply check that a real PR reaches
the `encryption-posture` required check as satisfied.

## Amendment — ADR-151 (2026-07-28)

The rejected-alternative row "An `AGENTS.md` `hr-*` hard rule" gave two blockers.
**The one marked decisive is now void.** "Loader-class infeasibility" rested on a
rule whose trigger surface spans both `*.tf` and `plugins/*/skills/*/SKILL.md`
being unable to live anywhere that loads for both classes. ADR-151 removed the
classes: every rule loads on every session, so a rule with a split trigger surface
is now perfectly placeable.

The **budget** half survives in form but not in figure: `B_ALWAYS` was re-baselined
23000 → 46000 because the measurement got honest (it now counts what every session
actually loads), and the corpus currently sits at ~42.4 kB. The blocked `hr-*` rule
is therefore writable today.

**A third leg of the original rejection survives untouched, and it is the one that
still carries the Decision:** the insight is *domain-scoped* (infra/data-design
turns only), so `cq-agents-md-tier-gate` routes it into the owning skills and
agents rather than into AGENTS.md regardless of budget or loader mechanics. A
reader who sees both *stated* blockers voided should not conclude the rejection is
now unsupported — it rests on placement, not on capacity. This ADR's Decision is
NOT reopened here.

## Addendum — 2026-09-23 (#6907): armed through the `test` aggregator, not a new ruleset context

The Layer A sweep now **blocks merge**. The standalone `encryption-posture` job joined the
`needs:` of `ci.yml`'s `test` job, which is already a required context, so a red sweep reds
`test`. The "Required check" cell in the layers table above describes this route from this
addendum on.

**Why not the route in the 2026-07-24 amendment.** That route makes `encryption-posture` its
own required context: four remaining sites (`required-checks.txt`, the ruleset `.tf` with a live
`apply-github-infra.yml` apply, the canonical parity JSON, the bot action), the arm-time test
MB-10, and a post-apply check that the integration id is right. Joining an existing required
aggregator gives the same blocking property with no new context name, no ruleset apply and no
integration-id risk — the edit #8136 used to arm `web-platform-build`. The 2026-07-24 amendment
stays as the record of the route not taken (append-only).

The trade-off, stated: with its own ruleset context, a PR that deleted the job left a required
check that never reported, so it stayed blocked. Through the aggregator every piece of the gate
lives in the repo (`needs:`, W2, W3, W4), so one PR editing `ci.yml` and the suite together can
remove it and still go green. The #8136 precedent accepted the same trade.

**Soak evidence (ADR-117 measure-then-arm)**, measured per run with the #6907 one-liner:

- **`main` push runs, 2026-09-08 to 2026-09-23:** 248 of 249 green. The miss is run
  34454724601, cancelled at run level before the job started — not a sweep red.
- **`pull_request` runs, the 1,000 most recent (2026-09-18 to 2026-09-23):** 641 `success`,
  **0 `failure`**, 188 `cancelled`, 169 with no `encryption-posture` job in the listing, 2
  unreadable (`Server Error`). The 1,000-run cap shortened this window to five days.

**What has to hold, and what pins it.**

- The job must be able to conclude `failure`. Fail-OPEN shapes: a job-level `continue-on-error`,
  a step-level `if:` or `continue-on-error`, or any run line other than the bare sweep
  (`|| true`, `--today`, `--repo-root`, `--check-templates`). A job-level `if:` fails CLOSED
  (the leg reads `skipped`, which reds `test`) but wedges the PRs it skips. Row W3 of
  `plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` refuses all of them; W4 refuses the
  same shapes on the `test` job itself (removing `if: always()` makes `test` skipped, which
  GitHub counts as passing) and rejects duplicate keys in `ci.yml`.
- A missing default ledger now FAILs the sweep. It used to degrade to "not yet seeded → PASS",
  which would have made deleting the ledger a one-line bypass.
- An exception within 14 days of `expires_on` prints a `::warning::`. An expiry is a repo-wide
  merge freeze on the day it lands; eight exceptions expire on 2026-10-22.
- On a bot PR the synthetic-checks action fabricates `test`, so the sweep's green is fabricated
  too. That is sound only while the action's `ALLOWED_PATHS` (`weakness-digest.md`) is disjoint
  from the sweep's surface: the ledger, every `*.tf`, every file under `apps/*/infra/`, and the
  `docs/legal/` `disclosed_as` anchors. (`evidence` strings are prose and are never opened.) The
  action now also refuses to run off `main`, since a dispatch on another branch would carry that
  branch's commits under fabricated checks. The same note sits in `action.yml` and
  `required-checks.txt`.

**Residuals, named.** An `--admin` merge (ruleset bypass actors) skips the gate. Any workflow
with `checks: write` on a branch can post a `test` check-run as integration 15368 — true of
every synthetic-backed required check, not specific to this one. An exception can expire after
a PR's CI ran green; the PR can then merge until `main` moves or CI re-runs.

## Addendum — 2026-10-10 (#9372, #9572): an indexed (`for_each`) `luks` row needs an apparatus, a key chain and its own passphrase

The Layer A `luks` contract resolved a row through a literal `volume_id = <volume>.id` reference, a same-file
`random_password` + `doppler_secret` pair, and a mapper name found in any file under `apps/*/infra/`. A web-host
volume (`hcloud_volume.workspaces`, `for_each` over `local.plaintext_workspaces_hosts`, attachment indexed `[each.key]`) fits none of the three,
and relaxing the first two alone would have produced a green row that proves nothing: the mapper `workspaces` also resolves
through web-1's cutover script, which is the name-similarity join this ADR rejects. The contract therefore grows as follows
(it also relates to ADR-263, whose fresh-boot key custody the key chain mirrors). A full `--repo-sweep` over the CURRENT
ledger prints the same output as the previous linter; that sentence is about the current ledger, not a guarantee for a
future row, because four of the checks below apply to every `luks` row and tighten the contract (a store that differs from
its volume, one passphrase claimed by two rows, one file pinned by two rows, an address declared twice) and the generic
(singleton) arm now reads comment-stripped text, so a commented-out apparatus or fstab line no longer certifies a row. No
current row trips them.

- **Indexed binding.** `volume_id = <volume>[each.key].id` is accepted only when the volume and the attachment each carry
  exactly one `for_each`, the two expressions are identical, every other index form is refused, a `for_each` or `volume_id`
  inside a nested block fails closed, and each address resolves exactly once across the scan scope. A multi-line `for_each`
  value is compared whole. Which arm a row takes (indexed or singleton) is decided from that one declaration, so a decoy
  copy in an earlier-sorted root or a commented-out block cannot route an indexed row to the singleton name join. These checks
  read a comment- and string-aware code view; the singleton binding check also reads it, so a commented-out `volume_id`
  cannot satisfy it while the live line is a wrapped or indexed form.
- **`device_binding.key_chain`** (`consumer`, `token`, `secret`, `password`), indexed rows only and mandatory for them. The
  attachment's `server_id` is `<consumer>[each.key].id`; the consumer's `user_data` argument carries a
  `workspaces_volume_id` line whose value, or true branch, is the volume's `[each.key].id` reference (not a string) and the
  token line the row names; the token and the secret sit on one Doppler config; the secret's value is the named password. It
  replaces the same-file pair check for that row.
- **One passphrase, one row.** No `random_password` may be claimed by two `luks` rows (a row claims its `key_chain.password`,
  or, for a singleton row, every password in its attachment's own file), keyed by Terraform root.
- **`device_binding.apparatus`**, indexed rows only and mandatory for them. The file that holds this volume's `luksFormat` and
  `luksOpen`. It is spelled canonically (no `.`, `..`, `//`), a regular non-symlink file under `apps/*/infra/`, pinned by at
  most one row carrying an apparatus, and tied to the host: it sits in the consumer's own directory, its basename is in the
  consumer's host-script list, and the cloud-init the consumer's `user_data` templates invokes it under `runcmd:`. The mapper and the mount evidence are then read from that file only; two scanner arms exist for it alone (an
  unquoted `MAPPER_NAME=literal` assignment, and an fstab-shaped line held in a variable such as
  `FSTAB_LINE='/dev/mapper/<n> /mnt/data ext4 ...'`), because the provisioner is embedded in `user_data` and carries neither as
  the older arms read them.
- **The row's volume is the store it ledgers.** `device_binding.volume` must equal `store`.
- **Mandatory when indexed.** An indexed row missing `apparatus` or `key_chain` fails naming the key, so deleting one to
  silence a red lint cannot fall back to the name join.

**What was cut.** A row-level `multiplicity` (the host keys the volume is created for, resolved from the `for_each`
comprehension and the variable's default) was planned and removed: its resolver was the most fragile parsing in the change and
exceeded its line budget. The same guarantee, a new web host key turning CI red until the ledger row is re-attested for it, is
now a suite assertion (`lint-encryption-posture.test.sh`, case WC-29) rather than a linter check, with a positive control that
the extractor sees a new key. A design review then removed the same-root rule (Terraform cannot reference across roots), the
`retired-6604` sentinel from the `workspaces_volume_id` match, the singleton form of `key_chain` and `apparatus`, and a
second comment-stripping view; case WC-30 runs the real ledger row, flipped, against the real tree so a rename in `server.tf`
turns this suite red rather than the later flip.

**What a PASS grades.** A `luks` row that passes grades configured wiring: the apparatus a host installs formats and opens
this volume's mapper, the key reaches the host through the named chain, and no other row shares the passphrase. It does not
grade recovery of a lost passphrase, reopen after a reboot, or clearance of the host's weight flip (ADR-263, #9948, #7992);
those stay with their own gates. WC-29, not the linter, is what holds the row to the web-2 instance set.

**Known limits.** The static chain describes the declared configuration of NEW hosts (`user_data` is under `ignore_changes`),
not a running instance; a running instance is covered by its probe rows alone. The checks read variable and local text, so a
`TF_VAR` override is invisible. The chain stops at Terraform: it does not read the `WORKSPACES_DOPPLER_CONFIG` literal in
`cloud-init.yml`, the secret's `name`, the token's `project` or `access`, or the password's own project; and the host-script
entry is matched by basename within the consumer's file. A miss there is a host that cannot boot the volume, which the
host-side probe rows grade, not this linter. The apparatus and the cloud-init are read as TEXT after comments are removed:
a `cryptsetup luksOpen` line that is inert (after `echo`, inside a heredoc body or an `if false` branch), a device operand not
derived from `WORKSPACES_LUKS_DEV`, and a mapper variable assigned twice are not distinguished. The comment view strips from
any `#` that starts a word, which can only hide evidence (a false FAIL), never show it. `disclosed_as` is not graded for a
`luks` row, and a Terraform resource spelled `*.tf.json` or with an unquoted label is invisible to every arm (pre-existing).
The `apparatus` pin is review-anchored, like the floor it feeds (ADR-141): a diff can edit the row and the code it grades
together.

## Addendum — 2026-12-06 (#8620): `disclosed_as` is graded on every row; the 90-day ceiling is enforced

Superseded as to the 2026-10-10 addendum's "`disclosed_as` is not graded for a `luks` row". Layer A now resolves every
`disclosed_as` other than `not-publicly-claimed`, on every store mechanism and every connection, in the canonical
`docs/legal/` file and in its published mirror (`check_disclosed_as_resolves`). It proves the anchor exists, not that the
surrounding text is true, and one surviving occurrence satisfies it. An empty value, an anchor under 8 characters, or a
citation outside `docs/legal/` (a symlink anywhere in the path counts as outside) FAILs, and so does a missing mirror file
whenever the mirror directory exists. The sweep surface named in the 2026-09-23 addendum therefore now includes the
published mirrors under `plugins/soleur/docs/pages/legal/`; it is still disjoint from the bot action's `ALLOWED_PATHS`.

R3's "≤90 days, enforced by Layer A" is now true in code. `check_exception_block` FAILs an `expires_on` in the past, and
one more than `EXCEPTION_MAX_DAYS` (90) days after the sweep date. The sweep date stands in for acceptance because the schema
has no acceptance-date field, so this caps the horizon, not the total time a residual has been accepted. An `exception`
block on a row that needs none also FAILs.

## Addendum — 2026-12-08 (#13767): PQC schema extensions, Layer A anti-overclaim guard, and widened sweep surface

Amended by [ADR-343](./ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md) (Wave 0 of Epic `#13780`).
Layer A (`scripts/lint-encryption-posture.py`) now enforces additive `schema_version: 1` PQC posture fields (`stores[].at_rest.{symmetric_key_bits,pqc_status}`, `connections[].in_transit.{min_tls_version,pqc_kex,pqc_evidence,pqc_exception}`, `asymmetric_primitives[]`, and `providers[]`), a Layer A PQC anti-overclaim guard over canonical `docs/legal/` and `plugins/soleur/docs/pages/legal/` mirrors (both anchor-cited and unlinked passages), owned-vs-`vendor-blocked` `pqc_exception` polarity, `providers[]` DPA/expenses parity against `knowledge-base/legal/compliance-posture.md` and `knowledge-base/operations/expenses.md`, `enforced_at` / `app-layer-envelope` code resolution, and unconditional rejection of explicit weak LUKS `--cipher`/`--key-size` flags.

**Widened sweep surface.** Superseding the 2026-09-23 and 2026-12-06 surface descriptions, the `encryption-posture` sweep now reads: the ledger, every `*.tf`, every file under `apps/*/infra/`, all markdown files under `docs/legal/` and `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/compliance-posture.md`, `knowledge-base/operations/expenses.md`, and code files cited by `connections[].enforced_at`, `asymmetric_primitives[].enforced_at`, and `app-layer-envelope` `evidence`. That widened surface remains strictly disjoint from `.github/actions/bot-pr-with-synthetic-checks/action.yml` `ALLOWED_PATHS` (`{knowledge-base/project/weakness-digest.md}`); the same updated surface note sits in `action.yml` and `scripts/required-checks.txt`.
