---
title: Post-Quantum Cryptography triage, claimability contract, and Layer A ledger governance
status: accepted
date: 2026-12-08
issue: 13767
related: [13780, 13767]
amends: [ADR-140, ADR-141]
supersedes: none
related_adrs: [ADR-140-encryption-posture-as-a-design-time-default, ADR-141-encryption-posture-layer-b-live-reconcile-deferred, ADR-341-off-provider-authenticated-key-release-for-git-data-luks]
brand_survival_threshold: single-user incident
---

# ADR-343: Post-Quantum Cryptography triage, claimability contract, and Layer A ledger governance

Plan: `knowledge-base/project/plans/archive/20261209-011221-2026-12-08-feat-pqc-adr-ledger-schema-anti-overclaim-guard-plan.md` (Wave 0 of Epic `#13780`).
Spec: `knowledge-base/project/specs/archive/20261209-011221-feat-post-quantum-encryption/spec.md`.

## Context

Following the December 2, 2026 NSA/ONCD/CISA advisory (*"Immediate Actions to Push Toward Post-Quantum"*) and major hyperscaler PQC migration deadlines converging on 2027, Soleur scoped Epic `#13780` (`#13767`–`#13779`) to harden its infrastructure and plugin suite against Harvest-Now-Decrypt-Later (HNDL) threats without breaking production compatibility or publishing unmeasured security claims.

Prior to Wave 0 (`#13767`), the ADR-140 / ADR-141 encryption-posture control plane verified only binary encryption presence (`luks` / `tls` and `cert_verification: on`). Three structural gaps remained:

1. No architectural contract separated Grover-resistant symmetric cryptography from urgent HNDL key-exchange/encapsulation migrations and non-HNDL signature/PKI agility.
2. `scripts/encryption-posture-ledger.json` and `scripts/encryption-posture-ledger.schema.json` could not express `symmetric_key_bits`, `pqc_status`, `min_tls_version`, `pqc_kex`, `pqc_evidence`, `pqc_exception`, `asymmetric_primitives[]`, or `providers[]`, and omitted both `byok.encryption_envelope` (`apps/web-platform/server/byok.ts`, tracked `#2612`) and the pre-existing plain-HTTP private-network hop `deploy.soleur.ai -> web-1 webhook (:9000)` (tracked `#13782`).
3. Hermetic Layer A (`scripts/lint-encryption-posture.py`) had no PQC anti-overclaim guard across canonical legal documents and Eleventy legal mirrors, no cross-check against `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`) or `knowledge-base/operations/expenses.md` (`## Recurring`), no code-path resolution for `connections[].enforced_at` or `app-layer-envelope` `evidence`, and no rejection of explicit weak LUKS cipher/key-size flags.

## Decision

### 1. Three-Class Cryptographic Triage

Every cryptographic primitive across Soleur infrastructure and application code is classified into exactly one of three risk classes:

| Class | Primitives | Threat Posture | Governing Action |
|---|---|---|---|
| **Class A — Symmetric ≥256-bit & SHA-256** | `AES-256-GCM`, LUKS2 `aes-xts-plain64` (`--key-size 512`, 256-bit effective XTS key), `SHA-256`, `HKDF-SHA256`, `HMAC-SHA256` | Grover-resistant (~128-bit post-quantum security). No HNDL vulnerability. | **Verify and pin; do NOT churn.** Reject explicit weak LUKS `--cipher`/`--key-size` flags unconditionally in Wave 0; pin all 5 production `cryptsetup luksFormat` formatters to `--cipher aes-xts-plain64 --key-size 512` in Wave 1.5 (`#13772`). |
| **Class B — Asymmetric Key Exchange & Encapsulation** | TLS 1.3 KEX (`X25519MLKEM768`, IANA `0x11ec` / RFC 10024), OpenSSH KEX (`mlkem768x25519-sha256` OpenSSH 9.9+/10.0+ default, `sntrup761x25519-sha512@openssh.com` OpenSSH 9.0+), offline recovery escrow (`age` v1.3+ `age1pq1...` ML-KEM-768+X25519 HPKE) | **Active HNDL priority.** Ciphertext captured today can be decrypted once a CRQC exists. | **Migrate to NIST FIPS 203 hybrid modes while preserving classical fallback** across Waves 1–4 wherever external or third-party peers (user webhooks, browsers, BYOK callers, Terraform Go `crypto/ssh`) still require classical negotiation — **except** where a dedicated ADR mandates fail-closed PQ-only enforcement on a Soleur-controlled closed loop (specifically `ADR-341` `keyward`: `age1pq1`-only recovery recipient merged in PR `#13760`, and slice B `--curves X25519MLKEM768` release client tracked in `#13762`). |
| **Class C — Asymmetric Digital Signatures & PKI** | GitHub App RS256 JWT (`github-app.ts`), Cosign/Sigstore Fulcio/Rekor ECDSA/Ed25519, Keyward Ed25519 envelopes, Web Push VAPID ECDSA P-256, DNSSEC ECDSA P-256 (currently disabled, `#12982`), FreeTSA RFC 3161 CLA timestamps | Short-lived authentication/signing tokens are non-HNDL. **Exception:** 10+ year CLA archival timestamps (`freetsa.rfc3161_cla_timestamps`) require long-term cryptographic durability. | **Enforce crypto-agility and track vendor timelines** (`providers[]` + `#13768`); schedule archival PQ re-timestamping/anchoring for CLA records in Wave 4 (`#13779`). |

### 2. PQC Claimability Contract (`public-security-claim-ledger.md` C1–C6)

Zero public post-quantum security claims may appear in `docs/legal/`, `plugins/soleur/docs/pages/legal/`, marketing copy, `README.md`, `llms.txt`, or in-app UI until every hop on the claimed path satisfies all six clauses of `knowledge-base/legal/public-security-claim-ledger.md`:

- **C1 (Merge-base anti-self-certification, status/host-class parity & weakest-row rule):** A PR that updates a ledger row's `pqc_status` or `pqc_kex` evidence may not in the same PR publish a public claim relying on that row (evaluated against merge base). Every relied-upon row must have `measured` status, an owning `accepted` ADR (with no lower-status later section), zero `[prod-unmeasured]` tags, and matching host class (`production-image` for hosted production behaviour — distinguishing Wave 1 `CI-runner` probes in `#13768` from production-host proofs); every active `[residual]` along the path must be stated in the same sentence, and the weakest mapped row governs the whole path. Wave 4 (`#13779`) extends `public-security-claim-ledger.md`'s topic scope (`I`/`E`/`A`) or adds a sibling PQC topic prefix under identical C1–C6 rules.
- **C2 (Evidence decay gate):** `git diff <measured-commit>..origin/main` across instrumented paths, instruments, decision records, and lockfiles must be empty, with every `gh:run` resolvable and re-run at base with `0 skipped`.
- **C3 (Human-principal sign-off & open compliance gates):** An agent-authored CLO review file alone does not discharge C3 — the human principal must sign the exact public wording after a committed CLO review record (with a committed CLO counsel-review attestation for any sentence about credential or tenant isolation, and the human principal deciding whether outside counsel is also engaged). Open `knowledge-base/legal/compliance-posture.md` rows gating the same wording (including the 5 open Art. 28(3) vendor DPAs tracked in `providers[]`) are **additional required gates** that must be satisfied (or explicitly dispositioned by the human principal after a committed CLO review).
- **C4 (Six-file atomic lockstep):** Canonical `docs/legal/` documents, Eleventy mirrors under `plugins/soleur/docs/pages/legal/`, `article-30-register.md`, and `legal-doc-shas.ts` must ship together atomically.
- **C5 (Whole-surface claim guard):** Layer A Guard 1 covers `docs/legal/` and `plugins/soleur/docs/pages/legal/` only; whole-surface public PQC claim gating (marketing pages, blog posts, `README.md`, `llms.txt`, JSON-LD, and in-app UI copy per `ADR-281` / C5 — parsing `public-security-claim-ledger.md`, failing on any `yes` row relied upon, and registered as a required check) is assigned to `#13776` and `#13779`.
- **C6 (Non-passing statuses & disclosure non-clearance):** Statuses `advisory`, `dark`, `not-shipped`, and `published-unverified` never pass; `not-run`, `skipped`, and `blind` never count as `measured`; and a `published-measured` disclosure of a limit or risk never clears an affirmative security assurance.
- **Correction-note contract:** If a future `*(Corrected ...)*` or `**Last Updated:**` legal amendment quotes a retired PQC phrase verbatim, Guard 1 MUST NOT be weakened with naive prefix or `sed` stripping — use paren-depth-aware italic/amendment span tracking with a counted occurrence cap (learning `2026-10-27`).

### 3. Owned vs. Vendor-Blocked Exception Separation

Layer A maintains strict polarity on `connections[].in_transit.pqc_exception`:

- **Owned `classical-exception` connections** (`stunnel4`, Cloudflare edge/origin TLS, and Soleur-managed OpenSSH hops) MUST carry a `pqc_exception` block with `expires_on <= 90` days and a `tracking_issue`, using the same renewal discipline as ADR-140's `exception` clock.
- **`vendor-blocked` connections** (third-party SaaS endpoints and Terraform Go `crypto/ssh` outside Soleur's deployment control) are **forbidden** from carrying a `pqc_exception` block so unfixable vendor timelines never trigger chronic rubber-stamp 90-day merge freezes. They require non-empty `pqc_evidence` (`>= 8` chars) and are governed by `providers[]` `retrieved_on` freshness (180-day FAIL, 14-day advance warning) plus Wave 1's weekly live probe ratchet (`#13768`).
- **`n/a-plaintext-exception` connections** (including closed accepted-risk record `#10136` expiring `2027-01-31` for zot private-net hops and open `#13782` for `deploy.soleur.ai -> web-1 webhook (:9000)`) are strictly paired bidirectionally with `cert_verification == "off"` and carry ADR-140 `exception` (never `pqc_exception`).

  > **Superseded 2026-12-18 (#12867), as to "expiring `2027-01-31`":** #10136 is void from 2026-11-28; see #14368.

### 4. Soleur-Internal vs. Portable User-Repo Plugin Boundary

- Soleur's Hetzner/Cloudflare/Supabase ledger (`scripts/encryption-posture-ledger.json`) and internal Layer A linter (`scripts/lint-encryption-posture.py`) stay strictly internal to the `jikig-ai/soleur` repository.
- Portable Soleur plugin checks targeting user repositories (`preflight` Check 12 user-repo portable mode/fallback in `#13773` — preserving `ADR-140`'s blocking repo-local `scripts/lint-encryption-posture.py` path inside `jikig-ai/soleur` — and `verification-scaffold` `pqc-crypto-lint` in `#13775`) MUST inspect generic cryptographic and configuration signals only, MUST NOT couple to Soleur's internal ledger or Hetzner topology, and MUST ship **advisory-first** so downstream repositories are never blocked by vendor-blocked PQC dependencies.
- Classical fallback MUST remain preserved across Waves 1–4 wherever BYOK callers, user webhooks, browsers, or Terraform Go `crypto/ssh` still depend on classical negotiation, except where a dedicated ADR mandates fail-closed PQ-only enforcement on a Soleur-controlled closed loop (`ADR-341` `keyward` `age1pq1` merged in PR `#13760` and slice B `--curves X25519MLKEM768` tracked in `#13762`).

### 5. Layer A Schema Contract, Modularization Trigger & Expanded Sweep Surface

- **Additive `schema_version: 1`:** All Wave 0 additions (`asymmetric_primitives[]`, `providers[]`, `stores[].at_rest.{symmetric_key_bits,pqc_status}`, `connections[].in_transit.{min_tls_version,pqc_kex,pqc_evidence,pqc_exception}`) are optional in `scripts/encryption-posture-ledger.schema.json` (preserving `additionalProperties: false` and backwards compatibility with synthesized fixtures) and populated completely on the real repo ledger. `providers[]` is trimmed in Wave 0 to only the fields Guard 2 validates (`provider`, `tier`, `compliance_posture_key`, `dpa_status`, `retrieved_on`, optional `expenses_provider`/`tracking_issue`/`notes`); Wave 1 (`#13768`) adds probe fields (`tls_endpoints`, `expected_kex_group`, `verify_by`, etc.) additively.
- **PA-8 isolation:** `knowledge-base/legal/art30-reverification-triggers.yml` remains strictly scoped to PA-8 log-retention triggers and is untouched by PQC governance.
- **Modularization trigger (`3,000`-line threshold exceeded at Wave 0):** Wave 0's four Layer A guards grew `scripts/lint-encryption-posture.py` from 2,511 lines past the 3,000-line single-file hygiene threshold. Before Wave 1 (`#13768`) adds weekly probe fields or checks, keep `scripts/lint-encryption-posture.py` as the thin CLI entrypoint and split helpers into `scripts/lib/encryption_posture/` while auditing every name-keyed reader and harness constraint first: `scripts/lib/test-affected-paths.sh` (adding `"scripts/lib/encryption_posture/"` and maintaining lockstep for any newly cited `enforced_at`/`evidence` paths), `plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`, `plugins/soleur/test/fixture-relative-assert.baseline.txt`, `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv`, `scripts/test-affected-kb-consumers.test.sh` + `scripts/test-affected-kb-consumers.baseline.txt` (1-hop KB-literal visibility limit: keep `knowledge-base/` path literals in the entrypoint or register them explicitly), and `scripts/lint-encryption-posture.test.sh` (both `SUT_EXEC` `sys.path` compilation and `run_mutation*` single-file `# MUTATION-TARGET:` targeting).
- **Expanded sweep surface (three-site documentation coupling):** Wave 0 expands the `encryption-posture` Layer A sweep surface beyond the ADR-140 2026-12-06 surface to include: (1) all markdown files under `docs/legal/` and `plugins/soleur/docs/pages/legal/` (unlinked corpus PQC scan), (2) `knowledge-base/legal/compliance-posture.md` and `knowledge-base/operations/expenses.md` (provider DPA/expense parity), and (3) code files cited by `connections[].enforced_at`, `asymmetric_primitives[].enforced_at`, and `app-layer-envelope` `evidence` (such as `apps/web-platform/server/byok.ts`). This expanded surface remains strictly disjoint from `.github/actions/bot-pr-with-synthetic-checks/action.yml` `ALLOWED_PATHS` (`{knowledge-base/project/weakness-digest.md}`), documented across all three coupled sites (`ADR-140` addendum, `.github/actions/bot-pr-with-synthetic-checks/action.yml`, and `scripts/required-checks.txt`).

### 6. What a Layer A PASS Does and Does NOT Grade (Honesty Gate)

A Layer A `--repo-sweep` PASS proves:

- Schema validity, `pqc_exception` owned-vs-vendor polarity, and bidirectional `plaintext-exception` / `symmetric_key_bits` / `n/a-plaintext-exception` consistency across all ledgered stores, connections, asymmetric primitives, and providers.
- Zero PQC overclaims across all markdown files under `docs/legal/` and `plugins/soleur/docs/pages/legal/` (both anchor-cited and unlinked passages, normalized against HTML entities, inline tags, zero-width characters, Unicode dashes, and markdown emphasis wrappers).
- Exact DPA status parity against `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`), active Tier-1 parity against `knowledge-base/operations/expenses.md` (`## Recurring`), and non-stale/non-future `retrieved_on` dates (`<= 180` days).
- Every explicit repo-prefixed code path cited in `connections[].enforced_at` and `asymmetric_primitives[].enforced_at` resolves under `--repo-root` (symlink-confined, no brace globs, `>= 1` path floor), every `app-layer-envelope:<scheme>` `evidence` anchor resolves verbatim in comment-stripped application code, and no non-test `cryptsetup ... luksFormat` invocation passes an explicit weak `--cipher`/`-c` or `--key-size`/`-s`.

A Layer A PASS does **NOT** grade:

- **Live runtime TLS/SSH/age KEX negotiation** on remote endpoints or hosts (covered by Wave 1 `#13768` weekly probe and `#13770`/`#13771`).
- **Live active LUKS cipher/key-size** on already-formatted running volumes, or mandatory explicit `--cipher`/`--key-size` pinning on the 5 production `luksFormat` scripts (both land in Wave 1.5 `#13772` alongside `workspaces-luks-verify.yml`).
- **Non-legal public surfaces** — marketing pages, blog posts, `README.md`, `llms.txt`, JSON-LD, and in-app UI copy are NOT scanned by Guard 1; whole-surface public PQC claim gating (`ADR-281` / C5) is assigned to `#13776` / `#13779`.
- **Bare basenames in `enforced_at` prose** — Guard 3 resolves repo-prefixed code paths (`.github/`, `apps/`, `scripts/`, `infra/`, `plugins/`) only; secondary bare basenames appearing in explanatory prose (such as `bastion-egress.sh`, `ci-ssh-key.tf`, `model.c4`) are not resolved.
- **Single-row current-HEAD Guard 1 vs. full C1–C6 claimability** — Guard 1 is a single-row, current-HEAD syntactic gate: it exempts lines cited by `full-pqc` rows (`hybrid-pqc` / `pqc-only` / `hybrid-mlkem` / `hybrid-sntrup`, including `keyward.age_recovery_escrow`) and permits symmetric-only `"quantum-resistant"` wording on `symmetric-256-grover-safe` rows, and does **not** yet mechanically enforce C1 merge-base anti-self-certification, multi-hop weakest-row path composition, C2 evidence decay, or C3 human-principal sign-off (those remain review-enforced until Wave 4 `#13779` ships the C1–C6 `public-security-claim-ledger.md` parser).

## Alternatives Considered

| Option | Why Rejected |
|---|---|
| Bump `schema_version` to `2` | Breaks 248 existing test assertions across synthesized fixture ledgers in `lint-encryption-posture.test.sh` for zero safety gain; ADR-141 (`live_coverage_floor`) already established additive optional top-level keys on `schema_version: 1`. |
| Separate `scripts/lint-pqc-posture.py` and new CI job | Duplicates ledger parsing, canonical/mirror legal resolution, and exception date arithmetic while forcing edits to `ci.yml` and `ci-test-aggregator-diagnosis.test.sh` W3. Extending `scripts/lint-encryption-posture.py` rides the already-armed `encryption-posture` required check inside `test`. |
| Apply 90-day `pqc_exception` clocks to `vendor-blocked` SaaS connections | Vendor roadmaps (`api.github.com`, `api.stripe.com`, `freetsa.org`) are outside Soleur's deployment control; 90-day merge freezes on unfixable vendor rows create chronic rubber-stamp renewals. Governed by `providers[]` freshness + Wave 1 `#13768` probes instead. |
| Add a permanent `luks_cipher_pinned` opt-in boolean (`MB-P8`) in Wave 0 | Zero production LUKS formatters are pinned until `#13772`, making a `false`-default boolean dead in Wave 0 and a future opt-out footgun. Ship unconditional weak-flag rejection (`MB-P7`) now and unconditional mandatory-flag pinning in `#13772`. |
| Add a new `AGENTS.md` `hr-*` rule or model-visible PQC skill | Violates `cq-agents-md-tier-gate` (domain-scoped per ADR-140) and exhausts `SKILL_DESCRIPTION_WORD_BUDGET`. |

## Consequences

- Every Wave 1–4 component migration (`#13768`–`#13779`) operates under a single machine-verified ledger schema, explicit HNDL triage, and hermetic Layer A anti-overclaim enforcement.
- Pre-existing gaps (`byok.encryption_envelope` tracked `#2612`, `deploy.soleur.ai -> web-1 webhook (:9000)` tracked `#13782`, and the 5 open Art. 28(3) vendor DPAs) are surfaced honestly in CI without false greenwashing.
- Because `jikig-ai/soleur` is public, ledgering `#13782` makes the plain-HTTP private-network `/hooks/infra-config` hop searchable; `#13782` must be remediated rather than rolling-renewed past `2027-03-06`.
- Addendum (2026-12-13): the `#13782` plaintext exception above is closed by ADR-346's cutover, pending the post-merge `peer_sessions` readback; the cutover moved the hop to TLS 1.3 (`deploy.soleur.ai -> web-1 webhook (stunnel4 :9443 -> :9000)`, `pqc_kex: classical-exception` tracking `#13778`); the historical text above is kept as written.

## C4 Impact

No C4 model edit is required for Wave 0. All human actors, external systems, and containers (`platform.plugin.kb`, `platform.infra.supabase`, `platform.infra.tunnel -> platform.infra.hetzner`, volumes, and bastion) are already modeled in `knowledge-base/engineering/architecture/diagrams/{model,views,spec}.c4`, and `scripts/encryption-posture-ledger.json` is a committed repo file rather than a runtime container (ADR-141 precedent). Wave 1 (`#13768`) will evaluate C4 updates when introducing live weekly provider probe workflows.

## Addendum (Wave 4, `#13779`, `2026-12-29`)

Wave 4 (`#13779`, PR `#14961`) updates §6 Honesty Gate and records three binding structural boundaries executed under CTO Rulings T1–T5 and CLO Rulings L1–L4:

1. **Mechanical enforcement of §2 C5 & two-part C1 (`scripts/pqc-public-claim-guard.test.sh`):** Standalone guard `scripts/pqc-public-claim-guard.test.sh` (registered in `scripts/test-all.sh` and wired as an always-on member of `guards-ruleset` in `.github/workflows/ci.yml` with `fetch-depth: 0`, `GITHUB_BASE_REF`, and `MERGE_GROUP_BASE_SHA` so `docs_only` / `CI_ORACLE_LANE=on` PRs cannot skip it) mechanically enforces C5 across 43 verified public-copy surfaces (single-source parity-checked against `AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS`) plus structural directory closure over `apps/web-platform/app/` (excluding `api/` and `internal/`) and `apps/web-platform/public/`, plus two-part C1 merge-base anti-self-certification over both `knowledge-base/legal/public-security-claim-ledger.md` (`Part 1A` and `Part 1B` `P*` rows) and parsed claimability projections of `scripts/encryption-posture-ledger.json` (exempting benign metadata fields `retrieved_on`, `verify_by`, `tracking_issue`, `notes`, `expires_on`, and `reevaluate_when`; `disclosed_as` changes trip C1). While `claimable_P_rows == 0` at merge base, any `PQC_OVERCLAIM_RE` match on any scanned public surface fails closed; if a future PR encounters `claimable_P_rows > 0` at merge base, the guard fails closed with `ISSUE-D-PER-ROW-BINDING-REQUIRED` until `#14967` (Issue D) wires explicit per-row `P*`-ID binding alongside the paren-depth correction-note contract against C3-signed copy. C2 evidence-decay commit diffs and C3 human-principal written sign-off remain review/process-enforced.
2. **Static `SURFACES` exclusion of engineering guidance & CPO-3 dynamic catalog check:** `plugins/soleur/skills` and `plugins/soleur/agents` (41 Wave 2 PQC engineering-guidance files from `#13773`/`#13775`/`#13776`) are deliberately excluded from static `SURFACES` so internal developer skills do not false-trip public-claim enforcement. To prevent Eleventy build-time leaks via `plugins/soleur/docs/_data/{skills,agents}.js`, `scripts/pqc-public-claim-guard.test.sh` runs a stdlib-Python CPO-3 catalog extractor over skill frontmatter `name`/`description` and agent frontmatter + first body summary line with a single-token (`count=1`) carve-out strictly limited to `pqc-crypto-lint` in `plugins/soleur/skills/verification-scaffold/SKILL.md` `description:`.
3. **Sibling SHA-512 CLA archival hash-chain (`apps/cla-evidence/scripts/cla-archival-anchor.sh`):** Monthly `.github/workflows/cla-evidence-timestamp.yml` runs preserve byte-identical `manifest.jsonl` (`schema_version: "1.0"`) and FreeTSA `manifest.tsr` compatibility while building and verifying a closed-9-key sibling `timestamps/<YYYY-MM>/chain-anchor.json` (`chain-anchor-<run_id>-<attempt>.json` in R2) linking each month via cumulative SHA-512 before WORM upload. `chain-anchor.json` is an un-timestamped, R2-WORM hash-link index carrying aggregate file hashes and month metadata only (zero contributor PII) until offline `cla-archival-anchor.sh re-timestamp-pq` runs against a NIST FIPS 204/205 RFC 3161 TSA (tracked in `#14966`). No C4 diagram edits are made in `#13779` (pre-existing FreeTSA/R2 C4 omission remains tracked in `#7818`); `ADR-341` requires no edit (Keyward `keyward/v2` runtime unchanged; `2027-06-30` deadline armed via `scripts/followthroughs/keyward-mldsa-trigger-14965.sh` on `#14965`).

## Addendum (`#12867` J-g, `2027-01-01`)

The CI SSH jump moved to the bastion on 2026-12-31 (PR `#15037`, commit `a5827b337b`). C1 to C6 are unchanged. This addendum re-grades two ledger rows and records three grading rules for SSH rows.

**Why the two rows move.** A CTO ruling on C1 (`knowledge-base/project/specs/archive/20261211-151338-feat-one-shot-13771-hybrid-pq-ssh-kex/decision-challenges.md`, "ADR-343 C1 per-row wire proof boundary") held both bastion SSH rows at `classical-exception` until `local.jump_holder` is the bastion and a live `jump-dial-probe.yml` logs `holder=bastion`. The ledger rows added that the probe must come after the last host replace. Both are now met.

- **Measured.** `jump-dial-probe.yml` run `53059120868` (`ubuntu-26.04` runner, `holder=bastion verdict=PASS targets=4 ok=4`): bastion, web-2 and git-data `mlkem768x25519-sha256`; web-1 `sntrup761x25519-sha512@openssh.com`. The apply of the move, `apply-web-platform-infra.yml` run `53058417499` (`ubuntu-24.04` runner): bastion `sntrup761x25519-sha512@openssh.com`; it measured only that hop.
- **Rows.** "jump client -> bastion sshd" and "bastion soleur-jump forward -> web hosts and git-data" go from `classical-exception` to `hybrid-sntrup`. The second grade covers OpenSSH callers only: Terraform's Go client uses the same forward, is classical, and keeps its own `vendor-blocked` row. "GitHub Actions runner -> jump holder sshd" stays `hybrid-sntrup`.

**Grading rules for SSH rows in `scripts/encryption-posture-ledger.json` (CTO rulings, 2027-01-01):**

1. **Shared hop.** The weakest measured OpenSSH caller or target sets the grade.
2. **Scope of the proof.** A probe started on a runner and dialed through the real hosts meets C1 only for the host generation it measured: here bastion `183797635`, web-2 `183816771`, git-data `183366490`, and web-1.
3. **After a replace** of a measured host, its rows keep their grade and `pqc_evidence` starts with `[prod-unmeasured]` until a new probe has dialed the new host; a replace that changes the KEX settings puts the row back to `classical-exception`. Steps: `bastion-host.md`, "The jump-dial probe". A return of the jump to web-1 changes no grade.

**Next grading.** When the four bridge workflows on `ubuntu-24.04` have moved (`#15107`) and a bridge run logs `jump_up ... holder=bastion kex=mlkem768x25519-sha256`; for the forward also when web-1 is retired (`#12871`).
