---
title: "feat(keyward): slice B-1a, the git-data host client (PQ-only TLS, enroll, bind, unlock) built dark"
date: 2026-12-10
slug: feat-keyward-slice-b-host-enroll-release
branch: feat-one-shot-keyward-slice-b-host-enroll-13762
issue: 13762
closes: none
refs: [13762, 13620, 13889, 13890, 13891, 13779, 13633]
type: feat
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# keyward slice B: git-data host enrolls with keyward and releases its LUKS passphrase at boot

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

This PR is **B-1a**, the first of four increments (B-1b #13889, B-2 #13890, B-3 #13891). It ships the host client dark: no cloud-init wiring, no Worker change, no operator act.

## Enhancement Summary

**Deepened on:** 2026-12-10, after a six-seat plan review (DHH, Kieran, code-simplicity, architecture-strategist, spec-flow, CTO devex) whose forks the CTO ruled as R1-R5.
**Sections enhanced:** Proposed Solution (transport, state, enroll, verify workflow), Guard Contract (Guards 1-5), Observability, Acceptance Criteria, Test Scenarios, Dependencies & Risks; new deep-dive (deepen-plan §4.5) and Downtime & Cutover sections.
**Agents used:** framework-docs-researcher (Context7, pkg.go.dev, go.dev, setup-go, cryptsetup man pages), security-sentinel, test-design-reviewer, observability-coverage-reviewer, learnings-researcher (with the deepen-plan §4.5 network checklist), a verify-the-negative and post-edit self-audit pass, and the CTO for rulings D1-D5. The deepen fan-out was bounded to these seats because the six-seat review panel had just run on the same plan.

### Key Improvements

1. Bind is add-only (R1); keyslot removal, its OOM-prone probe loop and the break-glass defect it carried are gone from B-1a.
2. Every routine git-data replace and binary bump is a window-paired re-enroll (R2, D1), and break-glass splits into KEK-intact and KEK-lost (#13895) to match the live Worker (R3).
3. Merging B-1a can no longer fire the production infra apply (R4), and B-1a publishes nothing (R5).
4. Transport trusts only an embedded root set (D2), bounds every attempt, and prints only allowlisted reasons. The process locks its memory, refuses `GOTRACEBACK` and disables core dumps (D4).
5. State is one atomic file following the repo's `writePin` precedent. Terminal refusals keep `pending` (never a new counter), enroll resumes by phase, and a re-run reads `enrolled.json` only (D3).
6. Release-path builds use a sum.golang.org-verified toolchain and modules with no cache (D5). Tests keep a cache with `go mod verify`.
7. The Guard 1-5 mutation rows were rebuilt so each actually turns RED: a `curves` seam, recorded `SupportedCurves`, a `go/types` allowlist census, literal cryptsetup argv forms, a different `boot_id` on resume, a deterministic flock pause, `policy.js` as the Bun oracle, and an injected clock.

### New Considerations Discovered

- `GET /v1/window-open` returns only a boolean (C7), so window settings are checked by the `window` verb through admin `status` (D1, B-1b #13889).
- The unlock deadline must fit `git-data-luks-reopen.service`'s `TimeoutStartSec=300` (default now 180 s).
- `git-data-emit` strips quotes and truncates to 180 bytes, so B-2 passes enroll fields as tags.
- `age_r_too_large` is 413, and `enroll_write`/`audit_write` are transient 500s.
- filippo.io/age v1.4.0 is the latest release (PQ by default), and `ConnectionState.CurveID` needs Go 1.25.
- `tlsmlkem` is on by default from Go 1.24. `luksAddKey` takes its options first.
- Ubuntu 24.04's curl cannot run the discoverability probe.

## Overview

Slice B of the keyward design (parent #13620, ADR-341): the git-data host creates its own Ed25519 key, enrolls with the live keyward Worker inside an operator-opened window, escrows a recovery secret R encrypted to the operator's post-quantum age recipient, and at every boot fetches its LUKS passphrase from keyward over a TLS handshake that offers only the hybrid post-quantum group, with the Doppler path kept as a phase-1 fallback. The plan carries the seven requirements recorded in #13762.

## Research Insights

### Premise Validation

Checked on 2026-12-10 against `origin/main` (`ae1bb0f433`) and GitHub:

- **#13762** is OPEN and is the issue this plan targets; no merged PR closes it. Collision pre-check: the only open PR naming it is this branch's draft PR #13884 (expected). A foreign `test-all.sh` process from another worktree (`feat-one-shot-13849-rebalance-k12-shards`) was running; it is unrelated and shares no files.
- **#13620** (parent) is OPEN. Its body still describes tang + clevis; the binding design is the 2026-12-06 brainstorm comment and ADR-341 (keyward). The slice B outline lives in the archived plan `knowledge-base/project/plans/archive/20261207-112020-2026-12-06-feat-git-data-off-provider-key-release-plan.md` §Slice B and §Host side.
- **#13633** (online re-encrypt) is OPEN and blocked by #13350 (no verified git-data backup). It stays out of scope; requirement 1 exists because #13633 is not done.
- **#13770 / #13771 / #13772** are OPEN PQC epic items. #13772's keyward half (PQ age recipient) already shipped in act 1 (PR #13760, ADR-341 amendment 2026-12-08); its LUKS cipher-pinning and BYOK halves do not overlap this plan. #13770 (zone TLS pinning, cloudflared) and #13771 (SSH KEX) touch `cloud-init-git-data.yml` (`01-hardening.conf`) but not the keyward path; no overlap in the lines this plan edits beyond the shared file.
- **#13779** carries the ML-DSA admin-key trigger (earlier of Cloudflare marking the Workers ML-DSA API stable, or 2027-06-30). Requirement 6 here is the admin-keys-only rotation command that migration needs; the ML-DSA signature itself stays in #13779.
- **No host client exists on main.** `git grep -n keyward -- apps/web-platform/infra/` finds only `keyward-account.tf`; there is no `keyward-client.sh`, no enroll unit, no `hcloud_primary_ip`, and `git-data.tf` still has `public_net { ipv4_enabled = true }`. The plan is a build, not a fix.
- **The Worker side of slice B is already live.** `apps/keyward/worker/src/label-do.js` implements `/v1/enroll` (body `{label, host_pub, counter: 0, age_r, r_sha256, boot_id}`) and `/v1/release` (body `{label, counter >= 1, boot_id}`), `policy.js` `decideEnroll` refuses `no_window`, `signature`, `ip`, `counter`, `expect_kek`, `kek_exists`, `recovery_unacked`; `index.js` serves `GET /v1/window-open?label=prd`. No Worker change is needed for the host client, so no keyward deploy is needed for this PR.
- **Signed format is v2.** `crypto.js` `canonical()` signs `keyward/v2\nORIGIN\ned25519\n<METHOD>\n<PATH>\n<label>\n<counter_or_nonce>\n<sha256_hex(body)>` with `ORIGIN = https://keyward.soleur-keyward.workers.dev`. `apps/keyward/worker/test/fixtures/canonical.json` holds expected bytes computed with `sha256sum`/`openssl`, and its `_comment` says "The slice B shell client must reproduce every case".
- **user_data headroom measured today:** `bash apps/web-platform/infra/git-data-userdata-budget.sh --json` → `{"raw":160298,"stripped":95926,"stored":30800,"cap":32768,"headroom":1968}`. The PQ recipient (`age1pq1` + 1952 bech32 chars) costs about 1,720 B stored, which leaves about 248 B: the ADR's "230–245 B" figure still holds within a few bytes.
- **The git-data host is not in the per-merge apply set.** `hcloud_server.git_data` is replaced only by the `git_data_host_replace` / `git-data-host-rotate` dispatch in `.github/workflows/apply-web-platform-infra.yml`; a merged change to `cloud-init-git-data.yml` reaches the live host only at the next operator-authorized replace.
- **Existing pinned-binary pattern:** `cloud-init-git-data.yml` installs the Doppler CLI from a GitHub release with a per-arch sha256 committed in `modules/git-data-userdata/main.tf` (`local.git_data_doppler_sha256`) and checked with `sha256sum -c -` before extraction.
- **Recipient custody:** `keyward-admin keygen` printed the recipient at act 1 ("age recipient for the host's recovery R (slice B): …"); it is not committed anywhere on main (`git grep age1pq1` finds only the regex and docs). The repository is PUBLIC, so a committed recipient is readable at `raw.githubusercontent.com` (GitHub/Fastly, not Cloudflare).

### Property List

1. P1 — The git-data host obtains its LUKS passphrase from keyward at boot without a human, only when the mapper is closed.
2. P2 — The passphrase never crosses a TLS session that a future quantum computer could decrypt: the release call completes only over `X25519MLKEM768`, never a classical group (req 1).
3. P3 — When the post-quantum handshake fails, the outcome is defined, paged and recorded, including the post-slice-C break-glass and R re-escrow path (req 2).
4. P4 — Every binary that touches the passphrase or R in plaintext has a named source, a pinned hash checked before use, and a named owner for its CVEs (req 3).
5. P5 — The host's user_data stays under Hetzner's 32,768 B cap with the recipient, the enroll path and the client present (req 4).
6. P6 — The recipient the host encrypts R to cannot be chosen by whoever can deploy keyward or anything on Cloudflare; its integrity is checked against a value the operator holds (req 5).
7. P7 — The admin keys can be rotated without touching the age recovery identity (req 6).
8. P8 — `ack-recovery` passes only for an R that opens the real volume, so a keyward that substitutes R' is caught at ack, not at break-glass (req 7).
9. P9 — The host escrows R with keyward before R is ever placed in a keyslot, and enrollment is idempotent across crashes and re-runs.
10. P10 — Release requests survive crashes and retries without tripping the Worker's clone evidence (counter fsynced before send, a retry resends the same signed body).
11. P11 — Every operator act (deploy, window, arm, ack-recovery, replace) is handed over as an exact command, never run by an agent.

### Cut List

- Fetching the recipient from keyward → P6 forbids it outright (#13762 req 5; ADR-341 amendment 2026-12-08). Cut, not researched.
- A Worker change for slice B → P1/P9/P10 are already served by the live `/v1/enroll` and `/v1/release` (`label-do.js`). Cut: no Worker edit, no deploy in this PR.
- A host-side rate limit, credential rotation or automatic lock → superseded by CTO ruling C1 (2026-12-06). Cut.
- Header escrow to keyward / `recovery-import` → superseded by C3. Cut.
- A new Sentry project or alert rule for host events → the existing git-data emit chain (Sentry + Better Stack, `cloud-init-git-data.yml` emit helpers) and the keyward Worker's own `release`/`enroll` pages already cover the signals; new stage names only. Cut.

### Relevant files (read on main)

- `apps/keyward/worker/src/crypto.js` — `canonical()` (v2 signing bytes), `verifySignature()` (Ed25519 over SPKI base64), `derivePassphrase()`.
- `apps/keyward/worker/src/policy.js` — `decideEnroll()` refusal order (`no_window`, `signature`, `ip`, `counter`, `expect_kek`, `kek_exists`, `recovery_unacked`); `isEnrollRetry()` answers a re-sent enroll with `already_enrolled`.
- `apps/keyward/worker/src/label-do.js` — `releaseShape()` (`counter >= 1`, `boot_id` ≤ 64 chars), enroll shape (`age_r` ≤ `LIMITS.maxAgeRBytes` = 4096, `r_sha256` hex), replay of the last counter pages as `release`/`replay`.
- `apps/keyward/worker/src/config.js` — `ORIGIN`, `LABELS = ["prd","rehearsal"]`, `LIMITS`.
- `apps/keyward/worker/test/fixtures/canonical.json` — cross-language fixture the host client must reproduce.
- `apps/keyward/bin/keyward-admin.ts` — `keygen()` (writes three files, refuses overwrite), `windowBody()`, `ackRecoveryCore()`, `pqCurlArgs()` (`--disable --noproxy * --proto =https --curves X25519MLKEM768`), `HANDSHAKE_REFUSED = {35, 59}`, `AGE_RECIPIENT_RE`.
- `apps/keyward/README.md` §Operating — the operator command forms for `window`, `arm`, `ack-recovery`, break-glass.
- `apps/web-platform/infra/git-data.tf` (`hcloud_server.git_data`, `image = "ubuntu-24.04"`, `public_net { ipv4_enabled = true }`, `user_data = base64gzip(module.git_data_userdata.rendered)`), `modules/git-data-userdata/main.tf` (render map, per-arch Doppler sha256), `cloud-init-git-data.yml` (`STAGE=luks_open` birth heredoc, Doppler CLI install with `sha256sum -c -`, Sentry/Better Stack emit helpers), `git-data-luks-reopen.{sh,service,timer}`, `git-data-luks-reopen-failure.service` (still reads `GIT_DATA_LUKS_KEY` through `doppler run`), `git-data-userdata-budget.sh` (hand-mirrored render; `git-data-render-strip-parity.test.sh` keeps it equal to the module).
- `.github/workflows/apply-web-platform-infra.yml` `git_data_host_replace` job and `scripts/lib/git-data-boot-signal-poll.sh` `git_data_boot_verify()` (Better Stack read from Actions).
- `scripts/encryption-posture-ledger.json` — keyward rows; the `operator machine -> keyward` row's `pqc_exception` already names #13762 and says slice B's release call "keeps its own requirement".

### Institutional learnings applied

- `2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`, `2026-07-03-base64gzip-hetzner-user-data-and-discrimination-test-must-exercise-sut.md` — measure with Terraform's own `base64gzip`, on real bytes; never `gzip -9`, never repeated stub bytes.
- `test-failures/2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md` — any file the render reads is a host replace when edited; the deferral table is per file.
- `2026-03-20-checksum-verification-binary-downloads.md`, `2026-04-06-doppler-cli-checksum-cloud-init.md` — commit version + per-arch sha256 in the repo, never fetched from the download server; verify before extract.
- `2026-09-24-a-pinned-binary-guard-proved-the-file-and-the-gate-resolved-the-name.md` — the guard must pin the name the consumer resolves (absolute path to the pinned binary), not only the bytes on disk.
- `2026-04-19-cloud-init-packages-stage-silent-drop-audit.md` — cloud-init package failures are silent; assert required binaries fail-loud.
- `security-issues/2026-12-09-pqc-tls-ssh-probe-openssl4-spoofing-and-guard-vacuity.md` — a PQ probe must not trust server-echoed text; parse only the client's own handshake facts.
- `security-issues/2026-12-09-two-correct-rulings-composed-into-a-laundering-path.md` — a recovery instruction may trust only a passed verdict; a refused value gets a different field name.
- `2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md` — fix the class, not the instance; replayable signed bodies need the throttle; fail-safe defaults.
- `2026-07-24-guest-luks-store-must-gate-consumer-on-mount-and-guard-suite-must-pin-fail-loud-semantics.md` — gate consumers on `findmnt -no SOURCE`; pin exit-code semantics in tests.
- `2026-12-08-keyward-slice-a-three-reds-to-diagnose-outside-the-diff-first.md` — diagnose CI reds outside the diff first.
- `2026-12-08-pqc-anti-overclaim-guards-pre-shlex-fd-stripping-and-adjacent-wrap.md` — the encryption-posture lint strips redirections before tokenizing; write `curl`/`cryptsetup` lines it can parse.
- No learning covers argon2id OOM during `luksAddKey`, flock+fsync counters, or the `X25519MLKEM768` curl flag: those are planned from primary docs and the archived plan's implementation facts.

### External facts (retrieved 2026-12-10)

- Ubuntu 24.04: openssl 3.0.13 (main), age 1.1.1 (universe) — <https://packages.ubuntu.com/noble/openssl>, <https://packages.ubuntu.com/noble/age>. OpenSSL 3.0 does Ed25519 `genpkey`, `pkeyutl -sign -rawin` and SPKI `pkey -pubout -outform DER` — <https://docs.openssl.org/3.0/man1/openssl-pkeyutl/>.
- Ubuntu 26.04 LTS (Apr 2026, support to 2031): openssl 3.5.5 (main), curl 8.18.0 (main), age 1.2.1 (universe, no `age1pq1`) — `https://packages.ubuntu.com/resolute/{openssl,curl,age}`. Hetzner `ubuntu-26.04` image availability unverified.
- age v1.3.0 (2025-12-27) added hybrid PQ recipients; v1.4.0 (2026-12-01) is latest; assets `age-vX.Y.Z-linux-{amd64,arm64}.tar.gz` with Sigsum `.proof` files, no checksum list — <https://github.com/FiloSottile/age/blob/main/SIGSUM.md>. Go library `filippo.io/age` exposes `ParseHybridRecipient` / `Encrypt` — <https://pkg.go.dev/filippo.io/age>.
- curl `--curves` (since 7.73.0) restricts the offered TLS groups — <https://curl.se/docs/manpage.html>. stunnel/static-curl publishes no checksums or signatures.
- Go ≥ 1.24 crypto/tls supports `X25519MLKEM768`; a populated `CurvePreferences` offers only the listed groups — <https://go.dev/doc/go1.24>, <https://pkg.go.dev/crypto/tls>.
- Cloudflare lists `*.workers.dev` as accepting `X25519MLKEM768` client-to-edge — <https://developers.cloudflare.com/ssl/post-quantum-cryptography/pqc-cloudflare-products/>; measured live on ORIGIN 2026-12-09 (ADR-341 amendment).

### Conventions (AGENTS.md / CLAUDE.md)

- `hr-all-infrastructure-provisioning-servers`, `hr-prod-host-config-change-immutable-redeploy`: host config lands through cloud-init + an authorized replace, never SSH.
- `hr-menu-option-ack-not-prod-write-auth` and the operator constraints: production acts (keyward `window`, `arm`, `ack-recovery`, `deploy`; the git-data replace) are typed by the operator.
- `hr-observability-as-plan-quality-gate`, `hr-no-ssh-fallback-in-runbooks`: every new failure mode reaches Sentry or Better Stack from the host.
- `cq-test-fixtures-synthesized-only`: test keys are generated per run, never committed private keys.
- `wg-when-deferring-a-capability-create-a`: every deferred increment gets a tracking issue.

### Interop measurement (2026-12-10)

An Ed25519 key made with `openssl genpkey -algorithm ed25519`, its SPKI from `openssl pkey -pubout -outform DER | base64 -w0` (60 characters), and a signature from `openssl pkeyutl -sign -rawin` over the v2 canonical bytes of `canonical.json` case 1 verified `true` through `apps/keyward/worker/src/crypto.js` `verifySignature()` under Bun (local OpenSSL 4.1.1; the OpenSSL 3.0 manual documents the same `genpkey`/`pkeyutl -rawin`/`pkey -pubout` forms). Signing therefore needs no new binary on Ubuntu 24.04; only the TLS client and age do.

## Research Reconciliation — Spec vs. Codebase

| Archived slice-B claim (2026-12-06 plan) | Reality on main 2026-12-10 | Plan response |
|---|---|---|
| Host calls `https://keyward.soleur.ai/v1/...` | `ORIGIN = https://keyward.soleur-keyward.workers.dev` (amendment 2026-12-09); any other origin 404s and the signature binds ORIGIN | Client reads one committed ORIGIN constant; a parity test holds it equal to `config.js` |
| Canonical bytes `keyward/v1\n<METHOD>...` | v2: `keyward/v2\nORIGIN\ned25519\n...` | Client mirrors v2; `canonical.json` is the contract |
| `curl --proto =https --tlsv1.2 -4` | Requirement 1: `X25519MLKEM768` only, fail closed | Client offers only the hybrid group (ruling B2) |
| `age -r <X25519 recipient>`, age 1.1.1 from apt | PQ recipient `age1pq1` (1,959 chars) needs age 1.3+; 24.04 ships 1.1.1 | Pinned age (ruling B2) |
| user_data has ~10 KB headroom | 1,968 B measured today; the recipient alone takes ~1,720 B | Room-making mechanism (ruling B3) |
| Two DO classes `KeywardControl` / `KeywardLabel` | One class `KeywardDO` by instance name | No host impact; nothing to change |
| `git-data-luks-reopen-failure.service` "no key read" is a slice-B edit | The reporter still reads `GIT_DATA_LUKS_KEY` via `doppler run` | Kept in the wiring increment (B-2) |
| Release log, recovery escrow, window gate live in the Worker | Shipped in slice A and deployed 2026-12-10 | No Worker change in slice B |

## Binding Constraints (operator brief, verbatim)

- Never read admin-full.key, admin-lock.key or age-identity.txt (do not cat/grep/open them, do not glob directories that contain them in a way that prints their contents).
- No secrets via `!` or chat.
- The keyward CLI verbs deploy, window, arm and ack-recovery are typed by the operator, never run by an agent. The plan must hand those over as exact commands, never schedule an agent to run them.
- The first `window --label prd --pin-ipv4 <git-data IPv4>` goes with slice B's first git-data replace (production host replace is operator-authorized).

Consequences for this plan: no test, script or workflow in any increment reads `$KEYWARD_HOME` or `~/.config/keyward`; every key used by a test is generated per run in a temporary directory (`cq-test-fixtures-synthesized-only`); the recipient value enters the repository only through the operator's own commit in B-2; no step below runs `keyward-admin deploy|window|arm|ack-recovery|status`.

## CTO Rulings (binding, 2026-12-10)

Full text, with rationale and dissent, in `knowledge-base/project/specs/feat-one-shot-keyward-slice-b-host-enroll-13762/decision-challenges.md`.

| # | Ruling (short form) |
|---|---|
| B1 | Four PRs: **B-1a (this PR)**, B-1b (#13889), B-2 (#13890), B-3 (#13891). B-1a is not wired into cloud-init and needs no operator act. |
| B2 | The host client is a static Go binary `keyward-host` (stdlib `crypto/tls`, TLS 1.3 minimum, `CurvePreferences = [X25519MLKEM768]` only, `CurveID` asserted before any request byte; `filippo.io/age` ≥ v1.3 for the PQ recipient; stdlib ed25519). Built reproducibly in our CI; per-arch sha256 committed; CVE owner: the keyward maintainer role; bump watcher required (lands in B-2). |
| B3 | The recipient is embedded in the binary (`go:embed`); one artifact per arch is published as a GitHub release asset tagged `keyward-host-<sha256[:16]>`; user_data carries only URL + sha256 for the active arch; B-2's render keeps ≥ 512 B headroom. |
| B4 | Error classes `pq_refused`, `tls_cert`, `network`, `upstream`, `terminal`; phase-1 fallback rules; post-slice-C never-downgrade; break-glass re-escrow. |
| B5 | `rotate-admin-keys` (+ `--promote`), CLI only, never touches the age identity — in B-1b. |
| B6 | Host emits `r_sha256`, `age_r_sha256`, `host_key_fp` at enroll; `ack-recovery` requires both `--expect-*` flags — host emission in B-1a, CLI in B-1b, boot-verify printout in B-2. |
| B7 | Host key is Ed25519 at first enrollment, at `/var/lib/keyward/host.key` (0600). |
| B8 | Client in `apps/keyward/host/`; secrets reach cryptsetup only through stdin or a pipe fd; enroll unit separate from reopen; counter and host key on the root disk with file and directory fsync. |
| B9 | Ledger rows and C4 edges land in B-2 with the wiring; `hcloud_primary_ip` into `non_store_types` in B-2. |
| B10 | B-1 split into B-1a / B-1b; bump watcher in B-2, one green scheduled run before the rehearsal. |
| B11 | Phase 1: every terminal refusal falls back to Doppler and pages; `locked` never blocks the Doppler path; any terminal refusal restarts slice C's 14-day clock. After slice C: all block, `locked` waits for the operator, the rest retry. |
| R1 | (plan review) `keyward-host` never removes a keyslot; bind is add-only with presence checks; a `retire` verb lands with break-glass in slice C, after ack, records ownership in LUKS2 token metadata, and ships before the 32-slot cap can be reached. |
| R2 | (plan review; amended by D1) Every git-data replace, including a binary bump, is paired with an operator `window --expect-kek --pin-ipv4` and a re-enroll; B-2's dispatch refuses unless `window-open` is true, and the `window` verb checks the settings through admin `status`; a paired replace does not reset slice C's clock; the bump watcher batches. |
| R3 | (plan review) Break-glass splits into KEK intact (`--expect-kek --discard-unacked-recovery`, P unchanged) and KEK lost (#13895, a slice C gate). |
| R4 | (plan review) Guard 6, the overlay and any `apps/web-platform/infra/**` file leave B-1a (a push there fires the prd apply); B-2 adds `--min-headroom 512` on the real render. |
| R5 | (plan review) B-1a keeps only the verify workflow (pinned govulncheck, two runner images, real-cryptsetup loop job, `contents: read`); publish, pin, filled-slot mode and the zot release contract move to B-2. |
| D1 | (deepen) B-2's dispatch checks only `window-open` = true; the `window` verb reads admin `status` and exits non-zero unless `expect_kek`/`pinned_ipv4` match its flags (B-1b). |
| D2 | (deepen) Embedded root pool (ISRG X1/X2/YE/YR plus the GTS and SSL.com roots Cloudflare uses, measured in Phase 0) and a daily chain probe that pages when the live chain leaves the set. |
| D3 | (deepen) Enroll re-run reads `enrolled.json` only; repair is a host replace, no `--reenroll`. |
| D4 | (deepen) `mlockall` (exit 2 on failure), swap present → warn and page, `GOTRACEBACK` refused, `PR_SET_DUMPABLE=0`, `RLIMIT_CORE=0`. |
| D5 | (deepen) Required tests keep `setup-go` cache + `go mod verify`; repro, luks and release jobs use no cache, explicit `GOPROXY`/`GOSUMDB`, a sum.golang.org-verified `GOTOOLCHAIN`, and `build.sh` checks GOROOT and refuses sumdb-weakening env. |

<!-- lint-infra-ignore start: records the CPO sign-off conditions (B-3 before the operator-authorized prd window), not an infra step this PR prescribes -->
CPO plan-time sign-off (2026-12-10): approved with conditions — C1 this plan's `## User-Brand Impact` lists what a user sees per failure class (done below); C2 phase-1 terminal refusals fall back (ruled B11); C3 slice C's 14-day gate is a data query on `unlock_path`/`reason` (recorded under Slice C gates); C4 B-3 before B-2's prd window (operator schedule decision, row CPO-C4, commented on #13890).
<!-- lint-infra-ignore end -->

## Problem Statement

keyward's Worker is live (first deploy 2026-12-10 on the dedicated account; watcher green; lock round trip passed; state ETag record `5d0e5f1b090ede2c26899da2663836be` at 2026-12-10T09:37:49Z), but nothing on the git-data host talks to it. Until a host enrolls, the volume key still lives in Doppler, `user_data` and Terraform state, so the custody gain ADR-341 bought is zero. Building the host side is constrained by the post-quantum recovery recipient adopted in act 1 (#13762's seven requirements): the stock Ubuntu 24.04 host cannot negotiate the hybrid TLS group or encrypt to an `age1pq1` recipient, `user_data` has no room for the recipient plus a client, the recipient must not travel through Cloudflare or keyward, and `ack-recovery` cannot tell a substituted R from the real one.

## Proposed Solution

### Increments

| PR | Issue | Contents | Operator acts | Reaches the live host |
|---|---|---|---|---|
| **B-1a (this PR)** | #13762 (Ref, not Closes) | Go module `apps/keyward/host/` (TLS, signing, counter, enroll, bind (add-only), unlock, enroll emission), offline suites, verify workflow (pinned `govulncheck`, two-runner reproducibility, real-cryptsetup loop-device job; no `contents: write`), ADR-341 amendment, README host section | none | no |
| B-1b | #13889 | `keyward-admin rotate-admin-keys` (+ `--promote`), `ack-recovery --expect-r-sha256 --expect-age-r-sha256` | none | no |
| B-2 | #13890 | recipient commit, publish job (draft → prerelease `--latest=false`, stale-draft delete, zot contract), per-arch pin file and filled-slot PR mode, `git-data-userdata-budget.sh --min-headroom 512` on the real render (R4), replace dispatch refusing without an open `expect_kek` window pinned to the IPv4 (R2), active-slot count in boot verify (R1), cloud-init wiring, `keyward-enroll.service`, reopen dual path, primary IPv4, C7 gate, rehearsal step, boot-verify ack command, ledger rows, C4 edges, bump watcher | recipient commit, rehearsal window + dispatch, primary IP, prd window + replace, verification boot, ack-recovery (all CI dispatches or keyward-admin verbs, see handover) | yes, at the operator-authorized replace |
| B-3 | #13891 | web app "git-data temporarily unavailable" state (`.pen` first) + tester template | none | web app only |

B-1a and B-1b are independent and can merge in either order. B-2 is blocked by both (`gh issue edit 13890 --add-blocked-by 13889` recorded; B-1a's PR is #13884). Slice C stays #13620's final PR and #13633 stays deferred.

### Where each #13762 requirement is met

| # | Requirement | Met by | Increment |
|---|---|---|---|
| 1 | PQ TLS fail-closed release client | `keyward-host` transport: `MinVersion: tls.VersionTLS13`, `CurvePreferences: []tls.CurveID{tls.X25519MLKEM768}`, `ConnectionState().CurveID` asserted before the request is written, `//go:debug tlsmlkem=1`, refuses a set `GODEBUG`; Guard 1 | B-1a |
| 2 | PQ-handshake failure path | B4 class table in the binary's exit codes (Guard 1 rows) and in the ADR-341 amendment + README runbook (phase-1 fallback, post-slice-C retry-forever, break-glass + R re-escrow) | B-1a (records, classes); B-2 (fallback wiring) |
| 3 | Pinned binaries: provenance and owner | One binary replaces both pinned curl and pinned age: built from `apps/keyward/host/` with the Go toolchain pinned in `go.mod`, `go.sum` checked against sum.golang.org, reproducible build compared across two runner images (B-1a), per-arch sha256 committed and published (B-2, R5); owner: keyward maintainer role; per-PR pinned `govulncheck` (B-1a) + scheduled bump watcher batching bumps (B-2) | B-1a, B-2 |
| 4 | user_data headroom | The recipient rides inside the binary; user_data carries only URL + sha256 (~200 B, plan-time estimate against 1,968 B headroom on 2026-12-10); B-2 adds `--min-headroom 512` to `git-data-userdata-budget.sh` on the real render, so CI fails under 512 B (R4) | B-1a (design), B-2 (gate) |
| 5 | Recipient channel outside Cloudflare/keyward | Operator commits the recipient into the Go module (`go:embed`); the binary is fetched from GitHub release assets (GitHub/Fastly) and checked against the sha256 in `user_data`; `keyward-host info` prints the embedded recipient's sha256 so the operator can compare it with their own record; a swap still fails `ack-recovery`'s decrypt | B-1a (mechanism), B-2 (commit) |
| 6 | ML-DSA admin-key rotation | `rotate-admin-keys` never touches the age identity; the ML-DSA key type stays #13779 | B-1b |
| 7 | ack-recovery substitution | Host emits `r_sha256`/`age_r_sha256`/`host_key_fp` at enroll over the git-data Sentry/Better Stack channel (not writable by a keyward deployer); `ack-recovery` refuses unless both expected values agree with status and the decrypted R | B-1a (emission contract), B-1b (CLI), B-2 (printout) |

### `keyward-host` design (B-1a)

**Commands** (one binary, no network destination other than `ORIGIN`):

| Command | Does | Secrets in / out |
|---|---|---|
| `keyward-host info` | prints JSON `{version, go, origin, suite, recipient_sha256, recipient_present, check_build, enrolled, counter, pending, enroll_pending_phase, state_error}` (the README's `info` row defines the host-state fields; without root it still exits 0 and reports `state_error` `permission`); `recipient_sha256` is sha256 of the recipient string with no trailing newline (the slot file holds exactly that string plus at most one `\n`, anything else is malformed); never a secret | none |
| `keyward-host enroll --label L --device <by-id path>` | phase-1 enrollment and bind (below); existing LUKS passphrase read from **stdin** (B-2 pipes the Doppler key in) | P and R exist only in process memory and in a 0700 tmpfs run dir for crash-resume within one boot; handed to cryptsetup via pipe fds |
| `keyward-host unlock --label L --device <by-id path> --name git-data` | exits 0 with no request when `/dev/mapper/<name>` is already open (the 15-minute reopen timer must not spend a release); exits 19 with no request when `/var/lib/keyward/enrolled.json` is absent (first boot before enrollment, not a refusal); otherwise `release`, then `cryptsetup open --key-file=- <device> <name>` with P on the child's stdin; never prints P | P in memory only |

**Exit-code contract** (consumed by B-2's shell; pinned by tests): `0` done · `2` usage or environment refused · `10` `pq_refused` · `11` `tls_cert` · `12` `network` deadline reached · `13` `upstream` deadline reached · `14` `terminal` (see the classification table) · `15` enroll `no_window` until the deadline · `16` cryptsetup failure · `17` recipient slot empty or malformed · `18` host `state`: `damaged` (`state.json`, `host.key` or `enrolled.json` unparseable, or `host.key` missing on an enrolled host) ⇒ re-enroll with a host replace; `io` (a read, write, lock or fsync failed, e.g. a full or read-only root disk) ⇒ free space or fix the mount, then rerun, no replace; `unsafe_dir` ⇒ fix the provisioning · `19` not enrolled locally (no request sent). One stderr line per failure: `keyward-host: class=<class> reason=<reason> status=<http|0> op=<enroll|unlock>` (`op` is the command: `info` or `none` appear only on usage and environment refusals; the transport's internal `release` op is never printed, because unlock and enroll restamp every line with their own op); no secret, body or signature ever reaches stderr or stdout except the enroll emission below. B-2's contract: in phase 1 **any** non-zero exit, and death by signal, takes the Doppler path; only `19` before the first enrollment is unpaged.

**Enroll emission** (field names fixed here and in the ADR-341 amendment; B-1b's flags and B-2's boot verify cite them): two stdout JSON lines on success. The first, `{"event":"keyward_escrow",…}` with the same fields, is printed when keyward accepts the escrow, before the bind; it is diagnostic only, and a resumed run prints it again. The second is printed after the bind (and again on an idempotent re-run, from `enrolled.json`): `{"event":"keyward_enroll","label":"<L>","host_key_fp":"<16 hex>","r_sha256":"<64 hex>","age_r_sha256":"<64 hex>","kek_version":<n>}`. `host_key_fp` is the first 16 hex of `sha256(SPKI DER)`, the same function as the Worker's `fingerprint()` (`crypto.js`); `age_r_sha256` is `sha256` of the exact armored `age_r` string sent in the enroll body. `ack-recovery`'s `--expect-*` values and B-2's boot verify take only the line whose `event` is `keyward_enroll`.

**Transport (Guard 1).**

- One function opens every connection: `tls.Dial("tcp4", ...)` to the host of `ORIGIN` on 443 (IPv4 only, because the prd window pins an IPv4 and an IPv6 source would be refused as `ip` and paged as clone evidence); `ServerName` from `ORIGIN`; roots are an **embedded** pool (`internal/wire/roots.pem`, D2): the ISRG roots (X1, X2, YE, YR) that the live chain ends in today (leaf → Let's Encrypt YE1 → ISRG Root YE, cross-signed by X2 → X1, `openssl s_client` 2026-12-10), plus the Google Trust Services and SSL.com roots Cloudflare also issues Universal SSL from (exact set measured in Phase 0; marked unverified until then); never the system bundle, `SSL_CERT_FILE` or `SSL_CERT_DIR`; a chain outside the set is `tls_cert` (exit 11); `MinVersion` TLS 1.3; `CurvePreferences` from the unexported package variable `curves` = `[X25519MLKEM768]` (tests may widen it to reach the post-handshake check). HTTP is spoken over that one connection with `req.Write(conn)` and `http.ReadResponse`: no `http.Client` or `http.Transport` exists in the module, so there is no proxy setting to get wrong.
- After `Handshake()` and before any request byte: `ConnectionState().CurveID == tls.X25519MLKEM768` and `Version == tls.VersionTLS13`, else close and classify `pq_refused`.
- Refuses to start (exit 2) when any of `GODEBUG`, `GOTRACEBACK`, `SSLKEYLOGFILE` (any case) is set (narrowed in review, RV-1: the proxy and `SSL_CERT_*` variables are read by nothing in this binary, so refusing them only cost availability; the original wider list follows for the record): the keyward-admin `PQ_REFUSED_ENV` discipline, plus `GODEBUG` because `tlsmlkem=0` there would strip the group. Go's `crypto/tls` reads neither `SSLKEYLOGFILE` nor the proxy variables and the module has no `http.Transport`, so those refusals are belt-and-braces; `GODEBUG` and `GOTRACEBACK` are the load-bearing ones. `tlsmlkem` is on by default from Go 1.24, so `//go:debug tlsmlkem=1` is also belt-and-braces; the real guard is the explicit `curves` list, the `CurveID` check, and a test that `go version -m` on the built binary shows no `tlsmlkem=0` in its default GODEBUG.
- Classification, in this order, each row pinned by a test:

  | # | Condition | Class | Exit |
  |---|---|---|---|
  | 1 | handshake alert, no shared group, or negotiated group/version other than X25519MLKEM768/TLS 1.3 | `pq_refused` | 10 |
  | 2 | x509 verification error | `tls_cert` | 11 |
  | 3 | DNS, connect, reset or timeout before a response | `network` | 12 after the deadline |
  | 4 | refusal body `{"error":"refused","reason":R}` (`control-do.js` `refused()`) with R in `locked` (423), `not_enrolled` (401), `signature` (401), `ip` (403), `counter` (release 409, enroll 400), `expect_kek`/`kek_exists`/`recovery_unacked` (409), `body` (400), `age_r_too_large` (413), or `kek_missing` (500, permanent) | `terminal` | 14 |
  | 5 | enroll R = `no_window` (409) | retried until the deadline | 15 |
  | 6 | R = `control_unreachable`, `conflict`, `enroll_write` or `audit_write` (the Worker's transient write failures, `label-do.js`), `{"error":"unavailable"}`, `{"error":"internal"}` (an exception inside the Durable Object may be transient; ruling RV-3, `R-7` in the code), or any other 5xx (including a non-JSON edge error page) | `upstream` | 13 after the deadline |
  | 7 | anything else: an unknown reason (whatever the status), `{"error":"label"|"too_large"|"not_found"|"method"}`, a 200 whose passphrase is not 64 lowercase hex, an unparseable non-5xx body | `terminal` | 14 |

  Known terminal reasons are matched before the 5xx rule (row 4 before row 6), so `kek_missing` is never retried; the status is a cross-check only (B11: an unrecognised answer is never retried and never success).
- Retry: `network` and `upstream` retry with capped exponential backoff (1 s doubling to 10 s for a release, to 60 s for an enroll POST; RV-4) until `--deadline` (default 180 s for unlock, so the Doppler fallback still fits inside the reopen unit's `TimeoutStartSec=300`; B-2 passes it explicitly and pins it with a test; 1,500 s for enroll, inside the Worker's 1,800 s window and `isEnrollRetry` age); `pq_refused`, `tls_cert`, `terminal` never retry. The retry resends the **same signed bytes** (Guard 3).
- Per-attempt bounds: `net.Dialer{Timeout: 10 s}`, `conn.SetDeadline(min(now+30 s, overall deadline))` covering handshake, write and read; the status line, headers and body together read through a 64 KiB `io.LimitReader` on the connection, and the body through one at 4 KiB; a listener that accepts and hangs costs one attempt, not the whole deadline (a test row).
- Clock seam: `now` and `sleep` are injected so deadline and backoff tests (1 s doubling to 10 s for a release, 60 s for an enroll) run in milliseconds; certificate-expiry tests build an expired test PKI (no clock seam in `tls.Config`; amended in review).
- Stderr is built only from fixed tokens: `classify` reduces server text to the reasons it knows (the classification table) or `unknown`, and `Error.Line()` prints any reason matching `^[a-z0-9_]{1,40}$`, otherwise `reason=unknown` (there is no separate printable-reason allowlist); no wrapped Go error, response body or parse error text is ever formatted, because B-2 forwards the line to Sentry.

**Process hardening** (D4; runs before stdin or any secret is read): `mlockall(MCL_CURRENT|MCL_FUTURE)` (exit 2 if it fails, so no page of the process's own memory can reach swap; the tmpfs pending file is not process memory, hence the enroll swap refusal below), `prctl(PR_SET_DUMPABLE, 0)` (no core file, no non-root ptrace or `/proc/<pid>/mem`), `setrlimit(RLIMIT_CORE, 0)`; `GOTRACEBACK` (any case) joins the refused environment variables, because `GOTRACEBACK=crash` turns a panic into a core file holding P, R and the existing key; P and R are held as `[]byte` (decoded from JSON into a byte slice, never a `string`) and zeroed after the cryptsetup write, as best effort under Go's GC. If `/proc/swaps` lists any swap, `unlock` prints `keyward-host: class=warn reason=swap_present` and continues (B-2 pages it; the host is built with no swap, `cloud-init-git-data.yml`); `enroll` refuses (exit 2, `class=usage reason=swap`, also when `/proc/swaps` cannot be read), because R sits in a tmpfs file whose pages `mlockall` does not lock (D4 amended in review). Root ptrace on the running host remains a residual (ADR-341: root on the host is out of scope).

**Signing.** `canonical()` mirror: `keyward/v2\n<ORIGIN>\ned25519\n<METHOD>\n<PATH>\n<label>\n<counter>\n<sha256_hex(body)>`, the same single-line field check as `crypto.js`; `ORIGIN` and the suite are compiled constants. The body is the exact byte string sent (no re-serialization between hashing and sending). Ed25519 via stdlib; `host_pub` is base64 SPKI DER (60 characters, verified against `crypto.js` in the interop measurement above).

**State on the host** (root disk, never the LUKS volume; B8).

- `/var/lib/keyward/` 0700 root: `host.key` (Ed25519 PKCS#8 PEM, 0600, created with `O_EXCL`, then fsync file and directory); `state.json`, one file `{counter, pending}` where `pending` is `{counter, body, sig}` of the one in-flight signed request or null (review amendment: the `sticky` field was dropped, because `pending` alone is what stops a new counter after a terminal answer); `enrolled.json`, non-secret `{label, host_key_fp, r_sha256, age_r_sha256, kek_version}` written when a bind completes.
- Every `state.json` change is one write: temp file, fsync, rename, fsync dir. There is no second file whose order relative to the first could tear, so a crash leaves either the old or the new state.
- `flock` on `/var/lib/keyward/state.lock` serializes every release and enroll.
- Release order: lock → if `pending` is set, resend it unchanged → else set `counter+1` and `pending` in one write **before** the first send → send → on success clear `pending`; on a terminal answer keep `pending`, so no new counter is ever signed while it is set. Later attempts resend only those bytes. Only the same bytes succeeding, or keyward accepting an enroll's escrow, clears `pending` (B11: the client never raises its own counter past a refusal). A resend of the last answered counter with the same body is a replay the Worker serves and pages (`policy.js`, `label-do.js`); after a crash between send and persist-of-answer, that page is expected, not clone evidence, and the README says so. A resent `pending` after a reboot carries the previous boot's `boot_id`.
- `/run/keyward/` (tmpfs, 0700): `enroll-pending.json` holds `{phase, label, recipient_sha256, host_key_fp, r_b64, age_r, r_sha256, body, sig, kek_version}` in that order, so every field `info` reads sits before `r_b64` (`recipient_sha256` is the recipient `age_r` was encrypted to; `host_key_fp` is the fingerprint of the host key the pending was made for; a resume under another recipient is refused `pending_recipient` and the file kept) with `phase` = `posted` before the enroll POST and `enrolled` after its 200. A resume in the same boot with `phase=enrolled` skips the POST (the Worker deleted the window and `isEnrollRetry` only holds while `last_counter` is 0) and continues at the release. With `phase=posted` it re-POSTs, which the Worker answers `already_enrolled` within `isEnrollRetry`'s bounds. A reboot mid-enroll loses R and needs a new window with `--discard-unacked-recovery`; the README says so.
- `keyward-host enroll` with `enrolled.json` present for the label (written only after a verified bind) exits 0 with no request and reprints the emission from it, so a lost emission can be read again (D3). There is no `--reenroll`: an IPv4 change is repaired by a host replace with a new window (R2), which wipes the root disk and its host key.

**Enroll and bind order (Guard 4).**

1. Refuse unless the embedded recipient matches `^age1pq1[02-9ac-hj-np-z]{1952}$` (exit 17).
2. Create `host.key` if absent; check that the existing key from stdin opens the volume (presence check, rc 0 required; anything else exits 16 before any request, so a wrong or newline-suffixed Doppler key never spends a window, a counter or an escrow).
3. R = 32 bytes from `crypto/rand`; `age_r` = age armor of R encrypted to the embedded recipient; `r_sha256`; persist to `/run/keyward/enroll-pending.json`.
4. POST `/v1/enroll` `{label, host_pub, counter: 0, age_r, r_sha256, boot_id}` (boot_id from `/proc/sys/kernel/random/boot_id`), retrying `no_window` until the deadline; after its 200, print the `keyward_escrow` line.
5. Release (counter ≥ 1) to obtain P.
6. Presence checks: `cryptsetup open --test-passphrase --key-file=- <device>` (no `--key-slot`, secret on stdin) once for P and once for R, rc classified exactly: 0 opens, 2 does not open (cryptsetup's "no key available"), anything else **aborts the bind** before any `luksAddKey`.
7. Add P only if P does not open, then R only if R does not open, each with `cryptsetup luksAddKey --key-file=/dev/fd/3 <device> /dev/fd/4` (options first, per the cryptsetup 2.7 man page synopsis `luksAddKey <device> [<key file with new key>]`), existing key on fd 3 and new key on fd 4 (pipes, never a path on disk). The exact form is checked against real cryptsetup 2.7 by the CI loop-device job.
8. Verify P and R each open; write `enrolled.json`; print the enroll emission; delete the tmpfs pending file.

The tmpfs `enroll-pending.json` (which holds R in plaintext) is kept by default on a non-zero exit, so a rerun converges on the same R. It is deleted only on the R-10 list in the User-Brand Impact table's `/run/keyward/enroll-pending.json` row (RV-6).

**No keyslot is ever removed by `keyward-host` in B-1a (R1).** The Doppler slot stays for phase 1, and an operator's hand-added slot is never touched. Old R slots accumulate, one per enrollment, so B-2's boot verify prints the active-slot count. A separate `retire` verb ships with break-glass in slice C, runs only after `ack-recovery`, records slot ownership in the LUKS2 header token metadata (not on the root disk, which every replace wipes), never removes a slot it did not record, and must ship before the count can reach LUKS2's 32-slot cap.

`age_r` reaches keyward (step 4) before R enters a keyslot (step 7), so R is never in a slot without an escrowed copy.

**Recipient slot.** `apps/keyward/host/recipient.txt` is committed **empty** in B-1a and embedded with `//go:embed`. The sha256 of `testdata/recipient-test.txt` is compiled into a deny list, so a binary carrying the test recipient exits 17 at run time, and `info` reports `check_build: true` for it. `build.sh` refuses to produce a release artifact while it is empty or malformed; the binary also refuses at run time (exit 17). Tests never touch the slot: they inject a recipient generated per run with `age.GenerateHybridIdentity()` (filippo.io/age ≥ v1.3.0) through `enroll.WithRecipient`, reachable from tests only via `export_test.go`; the census asserts non-test code never calls it and never assigns the `curves`, roots or dial-address seams.

**Verify workflow (`.github/workflows/keyward-host.yml`; R5).** No `contents: write`; no publish in B-1a.

- Triggers: `pull_request` and `push` to `main` with paths `apps/keyward/host/**` and the workflow itself.
- `vuln`: `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...` (latest tag on 2026-12-10, re-checked in Phase 0).
- Workflow hygiene: `pull_request` (never `pull_request_target`) and `push`, GitHub-hosted runners only, `permissions: contents: read`, no secrets; `actions/checkout`, `actions/upload-artifact` and `actions/download-artifact` SHA-pinned like `setup-go`; `timeout-minutes` per job sized from the first measured run with stated headroom.
- `repro`: two jobs, one on `ubuntu-24.04` with an empty `GOCACHE` and one on `ubuntu-22.04`, each building linux/amd64 and linux/arm64 with `build.sh --check` (the synthetic recipient from `testdata/`); a third step downloads both jobs' artifacts, asserts both exist and are larger than 1 MiB, and requires byte equality per arch.
- Toolchain and modules in `repro` and `luks` (D5): `cache: false`; `GOPROXY=https://proxy.golang.org` and `GOSUMDB=sum.golang.org` set explicitly; the toolchain comes from `GOTOOLCHAIN=go1.25.N` (downloaded as the `golang.org/toolchain` module and verified against sum.golang.org) with the runner's Go only as bootstrap and no `setup-go` of the same version; `build.sh` asserts `go env GOROOT` sits under the `golang.org/toolchain@` module path (otherwise a local copy was reused unverified), runs `go mod verify`, and refuses `GOSUMDB=off`, `GONOSUMDB`, `GONOSUMCHECK`, `GOINSECURE`, `GOPRIVATE`, `GOEXPERIMENT` and any inherited `GOFLAGS`. The required `test-bun` job keeps `setup-go` with `cache: true` keyed on `go.sum`, `GOTOOLCHAIN=local`, and runs `go mod verify` after the restore.
- `luks`: on `ubuntu-24.04`, `sudo` creates a loop file formatted with LUKS2 and a cheap KDF (`--pbkdf pbkdf2 --pbkdf-force-iterations 1000`), then runs the `internal/luks` integration test against real cryptsetup 2.7 (`sudo` only for `losetup` and `cryptsetup`; `go test` runs as the runner user; the job asserts `cryptsetup --version` is 2.7.x and names the loop device it attached, and dumps `cryptsetup luksDump` on failure): the presence-check rc values, `luksAddKey` with `/dev/fd/3` and `/dev/fd/4`, and `open --key-file=-`. This anchors the stub the unit tests use.
- `go vet` and `go test` are not repeated here; `test.sh` runs them under the required `test` check.
- `build.sh`: `GOTOOLCHAIN=local` (toolchain from `actions/setup-go` with `go-version-file: apps/keyward/host/go.mod`, where `go.mod` names the full patch version), `CGO_ENABLED=0`, `GOFLAGS=-mod=readonly -trimpath -buildvcs=false`, `-ldflags "-s -w -buildid="`, `GOOS=linux`, `GOAMD64=v1` and `GOARM64=v8.0` set explicitly; outputs only to `mktemp -d` or `$RUNNER_TEMP`, never under `apps/keyward/` (`keyward-admin deploy` refuses a dirty or ignored path there); refuses an empty or malformed slot, and a slot equal to `testdata/recipient-test.txt`, except under `--check`.
- B-2 adds the publish job (draft, upload, then publish as `--prerelease --latest=false` per `zot-image-mirror.yml`, deleting a stale draft first, because this repo's releases are immutable and `plugins/soleur/docs/_data/github.js` takes the newest non-prerelease release as the docs version), the per-arch pin file, and a filled-slot PR mode that prints per-arch sha256 and `recipient_sha256` and compares them with the pin.

### Operator handover (B-2; exact commands, typed by the operator)

<!-- lint-infra-ignore start: operator-typed by binding brief ("deploy/window/arm/ack-recovery are typed by me") and attended by design (ADR-341 D2/D3); these are hand-over records for B-2 (#13890), not steps any agent or this PR runs -->
Nothing in B-1a, B-1b or B-3 needs an operator act. B-2's acts, in order, each `Operator-authorizes:` and none run by an agent:

1. Recipient: the operator commits the `age1pq1…` value from their own act-1 record into `apps/keyward/host/recipient.txt` in B-2's PR, then compares `keyward-host info`'s `recipient_sha256` (printed by CI) with `printf %s '<recipient>' | sha256sum` on their own machine.
2. Rehearsal: `bun apps/keyward/bin/keyward-admin.ts window --label rehearsal --minutes 30 --no-pin`, then the rung-2 rehearsal dispatch.
3. Primary IPv4: the CI `-target` dispatch that creates `hcloud_primary_ip.git_data_v4` only.
4. First prd enrollment, together with slice B's first git-data replace: `bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --pin-ipv4 <git-data IPv4>` (no `--expect-kek`: the label has no KEK yet), then the `git-data-host-replace` dispatch. `Gate:` the `git-data host -> keyward` ledger row carries no `[prod-unmeasured]` tag (B9).
5. Verification reboot through the existing reboot route.
6. `pass show keyward/age-identity | bun apps/keyward/bin/keyward-admin.ts ack-recovery --label prd --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>`, with the two values copied from the boot-verify output of step 4, taken from the `keyward_enroll` line only, never from `keyward_escrow` (needs B-1b).
7. Every later git-data replace, including a `keyward-host` bump (R2: the binary's sha256 sits in `user_data`, and `hcloud_server.git_data` ignores only `ssh_keys`, so every bump is a replace): `bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --expect-kek --pin-ipv4 <git-data IPv4>` (add `--discard-unacked-recovery` only if the previous R was never acked), then the `git-data-host-replace` dispatch, then step 6 with the new host's values. P is unchanged (the Worker keeps the KEK under `expect_kek`); a new R is escrowed each time. B-2's dispatch refuses unless the public `GET /v1/window-open?label=prd` returns `{"open":true}` (it returns only that boolean, by design C7); the window's settings are checked by the `window` verb itself, which ends by reading admin-signed `status` and exits non-zero unless `expect_kek` and `pinned_ipv4` match its own flags (D1, built in B-1b #13889). A window with wrong settings still fails closed (enroll refused `kek_exists` or `ip`, paged). So a window-paired replace does not reset slice C's clock while an unpaired one still pages and resets it (B11). The bump watcher batches bumps to keep replaces rare.
<!-- lint-infra-ignore end -->

### Break-glass and R re-escrow (recorded in the ADR-341 amendment and README; R3)

After slice C, a host that cannot release opens only through R: R from the password manager (base64, decoded to a 32-byte key file) goes into a one-shot rung-2 replace tagged `break-glass`, and the volume opens with R. R is spent by every break-glass (CTO C3, 2026-12-06). Then one of two paths, because the live Worker keeps a label's KEK under `expect_kek` (`label-do.js` `handleEnroll`), refuses `kek_exists` without it, and has no label reset route (`policy.js` admin routes are `window` and `ack-recovery` only):

- **KEK intact** (persistent `pq_refused`, edge or interception problem resolved, host lost): window `--expect-kek --discard-unacked-recovery`; the host re-enrolls with P unchanged and a new R; after `ack-recovery` of the new R, slice C's `retire` verb removes the old R slot that Hetzner saw in `user_data`.
- **KEK lost or compromised** (a compromised keyward counts, because P derives from the KEK): needs a Worker admin operation that resets or rotates the label, tracked in #13895, out of slice B. #13895 is a slice C gate: never-downgrade does not switch on until this path exists.

## Technical Considerations

- **`tlsmlkem` trap.** Under `GO111MODULE=off` Go defaults `GODEBUG` to a pre-1.24 compatibility level and strips `X25519MLKEM768` even from an explicit `CurvePreferences` (`scripts/lib/pqc_probe/tls_probe.go` header). `keyward-host` is a module with `go ≥ 1.25` in `go.mod`, keeps `//go:debug tlsmlkem=1` in `main`, refuses a set `GODEBUG`, and asserts the negotiated `CurveID`; Guard 1 has a row for each.
- **IPv4 only.** `prd` pins one IPv4 (`policy.js` `decideEnroll` → `ip`); a request over IPv6 would be refused and paged as clone evidence. The dialer is `tcp4`.
- **Exact bytes.** P is the 64-character hex string the Worker derives; it goes to cryptsetup with no trailing newline, the same as the Doppler key today. A test asserts the bytes cryptsetup's stub receives.
- **No body re-serialization.** The signature covers `sha256(body)`; the body is built once, hashed, signed, persisted and sent as the same byte slice.
- **cryptsetup rc classification.** Only rc 0 (opens) and rc 2 (no key available with this passphrase) are verdicts; anything else aborts before any `luksAddKey` (`2026-07-24-guest-luks-store-…` learning, default-errno bucket). The CI loop-device job pins the rc values against real cryptsetup 2.7.
- **argon2id memory.** Each `--test-passphrase` without `--key-slot` tries every active slot, and `luksAddKey` runs the KDF too; with no removal (R1) slots accumulate, one R per enrollment, so the cost grows with replaces. B-2's rehearsal measures it on the cpx22 under the existing OOM shield and its boot verify prints the active-slot count; `retire` (slice C) bounds it.
- **Content-addressed asset (B-2).** This repo's releases are immutable once published, but a writer can still publish a new tag; integrity is the sha256 in `user_data`, so a swapped asset fails closed at birth (availability only). A reboot reads the binary from the root disk and needs no GitHub.
<!-- lint-infra-ignore start: records CTO ruling B11's repair path (a keyward-admin window typed by the operator per the binding brief), not an infra step this PR prescribes -->
- **Phase-1 terminal refusals (B11, CPO C2).** In phase 1 every terminal reason (`locked`, `counter`, `ip`, `signature`, `not_enrolled`, and any reason the client does not recognise) makes `keyward-host` exit 14 with the reason on stderr; B-2's reopen falls back to Doppler at once and pages `unlock_path=doppler reason=<reason>` as a distinct Sentry error. `locked` stops keyward releases only, never the Doppler path. The client never raises its own counter past a `counter` refusal. Repair is always a new operator window (re-pinned when the IPv4 changed) and a re-enroll. Any terminal refusal on the real host restarts slice C's 14-day clock. After slice C all five block unlock and page; `locked` waits for the operator, the other four retry with capped backoff; break-glass is last.
<!-- lint-infra-ignore end -->
- **Go toolchain pin.** `go.mod` names the full patch version (`go 1.25.N`, plus a `toolchain` line if `setup-go` reads it); otherwise each Go patch release changes the binary's bytes and breaks B-2's pin. `actions/setup-go` uses the SHA already pinned in `scheduled-terraform-drift.yml` and `diagnose-inngest-verify.yml` (`924ae3a1cded613372ab5595356fb5720e22ba16`, 40 chars, v6.5.0; v7 exists upstream, a repo-wide bump is out of scope) with `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`, `go mod verify` after restore, and a step timeout sized from a measured run, and is added both to the `test-bun` job in `ci.yml` and to the bun leg of `main-health-monitor.yml` (otherwise main's health monitor goes red, because `test.sh` fails closed under `CI` without `go`); `test.sh` sets `GOTOOLCHAIN=local` so an older preinstalled Go fails loudly instead of downloading one. The existing Go precedent is `scripts/lib/pqc_probe/tls_probe.go`; the README points at it so there is one Go convention.
- **Ubuntu 26.04 is not required.** The binary carries its own TLS and age code; OS upgrades stay #13771's Wave 3.

## Network-Outage Deep-Dive (deepen-plan §4.5)

The plan's subject is a TLS client with handshake, timeout and 503 paths, so the checklist (`plugins/soleur/skills/plan/references/plan-network-outage-checklist.md`) applies layer by layer:

| Layer | B-1a status | B-2 must verify |
|---|---|---|
| L3 firewall / egress | not applicable (no host change); `hcloud_firewall.git_data` (`git-data.tf`) has no inbound rules and no egress rules, so outbound 443 to Cloudflare and GitHub is unrestricted today | the window's `--pin-ipv4` equals `hcloud_primary_ip.git_data_v4`'s address (verification artifact in the rehearsal) |
| L3 DNS / routing | `tcp4` only; Test Scenario: an IPv6-only network → `network`, never an IPv6 request | a resolution and route capture taken from the git-data host's network during the rehearsal |
| L7 TLS | verified from the operator network: `tls=TLSv1.3 kex=X25519MLKEM768` (2026-12-10); chain YE1 → ISRG Root YE; `pq_refused` tested against a local X25519-only server; embedded roots (D2) | the same probe from the git-data host's egress; the daily chain probe (D2) |
| L7 handshake timeouts | per-attempt dial 10 s and connection deadline 30 s, bounded by the overall deadline; an accept-and-hang listener costs one attempt (AC11c) | the unlock deadline fits `TimeoutStartSec=300` with the fallback |
| L7 application (5xx, refusals) | every Worker status and reason mapped in the classification table, checked against `policy.js`/`label-do.js` | the Worker-side log confirms the request arrived (keyward Sentry/telemetry) during the rehearsal |

## Downtime & Cutover (deepen-plan §4.55)

- **B-1a:** no downtime-inducing operation. No host, volume, database or deploy path changes; merging it alone mutates no production system.
<!-- lint-infra-ignore start: records B-2's operator-authorized replace (binding brief: production host replace is operator-authorized) and the zero-downtime evaluation, not a step this PR runs -->
- **B-2:** the offline-inducing operation is `terraform apply -replace` of `hcloud_server.git_data` through the existing `git-data-host-replace` dispatch, and every later binary bump is also a replace (R2). A zero-downtime path was evaluated: git-data is a single host attached to one LUKS volume, which cannot be attached to two servers at once, so blue-green would need a second volume and a data copy, a separate design. B-2 therefore accepts the existing replace window, bounded by the dispatch's own timeouts. Each replace is attended: the operator opens the window and authorizes the dispatch. The Doppler path stays as phase-1 fallback, so an enroll failure does not lengthen the downtime. The bump watcher batches bumps to keep replaces rare. B-3 (#13891) shows users a "temporarily unavailable" state during the window.
<!-- lint-infra-ignore end -->

## Implementation Phases (B-1a)

### Phase 0 — measurements (recorded where the code reads them)

1. Go: the toolchain version `actions/setup-go` resolves for `go-version-file` (it reads the `toolchain` directive if present, else `go`); the full `go 1.25.N` patch to pin; that `GOTOOLCHAIN=go1.25.N` puts GOROOT under the `golang.org/toolchain@` module path on a runner; `filippo.io/age` v1.4.0 (latest, 2026-12-01, "post-quantum by default"; read its release notes for default-behaviour changes before pinning) and its hybrid API (`GenerateHybridIdentity`, `ParseHybridRecipient`, `Encrypt`; the `armor` package and the `age1pq1` prefix still to confirm); `go mod verify` against sum.golang.org; whether repository-level Dependabot security updates already cover `gomod` (input for B-2's bump watcher).
2. cryptsetup 2.7 rc values and `luksAddKey` forms: written as comments beside the stub constants in `internal/luks`, and re-checked on every PR by the `luks` CI job.
3. The root set Cloudflare issues `workers.dev` certificates from (ISRG seen live; GTS and SSL.com roots to confirm), written into `roots.pem` with each root's source.
4. The user_data baseline (1,968 B headroom) and the live PQ probe (`kex=X25519MLKEM768`) are already recorded in this plan (2026-12-10); no separate file.

### Phase 1 — RED

Write the Guard Contract mutation rows and the Test Scenarios as failing Go tests before the code (`cq-write-failing-tests-before`): canonical parity (with the new enroll fixture case), transport classes against local TLS servers, the classification table, counter crash points and the sticky refusal, enroll phases and resume, bind ordering and add-only behaviour, the census, the recipient slot.

### Phase 2 — Go module

`apps/keyward/host/` files per `## Files to Create`; `go.mod` with the full `go 1.25.N` version and `filippo.io/age` pinned to a tag ≥ v1.3.0.

### Phase 3 — build, verify workflow, CI registration

`build.sh`, `test.sh`, `.github/workflows/keyward-host.yml` (vuln, repro, luks jobs), `scripts/test-all.sh` registration of `apps/keyward/host/test.sh` next to `run_suite "apps/keyward/worker"` in the `want_bun` block, and `actions/setup-go` in `ci.yml`'s `test-bun` job and in `main-health-monitor.yml`'s bun leg; `test.sh` fails closed under `CI` when `go` is missing (the `git-data-userdata-budget.sh` pattern).

### Phase 4 — records

ADR-341 `## Amendment 2026-12-10: slice B host client (#13762)`; `apps/keyward/README.md` "Host client (slice B)" section (commands, exit-code and class table, phase-1 and post-slice-C behavior, the expected replay page after a crashed boot, the replace-equals-window rule (R2), break-glass split (R3), add-only bind and `retire` (R1), provenance and CVE owner, what B-2 will wire). The class table lives in the README; the ADR links to it.

### Phase 5 — verification

Every Acceptance Criterion command below; `bash scripts/test-all.sh` for the touched shard; `python3 scripts/lint-infra-no-human-steps.py <plan>`; `python3 scripts/lint-guard-contract.py <plan>`.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Shell client + pinned static curl (stunnel/static-curl) + pinned age release | static-curl publishes no checksums or signatures, and that binary would handle the plaintext passphrase; two third-party binaries to own (B2) |
| Ubuntu 26.04 image (distro OpenSSL 3.5 curl) + pinned age | couples slice B to an OS major bump on the customer-data host; `ubuntu-26.04` on Hetzner unverified; age 1.2.1 in 26.04 still cannot do `age1pq1` (B2) |
| Build curl + OpenSSL 3.5 ourselves | owning OpenSSL builds and CVEs for one TLS call (B2) |
| Bun-compiled TS client reusing `crypto.js` | Bun's fetch exposes no group restriction, so fail-closed could only be checked on a separate probe connection (TOCTOU); ~90 MB binary |
| Recipient inline in `user_data` after freeing room | ~1,720 B vs ~200 B for a pinned binary that carries it; still needs a client (B3) |
| Recipient fetched from keyward or R2 | forbidden by requirement 5 |
| ack-recovery checked against an operator-held LUKS header | needs a header transport outside keyward (#13350) (B6) |
| Host signs `r_sha256` with its host key | the operator would need `host_pub` from outside keyward — the same channel problem (B6) |
| One PR for all of slice B | puts the enroll path into any later replace before the C7 gate exists, and needs the operator's recipient commit (B1) |
| ML-DSA host key from first enrollment | ADR-341 T1b conditions unmet (B7) |

## User-Brand Impact

<!-- lint-infra-ignore start: keyward custody design (ADR-341): threat-model properties and the attended-by-design unlock path, not operator runbook steps -->
- **If this lands broken, the user experiences:** after a git-data replace or reboot the LUKS store does not unlock, so every session, clone and push to git-data fails closed until the Doppler fallback opens it (slice B keeps that path), keyward recovers, or the operator acts. In this first PR nothing reaches the live host: the client ships dark and only an operator-authorized git-data replace after the wiring PR can run it, so a broken client in this PR is a red test, not an outage.
<!-- lint-infra-ignore end -->
- **If this leaks, the user's data is exposed via:** a captured classical-TLS release response plus an old LUKS header copy (the reason for the PQ-only client); R decrypted by whoever chose the recipient the host encrypted to (the reason the recipient never comes from keyward or Cloudflare); an R' that `ack-recovery` accepts while the real R is lost (a break-glass that fails, which is unavailability, not exposure, but on the only path left after slice C); a pinned binary with a known CVE that handles the passphrase or R in plaintext.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold reasoning:** one git-data volume holds every connected user's repositories; one exposed or permanently locked volume is every customer's code at once, and with two alpha testers one incident ends the brand (carried from the 2026-12-06 plan, ADR-341).

| Artifact | Vector |
|---|---|
| `keyward-host` release call | passphrase over a classical group if the client could downgrade (P2) |
| Recipient delivered to the host | R encrypted to an attacker's recipient (P6) |
| The pinned `keyward-host` binary (TLS and age in one) | CVE in code that handles P and R in plaintext (P4) |
| `ack-recovery` | operator saves an R' that does not open the volume (P8); or acks with values from the pre-bind `keyward_escrow` line of an enroll whose bind failed. The `--expect-*` values come only from the `keyward_enroll` line |
| `state.json` (counter and pending signed request) | clone evidence and a refused boot after a crash (P10) |
| `hcloud_server.git_data.user_data` (B-2) | over-cap render fails the replace; a recipient swap there is caught at `ack-recovery` |
| `/run/keyward/enroll-pending.json` (R in plaintext, tmpfs) | tmpfs pages swapped to disk: enroll refuses when any swap is listed (D4 amended), deleting a phase=posted or damaged R and keeping a phase=enrolled one whose R is intact (review ruling R-9, Rule E). Hardening runs before the swap refusal, because the refusal parses R; when hardening fails with swap listed or `/proc/swaps` unreadable, a prefix-only phase check (R never read) deletes a posted or damaged pending and keeps an enrolled one (RV-7). R deleted while keyward holds its escrow: the file is kept by default and deleted only on the R-10 list (success, D3, damaged, a byte-decided refusal or another host key at phase=posted, a handshake failure of a fresh file when no attempt got past the handshake and group check (no request byte was written)); apart from success and D3, a phase=enrolled file with intact R is never deleted; enroll `--deadline` is capped at 1,800 s. R encrypted to another recipient on resume: a pending whose `recipient_sha256` is not this binary's is refused `pending_recipient` and kept (`TestPendingForOtherRecipientRefused`, `TestEnrollRefusesPendingForOtherRecipient`) |
| `keyward-host` release response | active interception with a certificate mis-issued by an embedded root: scoped to the D2 root set plus B-2's daily chain probe; in phase 1 the Doppler token already sits on the same host, so this adds no exposure until slice C, which must add Certificate Transparency monitoring of the Worker hostname |

<!-- lint-infra-ignore start: user-visible outcome per failure class (CPO C1) after B-2 wiring; operator acts named here are reserved to the operator by the binding brief -->

What a user sees per failure class once B-2 wires the client (CPO C1; phase 1 = Doppler path still present, after slice C = Doppler removed):

| Class | Phase 1 (B-2 until slice C) | After slice C |
|---|---|---|
| success (`unlock_path=keyward`) | nothing; sessions work | nothing |
| `network` / `upstream` (transient) | a boot delay of up to 180 s (the unlock deadline, which bounds the lock wait and the release; the whole unlock run, `cryptsetup open` included, is bounded at 240 s, the deadline plus `OpenGrace` 60 s; it fits inside `git-data-luks-reopen.service`'s `TimeoutStartSec=300` only if B-2's pinned `--deadline` leaves room for `DEVICE_WAIT`, the Doppler fetch, open and mount, see the B-2 budget below), during which git-data sessions are unavailable, then the Doppler fallback opens the volume | sessions fail closed with the B-3 "temporarily unavailable" message until keyward answers |
| `pq_refused` / `tls_cert` | Doppler fallback at once; operator paged at high severity; no user-visible downtime | B-3 message until the operator acts (edge or interception investigated; break-glass if persistent) |
| terminal (`locked`, `counter`, `ip`, `signature`, `not_enrolled`, `kek_missing`, unknown) | Doppler fallback at once; paged; no user-visible downtime (B11) | B-3 message; `locked` until the operator arms, others until a new window and re-enroll |
| terminal `unknown` from a Worker reason the pinned binary does not know (a Worker change shipped before the host binary) | Doppler fallback at once on every boot, paged: `unknown` is terminal at any status (RV-3, `R-7` in the code), and the pending request is resent and answered the same way every boot | every boot fails closed with the B-3 message until a host replace ships a binary that knows the reason |
| local refusal: `usage` exit 2 (`harden`: no `CAP_IPC_LOCK`; `env`; `busy`: state lock held past the deadline) | Doppler fallback at once, except `busy`, reported only after waiting up to the deadline for the lock; paged; no user-visible downtime beyond that wait | B-3 message until the operator fixes the unit (B-2 must keep `CAP_IPC_LOCK` and an unlimited `LimitMEMLOCK`) |
| `cryptsetup` exit 16 (`no_key`, `rc_<n>`, `timeout`) | Doppler fallback at once; paged. `timeout` means `cryptsetup open` was killed at the deadline plus `OpenGrace` (240 s by default), which leaves the Doppler fallback at most 60 s of `TimeoutStartSec=300`, minus `DEVICE_WAIT` (30 s default) and the Doppler fetch; B-2 lowers `--deadline` (B-2 budget handoff below) | B-3 message; `no_key` means P opens no keyslot: re-enroll via a host replace |
| `recipient` exit 17 (enroll only) | none at unlock; the enroll does not happen and is paged | none at unlock |
| `usage` exit 2, enroll only (`swap`: swap listed or `/proc/swaps` unreadable; `stdin`) | none at unlock; the enroll does not happen and is paged | none at unlock |
| `state` exit 18 on unlock (`damaged`, `io`, `unsafe_dir`) | Doppler fallback at once; paged | `io` (full or read-only root disk): B-3 message until disk space is freed; `damaged`: host replace; `unsafe_dir` (a state directory that is a symlink, not root-owned, or group- or world-writable): B-3 until provisioning is fixed |
| enroll-only refusals `pending_label` (exit 2), `pending_host_key` (exit 18) | no fallback involved (enroll runs at provisioning, never at boot) | the pending R is kept; remedy in the README exit table |
| `unenrolled` exit 19 | Doppler path, unpaged (expected before the first enroll) | B-3 message until a window and enroll |
| B-1a (this PR) | none: nothing reaches the host | none |

Handoff requirements from this table:

- **Slice C (and every Worker change before it):** a new Worker refusal reason ships in the pinned host binary (`terminalReasons` or `upstreamReasons` in `internal/wire/transport.go`) and reaches the host through a replace **before** the Worker sends it. An unknown reason is terminal at any status (RV-3), and a pending release is resent and gets the same answer on every boot.
- **B-2, budget:** the unlock worst case is `--deadline` + 60 s (`OpenGrace`), so B-2's pinned `--deadline` must leave room for `DEVICE_WAIT` (30 s default, `git-data-luks-reopen.sh`), the Doppler fetch, the fallback `cryptsetup open` and the mount inside `git-data-luks-reopen.service`'s `TimeoutStartSec=300`.
- **B-2, state directories:** create `/var/lib/keyward` and `/run/keyward` root-owned, mode 0700, never group- or world-writable (no `StateDirectoryMode=`/`RuntimeDirectoryMode=` wider than 0700): keyward-host refuses a writable one with `unsafe_dir` (exit 18) instead of repairing it.
- **B-2, fallback after `timeout`:** a killed `cryptsetup open` may leave a mapping behind, so after `reason=timeout` the Doppler fallback re-checks `/dev/mapper/<name>` before it opens.
- **B-1b, ack values:** `ack-recovery --expect-r-sha256 --expect-age-r-sha256` takes its values only from the enroll line whose `event` is `keyward_enroll`. Enroll also prints a `keyward_escrow` line with the same fields before the bind; it is diagnostic only and is never an ack input.
- **B-2, boot verify:** the boot verify and its printout read only the line whose `event` is `keyward_enroll` and ignore `keyward_escrow`.
- **B-2, memory:** a unit `MemoryMax`, if set, must cover about 80 MiB locked by `mlockall` plus cryptsetup's argon2id memory (up to 1 GiB per slot attempt). The 80 MiB is a stand-in measurement on a static Go 1.27.5 binary, not the release binary.

<!-- lint-infra-ignore end -->

Sign-off: `requires_cpo_signoff: true`; CPO approved with conditions on 2026-12-10 (see CTO Rulings section). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "B-1a: the keyward-host Go suite (canonical parity, transport classes, counter crash points, enroll/bind order, secret-channel census) inside the required `test` check, and the keyward-host.yml verify workflow (pinned govulncheck, two-runner-image reproducibility, real-cryptsetup loop-device job) on every PR and main push touching apps/keyward/host/**. B-2 (runtime): one enroll emission (stage keyward_enroll) per enrollment and one unlock_path/reason row per boot through /usr/local/bin/git-data-emit"
  cadence: "per PR and per merge touching apps/keyward/host/** (B-1a); per boot and per enrollment (B-2)"
  alert_target: "a red required `test` check blocks the merge; a red keyward-host.yml run on a PR or on main is visible on the commit (it is not a required check, so it is advisory after merge); B-2 runtime classes page through the git-data Sentry project (distinct error per class, B4/B11) and Better Stack"
  configured_in: "scripts/test-all.sh (run_suite apps/keyward/host), .github/workflows/ci.yml (setup-go on that shard), .github/workflows/keyward-host.yml; B-2: apps/web-platform/infra/cloud-init-git-data.yml git-data-emit stages"
error_reporting:
  destination: "B-1a: GitHub Actions check results; runtime contract: keyward-host exit code (0,2,10-19) plus one stderr line `keyward-host: class=<class> reason=<reason> status=<http> op=<op>` that B-2's units forward to Sentry and Better Stack via git-data-emit"
  fail_loud: "every non-zero exit carries a class; an unknown Worker reason is terminal (exit 14), never success; test.sh fails closed under CI when go is missing, and the Bun cross-check fails closed under CI when bun is missing"
failure_modes:
  - mode: "client offers or accepts a classical group (fail-open TLS)"
    detection: "Guard 1 rows: local TLS 1.3 server restricted to X25519 must yield exit 10; negotiated CurveID asserted before the first request byte; GODEBUG set refuses with exit 2"
    alert_route: "layer 6 (workflow-run log): the required `test` check goes red on the PR and blocks the merge"
  - mode: "canonical bytes drift from crypto.js (every release refused as `signature`)"
    detection: "Guard 2: Go canonical() reproduces every apps/keyward/worker/test/fixtures/canonical.json case and the Go ORIGIN equals config.js ORIGIN"
    alert_route: "layer 6 (workflow-run log): the required `test` check goes red on the PR and blocks the merge"
  - mode: "counter reuse or re-signed retry (clone evidence, refused boot)"
    detection: "Guard 3 crash-point tests (kill between fsync and send, lost response, concurrent flock)"
    alert_route: "layer 6 (workflow-run log): required `test` check red; at runtime the Worker pages clone_evidence through the existing keyward Sentry rules"
  - mode: "R in a keyslot without an escrowed copy, or a slot removed on an unclassified cryptsetup rc"
    detection: "Guard 4 ordering tests against the cryptsetup stub (REORDER row), the add-only census, and the keyward-host.yml luks job against real cryptsetup"
    alert_route: "layer 6 (workflow-run log): required `test` check red, plus the keyward-host.yml luks job; runtime (B-2): exit 16 forwarded through git-data-emit to the git-data Sentry rule"
  - mode: "passphrase or R reaches a file path or argv"
    detection: "Guard 5 secret-channel census over every exec.Cmd in the module"
    alert_route: "layer 6 (workflow-run log): the required `test` check goes red on the PR and blocks the merge"
  - mode: "the build is not reproducible, so B-2's pin could not be re-derived from the reviewed source"
    detection: "keyward-host.yml repro jobs (ubuntu-24.04 with empty GOCACHE vs ubuntu-22.04) compare bytes per arch; build.sh refuses an empty, malformed or test recipient outside --check"
    alert_route: "layer 6 (workflow-run log): red keyward-host.yml run on the PR (advisory, not a required check); B-2 makes a green verify run on the same commit a precondition of publishing, so a red run on main blocks the release"
logs:
  where: "GitHub Actions run logs (B-1a); B-2: host journald for keyward-enroll.service and git-data-luks-reopen.service, forwarded rows in Better Stack and Sentry (no secrets: the stderr contract carries class, reason, status, op only)"
  retention: "GitHub Actions default 90 days; Better Stack and Sentry per their existing git-data retention"
  - mode: "B-2 runtime classes (exits 10-19, signal deaths, timeouts)"
    detection: "B-2 forwards each through /usr/local/bin/git-data-emit with class, reason, status, op and rc as tag arguments and the class in the message text (one message per class, so Sentry groups them apart)"
    alert_route: "the git-data host emitter /usr/local/bin/git-data-emit (direct Sentry envelope plus Better Stack; the git-data analogue of layers 1-3, already used by every git-data stage) to the git-data Sentry project rules in apps/web-platform/infra/sentry/issue-alerts.tf (B-2 adds the fallback stage at error level and its rule)"
discoverability_test:
  command: "curl -sS --curves X25519MLKEM768 --max-time 10 https://keyward.soleur-keyward.workers.dev/cdn-cgi/trace"
  expected_output: "kex=X25519MLKEM768"
```

The discoverability probe checks the edge's post-quantum precondition, not code B-1a ships (B-1a has no runtime surface); it needs a curl built on OpenSSL 3.5 or later, because Ubuntu 24.04's curl rejects `--curves X25519MLKEM768`, and that error looks like the edge dropping the group. B-2 replaces it with a query for the real `unlock_path` row.

**B-2 observability requirements (from the deepen pass, recorded on #13890):** a fallback stage at error level with its own Sentry rule (today a Doppler unlock emits only `luks_reopen_ok` at info, and the script deletes its log); class in the message text with one message per class (Sentry groups by message), added to `sentry-git-data-warning-stages-op-contract.test.ts`; enroll fields (`host_key_fp`, `r_sha256`, `age_r_sha256`, `kek_version`) passed as tag arguments, because `git-data-emit`'s `_clean` strips `"` and keeps the last 180 bytes, and re-emitted from `enrolled.json` on every boot until `ack-recovery`; `class=signal` when rc ≥ 128; an info row for exit 19 so slice C's query has one `unlock_path` row per boot; `keyward-enroll.service` with an `OnFailure=` reporter and a `TimeoutStartSec` above the 1,500 s enroll deadline; the unlock `--deadline` passed explicitly and pinned to fit `git-data-luks-reopen.service`'s `TimeoutStartSec=300`; `swap_present` warnings paged.

## Encryption Posture

```yaml
at_rest:
  - store: "git-data root disk /var/lib/keyward (host.key Ed25519 private key, state.json with counter and the pending signed request, enrolled.json non-secret enrollment record) on hcloud_server.git_data (B-2 creates it; B-1a writes the code)"
    mechanism: plaintext-exception
    evidence: "apps/keyward/host/internal/state/state.go: host.key and state.json writers (0600, O_EXCL, root-owned 0700 directory); the root disk is not LUKS (git-data.tf hcloud_server.git_data)"
    defends_against: "other local users on the host (file modes); a copy of the LUKS volume alone, which holds no keyward state"
    does_not_defend: "Hetzner or anyone holding the root disk: with host.key and the counter they can request one release from the pinned IPv4, which pages (ADR-341 residual 'Hetzner alone, once, paged'); root on the running host"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:the store does not exist until B-2's first replace"
in_transit:
  - connection: "git-data host -> keyward.soleur-keyward.workers.dev (enroll, release)"
    enforced_at: "apps/keyward/host/internal/wire/transport.go: tls.Config{MinVersion: tls.VersionTLS13, CurvePreferences: []tls.CurveID{tls.X25519MLKEM768}}, ConnectionState().CurveID check before the request is written, tcp4 dial, fixed CA bundle path, no proxy"
    tls: "TLS 1.3 only, X25519MLKEM768 only"
    cert_verification: on
    does_not_defend: "Cloudflare terminating TLS at its edge, which sees P in plaintext (ADR-341 G4 residual); whoever can deploy the keyward script (can read every KEK); a compromised host"
    disclosed_as: not-publicly-claimed
  - connection: "git-data host -> github.com release asset (keyward-host binary, birth only, B-2)"
    enforced_at: "B-2 cloud-init stanza: curl -fsSL over https then sha256sum -c against the pin in user_data before install"
    tls: "HTTPS, TLS 1.2+ (Ubuntu 24.04 curl/OpenSSL 3.0)"
    cert_verification: on
    does_not_defend: "GitHub availability at birth (a failed fetch leaves the host on the Doppler path in phase 1); confidentiality is not needed (the binary and the recipient are public); integrity rests on the sha256 pin, not on TLS"
    disclosed_as: not-publicly-claimed
exception:
  justification: "the host key must be readable at boot without a human, and Hetzner Cloud offers no vTPM or sealed storage; the resulting reach (one paged release from the pinned IPv4) is the residual ADR-341 accepted"
  tracking_issue: "#13620"
  reevaluate_when: "Hetzner Cloud offers vTPM or sealed storage, or slice C closes #13620 (the Doppler path is gone and this becomes the only custody point on the host)"
  expires_on: "2027-03-10"
```

The ledger rows for both connections and the host store land in B-2 with the wiring (B9); B-1a changes no ledger row.

## Task Design

```yaml
tasks:
  - task: keyward-host-verify
    trigger: "pull_request and push to main touching apps/keyward/host/** or .github/workflows/keyward-host.yml"
    services: "reads the repo, the Go module proxy and checksum database (sum.golang.org) and the Go vulnerability database; the luks job uses a loop file on the runner; writes only the check result (permissions: contents: read)"
    next: "nothing in B-1a; B-2 adds the publish job (R5)"
    human_reentry: "re-run the check; the workflow file is the off switch"
    dedupe: "the verdict is a pure function of the commit (same source, same pinned toolchain, same bytes), so a re-run re-derives it; nothing is written outside the run"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — PQ-only, fail-closed transport

**Property.** No byte of any keyward request leaves the host unless the TLS 1.3 session to `ORIGIN` negotiated `X25519MLKEM768`, and the client never offers another group.

**Assembly.** The single dial chokepoint `wire.dial()` in `apps/keyward/host/internal/wire/transport.go`; every request (`enroll`, `release`) goes through `wire.Do()`, which calls `dial()`, checks `ConnectionState()` and only then calls `req.Write(conn)`. One census in `apps/keyward/host/census_test.go` type-checks every non-test package of the module with `go/types` (so an aliased import such as `nethttp "net/http"` resolves to its real package) and compares every used symbol from `net`, `net/http`, `crypto/tls` and `os/exec` against an allowlist: exactly one `tls.Dial` call (inside `dial()`), `http.ReadResponse`, `(*http.Request).Write`, `net.Dialer`; anything else (`http.Get`, `http.Post`, `http.Client`, `http.Transport`, `tls.Dialer`, `tls.Client`, `net.DialTCP`, `InsecureSkipVerify`, `VerifyPeerCertificate`, `x509.SystemCertPool`) is RED.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|---|---|
| M1 | add `tls.X25519` to `curves` | test server's `GetConfigForClient` records `ClientHelloInfo.SupportedCurves`; asserted equal to `[X25519MLKEM768]` |
| M2 | delete the `CurveID` check | with `curves` widened to `[X25519]` through the test seam, against an X25519-only server, expects exit 10 |
| M3 | move the `CurveID` check after `req.Write` (REORDER) | same seam: the server records 0 application bytes before the client aborts |
| M4 | add an `http.Client` in `enroll.go` (second member after a compliant first) | the census (zero `http.Client` allowed) |
| M5 | drop the `GODEBUG` refusal | `main` test with `GODEBUG=tlsmlkem=0` → exit 2 |
| M6 | census walker finds 0 `tls.Dial` sites (dispatch) | census asserts the count is exactly 1, so 0 is RED |
| M7 | `http.Get(Origin)` through an aliased `net/http` import (bypass shape) | census control row: a fixture package containing each bypass shape must be RED |

**Harness rows.** H1: give the test server only `X25519MLKEM768` and run M1's test with the real `curves` — it must PASS (the suite can tell good from bad). H2: a must-PASS input that is not the canonical: a server offering both groups with X25519 preferred still negotiates `X25519MLKEM768`, because the client offers only that.

**Anchor.** The test server configs are built from constants (`tls.X25519`, `tls.X25519MLKEM768`), not from the client's `curves`, so one diff cannot weaken both sides; the live `cdn-cgi/trace` probe in `## Observability` is outside the commit.

### Guard 2 — canonical bytes and ORIGIN parity

**Property.** For every request the Go client signs, the signed bytes equal what `crypto.js` `canonical()` produces for the same fields.

**Assembly.** `wire.Canonical()` is the only producer of signed bytes and `wire.Sign()` signs its output; the test reads the `canonical` array of `apps/keyward/worker/test/fixtures/canonical.json` (every case) and the `ORIGIN` literal of `apps/keyward/worker/src/config.js` at test time. B-1a adds one fixture case, `POST /v1/enroll` with counter `0`, computed with `sha256sum`/`printf` (no implementation involved); the Worker suite reads the same fixture, so both sides are checked against it.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|---|---|
| M1 | `keyward/v1` prefix | every fixture case |
| M2 | `Origin` constant with a trailing slash | ORIGIN parity |
| M3 | enroll body builder emits counter as the string `"0"` (second member: the enroll path after a compliant release path) | the production body builder, fed the fixture's fixed `host_pub`, `age_r`, `r_sha256` and `boot_id`, must produce bytes equal to the fixture body |
| M4 | fixture loader returns zero cases (dispatch) | asserts the case count equals the `canonical` array length and is ≥ 3 |
| M5 | body changed between hashing and sending | the test server verifies the Ed25519 signature over the canonical of the bytes it actually received, with the host's public key |

**Harness rows.** H1: corrupt one `expected` string in a temp copy of the fixture → the suite must RED (it reads the fixture, not a constant). H2: must-PASS on random labels and counters cross-checked against `crypto.js` run under Bun; under `CI` a missing `bun` fails the test (the suite runs in the `test-bun` job, where Bun is installed), and the same cross-check covers AC8's `fingerprint()`.

**Anchor.** The fixture's expected values are computed with `sha256sum`/`openssl`, not with either implementation, and `crypto.js` is deployed code watched by `cron-keyward-deploy-watch`; a diff that changes Go and fixture together still has to change the Worker to keep live releases working.

### Guard 3 — counter durability and same-bytes retry

**Property.** No two distinct request bodies are ever sent with the same counter, a retry of an unanswered request resends exactly the bytes first persisted, and no new counter is signed after a terminal refusal until a re-enroll.

**Assembly.** `state.Next()` (lock, read `state.json`, one atomic write of `counter` and `pending`) and `wire.Do()`'s retry loop; `state` is the only writer of `state.json`. The write follows the repo's `writePin` precedent in `apps/keyward/bin/keyward-admin.ts`: a randomly named temp file in the same directory opened `O_EXCL` 0600, write, fsync, close, rename, fsync the directory, remove the temp on error. `boot_id` comes from an injected source (tests never read `/proc`), and every test uses `t.TempDir()` as the state root.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|---|---|
| M1 | move the persist after the first send (REORDER) | crash test: the test re-executes the binary as a child; the test server SIGKILLs it when the request arrives; the resume run gets a **different** `boot_id`; the server must never see one counter with two bodies |
| M2 | re-sign on retry | lost-response test with a different `boot_id` on the retry: the server records the same body twice, and the signer seam counts one `Sign()` per counter |
| M3 | drop the directory fsync, or fsync after the rename instead of before | the filesystem seam records the call sequence and asserts `write, fsync(file), rename, fsync(dir)` in that order |
| M4 | remove the flock | deterministic: child A pauses inside the critical section after its read (a test hook); child B starts; B reaching its post-lock marker is RED, B shown as a blocked waiter in `/proc/locks` is PASS |
| M5 | clear `pending` on a terminal answer and sign `counter+1` next time | sticky test: after a 409 `counter`, the next attempt sends the same bytes, never a new counter |

**Harness rows.** H1: the fault-injection hook is asserted to fire (hit count > 0), so a test that never reaches the window is RED. H2: must-PASS a gap (counter 5 → 9 after skipped sends), which the Worker allows.

**Anchor.** The Worker's `decideRelease` (deployed, watched) refuses a lower or equal-different counter as clone evidence. The client tests use `policy.js` itself as the oracle (run under Bun, required under `CI`), not a Go copy of the rule, so the oracle cannot drift from the deployed Worker; a live violation pages.

### Guard 4 — escrow before keyslot, add-only bind, no step on an unclassified probe

**Property.** R is added to a keyslot only after `/v1/enroll` returned success, no `luksAddKey` runs after a probe rc other than 0 or 2, and `keyward-host` never removes a keyslot (R1).

**Assembly.** `enroll.Run()` sequence and `luks.Present()`/`luks.AddKey()`, the only functions that run slot-related cryptsetup verbs; the census requires every cryptsetup argv in the module to be a literal slice equal to one of four reviewed forms (presence `open --test-passphrase --key-file=- <dev>`, `luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4`, `open --key-file=- <dev> <name>`, `--version`), so no removal verb, `luksChangeKey`, `reencrypt` or `token remove` can be built, even by string concatenation. The cryptsetup path is injected (never resolved from `PATH`); the stub exits 64 on any argv it does not model and writes a refusal log the suite asserts is empty; the test HTTP server and the stub append to one shared sequence log.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|---|---|
| M1 | move `AddKey(R)` before the enroll POST (REORDER) | the shared sequence log shows the enroll 200 before the `luksAddKey` carrying R |
| M2 | treat presence rc 1 as "does not open" | rc-1 stub → no `luksAddKey` call and exit 16 |
| M3 | add a `luksKillSlot` call after verification, or build it as `"luks"+"KillSlot"` (second member: a destructive verb next to the compliant adds) | census: argv is not one of the four literal forms |
| M4 | skip the post-add verification of R | stub where R's add returns 0 but R does not open: exit 16, no emission, no `enrolled.json` |
| M5 | stub never invoked (dispatch) | test asserts the stub log is non-empty |

**Harness rows.** H1: a stub that returns rc 2 for both presence checks must lead to exactly two adds and zero other slot verbs (must-PASS). H2: break the stub's call-log writer → the order test must RED, not pass on an empty log.

**Anchor.** The `luks` job in `keyward-host.yml` runs `internal/luks` against real cryptsetup 2.7 on a loop file on every PR, so the stub's rc meanings cannot drift from the real binary unnoticed.

### Guard 5 — secrets reach cryptsetup only through a pipe

**Property.** The passphrase P, the existing key and R never appear in argv, an environment variable, or a path on a persistent filesystem; they reach cryptsetup only as stdin or an inherited pipe fd.

**Assembly.** The same AST census (`census_test.go`) requires every `exec.Command`/`exec.CommandContext` in the module to sit in `internal/luks` (so no cryptsetup verb can be issued anywhere else); each must pass secrets only via `Stdin` or `ExtraFiles` built from `os.Pipe()`; the tmpfs `enroll-pending.json` path is asserted to sit under `/run/keyward` (a tmpfs path) and nowhere else.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|---|---|
| M1 | pass P as `--key-file=/var/lib/keyward/p` | census: no `--key-file` argument other than `-` or `/dev/fd/N` |
| M2 | put R in `cmd.Env`, or `os.Setenv` it | the test knows P, R and the existing key and searches for those exact bytes in every child's argv and environment, every file under the state root, and the binary's stdout and stderr |
| M3 | second `exec.Command` in `internal/enroll/enroll.go` with the secret in argv (second member) | census: exec sites outside `internal/luks` are RED |
| M4 | census finds no cryptsetup argv (dispatch) | asserts all four reviewed argv forms are present (a single `run()` helper is fine; the count is of argv forms, not call sites) |
| M5 | move the enroll pending file to `/var/lib/keyward` | path assertion |

**Harness rows.** H1: a stub that dumps its argv/env/stdin proves it sees P on stdin (must-PASS on the canonical path). H2: introduce a secret-shaped test string into argv in a scratch test command → the scanner must flag it (the scanner is not vacuous).

**Anchor.** The census reads source files from disk, and the stub's rc meanings are re-checked against real cryptsetup in a CI job (Guard 4 anchor). Host code cannot reach the KEK-holding Worker: `apps/keyward/infra/worker.tf` uploads only `fileset(local.worker_src, "*.js")`, and `apps/keyward/infra/main.test.sh` Guard 3 already pins those locals (`LOCALS_EXACT`, `SCRIPT_PINNED`), so B8's separation needs no new row.

## Infrastructure (IaC)

### Terraform changes

None in B-1a: no `.tf` file, no provider, no variable, no state change, and no file under `apps/web-platform/infra/**`, so merging B-1a does not trigger `apply-web-platform-infra.yml` (its push trigger covers that path; R4). B-1a publishes no release (R5). B-2 (#13890) adds `hcloud_primary_ip.git_data_v4` (hcloud provider already pinned in the root), `public_net.ipv4` on `hcloud_server.git_data`, the module stanza for the asset URL and per-arch sha256 (selected like `local.git_data_doppler_sha256`), and `hcloud_primary_ip` in the ledger `non_store_types`. No new secret: the binary and recipient are public.

### Apply path

B-1a: none — merging it alone mutates no production system (no path under `apps/web-platform/infra/**`, no Worker file under `apps/keyward/worker/src/`, no workflow with write permissions). B-2: (b) `terraform apply -replace` of `hcloud_server.git_data` through the existing `git-data-host-replace` dispatch (state lives on the LUKS volume, which is kept), after a `-target` create of the primary IP; expected downtime is the existing replace window; blast radius is git-data only, with the Doppler path still present.

### Host fan-out

Not applicable: no `terraform_data` SSH provisioner is added or changed; git-data is a single host replaced through cloud-init.

### Distinctness / drift safeguards

The `rehearsal` and `prd` labels are distinct Durable Objects; the rung-2 rehearsal root has its own state; B-2's release asset is content-addressed, so a moving ref cannot change what a host installs; `public_net` lands only with a replace (B-2 plan-shape test).

### Vendor-tier reality check

GitHub release assets on a public repo carry no cost or quota relevant here. The primary IPv4 is a small monthly Hetzner charge recorded in `knowledge-base/operations/expenses.md` in B-2.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-341 (`knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`) with `## Amendment 2026-12-10: slice B host client (#13762)` in B-1a: the four-PR split; the Go client and why (B2); the recipient-in-binary channel and the 512 B floor enforced by B-2 (B3, R4); the failure classes, phase-1 fallback (B4, B11) and post-slice-C never-downgrade, linking to the README's class table; add-only bind and the slice C `retire` verb (R1); every replace paired with an `expect_kek` window (R2); the break-glass split, KEK intact vs KEK lost (#13895) (R3); the expected replay page after a crashed boot; embedded roots and the daily chain probe (D2); memory locking and core-dump refusal (D4); verified release toolchain (D5); the phase-1 caveat that an injected TLS alert or reset falls back to Doppler over classical TLS, so P2 holds without exception only after slice C, and injected-alert fallbacks count against slice C's 14-day query; the enroll emission field names (`host_key_fp`, `r_sha256`, `age_r_sha256`) that B-1b and B-2 cite (B6); Ed25519 host key (B7); placement and secret channel (B8); ledger and C4 timing (B9); provenance and CVE owner; residuals (Hetzner holds the Better Stack ingest token, so a forged emission alone fails closed and passing ack needs Hetzner plus a keyward deployer; GitHub availability at birth; a reboot mid-enroll needs a new window). Frontmatter `amended_by` gains the entry.

### C4 views

No `.c4` edit in B-1a (B9): no new runtime edge exists until B-2. Checked against all three model files (`model.c4`, `views.c4`, `spec.c4`): external actors — the founder (already modeled, `founder -> cloudflare` for keyward admin); external systems — Cloudflare (keyward, `model.c4` keyward comment and `api -> cloudflare` watcher edge), GitHub (`github` system; CI is `engine -> github`, which covers the B-1a workflow), Sentry and Better Stack (git-data emit edges exist), Doppler (`gitDataStore -> doppler`); container — `gitDataStore`; access relationships — unchanged in B-1a. B-2 (#13890) adds `gitDataStore -> cloudflare` (enroll and release, hybrid TLS group only) and `gitDataStore -> github` (release-asset fetch at birth, sha256-pinned), rewrites `gitDataStore -> doppler` as the phase-1 fallback and turns the "Slice B adds…" comment into the edge, with `views.c4` includes and the C4 validation tests. B-1a's AC runs `bash plugins/soleur/test/c4-count-parity.test.sh` green as the no-count-change proof.

### Sequencing

The ADR amendment is written now (status stays `active`; the amendment states which parts are live only after B-2). The C4 edit is a B-2 task of this plan under #13762, not a separate follow-up issue (B9).

## Files to Create (B-1a)

- `apps/keyward/host/go.mod` — module `soleur/keyward-host` (local path), the full `go 1.25.N` version, `filippo.io/age` at a tag ≥ v1.3.0.
- `apps/keyward/host/go.sum`
- `apps/keyward/host/main.go` — command dispatch (`info`, `enroll`, `unlock`), env refusal, exit-code mapping, `//go:debug tlsmlkem=1`.
- `apps/keyward/host/recipient.go` — `//go:embed recipient.txt`, shape check, `recipient_sha256`.
- `apps/keyward/host/recipient.txt` — empty slot (B-2 fills it).
- `apps/keyward/host/internal/wire/canonical.go` — `Origin`, `Suite`, `Canonical()`, `Sign()`.
- `apps/keyward/host/internal/wire/transport.go` — `curves`, `dial()`, `Do()` over `req.Write`/`http.ReadResponse`, per-attempt bounds, classification table, retry, injected clock.
- `apps/keyward/host/internal/wire/roots.go`, `roots.pem` — the embedded root pool (D2).
- `apps/keyward/host/internal/wire/testdata/chain-2026-12-10.pem` — the public chain served for `keyward.soleur-keyward.workers.dev` on 2026-12-10, so a test proves the embedded pool verifies it (verification time set in `x509.VerifyOptions`; amended in review) and that the same chain fails against an empty pool.
- `apps/keyward/host/internal/state/state.go` — `host.key`, `state.json` (counter, pending), `enrolled.json`, flock, fsync.
- `apps/keyward/host/internal/enroll/enroll.go` — enroll phases, add-only bind, emission.
- `apps/keyward/host/internal/unlock/unlock.go` — mapper-open and local-enrollment prechecks, release, `cryptsetup open`.
- `apps/keyward/host/internal/luks/luks.go` — cryptsetup exec with pipe fds, rc classification (rc facts as comments beside the stub constants).
- `apps/keyward/host/census_test.go` — the one AST census (dial sites, exec sites, forbidden slot verbs).
- `apps/keyward/host/internal/wire/canonical_test.go`, `transport_test.go`
- `apps/keyward/host/internal/state/state_test.go`
- `apps/keyward/host/internal/enroll/enroll_test.go`
- `apps/keyward/host/internal/unlock/unlock_test.go`
- `apps/keyward/host/internal/luks/luks_test.go` (stub), `luks_integration_test.go` (build tag `luks_integration`, run only by the CI `luks` job)
- `apps/keyward/host/main_test.go` — exit codes, env refusal, empty-slot refusal.
- `apps/keyward/host/testdata/recipient-test.txt` — synthetic public recipient (identity discarded at generation) used only by `build.sh --check`.
- `apps/keyward/host/build.sh` — reproducible build to a temp dir; refuses an empty, malformed or test slot except under `--check`.
- `apps/keyward/host/test.sh` — `GOTOOLCHAIN=local go vet`, `go mod verify`, `go test ./...`, then `build.test.sh`; fails closed under `CI` without `go` or `bun`.
- `apps/keyward/host/build.test.sh` — the `build.sh` refusals (empty, malformed and test slot; refused Go env vars) on a copy of the module in a temp dir, and a before/after snapshot showing `--check` writes nothing under `apps/keyward/`.
- `apps/keyward/host/export_test.go` — exposes `enroll.WithRecipient` and the seams to tests only.
- `.github/workflows/keyward-host.yml` — `vuln`, `repro` (two runner images), `luks` jobs; `contents: read`.

## Files to Edit (B-1a)

- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` — amendment 2026-12-10, `amended_by` entry.
- `apps/keyward/README.md` — "Host client (slice B)" section (class table, replay page, replace-equals-window, break-glass split, add-only bind); relocation runbook line (B11: every IPv4 change pairs with a window re-pin before the reboot).
- `apps/keyward/worker/test/fixtures/canonical.json` — one new `canonical` case for `POST /v1/enroll` with counter 0, values computed with `sha256sum`/`printf` (a test fixture, not a deployed file; the Worker suite reads it too).
- `scripts/test-all.sh` — `run_suite "apps/keyward/host" bash apps/keyward/host/test.sh` next to `run_suite "apps/keyward/worker"` inside `if want_bun`.
- `.github/workflows/ci.yml` — `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16 # v6.5.0` (`go-version-file: apps/keyward/host/go.mod`, `cache: true`, `cache-dependency-path: apps/keyward/host/go.sum`, step `timeout-minutes`) in the `test-bun` job.
- `.github/workflows/main-health-monitor.yml` — the same `setup-go` step in the bun leg, so the monitor does not go red on main; its verdict lines are unchanged (checked against a run before and after).
- `scripts/suite-durations.tsv` — a floor row for `apps/keyward/host` (setup-go, module download, compile), measured on the PR.

## Open Code-Review Overlap

102 open `code-review` issues checked against every B-1a path above (`jq` `contains` on bodies): **none** match. Broader matches on files B-2 will edit: #7098 (`run:` bodies without `-e`; B-2's workflow edits use `set -euo pipefail`), #13854 and #13737 (`apply-web-platform-infra.yml` target-set pins). **Acknowledge** all three for B-2: different concerns, recorded in #13890's scope.

## Slice C gates carried forward (unchanged scope, recorded for #13620)

At least 14 days on the dual path, measured as a data query over the host's `unlock_path`/`reason` emissions in Sentry or Better Stack: at least one boot with `unlock_path=keyward`, zero `pq_refused`/`tls_cert`, zero terminal refusals on the real host (any one restarts the clock, B11) and zero Doppler-fallback unlocks not caused by a planned rehearsal (CPO C3); at least 3 reboots unlocked via keyward; prd `ack-recovery` done with the `--expect-*` flags; break-glass rehearsal passed; the R2 state-versioning Class R read done.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Plan and build keyward slice B (#13762): the git-data host enrolls with keyward and releases its LUKS passphrase at boot." [brief] | Increments table (B-1a this PR; B-2 #13890 wiring and acts) | mapped |
| 2 | "a PQ TLS fail-closed client" [brief; issue #13762 item 1] | Guard 1, `internal/wire/transport.go` | mapped |
| 3 | "the PQ-handshake failure path" [brief; issue item 2] | B4/B11 class table, exit codes, ADR-341 amendment, README | mapped |
| 4 | "pinned age/curl provenance and owner" [brief; issue item 3] | B2: one reproducible Go binary replaces both; `build.sh`, `keyward-host.yml` verify (B-1a); pin file, publish and watcher in B-2 (R5) | mapped |
| 5 | "the user_data headroom" [brief; issue item 4] | B3 design (B-1a); `--min-headroom 512` gate on the real render in B-2 #13890 (R4) | mapped |
| 6 | "a recipient channel outside Cloudflare" [brief; issue item 5] | `recipient.go` + `recipient.txt` slot, content-addressed GitHub asset | mapped |
| 7 | "ML-DSA admin-key rotation" [brief; issue item 6] | B-1b #13889 (`rotate-admin-keys`) | descoped — justification: CTO ruling B10 splits the admin CLI into its own PR (no shared code, ~550 lines); tracked in #13889 |
| 8 | "ack-recovery substitution" [brief; issue item 7] | Enroll emission (B-1a); CLI flags B-1b #13889; printout B-2 #13890 | mapped |
| 9 | "If the plan concludes it must be split across multiple PRs, say so explicitly in the plan, scope THIS PR to a coherent first increment that ships safely without the operator acts, and file the remainder as tracked issues" [brief] | Increments table; #13889, #13890, #13891 | mapped |
| 10 | "The first `window --label prd --pin-ipv4 <git-data IPv4>` goes with slice B's first git-data replace." [brief] | Operator handover step 4 (B-2) | mapped |
| 11 | "deploy/window/arm/ack-recovery are typed by me." [brief] | Binding Constraints; Operator handover | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/keyward/host/` Go module (all files) | asks 1–6, 8 | asked |
| `build.sh`, `.github/workflows/keyward-host.yml` | ask 4 ("pinned age/curl provenance and owner") | asked |
| ADR-341 amendment, README host section | asks 3, 4 | asked |
| `canonical.json` enroll case | ask 2 ("a PQ TLS fail-closed client") | inferred — justification: the enroll path signs counter 0 and no fixture case covers it; Guard 2 parity needs it |
| `scripts/test-all.sh`, `ci.yml` and `main-health-monitor.yml` setup-go | — | inferred — justification: the Go suite must run under a required check or the guards are advisory, and the monitor runs the same shard (enforcement contract) |
| Issues #13889, #13890, #13891, #13895 | ask 9 | asked |

### Split Assessment

- Subsystems touched: 4 — `apps/keyward`, `.github`, `scripts`, `knowledge-base` (no `apps/web-platform` file after R4)
- Planned files: 36 | Estimated changed lines: ~3,300
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — already applied: slice B is four PRs (B-1a, B-1b #13889, B-2 #13890, B-3 #13891), and plan review moved the publish job, pin, overlay and budget gate into B-2 (R4, R5). B-1a itself stays over the thresholds by CTO ruling B10: the client is one custody-critical unit whose crash, refusal and TLS behaviour can only be reviewed and tested end to end. About 60% of B-1a's lines are tests.

## Acceptance Criteria

### Functional (B-1a)

- [ ] AC1 — `cd apps/keyward/host && go test ./...` passes, and the canonical test reports every case of the `canonical` array in `apps/keyward/worker/test/fixtures/canonical.json` (count asserted equal to that array's length, ≥ 3 including the new enroll case); `bun test apps/keyward/worker/` still passes with the new case.
- [ ] AC2 — The test server's recorded `SupportedCurves` equals `[X25519MLKEM768]`; with the `curves` seam widened to `[X25519]` against an X25519-only server, `keyward-host` exits 10 and the server records 0 application bytes; against a hybrid server the request completes (Guard 1 M1–M3).
- [ ] AC3 — `GODEBUG=tlsmlkem=0`, `GOTRACEBACK=…` or `SSLKEYLOGFILE=…` each make `keyward-host info` exit 2 with the variable's name and no value printed; these three are the only refused variables. `HTTPS_PROXY` and `SSL_CERT_FILE` are inert and change nothing (`TestProxyAndCertEnvAreInert`; RV-1).
- [ ] AC4 — Crash tests: fault after persist/before send, lost response, concurrent invocations — no counter is ever sent with two different bodies; a retry's bytes equal the persisted bytes; after a terminal answer the next attempt resends the same bytes and never signs a new counter (Guard 3).
- [ ] AC5 — Enroll ordering: the cryptsetup stub log shows the enroll POST answered before any `luksAddKey` carrying R; a presence rc other than 0/2 yields exit 16 and no `luksAddKey`; no slot-removal verb exists in the module (Guard 4).
- [ ] AC6 — The census finds exactly one `tls.Dial`, zero `http.Client`/`http.Transport`, every exec call inside `internal/luks` (one `run` site, pinned to exactly three approved cryptsetup argv forms), and none passes P, R or the existing key in argv, env or a persistent path (Guards 1, 5).
- [ ] AC7 — `bash apps/keyward/host/build.test.sh` passes: on a temp copy of the module, an empty slot and a slot holding the test recipient each make `build.sh` exit non-zero naming the cause; `build.sh --check` builds with `testdata/recipient-test.txt` into a temp dir, and a snapshot of `git status --porcelain --ignored -- apps/keyward` taken before equals the one taken after; a binary carrying the test recipient exits 17 from `enroll` and reports `check_build: true` from `info`.
- [ ] AC8 — On success, `keyward-host enroll` prints exactly one JSON line with keys `event`, `label`, `host_key_fp`, `r_sha256`, `age_r_sha256`, `kek_version`; `host_key_fp` equals `crypto.js` `fingerprint()` of the same SPKI (Bun cross-check, required under `CI`); R decrypts with the per-run test identity and hashes to `r_sha256`; a second run with `enrolled.json` present sends no request, runs no cryptsetup verb, and prints the same line.
- [ ] AC9 — Enroll resume: with `phase=enrolled` in the tmpfs pending file, the run sends no enroll POST and continues at the release; with `phase=posted`, it re-POSTs and accepts the Worker's `already_enrolled` decision (answered 200 `{enrolled: true}`) from a stub that models `isEnrollRetry` exactly.
- [ ] AC10 — `.github/workflows/keyward-host.yml` is green on this PR: pinned `govulncheck ./...` with no finding, byte equality per arch between the `ubuntu-24.04` (empty `GOCACHE`) and `ubuntu-22.04` builds, and the `luks` job against real cryptsetup; the workflow declares `contents: read` and has no publish step.
- [ ] AC11b — `go test ./internal/wire -run Roots` passes: the embedded pool verifies `testdata/chain-2026-12-10.pem` at its recorded time, an empty pool rejects it, and the census rejects `x509.SystemCertPool` and `InsecureSkipVerify`.
- [ ] AC11c — A listener that accepts and never answers costs one attempt (≤ 30 s of injected clock), not the whole deadline; `GOTRACEBACK=crash` makes `info` exit 2; the binary calls `mlockall` and `prctl(PR_SET_DUMPABLE, 0)` before reading stdin (seam-observed); a Worker reason outside `classify`'s known sets, and any reason not matching `^[a-z0-9_]{1,40}$`, prints `reason=unknown`.
- [ ] AC11 — Every row of the classification table has a test, including `kek_missing` (500) → exit 14 without retry and a non-JSON 502 → `upstream`; `unlock` exits 0 without a request when the mapper is open and 19 without a request when `enrolled.json` is absent.

### Non-Functional

- [ ] AC12 — No new code line names the operator key files: `git diff -U0 origin/main...HEAD -- apps .github scripts | grep '^+' | grep -nE 'config/keyward|KEYWARD_HOME|age-identity\.txt|admin-(full|lock)\.key'` returns nothing outside the README's operating lines.
- [ ] AC13 — `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md` and `python3 scripts/lint-infra-no-human-steps.py knowledge-base/project/plans/2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md` pass.
- [ ] AC14 — `bash plugins/soleur/test/c4-count-parity.test.sh` passes (no C4 count change in B-1a).
- [ ] AC15 — `python3 scripts/lint-encryption-posture.py` passes unchanged (no ledger row in B-1a, B9).
- [ ] AC16 — `grep -c '^## Amendment 2026-12-10' knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` returns 1, and the amendment names the enroll emission fields exactly as AC8.

### Quality Gates

- [ ] The PR body's first line answers "does merging this alone mutate production?": no — no path under `apps/web-platform/infra/**`, no Worker source, no write-permission workflow (`git diff --name-only origin/main...HEAD -- apps/web-platform/infra apps/keyward/worker/src` is empty).
- [ ] The PR body says `Ref #13762` and `Ref #13620` (not Closes) and names #13889, #13890, #13891 and #13895.
- [ ] No operator act is requested by the PR.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings B1–B11 (2026-12-10) are binding and recorded in `decision-challenges.md`. The design removes third-party binaries from the plaintext-secret path, makes fail-closed TLS a tested property of compiled code, keeps the recipient off Cloudflare and keyward, and defers every production act to B-2.

### Product/UX Gate

**Tier:** none for B-1a (no UI surface in Files to Create or Edit); B-3 (#13891) carries the BLOCKING tier with its `.pen` wireframe.
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO sign-off approved with conditions C1–C4 (see the CTO Rulings section). Legal: no change in B-1a (no new processing, no public claim; ADR-341's CLO position — claims per volume, Art. 34(3)(a) only after slice C — stands). Finance/Operations: no cost in B-1a; the primary IPv4 line goes to `expenses.md` in B-2. Marketing, Sales, Support: none in B-1a; the tester template is B-3.

## Test Scenarios

### Acceptance tests (RED targets)

1. Canonical parity over every `canonical` fixture case (including the new enroll case) and the ORIGIN literal (Guard 2).
2. The client offers only the hybrid group; with the seam widened, a classical-only server → exit 10, zero bytes; hybrid server → success; dual-group server preferring X25519 → still hybrid (Guard 1).
3. Expired or self-signed certificate on the test server → exit 11 (`tls_cert`), no retry.
4. Connection refused, then success within the deadline → success with one counter; refused past the deadline → exit 12.
5. 503 `control_unreachable` then 200 → success, same bytes resent; persistent 503 → exit 13; a non-JSON 502 page → `upstream`.
6. 403 `ip`, 409 `counter`, 401 `signature`, 401 `not_enrolled`, 423 `locked`, 500 `kek_missing`, an unknown reason, a 200 with a malformed passphrase → exit 14 with the reason, no retry; the next attempt resends the same bytes (sticky, B11).
7. Enroll `no_window` until the deadline (1,500 s) → exit 15; `no_window` then success → bind proceeds; enroll `counter` arrives as 400.
8. Crash points (Guard 3) and concurrent unlocks.
9. Bind: fresh volume with only the existing key → adds P then R; P already present → adds only R; presence rc 1 → exit 16, no `luksAddKey`; no removal in any case (Guard 4).
10. Re-run of a completed enroll (`enrolled.json` present) → exit 0, no request, no cryptsetup call, same emission line; resume with `phase=enrolled` → no POST; with `phase=posted` → re-POST answered 200 (the Worker's `already_enrolled` decision).
11. Census and stub dumps (Guards 1, 5).
12. Empty, malformed and test-recipient slots at build and at run time (AC7).
13. `unlock` prechecks: mapper already open → exit 0, no request; `enrolled.json` absent → exit 19, no request.

### Edge cases

- `boot_id` longer than 64 characters is impossible from `/proc`, but the client truncates nothing and refuses a body the Worker would reject (`releaseShape`).
- `state.json` or `host.key` unreadable or unparseable (a torn write is impossible by rename, but a manual edit is not) → exit 18, never a fresh counter that silently skips the pending one.
- Clock skew: irrelevant (no timestamp in v2).
- An IPv6-only network → `network` class (tcp4 dial fails), never an IPv6 request.

## Dependencies & Risks

| Risk | Mitigation |
|---|---|
| `filippo.io/age` is the first third-party Go dependency in the repo | pinned tag, `go.sum` verified against sum.golang.org, per-PR pinned `govulncheck`, bump watcher in B-2 before the rehearsal (B10), checked against repository Dependabot coverage |
| `tlsmlkem` silently off | module mode, `//go:debug tlsmlkem=1`, `GODEBUG` refusal, `CurveID` assertion (Guard 1) |
| Reproducible build diverges across runner images or Go patch releases | `go.mod` names the full patch version; `-trimpath -buildvcs=false -buildid=`, `CGO_ENABLED=0`, `GOTOOLCHAIN=local`; the repro jobs compare `ubuntu-24.04` and `ubuntu-22.04` bytes on every PR |
| cryptsetup 2.7 behaviour differs from the stub | the `luks` CI job runs the real binary on a loop file on every PR |
| Go in the required `test-bun` job adds time and a network dependency | `setup-go` module cache keyed on `go.sum`, a step timeout; measured on the PR |
| Every `keyward-host` bump is a git-data replace (R2) | the bump watcher batches bumps; each replace is window-paired and B-2's dispatch refuses without the window |
| Old R slots accumulate toward the LUKS2 cap (R1) | B-2's boot verify prints the active-slot count; slice C's `retire` must ship before the cap can be reached |
| A lost KEK has no recovery path except R (R3) | #13895, a slice C gate |
| Replay page after a crashed boot read as clone evidence | README and ADR amendment state it is expected |
| Replace-to-enroll latency exceeds the 30-minute window | measured in B-2's rehearsal; the enroll deadline (1,500 s) ends inside the window, and `no_window` pages |
| Reboot during enrollment loses R | README: open a new window with `--discard-unacked-recovery`; R never sits in a slot without escrow |
| B-1a merges and nothing uses it for a while | no runtime exposure, no publish; B-2 is tracked in #13890 |

## References

- Issue #13762 (requirements), parent #13620, #13895 (KEK-lost label reset), #13633 (online re-encrypt), #13770/#13771/#13772 (PQC overlap), #13779 (ML-DSA trigger), #13350, #13889 (B-1b), #13890 (B-2), #13891 (B-3), draft PR #13884.
- ADR-341 and its 2026-12-08 / 2026-12-09 amendments; ADR-343 (ledger contract).
- Archived plan `knowledge-base/project/plans/archive/20261207-112020-2026-12-06-feat-git-data-off-provider-key-release-plan.md`.
- `apps/keyward/worker/src/{crypto,config,policy,label-do,index}.js`, `apps/keyward/worker/test/fixtures/canonical.json`, `apps/keyward/bin/keyward-admin.ts`, `apps/keyward/README.md`.
- `scripts/lib/pqc_probe/tls_probe.go` (the `tlsmlkem` trap).
- External: <https://go.dev/doc/go1.24>, <https://pkg.go.dev/crypto/tls>, <https://pkg.go.dev/filippo.io/age>, <https://github.com/FiloSottile/age/blob/main/SIGSUM.md>, <https://packages.ubuntu.com/noble/openssl>, <https://packages.ubuntu.com/resolute/age>, <https://developers.cloudflare.com/ssl/post-quantum-cryptography/pqc-cloudflare-products/> (all retrieved 2026-12-10).

## Work-Phase Amendments (2026-12-10)

These are deviations made while building B-1a, each measured during the build. The sections above are kept as written.

- **Go pin: 1.27.5, not 1.25.N.** `https://go.dev/dl/?mode=json` lists only go1.27.5 and go1.26.12 as supported releases on 2026-12-10, so 1.25 is out of support. `go.mod` says `go 1.27.5`. `keyward-host.yml` sets `GOTOOLCHAIN: go1.27.5` over a 1.26 bootstrap from `setup-go`. The ADR-341 amendment records this.
- **Recipient shape check.** Go's `regexp` caps repeat counts at 1000, so `{1952}` cannot compile. The check is `^age1pq1[02-9ac-hj-np-z]+$` plus an exact length of 1,959, followed by `age.ParseHybridRecipient`. The length was measured from a freshly generated v1.4.0 hybrid recipient.
- **Order inside `enroll`.** The recipient slot is checked before hardening; hardening runs before the swap refusal, which reads the pending file (R included), and before stdin. If both hardening and the swap check would fail, the outcome is `harden` and R is not read: a prefix-only phase check deletes a posted or damaged pending (`pending_discarded`, printed before the `harden` line) and keeps an enrolled one (RV-7). A binary carrying an empty or test recipient therefore exits 17 even where `mlockall` is refused, as it is for a non-root CI user (AC7). `info` handles no secret and does not harden.
- **`luks` job.** The integration test is compiled with `go test -c` as the runner user, and only the compiled binary runs under `sudo`. This avoids running the Go toolchain as root. The same test passed locally against cryptsetup 2.8.9 on a LUKS2 image: rc 0 and rc 2, `luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4`, a newline-suffixed key refused. The `open` half needs root and is exercised in CI only.
- **`suite-durations.tsv`.** No row was added. The file carries the sharded light group only, and no bun-shard suite (`apps/keyward/worker` included) has a row there.
- **Local classes.** Exits 2 and 16–19 carry the classes `usage`, `cryptsetup`, `recipient`, `state` and `unenrolled` on the same stderr line format as the network classes.
- **Roots.** The Mozilla store (ca-certificates 3.134) holds neither ISRG Root YE/YR nor GTS Root R2. The live chain reaches ISRG Root X1 through the X2 cross-sign. `roots.pem` holds ISRG X1 and X2, GTS R1, R3 and R4, and the four SSL.com TLS roots.
