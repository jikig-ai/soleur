---
title: "feat(infra): implement non-destructive web-1 management failover prerequisite (Ref #14081)"
type: feat
date: 2026-12-23
slug: feat-web1-mgmt-failover-prerequisite
branch: feat-one-shot-14081-web1-mgmt-failover-prerequisite
issue: 14081
refs: [14081, 14397, 14398, 13854]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Implement Non-Destructive Web-1 Management Failover Prerequisite (Ref #14081)

## Enhancement Summary

**Deepened on:** 2026-12-23
**Verification passes completed:** Premise validation against live GitHub issues/PRs and `origin/main` HCL/workflow/test invariants; critical IP reconciliation (`web-2` is `10.0.1.11`, not `10.0.1.20` which is `git-data`); repo-wide CI sweep audit (`test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `test-plan-gate-preamble.sh`, `terraform-target-parity.test.ts`, `scripts-shard-totality.test.sh`, `preflight-discoverability-test.test.ts`, `workflow-file-size.test.ts`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `test-no-tofu-ssh.sh`, `test-git-data-root-token-census.sh`); mechanical Guard Contract, IaC-lint, PAT-regex, and C4 count-parity checks.

## Overview

This plan implements **Vehicle (4) Management Failover** from the approved master immutable replacement plan (`2026-12-19-feat-web1-immutable-replacement-plan.md`, `Ref #14081` — **NEVER `Closes #14081`**) as a strictly non-destructive code, gate, test, and manual-only workflow prerequisite.

It delivers four cohesive components without modifying any live Terraform HCL or push-apply workflow:

1. **Fail-closed strict connector census helpers** added to `scripts/tunnel-connector-census.sh` and tested in `scripts/tunnel-connector-census.test.sh` (zero new collectors; existing scheduled-census functions stay byte-compatible for existing callers).
2. **`soleur.command_manifest.v1` RFC 8785 (JCS) canonicalizer, strict pre-parse validator, `command_manifest_sha256` recomputer, `soleur.identity_attestation.v1` read-only schema validator, and per-command semantic allowlist grader** in `scripts/lib/command-manifest.py` with cross-implementation Python + Node/Bun RFC 8785 vectors in `tests/scripts/fixtures/command-manifest-vectors.json` and `tests/scripts/test-command-manifest.sh`.
3. **Management failover saved-plan, partial-failure classification, and authenticated readback gate library** in `tests/scripts/lib/web1-mgmt-failover-gate.sh` (built on `tests/scripts/lib/plan-gate-preamble.sh`) and `tests/scripts/test-web1-mgmt-failover-gate.sh`, covering `MGMT_SSH` (coordinating cleanly with open jump-holder PR `#14397`), `MGMT_DEPLOY`, pre-Q `MGMT_FALLBACK`, per-route split/partial-failure classification, and authenticated surviving-target readback verifiers.
4. **Sanctioned manual-only workflow** `.github/workflows/web1-mgmt-failover.yml` (`workflow_dispatch` ONLY; AP-024 read-only `preview` job separated from independently credentialed `actuate` job under `environment: web-platform-infra-apply`; full compliance with every repo-wide workflow and test-registration invariant) plus its workflow-wiring test suite `tests/scripts/test-web1-mgmt-failover-workflow.sh`.

**Strict Non-Goals & Touch Exclusions:** This PR MUST NOT touch `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, or `tests/scripts/lib/apply-refusals.sh`. Merging this PR triggers zero live Terraform applies, collides with neither open jump-holder PR `#14397` nor standby PR `#14398`, executes no production dispatch, performs no legal-document/canonical-ledger/alert-SQL edits, and makes no public security or PQ claims.

## Research Insights

### Premise Validation

- **Issues and PRs verified live (2026-12-23):**
  - `#14081` is `OPEN` (`infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000`, `closedByPullRequestsReferences: []`). This prerequisite uses `Ref #14081` only.
  - Collision precheck (`collision-precheck.sh 14081`) surfaced PRs `#14408` (later listener/records draft, semantic-rebase HOLD), `#14414` (master replacement plan draft), `#14397` (OPEN `feat-12867-jump-d-flip` touching `tunnel.tf`, `jump-holder-role.tftest.hcl`, `web-hosts-generic.test.sh`, `ADR-327`, `jump-flip-evidence.md`, `bastion-host.md`, `jump-holder.test.sh`), and `#14592` (OPEN empty WIP PR for this exact branch `feat-one-shot-14081-web1-mgmt-failover-prerequisite`). PR `#14398` (OPEN `feat-12867-jump-e-drain`) also touches `tunnel.tf` and jump-holder tests. Because this PR touches ZERO files under `apps/web-platform/infra/**` or `scripts/lib/jump-holder.test.sh`, zero file collision exists with `#14397` or `#14398`.
- **Canonical private IPs verified in HCL (`apps/web-platform/infra/`):**
  - `var.web_hosts["web-1"].private_ip` = `10.0.1.10` (`apps/web-platform/infra/variables.tf` `web_hosts` default).
  - `var.web_hosts["web-2"].private_ip` = `10.0.1.11` (`apps/web-platform/infra/variables.tf` `web_hosts` default).
  - `local.git_data_private_ip` = `10.0.1.20` (`apps/web-platform/infra/git-data.tf`).
  - `local.registry_endpoint` = `10.0.1.30:5000` (`apps/web-platform/infra/zot-registry.tf` / `tunnel.tf`).
  - `local.bastion_private_ip` = `10.0.1.70` (`apps/web-platform/infra/bastion.tf`).
  - `cloudflare_record.app` (`apps/web-platform/infra/dns.tf`): `name = "app"`, `type = "A"`, `proxied = true`, `ttl = 1`, `content = hcloud_server.web["web-1"].ipv4_address`.
  - Soleur Cloudflare zone ID: `951ce525552201ec6c696b24251abed7`; account ID: `66d4f93f7397f196544e9fe84c3557c2` (`tests/scripts/lib/cf-lb-overlay-gate.sh`, `scripts/tunnel-connector-census.sh`).
- **Existing primitives verified on `origin/main`:**
  - `scripts/tunnel-connector-census.sh` provides `classify_connector_census`, `census_live_client_ids`, `connector_holders_expected`, `classify_conn_versions`, `classify_conn_pqc`, `describe_conn_versions`, and `describe_connectors`. Its test `scripts/tunnel-connector-census.test.sh` enforces `MIN_CASES=110` via an `EXIT` trap and runs `check_wf_pqc_wiring` against `.github/workflows/scheduled-inngest-health.yml`.
  - `scripts/lib/tunnel-config-read.sh` provides `tunnel_config_read`, `tunnel_config_route_services`, `tunnel_config_route_count`, `tunnel_config_route_origin_request`, `tunnel_config_origin_request`, and `tunnel_config_first_match`.
  - `scripts/lib/jump-holder.sh` provides `jump_holder_committed`; `scripts/lib/jump-dial.sh` provides `jump_dial_check` (`SOLEUR_JUMP_DIAL v=1` via `apps/web-platform/infra/scripts/jump-dial-probe.sh`).
  - `tests/scripts/lib/plan-gate-preamble.sh` provides `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric`. `tests/scripts/test-plan-gate-preamble.sh` scans `tests/scripts/lib/*gate*.sh` for `local plan_json` and enforces `^\s*plan_gate_assert_readable` on every gate except `#7044`'s two legacy exclusions.
  - `tests/scripts/lib/jump-holder-gate.sh` provides `ci_key_rotation_gate` and `ci_key_rotation_bound`; `tests/scripts/lib/bastion-host-replace-gate.sh` provides `connector-guard-plan`; `tests/scripts/lib/tf-redact-random-ids.sh` provides `tf_redact_random_ids`.
  - `plugins/soleur/test/preflight-discoverability-test.test.ts` pins `BASELINE_DECLARED_PROBES = 126`.
  - `scripts/test-all.sh` does NOT auto-glob `tests/scripts/test-*.sh`; `scripts/lint-orphan-test-suites.sh` requires every `tests/scripts/test-*.sh` to have an explicit `run_suite` line under `if want_scripts; then` in `scripts/test-all.sh` plus an `AFFECTED_*_PATHS` entry in `scripts/lib/test-affected-paths.sh` (maintaining registration-only diff cleanliness).
- **ADR corpus checked:** ADR-114 (origin-relative tunnel ingress), ADR-148 (distinct gated dispatch), ADR-241 (Tier-B privileged environments + `--preserve-env`), ADR-327 (bastion jump holder & `SOLEUR_JUMP_DIAL`), ADR-343 (PQ connector census), ADR-346 (TLS 1.3 `:9443` + `ca_pool`), ADR-353 (worktree containment). No mechanism here contradicts any accepted ADR or resurrects a rejected alternative.

### Property List

- **P1 — Fail-closed connector census gate:** Any unreadable, under-expected, below-floor, non-PQ, sole-live-connector (`< 2`), unreadable `client_id`, or stale/missing holder ID condition maps strictly to `UNKNOWN/HOLD` (non-zero exit), while preserving existing scheduled-census functions byte-identical for existing callers.
- **P2 — Deterministic RFC 8785 manifest & read-only attestation contract:** `soleur.command_manifest.v1` rejects duplicate keys at any depth, invalid UTF-8/lone surrogates, BOM, non-I-JSON/nonfinite numbers, unknown fields, and absent required nullable fields before canonicalizing to UTF-16 code-unit-sorted RFC 8785 bytes and recomputing `command_manifest_sha256`; `soleur.identity_attestation.v1` enforces read-only (`authorizes_mutation: false`) post-create evidence schema; per-command semantic allowlists refuse direct guest/vendor argv, valid-digest unauthorized commands, stale bundles, and plan-byte substitution (`SHA256(graded) != SHA256(applied)`).
- **P3 — Scoped management failover plan grading & partial-failure safety:** Saved plans for `MGMT_SSH`, `MGMT_DEPLOY`, and pre-Q `MGMT_FALLBACK` pass only when scoped to exact allowed addresses, verbs, private/public IPs, TLS flags (`ca_pool`, `no_tls_verify=false`), and complete web-2 eligibility prerequisites; already-bastion live state (`#14397`) classifies cleanly without duplicate HCL edits; any split/partial route or failed authenticated readback holds Q with explicit roll-forward/rollback criteria and never triggers implicit failback.
- **P4 — AP-024 credential-separated manual workflow & repo invariant compliance:** `.github/workflows/web1-mgmt-failover.yml` triggers only on `workflow_dispatch`, separates credential-free `preview` from Tier-B `actuate` (`environment: web-platform-infra-apply`), binds exact graded plan bytes through `ci_key_rotation_gate` + `connector-guard-plan` + `ci_key_rotation_bound` + `tf_redact_random_ids`, and passes every repo-wide workflow and shard-totality invariant without touching `apps/web-platform/infra/**`.

### Cut List

- **New Cloudflare Tunnel census collector → P1:** cut; reuse `scripts/tunnel-connector-census.sh` and `scripts/tunnel-connector-census.test.sh` directly.
- **Editing `apps/web-platform/infra/tunnel.tf` or `dns.tf` in this PR → P3/P4:** cut; explicitly excluded to prevent push-apply triggers and avoid colliding with open PRs `#14397` / `#14398`. Live HCL flips occur only in their own reviewed, separately approved vehicle.
- **External npm/pip JCS library dependency → P2:** cut; Python 3 stdlib (`python3 -I`) + Node/Bun built-in ECMAScript `JSON.stringify` cross-check satisfies Minimalism Ladder rung 2 with zero supply-chain surface.
- **Persistent consumed-marker / dedupe database → P2/P4:** cut per master plan; replay refusal uses recomputed `command_manifest_sha256`, `github.run_attempt == '1'`, saved-plan SHA-256 binding, and immutable run logs.
- **Editing `apply-web-platform-infra.yml` → P4:** cut; `.github/workflows/web1-mgmt-failover.yml` is standalone manual-only (`workflow_dispatch`), preserving `apply-web-platform-infra.yml`'s byte ceiling and zero-push-apply guarantee.

### Research Reconciliation — Spec vs. Codebase

| Brief / Prompt claim | Codebase reality (verified on `origin/main`) | Plan response |
|---|---|---|
| `MGMT_DEPLOY` targets `web-2 https://10.0.1.20:9443` | `apps/web-platform/infra/variables.tf` (`web_hosts` default) pins `web-2` `private_ip = "10.0.1.11"`; `apps/web-platform/infra/git-data.tf` pins `git_data_private_ip = "10.0.1.20"` | Reconciled: canonical `MGMT_DEPLOY` target is `https://10.0.1.11:9443` (`web-2`), and `https://10.0.1.20:9443` (`git-data`) is added as an explicit RED wrong-host mutation case in both manifest grading and saved-plan grading |
| `scripts/tunnel-connector-census.test.sh` is an ordinary test file | Contains a self-test + `EXIT`-trap `MIN_CASES=110` anti-vacuity floor + live wiring check on `.github/workflows/scheduled-inngest-health.yml` | Preserve all existing functions and assertions untouched; append strict-helper tests and bump `MIN_CASES` proportionally (e.g., `110 → 140+`) |
| `tests/scripts/lib/web1-mgmt-failover-gate.sh` just sources `plan-gate-preamble.sh` | `tests/scripts/test-plan-gate-preamble.sh` scans `tests/scripts/lib/*gate*.sh` for `local plan_json` and enforces a call-anchored `^\s*plan_gate_assert_readable` | Every plan-grading function in `web1-mgmt-failover-gate.sh` uses `local plan_json="$1"` and calls `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric` |
| New workflow with `terraform apply` on `apps/web-platform/infra` only needs `web1-mgmt-failover-gate.sh` | Repo-wide sweeps (`test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `terraform-target-parity.test.ts`) require `ci_key_rotation_gate tfplan \|\| exit 1`, `connector-guard-plan tfplan \|\| exit 1`, `ci_key_rotation_bound tfplan \|\| exit 1`, `tf_redact_random_ids`, literal `environment: web-platform-infra-apply`, `./.github/actions/infra-credentials`, and `doppler run --preserve-env` | Wire every single required line into `.github/workflows/web1-mgmt-failover.yml`'s `actuate` job, following the exact `workspaces-luks-recut.yml` / `bastion-host-replace.yml` precedent |
| New `tests/scripts/test-*.sh` files run automatically | `scripts/test-all.sh` only globs `*.test.sh` in specific directories; `scripts/lint-orphan-test-suites.sh` fails on any unregistered `tests/scripts/test-*.sh` | Explicitly register all 3 new `tests/scripts/test-*.sh` suites in `scripts/test-all.sh` (`if want_scripts; then`) and add their `AFFECTED_*_PATHS` arrays to `scripts/lib/test-affected-paths.sh` |
| Adding a plan with `credentials_required:` in `## Observability` | `plugins/soleur/test/preflight-discoverability-test.test.ts` pins `BASELINE_DECLARED_PROBES = 126` | Include `plugins/soleur/test/preflight-discoverability-test.test.ts` (`126 → 127` with PLACEMENT/TRUTH/NO-SUBSTITUTE comment) in `## Files to Edit` for `soleur:work` |

## Hypotheses

Triggered by `hr-ssh-diagnosis-verify-firewall` (plan addresses the `ssh.` management-plane route and authenticated bastion SSH readback). No live network outage is being diagnosed in this non-destructive prerequisite; the L3→L7 verification hierarchy below governs the runtime readback verifiers so a lower-layer block is never misclassified as an SSH service failure:

1. **L3 — Firewall allow-list:** Not diagnosing a live outage in this PR; the management-failover path routes CI SSH through Cloudflare Tunnel (`ssh.soleur.ai` → `10.0.1.70:22`), not direct `var.admin_ips` egress. Any live failure in `MGMT_SSH` readback must verify Cloudflare Tunnel connector liveness (`classify_connector_census_strict`, `live >= 2`) and private-network reachability (`10.0.1.0/24`) before sshd-layer diagnosis. [verified architectural scope: `apps/web-platform/infra/tunnel.tf` header + `bastion.tf` `local.bastion_private_ip = "10.0.1.70"`]
2. **L3 — DNS / routing:** Verified in HCL (`apps/web-platform/infra/dns.tf`: `cloudflare_record.app` proxied A record; `tunnel.tf`: `ssh.`, `deploy.`, `registry.` CNAMEs on Soleur zone `951ce525552201ec6c696b24251abed7`). Live `MGMT_FALLBACK` readback checks Cloudflare DNS API directly (`web1_mgmt_verify_apex_fallback_readback`) rather than trusting unverified local DNS cache. [verified static contract; live API readback deferred until separately approved execution]
3. **L7 — TLS / proxy layer:** Verified in HCL (`apps/web-platform/infra/tunnel.tf`: `deploy.` uses `https://<ip>:9443`, `ca_pool = "/etc/soleur/webhook-tls-ca.pem"`, `no_tls_verify = false`; `verify-tunnel-ingress-origin.sh` enforces rule-level and config-level `originRequest` pins + first-match ordering). Live `MGMT_DEPLOY` readback verifies both tunnel config TLS posture and authenticated `https://deploy.soleur.ai/hooks/deploy-status` TLS 1.3 + `build_sha` + `host_id`. [verified static contract]
4. **L7 — Application / SSH service layer:** Evaluated ONLY after L3 connector census (`PASS`, `live >= 2`) and tunnel config readback (`PASS`) succeed. `web1_mgmt_verify_bastion_ssh_verdict` consumes `SOLEUR_JUMP_DIAL v=1` output from pinned-key `jump-dial-probe.sh` / `jump-dial.sh` (never TOFU, never `SOLEUR_JUMP_REHEARSAL`). [verified static contract: `scripts/lib/jump-dial.sh`, `apps/web-platform/infra/scripts/jump-dial-probe.sh`]

## Downtime & Cutover

- **Offline-inducing risk addressed:** During the future web-1 immutable replacement (`Q → F → R`), destroying old `web-1` while `ssh.`, `deploy.`, or retained apex fallback `cloudflare_record.app` still point at `web-1` (`10.0.1.10` / old public IPv4) would sever CI management access and leave apex fallback pointing at a destroyed IP.
- **Zero-downtime-first path (default and only path designed here):**
  1. `MGMT_SSH` transitions `ssh.soleur.ai` from `web-1` to already-live dedicated `bastion` (`ssh://10.0.1.70:22`), or classifies already-bastion state (`#14397`) as converged without disruption, gated on `>= 2` healthy PQ-strict tunnel connectors and authenticated pinned bastion SSH readback (`SOLEUR_JUMP_DIAL`).
  2. `MGMT_DEPLOY` transitions `deploy.soleur.ai` from `web-1` to already-live rehearsed `web-2` (`https://10.0.1.11:9443`, `ca_pool = "/etc/soleur/webhook-tls-ca.pem"`, `no_tls_verify = false`), verified by tunnel config readback + authenticated `deploy-status` TLS 1.3 / `host_id=web-2` / exact `build_sha` check + read-only registry check.
  3. Pre-Q `MGMT_FALLBACK` updates retained proxied `cloudflare_record.app` to freshly proven healthy read-only `web-2` IPv4 while the active Cloudflare Load Balancer continues serving uninterrupted, gated on the complete serve-gate chain + workspace-read correctness + holder health.
  4. Any partial/split transition or failed readback immediately outputs `HOLD_Q` (non-zero exit) and refuses to advance to Q, with zero implicit failback.
- **Residual downtime in THIS PR:** **Zero.** This PR is strictly non-destructive code, gates, tests, and a manual-only `workflow_dispatch` workflow. No production mutation or live dispatch occurs.

## Technical Approach

### 1. Fail-Closed Tunnel Connector Census Extension (`scripts/tunnel-connector-census.sh`)

Keep every existing function (`classify_connector_census`, `census_live_client_ids`, `connector_holders_expected`, `classify_conn_versions`, `classify_conn_pqc`, `describe_conn_versions`, `describe_connectors`) untouched so existing callers (`scheduled-inngest-health.yml`, `verify-tunnel-ingress-origin.sh`) remain byte-compatible.

Append two fail-closed helpers for management-failover gates:

- **`classify_connector_census_strict <http_code> <body> <expected> [required_holder_ids_csv]`**
  - Evaluates in strict order (first failure terminates with `HOLD reason=<reason> live=<n> expected=<exp> detail=<sanitized>` on stdout and `return 1`):
    1. Run `classify_connector_census "$code" "$body" "$expected"` → if verdict is `expected_invalid`, `census_unavailable`, `zero_connectors`, `under_expected`, or `multi_connector` (anything != `ok`), return `HOLD reason=<verdict>`.
    2. Enforce multi-connector floor: if `live < 2`, return `HOLD reason=sole_live_connector` (even if `expected == 1`, pre-Q failover requires `>= 2` live connectors so perturbing a host never drops the tunnel dark).
    3. Run `classify_conn_versions "$body"` → if verdict != `versions_ok` (`version_floor_invalid`, `below_floor`, `version_unreadable`), return `HOLD reason=<vverdict>`.
    4. Run `classify_conn_pqc "$code" "$body"` → if verdict != `pq_strict` (`pq_unreadable`, `pq_not_advertised`), return `HOLD reason=<pqverdict>`.
    5. Run `census_live_client_ids "$body"` → if exit non-zero or count of unique lowercase UUIDs != `live`, return `HOLD reason=client_id_unreadable`.
    6. When `required_holder_ids_csv` is provided (non-empty): validate every comma-separated entry is a lowercase UUID (else `HOLD reason=holder_ids_invalid`), deduplicate/sort, verify count matches `live` and set equality against live `client_id`s (any missing required holder or unexpected/stale live ID → `HOLD reason=stale_or_missing_holder_id`).
    7. Only when all 6 checks pass: print `PASS live=<live> expected=<expected> version=versions_ok pq=pq_strict client_ids=<sorted_csv>` and `return 0`.
- **`connector_census_strict_from_lock <http_code> <body> <lock_file> [required_holder_ids_csv]`**
  - Calls `connector_holders_expected "$lock_file"`; on failure prints `HOLD reason=expected_invalid live=-1 expected=-1 detail=lock_unreadable` and returns `1`. Otherwise delegates to `classify_connector_census_strict`.

### 2. RFC 8785 (JCS) Manifest & Identity Attestation Tooling (`scripts/lib/command-manifest.py`)

Single zero-dependency Python 3 module + CLI (`python3 -I scripts/lib/command-manifest.py <subcommand>`), using stdlib only (`json`, `hashlib`, `math`, `re`, `sys`, `datetime`, `decimal`, `argparse`):

- **Subcommands:**
  - `canonicalize <json-file>` — strict pre-parse + RFC 8785 JCS canonicalization (writes exact canonical UTF-8 bytes without trailing newline to stdout).
  - `digest <manifest-file>` — strict pre-parse + `soleur.command_manifest.v1` schema validation + RFC 8785 canonicalization + prints 64-hex lowercase `command_manifest_sha256`.
  - `validate-manifest <manifest-file>` — strict pre-parse + `soleur.command_manifest.v1` schema check.
  - `validate-attestation <attestation-file>` — strict pre-parse + `soleur.identity_attestation.v1` read-only schema check.
  - `grade <manifest-file> [--expected-sha256 <hex>] [--phase <PHASE>] [--expected-kind <kind>] [--commit-sha <hex40>] [--workflow-sha256 <hex64>] [--eligibility-file <json>] [--graded-plan-sha256 <hex>] [--applied-plan-sha256 <hex>] [--now <iso-utc>]` — full pre-parse + schema + digest equality + per-command semantic allowlist + freshness + optional commit/workflow/eligibility pins + plan-byte equality check (`SHA256(graded) == SHA256(applied)`).
- **Strict pre-parse validator (runs on raw bytes before schema validation):**
  - Reject UTF-8 BOM (`b"\xef\xbb\xbf"`) and any invalid UTF-8 byte sequence (`decode("utf-8", errors="strict")`).
  - Raw JSON string-escape scanner rejecting lone UTF-16 surrogates (`\uD800`–`\uDBFF` not immediately paired with `\uDC00`–`\uDFFF`, or bare `\uDC00`–`\uDFFF`) AND raw surrogate codepoints.
  - Reject duplicate object keys at ANY nesting depth via `object_pairs_hook` (catches both literal duplicates and escape-equivalent duplicates like `"\u0061"` vs `"a"`).
  - Reject non-finite JSON constants (`NaN`, `Infinity`, `-Infinity`) via `parse_constant`.
  - Reject non-I-JSON numbers: any integer with `abs(n) > 9007199254740991` (`2^53 - 1`), any float whose value is non-finite, and in manifest/attestation schemas reject floats/booleans where safe integers or strings are required (physical IDs and digests must be strings; counters/epochs must be exact `int`, never `float` or `bool`).
- **RFC 8785 JCS canonicalizer:**
  - Recursively sorts object keys by **UTF-16 code units** (`key.encode("utf-16-be")`) — NOT Python code-point order, so astral characters (`U+10000..U+10FFFF`) sort before `U+E000..U+FFFF` per RFC 8785 §3.2.3.
  - Preserves array order; emits no whitespace or BOM; escapes `\"`, `\\`, `\b`, `\f`, `\n`, `\r`, `\t`, and U+0000..U+001F as lowercase `\u00xx`, emitting all other valid Unicode characters directly in UTF-8.
  - Formats IEEE-754 numbers identically to ECMAScript `Number::toString` (`-0.0` → `0`, shortest round-trip decimal, scientific notation for `< 1e-6` or `>= 1e21` with `e+`/`e-` and no leading zeros in exponent).
  - Verified against Node/Bun native `JSON.stringify` + UTF-16 code-unit sort over `tests/scripts/fixtures/command-manifest-vectors.json` (covering nested objects, BMP vs astral Unicode sort order, number boundary edges, array order, null vs absent, duplicate keys, lone surrogates, BOM, invalid UTF-8, non-I-JSON integers, and nonfinite constants).
- **`soleur.command_manifest.v1` closed schema:**
  - Top-level keys (exact closed set, no extras): `schema_version` (`"soleur.command_manifest.v1"`), `phase` (closed 21-member canonical enum `MGMT_SSH`..`LISTENER_HANDOFF`), `command_index` (safe int `>= 1`), `command` (closed object), `identity` (closed object), `evidence_bundle` (closed object), `parent_run_id` (`string | null`, required key), `prior_run_id` (`string | null`, required key), `prior_attestation_sha256` (`64-hex | null`, required key).
  - `command`: `kind` (closed sanctioned set `{"terraform_saved_plan_apply", "readback_verify"}`), `workflow` (repo-relative `.github/workflows/*.yml`), `ref` (`"refs/heads/main"`), `commit_sha` (40-hex), `inputs` (closed map, rejects any `argv`/`shell`/`cmd` keys or shell-injection tokens), `targets` (non-empty list of Terraform addresses for apply, empty list allowed for readback-only), `saved_plan_sha256` (`64-hex | null`, required key; `null` permitted for in-job fresh-plan dispatches, non-null 64-hex binds pre-baked saved-plan bytes in `grade`), `secret_refs` (list of secret NAMES matching `^[A-Z][A-Z0-9_]*$`, never secret values).
  - `identity`: `identity_phase` (`"existing" | "pre_create" | "post_create"`), `old_server_id` (`numeric-string | null`, required key), `new_server_id` (`numeric-string | null`, required key; MUST be `null` when `identity_phase == "pre_create"` and MUST be numeric string when `"post_create"`), `computed_server_ref` (`string | null`, required key), `config_sha` (40-hex), `workflow_sha256` (64-hex), `rendered_template_sha256` (`64-hex | null`, required key), `app_image_digest` (`^sha256:[0-9a-f]{64}$ | null`, required key), `hetzner_image_id` (`numeric-string | null`, required key), `provider_pins` (non-empty object of `string -> string`).
  - `evidence_bundle`: `bundle_id` (non-empty safe token), `bundle_sha256` (64-hex), `collected_at` (ISO-8601 UTC), `valid_until` (ISO-8601 UTC, strictly `> collected_at`).
- **`soleur.identity_attestation.v1` closed read-only schema:**
  - Exact closed set: `schema_version` (`"soleur.identity_attestation.v1"`), `read_only` (literal `true`), `authorizes_mutation` (literal `false`), `new_server_id` (numeric string), `new_hetzner_image_id` (numeric string), `old_hetzner_image_id` (numeric string), `config_merge_sha` (40-hex), `source_template_sha256` (64-hex), `rendered_template_sha256` (64-hex), `app_image_digest` (`^sha256:[0-9a-f]{64}$`), `terraform_version` (semver), `provider_pins` (non-empty object), `primary_render` (closed object with `volume_id`, `luks_profile`, `mapper_path`, `no_format: true`), `volume_id` (numeric string), `attachment_state` (`"attached"`), `retained_root_disk` (closed object: `id`, `state`, `size_gb`, `image`, `attachment`, `purpose`, `disposition`), `primary_ip` (closed object: `id`, `address`, `attachment`), `apply_epoch` (safe int `> 0`), `host_name` (string), `boot_id` (lowercase UUID), `parent_manifest_sha256` (64-hex), `run_id` (numeric string).
- **Per-command semantic allowlist grader:**
  - Even when `recomputed_sha256 == expected_sha256`, enforces:
    - Rejects direct guest/vendor argv (`ssh`, `docker exec`, `journalctl`, `hcloud`, `curl` mutation, any `kind` outside sanctioned set).
    - For `MGMT_SSH`: `workflow == ".github/workflows/web1-mgmt-failover.yml"`, `targets == ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]`, `inputs.route == "ssh"`, `inputs.target_service == "ssh://10.0.1.70:22"`.
    - For `MGMT_DEPLOY`: `workflow == ".github/workflows/web1-mgmt-failover.yml"`, `targets == ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]`, `inputs.route == "deploy"`, `inputs.target_service == "https://10.0.1.11:9443"`, `inputs.ca_pool == "/etc/soleur/webhook-tls-ca.pem"`, `inputs.no_tls_verify == false`. Explicitly rejects `10.0.1.20` (`git-data`) and `10.0.1.10` (`web-1`).
    - For `MGMT_FALLBACK`: `workflow == ".github/workflows/web1-mgmt-failover.yml"`, `targets == ["cloudflare_record.app"]`, `inputs.route == "fallback"`, `inputs.proxied == true`, `inputs.record_type == "A"`, `inputs.target_host == "web-2"`, non-empty valid IPv4 `inputs.target_ipv4`.
    - Plan-byte equality: when `--graded-plan-sha256` and `--applied-plan-sha256` are supplied, requires `command.kind == "terraform_saved_plan_apply"`, `graded == applied`, and (when `manifest.command.saved_plan_sha256` is non-null) `graded == manifest.command.saved_plan_sha256` (catches post-grade plan substitution).

### 3. Management Failover Gate & Readback Library (`tests/scripts/lib/web1-mgmt-failover-gate.sh`)

Sourced bash library following `tests/scripts/lib/plan-gate-preamble.sh` (using `if ! declare -F plan_gate_assert_readable` guard + calling `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric` on `local plan_json="$1"` in every plan-grading function) and sourcing `scripts/lib/tunnel-config-read.sh` and `scripts/tunnel-connector-census.sh`:

- **Constants (canonical, matched to HCL):**
  - `WMFG_BASTION_SSH_SERVICE="ssh://10.0.1.70:22"`
  - `WMFG_WEB2_PRIVATE_IP="10.0.1.11"` (reconciled from `variables.tf`; `10.0.1.20` is `git-data` and explicitly refused)
  - `WMFG_WEB2_DEPLOY_SERVICE="https://10.0.1.11:9443"`
  - `WMFG_DEPLOY_CA_POOL="/etc/soleur/webhook-tls-ca.pem"`
  - `WMFG_REGISTRY_SERVICE="tcp://10.0.1.30:5000"`
  - `WMFG_CF_ZONE_ID="951ce525552201ec6c696b24251abed7"`
- **Saved-plan graders (negative action filter `actions != ["no-op"] and actions != ["read"]`):**
  1. `web1_mgmt_failover_gate_ssh <plan_json> [live_cfg_json]`
     - Transition mode: exactly 1 change = `update` on `cloudflare_zero_trust_tunnel_cloudflared_config.web`; `ssh.*` rule in `.change.after` is `ssh://10.0.1.70:22` (exactly 1 `ssh.*` rule); zero `localhost`/`127.0.0.1` rules anywhere; `deploy.*` and `registry.*` preserved intact with no TLS downgrade (`ca_pool` intact, `no_tls_verify == false`).
     - Already-bastion coordination (`#14397`): 0 changes + `cloudflare_zero_trust_tunnel_cloudflared_config.web` present as `["no-op"]` with `ssh.* == ssh://10.0.1.70:22` (and intact `deploy.`/`registry.` pins) **AND** a provided live tunnel config readback (`live_cfg_json`) confirming `ssh.* == ssh://10.0.1.70:22` → prints `ALREADY_CONVERGED route=MGMT_SSH service=ssh://10.0.1.70:22` and returns `0`. If `live_cfg_json` is omitted, unreadable, or contradicts `ssh://10.0.1.70:22` on the 0-change no-op branch, fail closed (return `1`) per CTO ruling Item 4.
     - Refuses: any delete/replace/create/forget, any other resource address, wrong IP (`10.0.1.10`, `10.0.1.11`, `10.0.1.20`), duplicate `ssh.*` rule, or missing tunnel entry.
  2. `web1_mgmt_failover_gate_deploy <plan_json> [expected_web2_ip] [live_cfg_json]`
     - Default `expected_web2_ip="${2:-$WMFG_WEB2_PRIVATE_IP}"`; refuses unless `expected_web2_ip == "10.0.1.11"` (rejects `10.0.1.20` `git-data`, `10.0.1.10` `web-1`, `10.0.1.70` `bastion`).
     - Exactly 1 change = `update` on `cloudflare_zero_trust_tunnel_cloudflared_config.web` (or converged `["no-op"]` already at `https://10.0.1.11:9443` with pinned TLS options).
     - After-state `deploy.*` rule: exactly 1 `deploy.*` rule, `service == "https://10.0.1.11:9443"`, `origin_request[0].ca_pool == "/etc/soleur/webhook-tls-ca.pem"`, `origin_request[0].no_tls_verify === false` (JSON boolean `false`, never `"false"`, `true`, or absent), no `origin_server_name` / `http_host_header` / `bastion_mode` / `proxy_type`, first-match ordering (no wildcard/case/path/catch-all ahead of `deploy.*`), zero `localhost`/`127.0.0.1` rules, `registry.* == tcp://10.0.1.30:5000`.
  3. `web1_mgmt_failover_gate_fallback <plan_json> <eligibility_json> [expected_ipv4] [live_record_json]`
     - Calls `web1_mgmt_verify_web2_eligibility "$eligibility_json"` FIRST (fail-closed): requires every serve-gate chain field strictly JSON boolean `true` (`legal_audit_pass`, `lb_weight_gate_marker_pass`, `relay_bind_probe_pass`, `per_instance_soak_pass`, `git_data_luks_prereq_pass`, `deep_workspace_ready`, `workspace_read_correctness_pass`, `freshness_ok`), `root_disk_fallback === false`, `holder_health_verdict == "PASS"`, non-empty `lease_generation` and `mapper_device == "/dev/mapper/workspaces"`.
     - Grades `plan_json`: only change is `update` on `cloudflare_record.app` (or converged `["no-op"]` already at `web-2` IPv4); extracts `web-1` and `web-2` IPv4s from plan no-op `hcloud_server.web["web-1"]` and `hcloud_server.web["web-2"]` (refuses if missing or equal); asserts `cloudflare_record.app` after-state `name == "app"`, `type == "A"`, `proxied === true`, `content == web2_ipv4` (`!= web1_ipv4`), `zone_id == "951ce525552201ec6c696b24251abed7"` when present; refuses any delete/replace/create or LB/tunnel/server/volume change.
- **Route-specific partial-failure classifier:**
  - `web1_mgmt_failover_classify_routes <state_json>`
    - Validates closed JSON schema for routes `ssh`, `deploy`, `fallback` (`state` in `old|new|partial|unknown`, `readback` in `pass|fail|unknown`) plus `connector_census`, `bastion_ssh_verdict`, `deploy_tls_sha_verdict`, `registry_ro_verdict`, `fallback_eligibility_verdict`.
    - Returns `0` and prints `VERDICT=READY_FOR_Q classification=all_new_verified` ONLY when all 3 routes are `state=new` + `readback=pass` AND all 5 readback checks pass.
    - Otherwise returns `1` and prints `VERDICT=HOLD_Q classification=<clean_old|partial_split|readback_failed|unknown_state> moved=<csv> unmoved=<csv> failed=<csv> roll_forward=<criterion> rollback=<criterion> implicit_failback=FORBIDDEN`.
- **Authenticated surviving-target readback verifiers (all xtrace-refusing, fail-closed, no-TOFU):**
  - `web1_mgmt_verify_tunnel_readback <cfg_json> <expected_ssh_service> <expected_deploy_service> [expected_registry_service]` (reuses `scripts/lib/tunnel-config-read.sh`, checks all 3 routes, zero localhost/127.0.0.1, first-match `deploy.`, rule & config `originRequest` TLS posture).
  - `web1_mgmt_verify_connector_census <http_code> <connections_body> <lock_file> <required_holder_ids_csv>` (reuses `connector_census_strict_from_lock` from `scripts/tunnel-connector-census.sh`).
  - `web1_mgmt_verify_bastion_ssh_verdict <jump_dial_output_file>` (verifies `SOLEUR_JUMP_DIAL v=1` `holder=bastion`, `target=jump ... hostkey=ok`, `>= 1` target with `banner=ok hostkey=ok`, final `holder=bastion verdict=PASS`; refuses `SOLEUR_JUMP_REHEARSAL` or any `mismatch`/`refused`/`unreachable`/`kex_closed`).
  - `web1_mgmt_verify_web2_deploy_readback <http_code> <deploy_status_json> <expected_build_sha> <expected_host_id> <tls_probe_verdict>` (requires `http_code=200`, `tls_probe_verdict=tls13_verified`, `.host_id == expected_host_id`, `.build_sha == expected_build_sha` 40-hex exact match).
  - `web1_mgmt_verify_registry_readonly <http_code> <body_json> <endpoint_service>` (requires `endpoint_service == "tcp://10.0.1.30:5000"`, `http_code == "200"`, valid JSON object, strictly read-only).
  - `web1_mgmt_verify_apex_fallback_readback <cf_record_json> <expected_web2_ipv4> <old_web1_ipv4> <eligibility_json>` (verifies Cloudflare DNS record `app.soleur.ai` is proxied `A` pointing to `expected_web2_ipv4 != old_web1_ipv4` AND `web1_mgmt_verify_web2_eligibility` passes).

### 4. Sanctioned Manual-Only Workflow (`.github/workflows/web1-mgmt-failover.yml`)

- **Trigger:** `on: workflow_dispatch:` ONLY (zero `push`, `schedule`, `pull_request`, `pull_request_target`, `workflow_run`).
- **Concurrency:** Job-level (`preview`: per-run `web1-mgmt-failover-preview-${{ github.run_id }}`, `cancel-in-progress: false`; `actuate`: shared R2 serializer `terraform-apply-web-platform-host`, `cancel-in-progress: false`; no workflow-level concurrency so read-only previews never evict or queue on infra applies).
- **Top-level:** `permissions: { contents: read }`; `env:` carries ONLY the closed set (`TERRAFORM_VERSION: "1.10.5"`, `TF_VAR_terraform_version: "1.10.5"`, `INFRA_DIR: apps/web-platform/infra`); NO workflow-level `defaults:` (`#13854`).
- **Inputs:**
  - `phase` (choice: `MGMT_SSH`, `MGMT_DEPLOY`, `MGMT_FALLBACK`)
  - `mode` (choice: `preview`, `actuate`, default `preview`)
  - `manifest_json` (string, required — `soleur.command_manifest.v1` JSON document)
  - `confirm_manifest_sha256` (string, optional for `preview`, required exact 64-hex match for `actuate`)
  - `eligibility_json` (string, optional — required for `MGMT_FALLBACK` actuation)
  - `reason` (string, required)
- **Job 1 — `preview` (AP-024 read-only; zero write/apply/dispatch/host-key-write credentials):**
  - `runs-on: ubuntu-24.04`, `timeout-minutes: 15`, `permissions: { contents: read }`, NO `environment:`, NO `secrets.*` references whatsoever.
  - Emits fail-closed default outputs first (`verdict=HOLD`, `manifest_sha256=`, `valid_until=`, `preview_run_id=${{ github.run_id }}`), runs `python3 -I scripts/lib/command-manifest.py grade` (strict pre-parse, RFC 8785 JCS, schema, semantic allowlist, freshness), overwrites `verdict=PASS` + exact `manifest_sha256` + `valid_until` only on pass, writes summary.
- **Job 2 — `actuate` (AP-024 independently credentialed, shape-graded):**
  - `needs: [preview]`, `if: github.event_name == 'workflow_dispatch' && inputs.mode == 'actuate' && needs.preview.outputs.verdict == 'PASS'`.
  - `environment: web-platform-infra-apply` (Tier-B environment with `main`-only deployment-branch policy + required owner reviewer).
  - `runs-on: ubuntu-24.04`, `timeout-minutes: 30`, `permissions: { contents: read }`.
  - Steps (fail-closed, xtrace-refusing, zero secret echo, no artifact upload):
    1. **Require `refs/heads/main` and `github.run_attempt == '1'`** (red refusal on branch or re-run).
    2. **Checkout** (`actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`).
    3. **Independent preview-verdict & verbatim digest approval check:** verifies `needs.preview.outputs.preview_run_id == github.run_id`, `needs.preview.outputs.verdict == 'PASS'`, `inputs.confirm_manifest_sha256 == needs.preview.outputs.manifest_sha256` (exact 64-hex), independently re-runs `python3 -I scripts/lib/command-manifest.py grade` against `inputs.manifest_json` + `inputs.phase` + `inputs.confirm_manifest_sha256` + current UTC time.
    4. **Setup Terraform** (`hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85 # v4.0.0`, `terraform_version: ${{ env.TERRAFORM_VERSION }}`, `terraform_wrapper: false`).
    5. **Load infra credentials (tiered)** via `./.github/actions/infra-credentials` (`doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}`, `doppler-token-legacy: ${{ secrets.DOPPLER_TOKEN }}`, `doppler-token-tf: true`), followed by explicit `steps.creds.outputs.source == 'tier_b'` assertion and R2 backend credentials presence check (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` already exported from Tier-B `TF_STATE_AWS_*`).
    6. **Terraform init** (`working-directory: ${{ env.INFRA_DIR }}`, `terraform init -input=false -lockfile=readonly`).
    7. **Scoped Terraform plan + management failover gate + C2 key-rotation gate** (`working-directory: ${{ env.INFRA_DIR }}`, `umask 077`, unconditional step):
       - Plans ONLY the phase-allowed target (`-target=cloudflare_zero_trust_tunnel_cloudflared_config.web` for `MGMT_SSH`/`MGMT_DEPLOY`, `-target=cloudflare_record.app` for `MGMT_FALLBACK`) into `tfplan`, piped through `tf_redact_random_ids` (`doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform plan -no-color -input=false -out=tfplan ... 2>&1 | tf_redact_random_ids`).
       - Writes `tfplan.json` (mode 0600, never printed/uploaded), computes `GRADED_PLAN_SHA256`, writes it to `${RUNNER_TEMP}/mgmt-failover-graded.sha256`.
       - Calls `web1_mgmt_failover_gate_ssh` / `web1_mgmt_failover_gate_deploy` / `web1_mgmt_failover_gate_fallback`.
       - Calls `ci_key_rotation_gate tfplan || exit 1`.
    8. **Scoped Terraform apply (exact graded bytes, bound)** (`working-directory: ${{ env.INFRA_DIR }}`):
       - Recomputes `APPLIED_PLAN_SHA256` and verifies `SHA256(graded) == SHA256(applied)` AND `python3 -I scripts/lib/command-manifest.py grade ... --graded-plan-sha256 "$GRADED_PLAN_SHA256" --applied-plan-sha256 "$APPLIED_PLAN_SHA256"`.
       - Exact 2-line pre-apply pin required by `test-jump-holder-gate.sh` (F8 + C2) immediately before `terraform apply`:
         ```bash
         bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan tfplan || exit 1
         ci_key_rotation_bound tfplan || exit 1
         if ! doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
           terraform apply -no-color -input=false tfplan 2>&1 | tf_redact_random_ids; then
           echo "::error::web1-mgmt-failover apply failed for phase=${PHASE}; classify live state before any next manifest (no automatic retry or failback)."
           exit 1
         fi
         ```
    9. **Always cleanup (`if: always()`):** strictly read-only cleanup shredding/removing `tfplan`, `tfplan.json`, and `${RUNNER_TEMP}/mgmt-failover-*` temp files and emitting read-only status summary (zero remote writes/cleanup).

## Files to Edit

1. `scripts/tunnel-connector-census.sh` — append `classify_connector_census_strict` and `connector_census_strict_from_lock` fail-closed helpers; keep all existing functions byte-unchanged.
2. `scripts/tunnel-connector-census.test.sh` — append comprehensive tests for every strict/hold failure mode, sole-live-connector `< 2`, stale/missing holder IDs, unreadable `client_id`, non-canonical must-PASS fixtures, and backward-compatibility pin; raise `MIN_CASES` floor proportionally.
3. `scripts/test-all.sh` — add three single-line `run_suite` registrations under `if want_scripts; then` for `tests/scripts/test-command-manifest.sh`, `tests/scripts/test-web1-mgmt-failover-gate.sh`, and `tests/scripts/test-web1-mgmt-failover-workflow.sh`.
4. `scripts/lib/test-affected-paths.sh` — add `AFFECTED_*_PATHS` blocks for the three newly registered test suites (and include `.github/workflows/web1-mgmt-failover.yml` / `scripts/lib/command-manifest.py` / `tests/scripts/lib/web1-mgmt-failover-gate.sh` where appropriate) keeping the runner diff strictly registration-only.
5. `plugins/soleur/test/preflight-discoverability-test.test.ts` — bump `BASELINE_DECLARED_PROBES` from `126` to `127` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for this plan's genuine `credentials_required` Better Stack Logs probe (`SOLEUR_WEBHOOK_TLS_HEALTH`).
6. `plugins/soleur/test/terraform-target-parity.test.ts` — register `"web1-mgmt-failover.yml"` in `MAIN_ROOT_TF_WORKFLOWS` (CTO ruling Item 6).
7. `tests/scripts/test-infra-privileged-tier-census.sh` — register `web1-mgmt-failover.yml` `actuate` job in `DTF_OPTIN_EXPECTED` (and `G8I_ALLOWED_PRE_RUNS` if any pre-loader `run:` step exists; CTO ruling Item 6).
8. `scripts/r2-p4-fence.sh` and/or `plugins/soleur/test/r2-p4-fence.test.sh` — classify `.github/workflows/web1-mgmt-failover.yml` `terraform init` in the R2 P4 fence census (CTO ruling Item 6).

## Files to Create

1. `scripts/lib/command-manifest.py` — RFC 8785 (JCS) canonicalizer, strict pre-parse validator, `soleur.command_manifest.v1` schema validator, `soleur.identity_attestation.v1` read-only validator, `command_manifest_sha256` recomputer, and per-command semantic allowlist grader.
2. `tests/scripts/fixtures/command-manifest-vectors.json` — synthesized RFC 8785 cross-implementation test vectors (UTF-16 surrogate sort order, IEEE-754/ECMAScript number edges, string escapes, array order, null-vs-absent, duplicate keys, malformed inputs).
3. `tests/scripts/test-command-manifest.sh` — deterministic test battery exercising `scripts/lib/command-manifest.py` AND cross-implementation Node/Bun ECMAScript JCS parity, schema/nullable enforcement, semantic allowlist rejections (direct argv, valid-digest unauthorized command, `10.0.1.20` wrong-host rejection, plan-byte substitution), and anti-vacuity/self-test floors.
4. `tests/scripts/lib/web1-mgmt-failover-gate.sh` — saved-plan graders (`MGMT_SSH` incl. `#14397` already-bastion convergence, `MGMT_DEPLOY` pinned to `10.0.1.11:9443`, pre-Q `MGMT_FALLBACK`), per-route partial-failure classifier, and authenticated surviving-target readback verifiers, all built on `plan-gate-preamble.sh`, `tunnel-config-read.sh`, and `tunnel-connector-census.sh`.
5. `tests/scripts/test-web1-mgmt-failover-gate.sh` — deterministic TDD battery with instrument self-test, anti-vacuity floor, mutation matrix (including library-copy mutants verifying every guard arm is load-bearing), `#14397` already-bastion convergence, `10.0.1.20` wrong-host rejection, split/partial route classification, and all 6 readback verifiers.
6. `.github/workflows/web1-mgmt-failover.yml` — sanctioned manual-only (`workflow_dispatch`) management failover workflow with AP-024 read-only `preview` / Tier-B `actuate` separation and full repo invariant compliance.
7. `tests/scripts/test-web1-mgmt-failover-workflow.sh` — structural + executed-step workflow test suite verifying `workflow_dispatch`-only trigger, AP-024 credential separation (mutants injecting secrets/apply into `preview` or bypassing approval in `actuate` go RED), exact `ci_key_rotation_gate` / `connector-guard-plan` / `ci_key_rotation_bound` / `tf_redact_random_ids` wiring, attempt-1 & `refs/heads/main` refusals, and byte-ceiling compliance.

**Explicitly untouched (verified zero diff before merge):** `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/**`, `scripts/encryption-posture-ledger.json`.

## Open Code-Review Overlap

- **#13854 (Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows):** **Folded in.** `.github/workflows/web1-mgmt-failover.yml` carries exactly one graded `terraform apply` line inside `actuate` directly after `connector-guard-plan` + `ci_key_rotation_bound`, zero workflow-level `defaults:`, and only the closed workflow-level `env` keys (`TERRAFORM_VERSION`, `TF_VAR_terraform_version`, `INFRA_DIR`), pinned by `tests/scripts/test-web1-mgmt-failover-workflow.sh`.
- **#14397 / #14398 (open jump-holder flip & standby drain PRs touching `tunnel.tf`):** **Acknowledged & coordinated.** Zero files overlap; `web1_mgmt_failover_gate_ssh` cleanly classifies an already-bastion live/plan state as `ALREADY_CONVERGED` without duplicating `tunnel.tf` edits.
- **#14367 (pinned-CA `--capath` residual):** **Acknowledged.** Out of scope for this management-failover prerequisite; documented as an existing residual in `## Encryption Posture`, not claimed resolved.

## User-Brand Impact

- **If this lands broken, the user experiences:** A fail-open management failover gate or broken manifest canonicalizer could approve an out-of-scope or wrong-host (`10.0.1.20` `git-data` instead of `10.0.1.11` `web-2`) tunnel/DNS mutation during future web-1 replacement, severing `deploy.`/`ssh.` management routes or routing `app.soleur.ai` fallback traffic to an ineligible/unhealthy host and causing an unplanned single-user platform outage.
- **If this leaks, the user's workflow and credentials are exposed via:** Unredacted Terraform saved plans or unmasked Doppler/Cloudflare credentials in public GitHub Actions logs, or an AP-024 credential boundary collapse allowing a read-only preview job to access Tier-B `web-platform-infra-apply` secrets.
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & review gates:** `requires_cpo_signoff: true` is set in frontmatter; `soleur:engineering:review:user-impact-reviewer` MUST run during review phase. No public security, PQ, loopback, or universal-encryption claim is made or authorized by this prerequisite.

## GDPR / Compliance Gate (Advisory)

Triggered by `brand_survival_threshold: single-user incident` (plan Phase 2.7 trigger (b)). Advisory assessment (not legal advice; CLO sign-off required before any future production dispatch):

- **Regulated-data surfaces touched:** None. Zero database schemas, migrations, auth flows, API routes, legal documents (`docs/legal/**`), or canonical encryption ledger rows are modified.
- **Public-repository evidence minimization:** `.github/workflows/web1-mgmt-failover.yml` runs with `umask 077`, pipes all `terraform plan`/`apply` output through `tf_redact_random_ids`, uploads ZERO plan/JSON artifacts, shreds temporary plan files in `if: always()`, and `soleur.command_manifest.v1` enforces `secret_refs` as secret names only (never secret values).
- **Critical findings:** None introduced by this non-destructive prerequisite. Existing production-dispatch CLO holds from the master plan remain in force.

## Infrastructure (IaC)

### Terraform changes

- **None in this PR.** Zero files under `apps/web-platform/infra/**` are edited. This prerequisite creates only the saved-plan grading gates, RFC 8785 manifest validator, strict connector census helpers, and manual-only workflow that will later grade reviewed Terraform plans when separately approved `tunnel.tf`/`dns.tf` changes are dispatched.

### Apply path

- **No apply in this PR.** Future separately approved dispatches of `.github/workflows/web1-mgmt-failover.yml` apply reviewed, target-scoped, SHA-256-bound Terraform saved plans (`cloudflare_zero_trust_tunnel_cloudflared_config.web` or `cloudflare_record.app`) exclusively on `refs/heads/main`, `run_attempt == 1`, under Tier-B `environment: web-platform-infra-apply`.

### Host fan-out

- Not applicable: this PR introduces zero `terraform_data` SSH provisioners and zero HCL edits.

### Distinctness / drift safeguards

- Existing `dev != prd` separation and R2 state serialization (`concurrency.group: terraform-apply-web-platform-host`, `cancel-in-progress: false`) are preserved. All `doppler run` invocations in `actuate` carry `--preserve-env` (ADR-241 D6).

### Vendor-tier reality check

- Uses existing Soleur Cloudflare Tunnel (`66d4f93f7397f196544e9fe84c3557c2`), zone (`951ce525552201ec6c696b24251abed7`), and Tier-B `web-platform-infra-apply` GitHub environment. Zero new vendor resources, endpoints, or billing tiers are introduced.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_WEBHOOK_TLS_HEALTH rows in L3 Better Stack Logs for both web-1 and web-2 :9443 terminators, SOLEUR_ORIGIN_HOST_CHURN connector census verdicts in L6 GHA logs, and deterministic HOLD/PASS verdicts from web1-mgmt-failover.yml and strict census helpers"
  cadence: "Periodic emitter for SOLEUR_WEBHOOK_TLS_HEALTH (trailing 30m read); every 15 minutes for scheduled-inngest-health.yml L6 census; on-demand per workflow_dispatch for web1-mgmt-failover.yml"
  alert_target: "Existing webhook TLS monitors, scheduled-inngest-health.yml action-required issue route, and GitHub Actions ::error:: workflow failure annotations; no alert-SQL changes"
  configured_in: "apps/web-platform/infra/soleur-webhook-tls.sh, scripts/tunnel-connector-census.sh, .github/workflows/scheduled-inngest-health.yml, and .github/workflows/web1-mgmt-failover.yml"
error_reporting:
  destination: "L6 GitHub Actions workflow logs and ::error:: annotations; L3 Better Stack Logs for SOLEUR_WEBHOOK_TLS_HEALTH terminator health"
  fail_loud: "Every unreadable, stale, malformed, sole-connector, split-route, digest-mismatch, or plan-swap condition emits explicit HOLD/ABORT and exits non-zero"
failure_modes:
  - mode: "Tunnel connector census unreadable, below version floor, non-PQ, sole live connector (<2), or stale/missing holder ID"
    detection: "L6 workflow log stdout HOLD reason=<token> from classify_connector_census_strict + L6 scheduled-inngest-health.yml SOLEUR_ORIGIN_HOST_CHURN rows"
    alert_route: "Blocks Q and management failover dispatch via non-zero exit + ::error:: annotation"
  - mode: "Command manifest noncanonical, duplicate key, lone surrogate, unknown field, direct argv, or plan-byte substitution"
    detection: "L6 workflow log ::error:: from scripts/lib/command-manifest.py grade (both preview and independent actuate verification)"
    alert_route: "Terminates workflow before credential load or terraform apply; verdict=HOLD"
  - mode: "Management route plan touches out-of-scope resource, wrong host IP (e.g., 10.0.1.20 git-data), or weakened deploy TLS posture"
    detection: "L6 workflow log ::error:: from tests/scripts/lib/web1-mgmt-failover-gate.sh + ci_key_rotation_gate + connector-guard-plan; L3 Better Stack SOLEUR_WEBHOOK_TLS_HEALTH rows verify :9443 terminator health"
    alert_route: "Aborts before terraform apply; zero live mutation"
  - mode: "Partial/split management failover or failed authenticated surviving-target readback"
    detection: "L6 workflow log VERDICT=HOLD_Q classification=<partial_split|readback_failed|unknown_state> from web1_mgmt_failover_classify_routes"
    alert_route: "Holds Q with explicit per-route roll-forward/rollback criteria; forbids implicit failback"
logs:
  where: "L6 GitHub Actions run logs and job step summaries (redacted via tf_redact_random_ids, zero secret/plan dumps); L3 Better Stack Logs for SOLEUR_WEBHOOK_TLS_HEALTH"
  retention: "Existing GitHub Actions and Better Stack retention only; no new log sink or persistent evidence store"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — Better Stack Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 :9443 terminator health without SSH; a source grep proves only that the emitter exists"
```

## Task Design

```yaml
tasks:
  - task: "web1-mgmt-failover"
    trigger: "Manual workflow_dispatch only on .github/workflows/web1-mgmt-failover.yml with phase (MGMT_SSH|MGMT_DEPLOY|MGMT_FALLBACK) and mode (preview|actuate); zero push, schedule, pull_request, or pull_request_target triggers"
    services: "Reads committed repo gates/scripts, GitHub Actions run context, Doppler Tier-B secrets via infra-credentials (actuate only), Terraform R2 state, and Cloudflare Tunnel/DNS APIs (actuate only); preview job holds zero write/apply/dispatch/host-key-write credentials"
    next: "Nothing automatic; preview emits command_manifest_sha256 for separate verbatim approval, and actuate stops after one scoped route transition + readback with zero automatic advancement to Q or implicit failback"
    human_reentry: "Review preview summary's command_manifest_sha256 and valid_until, then approve web-platform-infra-apply environment gate with exact confirm_manifest_sha256; on partial/uncertain failure classify live routes and dispatch a new attempt-1 run with a fresh manifest"
    dedupe: "Recomputed RFC 8785 command_manifest_sha256 + confirm_manifest_sha256 verbatim match + github.run_attempt == '1' refusal + SHA256(graded plan) == SHA256(applied plan) binding + ci_key_rotation_bound + concurrency group terraform-apply-web-platform-host"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR or ADR amendment is required for this non-destructive prerequisite: it operationalizes existing accepted decisions — **ADR-114** (origin-relative tunnel ingress), **ADR-148** (distinct gated dispatch), **ADR-241** (Tier-B privileged environments + `--preserve-env`), **ADR-327** (dedicated bastion jump holder & `SOLEUR_JUMP_DIAL`), **ADR-343** (PQ connector census), **ADR-346** (TLS 1.3 `:9443` + `ca_pool`), and the master plan's CTO technical rulings (RFC 8785/JCS, AP-024 preview/actuate credential separation, pre-Q management failover).

### C4 views

**No C4 impact — verified by reading all three model files (`model.c4`, `views.c4`, `spec.c4`) and running `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS on 2026-12-23):**

- **External human actors checked:** `founder` (operator dispatching manual workflow and approving `web-platform-infra-apply`) and `publicReader` (reading public repo workflow logs — zero secrets/plans published). Both already modeled in `model.c4` and included in `context`/`containers` views in `views.c4`.
- **External systems / vendors checked:** `github` (GitHub Actions manual `workflow_dispatch`), `cloudflare` (Cloudflare Tunnel + DNS API), `doppler` (Tier-B `infra-credentials`), `betterstack` (existing `SOLEUR_ORIGIN_HOST_CHURN` logs). All four already modeled in `model.c4` / `views.c4`.
- **Containers / data stores checked:** `platform.infra.tunnel`, `platform.infra.bastion`, `platform.infra.hetzner`, `platform.infra.workspacesVolume`. All already modeled; zero new data stores, queues, or persistent evidence stores introduced.
- **Actor↔surface access relationships checked:** Zero change to customer/founder access boundaries; no `c4-count-parity.test.sh` derived cardinality changes (no new Resend emitter, no new Inngest cron monitor, no new plugin agent).

### Sequencing

Because this PR adds zero live HCL mutations, live topology stays unchanged until separately approved future vehicles run; C4 remains accurate both before and after merge.

## Encryption Posture

No new persistent store, connection, recipient, legal disclosure, or canonical encryption ledger row (`scripts/encryption-posture-ledger.json`) is introduced by this prerequisite. Existing workspace LUKS public disclosures remain unchanged. The entries below apply strictly to the verification gates authored in this prerequisite (`disclosed_as: "not-publicly-claimed"`).

```yaml
at_rest:
  - store: "ephemeral runner-local Terraform saved plan & JSON during web1-mgmt-failover.yml actuation (no new persistent store; existing hcloud_volume.workspaces_luks unchanged)"
    mechanism: "ephemeral-runner-tmpfs-umask077-shred"
    evidence: "web1-mgmt-failover.yml sets umask 077, keeps tfplan/tfplan.json local under working dir / RUNNER_TEMP with zero artifact upload, pipes terraform stdout/stderr through tf_redact_random_ids, and shreds/deletes plan files in if: always()"
    defends_against: "accidental leakage of saved-plan variables or state values into public GitHub Actions logs or uploaded workflow artifacts"
    does_not_defend: "compromised GitHub-hosted runner kernel/memory during active step execution, or an unredacted manual echo outside tf_redact_random_ids"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable for ephemeral runner scratch: verified statically by test-web1-mgmt-failover-workflow.sh and test-infra-privileged-tier-census.sh"
in_transit:
  - connection: "MGMT_DEPLOY tunnel origin hop (cloudflared connector -> web-2 stunnel4 https://10.0.1.11:9443 -> loopback webhook :9000; verification gate only, no HCL edit in this PR)"
    tls: "TLS 1.3 via existing stunnel4 terminator + cloudflared ca_pool=/etc/soleur/webhook-tls-ca.pem"
    cert_verification: "on"
    does_not_defend: "compromised connector or web-2 root, shared multi-IP-SAN webhook key custody, compiled-CA directory residual (#14367), or forged telemetry"
    disclosed_as: "not-publicly-claimed"
  - connection: "MGMT_SSH tunnel jump hop (CI runner -> ssh.soleur.ai -> bastion 10.0.1.70:22; readback verifier consumes pinned-key SOLEUR_JUMP_DIAL output)"
    tls: "SSH-2.0 with committed ED25519 host-key pin enforced by jump-dial.sh (no TOFU; verified by test-no-tofu-ssh.sh)"
    cert_verification: "on"
    does_not_defend: "compromised bastion host or leaked CI SSH private key in Tier-B Doppler/state"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Fail-closed strict tunnel connector census

**Property.** `classify_connector_census_strict` and `connector_census_strict_from_lock` return `PASS` (exit 0) if and only if the Cloudflare Tunnel `/connections` response is well-formed HTTP 200 `success:true`, live connector count equals the lock-expected count AND is `>= 2`, every live connection meets `CLOUDFLARED_VERSION_FLOOR`, every active connector advertises exact `"postquantum"`, every live `client_id` is a valid lowercase UUID, and (when required holder IDs are supplied) the live `client_id` set exactly matches the required holder UUID set; every other condition returns `HOLD` (exit 1).

**Assembly.** Every management-failover census check flows through `classify_connector_census_strict` / `connector_census_strict_from_lock` in `scripts/tunnel-connector-census.sh`, which delegates to the existing pinned primitives (`classify_connector_census`, `classify_conn_versions`, `classify_conn_pqc`, `census_live_client_ids`, `connector_holders_expected`) over the single `/connections` payload without creating a parallel collector. Existing scheduled-census callers continue calling the original functions unchanged.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Map `census_unavailable`, `version_unreadable`, `pq_unreadable`, `expected_invalid`, or `version_floor_invalid` to `PASS` / exit 0 | RED — unreadable/broken guard must always emit `HOLD` (rc 1) |
| Allow `live == 1` when `expected == 1` (remove `live < 2` sole-connector guard) | RED — `sole_live_connector` row fails |
| Add a second live connector whose `client_version` is `2026.9.0` or whose `.features` lacks `"postquantum"` after a compliant first connector | RED — per-conn version / per-connector PQ check catches second member |
| Inject an unreadable/non-UUID `client_id` or a stale/extra holder UUID beside a valid required UUID | RED — `client_id_unreadable` / `stale_or_missing_holder_id` fails |
| Guard dispatch vacuity: short-circuit `classify_connector_census_strict` to `return 0` or delete test assertions below `MIN_CASES` | RED — instrument self-test, exit-trap `MIN_CASES` floor, and negative control rows fail |
| Must-PASS non-canonical input: 3 healthy PQ-strict connectors matching `expected=3` and 3 distinct required UUIDs | PASS (rc 0) — proves guard is not hardcoded to 2-connector canonical fixture |

### Guard 2 — RFC 8785 (JCS) command manifest, read-only identity attestation, and semantic allowlist

**Property.** `scripts/lib/command-manifest.py` accepts a command manifest if and only if raw bytes pass strict pre-parse validation (no BOM, valid UTF-8, no lone surrogates, no duplicate keys at any depth, finite I-JSON safe numbers), the object conforms to the closed `soleur.command_manifest.v1` schema (including required nullable fields present as `null`), its recomputed RFC 8785 UTF-16-sorted SHA-256 equals the expected digest, the command satisfies the per-phase semantic allowlist (no direct guest/vendor argv, canonical IPs/targets), the evidence bundle is fresh, and `SHA256(graded plan) == SHA256(applied plan)`; `soleur.identity_attestation.v1` is strictly read-only (`authorizes_mutation: false`).

**Assembly.** Both `.github/workflows/web1-mgmt-failover.yml`'s `preview` job and its independently credentialed `actuate` job invoke `python3 -I scripts/lib/command-manifest.py` as the single canonicalizer, schema validator, and semantic grader chokepoint; `tests/scripts/test-command-manifest.sh` cross-checks RFC 8785 canonical byte output against an independent Node/Bun ECMAScript JCS implementation over `tests/scripts/fixtures/command-manifest-vectors.json`.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Duplicate key at root or nested depth (including `\u0061` vs `a`), lone UTF-16 surrogate, UTF-8 BOM, `NaN`/`Infinity`, or integer `> 2^53 - 1` | RED — pre-parse rejects before canonicalization |
| Sort object keys by Python UTF-32 code points instead of UTF-16 code units (`U+E000` vs `U+1F600` vector) | RED — cross-implementation Node/Bun JCS parity vector fails |
| Omit a required nullable field (e.g., omit `new_server_id` in `pre_create`) or supply unknown extra field or `authorizes_mutation: true` in attestation | RED — strict closed-schema and null-vs-absent checks fail |
| Supply a VALID recomputed `command_manifest_sha256` for an unauthorized command (`kind: "ssh_exec"`, direct guest/vendor argv, wrong workflow/ref, or `MGMT_DEPLOY` targeting `10.0.1.20` `git-data`) | RED — semantic allowlist rejects even with valid digest |
| Mutate saved-plan bytes after grading so `SHA256(graded) != SHA256(applied)` | RED — plan-byte substitution check fails |
| Harness / dispatch vacuity: neuter `test-command-manifest.sh` assertion counter or feed empty vector array | RED — ADR-193 self-test + vector-count floor fail |
| Must-PASS non-canonical input: valid `MGMT_FALLBACK` manifest with different key insertion order, Unicode description in non-key value, and fresh validity bound | PASS (rc 0) with identical `command_manifest_sha256` across key-order permutations |

### Guard 3 — Management failover saved-plan grader, partial-failure classifier, and readback verifiers

**Property.** Every `MGMT_SSH`, `MGMT_DEPLOY`, and pre-Q `MGMT_FALLBACK` saved plan passes `tests/scripts/lib/web1-mgmt-failover-gate.sh` if and only if the plan passes `plan-gate-preamble.sh`, contains only phase-authorized resource addresses/verbs/after-states (canonical `10.0.1.70:22`, `10.0.1.11:9443` with `ca_pool` + `no_tls_verify=false`, or proxied `cloudflare_record.app` → eligible `web-2` IPv4), and `web1_mgmt_failover_classify_routes` returns `READY_FOR_Q` only when all 3 routes are `new` + `pass` and all authenticated surviving-target readbacks succeed.

**Assembly.** All plan grading flows through `web1_mgmt_failover_gate_{ssh,deploy,fallback}` in `tests/scripts/lib/web1-mgmt-failover-gate.sh` (each opening with `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, `plan_gate_assert_numeric` on `local plan_json="$1"`), all tunnel readbacks flow through `scripts/lib/tunnel-config-read.sh`, all connector checks flow through `scripts/tunnel-connector-census.sh`, and all SSH verdicts consume `SOLEUR_JUMP_DIAL v=1` output from `jump-dial.sh` / `jump-dial-probe.sh`.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| `resource_changes: null`, empty `actions: []`, or scalar `.change` in saved plan | RED — `plan-gate-preamble.sh` aborts fail-closed |
| Compliant `cloudflare_zero_trust_tunnel_cloudflared_config.web` update PLUS a second unauthorized resource change (e.g., `hcloud_server.web["web-1"]` or `cloudflare_load_balancer.app[0]`) | RED — negative action filter catches second member |
| `MGMT_DEPLOY` points to `https://10.0.1.20:9443` (`git-data`), sets `no_tls_verify: true` or `"false"` (string), omits `ca_pool`, or puts wildcard rule ahead of `deploy.` | RED — wrong-host / TLS-downgrade / first-match check rejects |
| `MGMT_FALLBACK` with any single serve-gate/eligibility field `false` or absent (e.g., `workspace_read_correctness_pass: false` or `root_disk_fallback: true`) or `proxied: false` | RED — pre-Q eligibility gate / proxied A-record pin rejects |
| Partial split state (`ssh=new, deploy=old, fallback=old`) or `SOLEUR_JUMP_REHEARSAL` passed instead of `SOLEUR_JUMP_DIAL`, or `deploy-status` wrong `build_sha` / `host_id=web-1` | RED — `HOLD_Q` with explicit split classification and `implicit_failback=FORBIDDEN` |
| Library-copy mutant neutering each guard arm in scratch copy of `web1-mgmt-failover-gate.sh` (verified via `cmp -s`) + ADR-193 suite self-test & assertion floor | RED — proves every guard arm and the harness itself are load-bearing |
| Must-PASS non-canonical inputs: (a) `#14397` already-bastion converged no-op plan for `MGMT_SSH`; (b) valid `MGMT_FALLBACK` plan with alternative RFC 5737 test IPv4s | PASS (rc 0) — proves clean `#14397` coordination and non-hardcoded IP resolution |

### Guard 4 — AP-024 workflow credential separation and repo-wide CI invariant compliance

**Property.** `.github/workflows/web1-mgmt-failover.yml` fires exclusively on `workflow_dispatch`, grants zero write/apply/dispatch/host-key-write credentials to `preview`, gates `actuate` on `environment: web-platform-infra-apply` + `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + independent manifest recomputation + exact pre-apply `ci_key_rotation_gate` / `connector-guard-plan` / `ci_key_rotation_bound` / `tf_redact_random_ids` ordering, and satisfies every repo-wide workflow census.

**Assembly.** `.github/workflows/web1-mgmt-failover.yml` is verified by `tests/scripts/test-web1-mgmt-failover-workflow.sh` (PyYAML structural + mutant checks) AND by all live repo-wide sweeps (`test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `test-git-data-root-token-census.sh`, `terraform-target-parity.test.ts`, `workflow-file-size.test.ts`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `test-no-tofu-ssh.sh`, `scripts-shard-totality.test.sh`, `lint-orphan-test-suites.sh`).

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add `push:`, `schedule:`, or `pull_request_target:` trigger to `web1-mgmt-failover.yml` | RED — manual-only trigger pin fails |
| Add `environment:`, `secrets.*`, `terraform apply`, or `permissions: contents: write` to the `preview` job | RED — AP-024 read-only credential separation fails |
| Reorder `ci_key_rotation_bound tfplan \|\| exit 1` or `connector-guard-plan tfplan \|\| exit 1` AFTER `terraform apply`, or drop `tf_redact_random_ids` or `--preserve-env` | RED — reorder / window check fails (and repo-wide `test-jump-holder-gate.sh` / `test-infra-privileged-tier-census.sh` / `terraform-target-parity.test.ts` fail) |
| Remove `confirm_manifest_sha256 == preview.outputs.manifest_sha256` or `run_attempt == 1` or `refs/heads/main` check in `actuate` | RED — independent actuation authorization pin fails |
| Harness / dispatch vacuity: neuter mutant check (`cmp -s` unchanged copy) or drop suite assertions below floor | RED — ADR-193 self-test + floor fail |
| Must-PASS non-canonical input: add a benign read-only diagnostic echo step in `preview` | PASS (rc 0) — proves structural invariants, not brittle line-count equality |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Implement non-destructive prerequisite Vehicle (2) Management failover for the immutable web-1 replacement chain (Ref #14081 — NEVER Closes #14081, and NEVER touch apps/web-platform/infra/** or .github/workflows/apply-web-platform-infra.yml or tests/scripts/lib/destroy-guard-filter-web-platform.jq or tests/scripts/lib/apply-refusals.sh so merging NEVER triggers live apply-web-platform-infra.yml push applies and NEVER collides with open jump-holder PR #14397 or standby PR #14398)." | Overview, Files to Edit/Create exclusions, AC10 | mapped |
| 2 | "Reuse scripts/tunnel-connector-census.sh and scripts/tunnel-connector-census.test.sh (no new collector): add fail-closed strict/hold helper(s) mapping census_unavailable, version_unreadable, pq_unreadable, expected_invalid, version_floor_invalid, zero_connectors, under_expected, below_floor, pq_not_advertised, sole live connector (<2), stale/missing holder ID, or unreadable client_id to UNKNOWN/HOLD (non-zero exit, never healthy), preserving existing scheduled-census functions untouched for existing callers." | Technical Approach §1, Guard 1, AC1 | mapped |
| 3 | "Implement soleur.command_manifest.v1 RFC 8785 (JCS) canonicalizer, strict pre-parse validator (rejecting duplicate keys at any depth, invalid UTF-8/lone surrogates, non-I-JSON/nonfinite numbers, unknown fields, missing required nullable fields vs absent), SHA-256 command_manifest_sha256 recomputer, soleur.identity_attestation.v1 read-only schema validator, per-command semantic allowlist grader (digest equality is necessary not sufficient; rejects direct guest/vendor argv, valid-digest unauthorized commands, plan-byte substitution SHA256(graded)!=SHA256(applied)), and cross-implementation test vectors." | Technical Approach §2, Guard 2, AC2, AC3 | mapped |
| 4 | "Implement management failover saved-plan & readback gate library (tests/scripts/lib/web1-mgmt-failover-gate.sh + tests/scripts/test-web1-mgmt-failover-gate.sh, following plan-gate-preamble.sh) covering: MGMT_SSH (ssh. -> bastion 10.0.1.70:22; coordinates with open jump-holder PR #14397 so already-bastion live state is classified cleanly without duplicating tunnel.tf edits), MGMT_DEPLOY (deploy. -> rehearsed read-only-eligible web-2 https://10.0.1.20:9443 with ca_pool and no_tls_verify=false), pre-Q MGMT_FALLBACK (healthy retained proxied apex A record cloudflare_record.app -> freshly proven healthy read-only web-2 IPv4 gated on complete existing serve-gate chain + fresh workspace-read correctness + holder health), route-specific partial-failure classification (old/new state per route ssh./deploy./fallback with safe roll-forward/rollback criteria; any partial/split or failed readback holds Q, never implicit failback), authenticated surviving-target readback verifiers (live tunnel readback, fail-closed connector census, authenticated pinned bastion SSH verdict without TOFU, authenticated web-2 deploy TLS + served-SHA check, read-only registry check, and pre-Q apex/web-2 eligibility readback)." | Technical Approach §3 (with `web-2` IP reconciled to canonical `10.0.1.11` from `variables.tf`; `10.0.1.20` is `git-data`), Guard 3, AC4, AC5, AC6 | mapped |
| 5 | "Add sanctioned manual-only workflow .github/workflows/web1-mgmt-failover.yml (workflow_dispatch ONLY, no push/schedule, read-only preview job with no write/apply/dispatch/host-key-write credentials separated from independently credentialed gate/actuation per AP-024; compliant with all repo-wide workflow invariants: workflow-file-size, check-workflow-duplicate-keys, test-infra-privileged-tier-census, test-git-data-root-token-census, terraform-target-parity, test-jump-holder-gate, lint-shell-trace-credential-refusal, lint-trap-tempfile-ownership, test-no-tofu-ssh, lint-actions-event-policy, scripts/test-all.sh registration & shard totality). No production dispatch, no live Terraform apply, no legal/ledger/alert-SQL edits, no public security claims." | Technical Approach §4, Guard 4, AC7, AC8, AC9, AC10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/tunnel-connector-census.sh` + `.test.sh` strict/hold helpers | Ask 2 ("Reuse scripts/tunnel-connector-census.sh and scripts/tunnel-connector-census.test.sh (no new collector): add fail-closed strict/hold helper(s)...") | asked |
| `scripts/lib/command-manifest.py`, `tests/scripts/fixtures/command-manifest-vectors.json`, `tests/scripts/test-command-manifest.sh` | Ask 3 ("Implement soleur.command_manifest.v1 RFC 8785 (JCS) canonicalizer, strict pre-parse validator... and cross-implementation test vectors.") | asked |
| `tests/scripts/lib/web1-mgmt-failover-gate.sh` + `tests/scripts/test-web1-mgmt-failover-gate.sh` | Ask 4 ("Implement management failover saved-plan & readback gate library (tests/scripts/lib/web1-mgmt-failover-gate.sh + tests/scripts/test-web1-mgmt-failover-gate.sh, following plan-gate-preamble.sh)...") | asked |
| Reconcile `MGMT_DEPLOY` IP to `10.0.1.11` (`web-2`) and reject `10.0.1.20` (`git-data`) | — | inferred — justification: `apps/web-platform/infra/variables.tf` pins `web-2` to `10.0.1.11` while `git-data.tf` pins `git-data` to `10.0.1.20`; targeting `10.0.1.20:9443` would fail against live infrastructure and route deploy webhooks to the wrong host |
| `.github/workflows/web1-mgmt-failover.yml` | Ask 5 ("Add sanctioned manual-only workflow .github/workflows/web1-mgmt-failover.yml...") | asked |
| `tests/scripts/test-web1-mgmt-failover-workflow.sh` | — | inferred — justification: AP-024 credential separation and `#13854` graded-apply invariants require a dedicated structural + mutation test suite rather than relying on prose |
| `scripts/test-all.sh` + `scripts/lib/test-affected-paths.sh` registrations | Ask 5 ("scripts/test-all.sh registration & shard totality") | asked |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `126 → 127`) | — | inferred — justification: G1 pins the exact count of plans under `knowledge-base/project/plans/` carrying `credentials_required:`; failing to bump breaks CI `test-bun` |

### Split Assessment

- Subsystems touched: 4 — `scripts`, `tests`, `.github`, `plugins/soleur`
- Planned files: 12 (5 edited, 7 created) | Estimated changed lines: ~1,950 (mostly deterministic test batteries and RFC 8785 vectors)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **single PR** — already split out of the 6-vehicle master replacement plan as standalone Vehicle (4) Management Failover; the 4th subsystem (`plugins/soleur`) is a 1-line `BASELINE_DECLARED_PROBES` metadata bump required by CI G1, and splitting manifest/gate/workflow would ship an unwired half-gate with no workflow consumer.

## Acceptance Criteria

- [ ] **AC1 — Fail-closed strict connector census (`deterministic`):** `scripts/tunnel-connector-census.sh` adds `classify_connector_census_strict` and `connector_census_strict_from_lock` mapping `census_unavailable`, `version_unreadable`, `pq_unreadable`, `expected_invalid`, `version_floor_invalid`, `zero_connectors`, `under_expected`, `multi_connector`, `below_floor`, `pq_not_advertised`, `sole_live_connector` (`live < 2`), `client_id_unreadable`, and `stale_or_missing_holder_id` to `HOLD` (exit 1, never healthy), while existing scheduled-census functions stay byte-unchanged; `bash scripts/tunnel-connector-census.test.sh` passes with raised `MIN_CASES`.
- [ ] **AC2 — RFC 8785 (JCS) canonicalizer & strict pre-parse (`deterministic`):** `scripts/lib/command-manifest.py` rejects duplicate keys at any depth (including Unicode escape collisions), UTF-8 BOM, invalid UTF-8, lone UTF-16 surrogates, `NaN`/`Infinity`, non-I-JSON integers (`> 2^53 - 1`), unknown fields, and absent required nullable fields; UTF-16 code-unit sorting and ECMAScript number serialization match an independent Node/Bun JCS oracle across all vectors in `tests/scripts/fixtures/command-manifest-vectors.json`.
- [ ] **AC3 — Read-only `soleur.identity_attestation.v1` & semantic allowlist (`deterministic`):** `scripts/lib/command-manifest.py` validates read-only `soleur.identity_attestation.v1` (`read_only: true`, `authorizes_mutation: false`), enforces `new_server_id: null` in `pre_create` manifests, and rejects direct guest/vendor argv, valid-digest unauthorized commands, wrong-host `10.0.1.20` (`git-data`), stale evidence bundles, and plan-byte substitution (`SHA256(graded) != SHA256(applied)`); `bash tests/scripts/test-command-manifest.sh` passes.
- [ ] **AC4 — Management failover saved-plan gates (`deterministic`):** `tests/scripts/lib/web1-mgmt-failover-gate.sh` calls `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric` on `local plan_json="$1"` and grades: (a) `MGMT_SSH` → `ssh://10.0.1.70:22` (plus clean `ALREADY_CONVERGED` classification for `#14397` already-bastion state), (b) `MGMT_DEPLOY` → `https://10.0.1.11:9443` with `ca_pool="/etc/soleur/webhook-tls-ca.pem"` and boolean `no_tls_verify=false` (rejecting `10.0.1.20`), and (c) pre-Q `MGMT_FALLBACK` proxied `cloudflare_record.app` → plan-resolved `web-2` IPv4 gated on complete serve-gate + workspace-read + holder-health eligibility.
- [ ] **AC5 — Partial-failure classification (`deterministic`):** `web1_mgmt_failover_classify_routes` classifies `ssh`, `deploy`, and `fallback` old/new states and readbacks; returns `READY_FOR_Q` (exit 0) ONLY when all 3 routes are `new`+`pass` and all surviving-target readbacks pass, and `HOLD_Q` (exit 1) with explicit roll-forward/rollback criteria and `implicit_failback=FORBIDDEN` on any partial/split, unknown, or failed readback state.
- [ ] **AC6 — Authenticated surviving-target readback verifiers (`deterministic`):** `web1_mgmt_verify_{tunnel_readback,connector_census,bastion_ssh_verdict,web2_deploy_readback,registry_readonly,apex_fallback_readback}` pass all positive and negative fixtures (including `SOLEUR_JUMP_DIAL` vs rejected `SOLEUR_JUMP_REHEARSAL`, wrong `build_sha` / `host_id=web-1`, TLS downgrade, and zero-TOFU compliance); `bash tests/scripts/test-web1-mgmt-failover-gate.sh` passes including library-copy mutation controls.
- [ ] **AC7 — Sanctioned manual-only workflow & AP-024 separation (`deterministic`):** `.github/workflows/web1-mgmt-failover.yml` triggers ONLY on `workflow_dispatch`, keeps `preview` free of all write/apply/dispatch/host-key-write credentials, gates `actuate` on `environment: web-platform-infra-apply` + `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + independent manifest recomputation + `SHA256(graded) == SHA256(applied)` + `ci_key_rotation_gate` + `connector-guard-plan` + `ci_key_rotation_bound` + `tf_redact_random_ids` + `--preserve-env`; `bash tests/scripts/test-web1-mgmt-failover-workflow.sh` passes.
- [ ] **AC8 — Repo-wide CI & workflow invariants (`deterministic`):** Every invariant passes green on HEAD:
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - `python3 -I .github/scripts/check-workflow-duplicate-keys.py`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash tests/scripts/test-git-data-root-token-census.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash tests/scripts/test-jump-holder-gate.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash scripts/lint-trap-tempfile-ownership.test.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `python3 -I scripts/lint-actions-event-policy.py`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` (with `BASELINE_DECLARED_PROBES` bumped `126 → 127`)
- [ ] **AC9 — `scripts/test-all.sh` registration cleanliness (`deterministic`):** All 3 new `tests/scripts/test-*.sh` suites are registered in `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh`, pass `scripts/lint-orphan-test-suites.sh` and `scripts-shard-totality.test.sh`, and preserve `registration-only` affected selection.
- [ ] **AC10 — Strict non-destructive boundary (`deterministic`):** `git diff origin/main...HEAD --name-only` contains ZERO files under `apps/web-platform/infra/`, ZERO edits to `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/`, or `scripts/encryption-posture-ledger.json`; PR body cites `Ref #14081` (NEVER `Closes #14081`).

## Test Scenarios (TDD Plan)

Implement strictly test-first (RED → GREEN → REFACTOR) per `cq-write-failing-tests-before`:

1. **Phase 1 — Strict Connector Census (`scripts/tunnel-connector-census.test.sh` → `scripts/tunnel-connector-census.sh`):**
   - RED: add tests for every strict failure reason (`census_unavailable`, `version_unreadable`, `pq_unreadable`, `expected_invalid`, `version_floor_invalid`, `zero_connectors`, `under_expected`, `multi_connector`, `below_floor`, `pq_not_advertised`, `sole_live_connector` (`live=1, expected=1`), `client_id_unreadable`, `stale_or_missing_holder_id`, `holder_ids_invalid`), lock-unreadable refusal, 2-connector canonical PASS, 3-connector non-canonical PASS, and backward-compatibility pin.
   - GREEN: append `classify_connector_census_strict` and `connector_census_strict_from_lock` to `scripts/tunnel-connector-census.sh`; bump `MIN_CASES`.
2. **Phase 2 — RFC 8785 Manifest & Attestation (`tests/scripts/test-command-manifest.sh` + vectors → `scripts/lib/command-manifest.py`):**
   - RED: create `tests/scripts/fixtures/command-manifest-vectors.json` and `tests/scripts/test-command-manifest.sh` (Python vs Node/Bun JCS parity, UTF-16 `U+E000` vs `U+1F600`, `-0`/scientific number edges, duplicate keys, BOM, invalid UTF-8, lone surrogates, `> 2^53 - 1`, unknown fields, absent vs `null` `new_server_id`, read-only attestation `authorizes_mutation: false`, valid-digest unauthorized command, direct guest/vendor argv, `10.0.1.20` wrong-host rejection, stale bundle, plan-byte substitution).
   - GREEN: implement `scripts/lib/command-manifest.py`.
3. **Phase 3 — Management Failover Gate & Readbacks (`tests/scripts/test-web1-mgmt-failover-gate.sh` → `tests/scripts/lib/web1-mgmt-failover-gate.sh`):**
   - RED: write `tests/scripts/test-web1-mgmt-failover-gate.sh` covering `plan-gate-preamble.sh` malformed inputs, `MGMT_SSH` update + `#14397` already-bastion convergence + out-of-scope reject, `MGMT_DEPLOY` `10.0.1.11:9443` + `ca_pool` + boolean `no_tls_verify=false` + `10.0.1.20` wrong-host reject + first-match reject, `MGMT_FALLBACK` eligibility matrix + proxied A-record pin, `web1_mgmt_failover_classify_routes` split/partial/readback-failed/unknown/all-green states, all 6 authenticated readback verifiers, and `cmp -s`-verified library-copy mutants.
   - GREEN: implement `tests/scripts/lib/web1-mgmt-failover-gate.sh`.
4. **Phase 4 — Manual-Only Workflow & Registrations (`tests/scripts/test-web1-mgmt-failover-workflow.sh` → `.github/workflows/web1-mgmt-failover.yml` + registrations):**
   - RED: write `tests/scripts/test-web1-mgmt-failover-workflow.sh` verifying `workflow_dispatch`-only trigger, AP-024 read-only `preview` credential isolation, `actuate` Tier-B environment + `main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + pre-apply gate/bound/redactor ordering + `cmp -s`-verified workflow mutants.
   - GREEN: create `.github/workflows/web1-mgmt-failover.yml`, register the 3 new suites in `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh`, and bump `BASELINE_DECLARED_PROBES` `126 → 127` in `plugins/soleur/test/preflight-discoverability-test.test.ts`.
   - VERIFY: run all 14 AC8 invariant suites + verify AC10 zero-touch exclusions.

## Domain Review

**Domains relevant:** engineering, operations, legal, product. (No UI surface — Product/UX Gate tier is `NONE`.)

### Engineering

**Status:** reviewed (technical rulings recorded in `decision-challenges.md` — `web-2` IP reconciliation `10.0.1.11` vs `10.0.1.20`, zero-dep Python stdlib + Node/Bun JCS parity, standalone `web1-mgmt-failover.yml` preserving `apply-web-platform-infra.yml` byte ceiling, `#14397` no-op convergence).
**Assessment:** Every gate follows repo-canonical fail-closed patterns (`plan-gate-preamble.sh`, `tunnel-config-read.sh`, `jump-holder-gate.sh`, `tf-redact-random-ids.sh`, AP-024).

### Operations

**Status:** reviewed (non-destructive prerequisite scope).
**Assessment:** Reuses `scripts/tunnel-connector-census.sh` without modifying live scheduled-census alerting; zero live dispatch or HCL apply occurs in this PR; `#14397`/`#14398` collision risk is zero.

### Legal

**Status:** reviewed (advisory GDPR gate complete; zero legal/ledger edits).
**Assessment:** No new regulated data store, no legal-doc or ledger change, and public-repo plan/secret redaction controls enforced. Full CLO pre-dispatch re-review remains mandatory before any future production dispatch per the master plan.

### Product

**Status:** `brand_survival_threshold: single-user incident` confirmed (`requires_cpo_signoff: true`); `soleur:engineering:review:user-impact-reviewer` required at review time. No UI surface (`Product/UX Gate: NONE`).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- `10.0.1.20` is `git-data` (`git-data.tf`), NOT `web-2` (`10.0.1.11` in `variables.tf`); never copy `10.0.1.20` into `MGMT_DEPLOY` fixtures or allowlists except as an explicit RED wrong-host test case.
- `tests/scripts/test-jump-holder-gate.sh` pins the exact two lines directly above `terraform apply` (`connector-guard-plan tfplan || exit 1` then `ci_key_rotation_bound tfplan || exit 1`); inserting even a comment-free echo between `ci_key_rotation_bound` and `terraform apply` will fail CI.
- `scripts/tunnel-connector-census.test.sh` enforces `MIN_CASES` in an `EXIT` trap; bump `MIN_CASES` when adding strict-helper tests so the floor stays tight.
- Any `mktemp` inside a sourced bash library (`tests/scripts/lib/web1-mgmt-failover-gate.sh`) must either be avoided or carry `# lint-trap-ownership: ok — <reason>` with cleanup on every return path (never install `trap EXIT` in a sourced library).
