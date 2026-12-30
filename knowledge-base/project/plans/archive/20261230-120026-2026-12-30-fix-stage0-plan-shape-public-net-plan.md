---
title: "fix: allow computed hcloud public_net ipv4/ipv6 in stage0-cpx32 plan-shape guard"
type: fix
date: 2026-12-30
slug: fix-stage0-plan-shape-public-net
branch: feat-one-shot-stage0-plan-shape-public-net
issue: 14941
lane: cross-domain
brand_survival_threshold: none
---

# fix: allow computed hcloud `public_net` `ipv4`/`ipv6` in `stage0-cpx32` plan-shape guard

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

On live `workflow_dispatch` run `52724457907` of `.github/workflows/stage0-cpx32-conformance.yml` (`mode=run`), `terraform plan` cleanly produced `4 to add, 0 to change, 0 to destroy` (4 managed resources + 1 data source), and `scripts/stage0-cpx32-conformance-plan-shape.sh` safe-aborted before `terraform apply` ($0.00 spend; automatic teardown verified `ZERO_ORPHANS_OK endpoints_checked=6 surviving_resources=0`) with:

```text
::error::stage0-cpx32-conformance-plan-shape: apply: server must declare exactly one known public_net block
```

Root cause: the locked `hetznercloud/hcloud` provider emits `public_net { ipv4 = (known after apply), ipv4_enabled = true, ipv6 = (known after apply), ipv6_enabled = false }` for `infra/stage0-cpx32-conformance/conformance.tf`, so `terraform show -json` serializes `after_unknown.public_net` as `[{"ipv4": true, "ipv6": true}]`. `scripts/stage0-cpx32-conformance-plan-shape.sh` called `is_nonempty_unknown(after_unknown.get("public_net"))`, rejecting the provider-computed `ipv4`/`ipv6` booleans, while `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` only exercised synthetic `"public_net": [{}]`.

This fix widens `after_unknown.public_net` strictly to allow provider-computed scalar boolean `ipv4`/`ipv6` flags inside a 1-element list of dict, tightens `after.public_net[0]` to assert `ipv4_enabled is True`, and closes the computed `hcloud_primary_ip` smuggling vector by requiring `configuration.root_module.resources` on `mode=create` to declare a unique `hcloud_server.conformance` entry with a single static `public_net` expression block permitting only `{"ipv4_enabled", "ipv6_enabled"}`. Related tracking issues `#9844`, `#9859`, and `#14941` remain OPEN (use `Ref`, never `Closes`).

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues (all verified OPEN via `gh issue view`):**
  - `#9844` (`OPEN`): `spike(S2): runsc host-level supervisor, cgroup scopes, workspace bind performance`
  - `#9859` (`OPEN`): `spike(S0): three-way comparison - bespoke supervisor vs k3s+agent-sandbox+gVisor vs k3s+agent-sandbox+Kata`
  - `#14941` (`OPEN`): `Approve up to $5.00 spend for throwaway Hetzner EU test server (Spike S2 Phase B, PR #14923)`
- **Collision pre-check:** `collision-precheck.sh` returned `SOLEUR_COLLISION exit=0 prs=none foreign=none` for `#9844`, `#9859`, and `#14941`.
- **Live failure verification:** `gh run view 52724457907 --log-failed` confirmed the full `terraform plan` output for all 4 managed resources (`hcloud_firewall.conformance`, `hcloud_server.conformance`, `hcloud_ssh_key.conformance`, `tls_private_key.conformance`). Because `scripts/stage0-cpx32-conformance-plan-shape.sh` collects every error in `errors[]` before exiting, the single error line proves every other guard check passed on the real live plan.
- **Target files & baseline:** `scripts/stage0-cpx32-conformance-plan-shape.sh` (introduced in `f706d23f94`, PR `#14954`) and `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (baseline `32/32 PASS`). `--check-root` passes in <0.2s (`PASS reason=stage0_cpx32_root_verified managed=4 data=1 cap_usd=5.00 max_hours=4`).
- **ADR & constraint check:** Frozen Stage-3 legal files, locked feature flags, and ADR-355 are untouched; no ADR reversal or new architectural boundary is introduced.

### Property List (Phase 0.6b)

1. **P1 (Real provider create passes):** A real `hetznercloud/hcloud` `terraform show -json` create plan for `infra/stage0-cpx32-conformance` — where `after_unknown.public_net` is `[{"ipv4": true, "ipv6": true}]` and `after.public_net` is `[{"ipv4_enabled": true, "ipv6_enabled": false}]` (with `ipv4`/`ipv6` omitted or `null`) — passes `scripts/stage0-cpx32-conformance-plan-shape.sh <plan.json> create`.
2. **P2 (Strict `after_unknown.public_net` boolean allowlist):** `after_unknown.public_net` accepts only `None` (absent) or a 1-element `list` containing a `dict` where every `(k, v)` satisfies: `v is True` implies `k in ("ipv4", "ipv6")`, `v is False` implies `k in ("ipv4_enabled", "ipv6_enabled", "ipv4", "ipv6")`, and any other value (non-boolean `1`/`0`/`None`/string/dict/list) or unexpected key fails closed.
3. **P3 (Strict `after.public_net[0]` values):** `after.public_net` must be a 1-element `list` of `dict` with `ipv4_enabled is True`, `ipv6_enabled is False`, `ipv4 is None`, and `ipv6 is None`.
4. **P4 (Fail-closed `configuration` anti-smuggling on `mode=create`):** On `mode=create`, `configuration.root_module.resources` must be a `list` containing a unique `hcloud_server.conformance` entry with a `dict` `expressions` whose `public_net` entry is a 1-element `list` of `dict` whose keys are a subset of `{"ipv4_enabled", "ipv6_enabled"}` (rejecting `ipv4`, `ipv6`, or any unexpected key) and whose values are all `dict`s. Whenever `configuration` is present (including on `mode=destroy`), container types (`dict`/`list`), duplicate config addresses, `module_calls`, `CLOSED_CONFIG`, and `provisioners` are validated fail-closed; omitting `configuration` remains allowed on `mode=destroy`.
5. **P5 (TDD + mutation-complete offline suite):** `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` verifies real-provider and alternate permitted `public_net` shapes (including `destroy` with and without `configuration`) plus every negative mutant in the Guard Contract mutation matrix, with `MIN_CASES` raised before the `passes + fails != cases` accounting check.

### Cut List (Phase 0.6b)

- No changes to `infra/stage0-cpx32-conformance/*.tf`, `.github/workflows/stage0-cpx32-conformance.yml`, locked feature flags, legal docs, or ADR-355: the root HCL and workflow already express the exact intended topology and call the existing guard chokepoint.
- No new standalone script or committed JSON fixture file: `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` already synthesizes all plan fixtures in a `mktemp -d` scratch directory inside Python and runs under `scripts/test-all.sh` (`tests/scripts/stage0-cpx32-conformance-plan-shape`).

### Relevant Learnings, CTO Rulings & Plan-Review Consolidation

- `knowledge-base/project/learnings/2026-09-14-the-birth-gate-refused-the-real-birth-because-its-fixtures-never-showed-it-a-real-plan.md`: `after_unknown` mirrors Terraform nesting sparsely (`[{"ipv4": true, "ipv6": true}]`), and `configuration.root_module.resources[].expressions` is the decidable plan-time check when an attribute is unknown at plan time.
- `knowledge-base/project/learnings/2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`: hand-written synthetic `after_unknown` hides real provider serialization; fixtures must cover real provider shapes (including omitted keys in `after`).
- `knowledge-base/project/learnings/2026-12-29-disposable-terraform-root-guardrails-and-live-runner-scope-flags.md`: keep `MIN_CASES` check before `passes + fails != cases` for `guard-vacuity-floor.test.sh`, keep bare `mktemp -d` for `fixture-scan.py`, and avoid `$5` expansion in double-quoted bash labels.
- **CTO Rulings (recorded in `knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/decision-challenges.md`):**
  - **T1:** Ruled by CTO agent, 2026-12-30: Option A strict `after_unknown.public_net` allowlist plus `after.public_net[0]` checks (`ipv4_enabled is True`, `ipv6_enabled is False`, `ipv4 is None`, `ipv6 is None`).
  - **T2:** Ruled by CTO agent, 2026-12-30: Option A fail-closed `configuration.root_module.resources` requirement on `mode=create` with closed key allowlist `{"ipv4_enabled", "ipv6_enabled"}` on `expressions.public_net[0]`, keeping `configuration` optional on `mode=destroy`.
- **Plan-Review Panel (code-simplicity-reviewer + architecture-strategist, `rails=no, typescript=no`):**
  - Applied mechanical finding 1 (unanimous): direct boolean validation in `is_allowed_public_net_unknown(val)` instead of filtering through `is_nonempty_unknown(v)` (closes non-boolean/nested-false bypasses like `{"ipv4": 1}`, `{"ipv4": "true"}`, `{"extra_attr": False}`).
  - Applied mechanical finding 2 (unanimous): validate `isinstance(cfg, dict)`, `isinstance(root_mod, dict)`, `isinstance(resources, list)`, reject duplicate config resource addresses via `seen_cfg_addrs`, require `isinstance(res.get("expressions"), dict)` on `hcloud_server.conformance`, and validate `expressions.public_net[0]` values are `dict`s.
  - Applied mechanical finding 3: reconciled all mutants across `Files to Edit #2`, `Guard Contract`, `AC-2`/`AC-3`/`AC-4`, and `TS-3`–`TS-6` (including `destroy` with real `configuration`, non-boolean `1`/`0`, duplicate/missing config server, and missing `expressions.public_net`), made `AC-6` exact, and tightened `Observability.discoverability_test.expected_output` to single whitespace-free literal token `"reason=stage0_cpx32_root_verified"` (keeping `--check-root` so `deepen-plan` Phase 4.7's suite-shaped command gate passes).

### Open Code-Review Overlap

None — queried open `code-review` issues against `scripts/stage0-cpx32-conformance-plan-shape.sh` and `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`; zero matches.

## Files to Edit

1. `scripts/stage0-cpx32-conformance-plan-shape.sh`
   - Add `is_allowed_public_net_unknown(val)` helper validating:
     - `val is None` returns `True`;
     - otherwise `isinstance(val, list) and len(val) == 1 and isinstance(val[0], dict)`;
     - for every `(k, v)` in `val[0].items()`: if `v is True`, require `k in ("ipv4", "ipv6")`; elif `v is False`, require `k in ("ipv4_enabled", "ipv6_enabled", "ipv4", "ipv6")`; else return `False`.
   - Harden the `configuration.root_module.resources` inspection block:
     - If `cfg is None`: append error when `mode == "create"`; allow when `mode == "destroy"`.
     - If `cfg is not None`: require `isinstance(cfg, dict)`, `isinstance(root_mod, dict)`, and `isinstance(resources, list)` (appending a deterministic error instead of silently skipping or raising `TypeError`).
     - Track `seen_cfg_addrs = set()` and append an error on duplicate `raddr` (blocking duplicate `hcloud_server.conformance` smuggling).
     - For `raddr == "hcloud_server.conformance"`: require `isinstance(res.get("expressions"), dict)` (on `mode == "create"`, and whenever `"expressions"` is present on `mode == "destroy"`). Keep the `firewall_ids` reference check (`"hcloud_firewall.conformance.id" in refs`). Validate `pnet_expr = expressions.get("public_net")` is a 1-element `list` containing a `dict` whose keys satisfy `set(pnet_expr[0]) <= {"ipv4_enabled", "ipv6_enabled"}` (reporting any disallowed keys including `ipv4`/`ipv6` primary-IP smuggling) and whose values are all `dict`s.
     - When `mode == "create"`, require `"hcloud_server.conformance" in seen_cfg_addrs`.
   - In the `mode == "create"` `hcloud_server.conformance` `resource_changes` block:
     - Replace `is_nonempty_unknown(after_unknown.get("public_net"))` with `not is_allowed_public_net_unknown(after_unknown.get("public_net"))`.
     - Assert `pnet[0].get("ipv4_enabled") is True`, `pnet[0].get("ipv6_enabled") is False`, and `pnet[0].get("ipv4") is None and pnet[0].get("ipv6") is None`.
2. `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`
   - Update `valid_apply` to match the real `hetznercloud/hcloud` plan shape: `configuration.root_module.resources` entry for `hcloud_server.conformance` includes `"public_net": [{"ipv4_enabled": {"constant_value": True}, "ipv6_enabled": {"constant_value": False}}]`, `after.public_net` uses `[{"ipv4_enabled": True, "ipv6_enabled": False}]` (omitted computed `ipv4`/`ipv6`, matching real Terraform JSON), and `after_unknown.public_net` uses `[{"ipv4": True, "ipv6": True}]`.
   - Add alternate must-PASS fixtures: (a) explicit `None` `ipv4`/`ipv6` in `after.public_net[0]` with `after_unknown.public_net = [{}]`; (b) omitted `after_unknown.public_net`; (c) `after_unknown.public_net = [{"ipv4_enabled": False, "ipv6_enabled": False, "ipv4": True, "ipv6": True}]`; (d) partial computed `[{"ipv4": True}]`; (e) `destroy` plan carrying the real `configuration` block (live `terraform plan -destroy` parity).
   - Add negative mutants covering every row of the Guard Contract mutation matrix:
     - `after_unknown.public_net`: `True`, `False`, `[]`, `[{}, {}]`, `[True]`, `[{"ipv4_enabled": True, "ipv4": True, "ipv6": True}]`, `[{"ipv6_enabled": True, "ipv4": True, "ipv6": True}]`, `[{"ipv4": True, "ipv6": True, "extra_attr": True}]`, `[{"extra_attr": False}]`, `[{"ipv4": {"nested": True}}]`, `[{"ipv4": 1}]`, `[{"ipv4": "true"}]`.
     - `after.public_net[0]`: `ipv4_enabled=False`, `ipv4_enabled=1`, `ipv6_enabled=True`, `ipv6_enabled=0`, `ipv4=12345`, `ipv6=67890`.
     - `configuration`: `expressions.public_net[0].ipv4` reference smuggling, `expressions.public_net[0].ipv6` reference smuggling, unexpected key in `expressions.public_net[0]`, multi-block `expressions.public_net`, missing `expressions.public_net`, missing `hcloud_server.conformance` in `configuration`, duplicate `hcloud_server.conformance` in `configuration`, malformed non-list `configuration.root_module.resources`, and missing top-level `configuration` on `mode=create`.
   - Raise `MIN_CASES` to match the exact new total case count (kept strictly before the `passes + fails != cases` accounting check).

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user impact (internal disposable Stage-0 conformance plan guard); a regression either safe-aborts CI `mode=run` before resource creation ($0.00 spend) or fails to block a misconfigured disposable host `public_net` primary-IP attachment.
- **If this leaks, the user's workflow / money is exposed via:** No user data, customer traffic, or credentials are read or emitted by this script (it prints resource addresses, actions, and non-sensitive plan attributes only); worst-case exposure from an under-constrained guard is an unintended managed `primary_ip` on an isolated disposable conformance host bounded by `$5.00 USD` / `4h` caps and unconditional 6-endpoint teardown.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal CI plan-shape guard for a disposable spike host with zero production traffic, zero customer data, and zero production resource access.
- Scope-out override: `threshold: none, reason: scripts/stage0-cpx32-conformance-plan-shape.sh and tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh guard only the disposable Stage-0 cpx32 conformance root and touch no user-facing surface or production resource.`

> Sharp Edge: A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Keep all four bullets and the scope-out override populated.

## Observability

```yaml
liveness_signal:
  what: "stage0-cpx32-conformance-plan-shape.sh PASS/FAIL exit code on every preview, run, teardown, and teardown_only dispatch plus offline unit suite in infra-validation.yml and test-all.sh"
  cadence: "per-PR (infra-validation.yml + test-all.sh) and per manual workflow_dispatch of stage0-cpx32-conformance.yml"
  alert_target: "GitHub Actions workflow failure annotation (::error::stage0-cpx32-conformance-plan-shape: ...) and PR required check"
  configured_in: ".github/workflows/stage0-cpx32-conformance.yml, .github/workflows/infra-validation.yml, scripts/test-all.sh"

error_reporting:
  destination: "GitHub Actions step annotations on stderr (::error::stage0-cpx32-conformance-plan-shape: <detail>) with fail-closed exit 1 before any provisioning"
  fail_loud: "Non-zero exit 1 with explicit ::error:: line naming the exact rejected attribute/configuration check; PASS line prints mode, resource count, and actions summary"

failure_modes:
  - mode: "False-positive refusal on legitimate hetznercloud/hcloud computed public_net.ipv4/ipv6"
    detection: "Unit test fixture reproducing real after_unknown.public_net=[{\"ipv4\":true,\"ipv6\":true}] in tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh and live mode=run workflow step exit 1"
    alert_route: "PR CI failure in test-all.sh / infra-validation.yml or stage0-cpx32-conformance.yml run job annotation"
  - mode: "Fail-open smuggling of computed hcloud_primary_ip via expressions.public_net or omitted/duplicated configuration entries"
    detection: "Negative mutation rows in tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh plus 6-endpoint Hetzner primary_ips zero-orphan readback in stage0-cpx32-conformance.yml teardown"
    alert_route: "PR CI failure in test-all.sh / infra-validation.yml or teardown ZERO_ORPHANS_OK failure annotation"
  - mode: "Malformed or unknown public_net boolean flags (ipv4_enabled/ipv6_enabled) or multi-block public_net"
    detection: "Guard unit mutation matrix in tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh and pre-apply guard exit 1"
    alert_route: "PR CI failure in test-all.sh / infra-validation.yml or stage0-cpx32-conformance.yml run job annotation"

logs:
  where: "GitHub Actions run logs for stage0-cpx32-conformance.yml and infra-validation.yml (addresses, actions, and non-sensitive attributes only; zero secrets or plan JSON bodies)"
  retention: "GitHub Actions default 90-day workflow log retention"

discoverability_test:
  command: bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance
  expected_output: "reason=stage0_cpx32_root_verified"
```

## Guard Contract

### Guard 1 — stage0-cpx32-conformance-plan-shape public_net create guard

**Property.** On `mode=create`, `hcloud_server.conformance` must declare exactly one static `public_net` block with `ipv4_enabled=true`, `ipv6_enabled=false`, zero statically or dynamically configured `ipv4`/`ipv6` managed `primary_ip` attachments in `configuration.root_module.resources`, and no unknown or non-boolean `public_net` fields outside the provider-computed scalar booleans `ipv4` and `ipv6`.

**Assembly.** Every `mode=create` execution of `infra/stage0-cpx32-conformance/` flows through `.github/workflows/stage0-cpx32-conformance.yml` (step `Plan, grade, and apply disposable hel1 cpx32 conformance host`), which invokes `scripts/stage0-cpx32-conformance-plan-shape.sh "${PLAN_JSON}" create` on the saved `terraform show -json` artifact before `terraform apply`. Inside `scripts/stage0-cpx32-conformance-plan-shape.sh`, the property spans two chokepoints that must agree: (1) `configuration.root_module.resources` for `hcloud_server.conformance` (`expressions.public_net` and `expressions.firewall_ids`, required fail-closed and duplicate-checked on `mode=create`), and (2) `resource_changes` for `hcloud_server.conformance` (`change.after.public_net` and `change.after_unknown.public_net`). Offline unit coverage is pinned through `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (invoked by `scripts/test-all.sh` and `.github/workflows/infra-validation.yml`).

**Threat model.** `deliberate evasion` on `configuration` stripping or duplicate server entries, computed `hcloud_primary_ip` smuggling via `expressions.public_net[0].ipv4`/`ipv6`, `dynamic "public_net"` blocks, or malformed/non-boolean `after_unknown.public_net` shapes, combined with `accidental drift` on `conformance.tf` `public_net` flags; accepted residual: provider-internal IP allocation side effects after apply when HCL configures neither `ipv4` nor `ipv6` (bounded by the workflow's unconditional 6-endpoint Hetzner zero-orphan readback checking `primary_ips` during teardown).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `after_unknown.public_net = True` or `False` (non-list boolean `public_net` unknown) | RED |
| 2 | `after_unknown.public_net = []` (0-element unknown list) | RED |
| 3 | `after_unknown.public_net = [{}, {}]` (second element after compliant first in `after_unknown.public_net`) | RED |
| 4 | `after_unknown.public_net = [True]` (non-dict element inside 1-element list) | RED |
| 5 | `after_unknown.public_net = [{"ipv4_enabled": True, "ipv4": True, "ipv6": True}]` (unknown `ipv4_enabled`) | RED |
| 6 | `after_unknown.public_net = [{"ipv6_enabled": True, "ipv4": True, "ipv6": True}]` (unknown `ipv6_enabled`) | RED |
| 7 | `after_unknown.public_net = [{"ipv4": True, "ipv6": True, "extra_attr": True}]` or `[{"extra_attr": False}]` (unexpected unknown key) | RED |
| 8 | `after_unknown.public_net = [{"ipv4": {"nested": True}}]`, `[{"ipv4": 1}]`, or `[{"ipv4": "true"}]` (non-boolean unknown value) | RED |
| 9 | `after.public_net[0].ipv4_enabled = False` or `1` (disabled or non-boolean IPv4 flag) | RED |
| 10 | `after.public_net[0].ipv6_enabled = True` or `0` (enabled or non-boolean IPv6 flag) | RED |
| 11 | `after.public_net[0].ipv4 = 12345` or `ipv6 = 67890` (static managed `primary_ip` ID) | RED |
| 12 | Precondition holds (`after.public_net = [{"ipv4_enabled": True, "ipv6_enabled": False}]`, `after_unknown.public_net = [{"ipv4": True, "ipv6": True}]`) while `configuration` sets `expressions.public_net[0].ipv4 = {"references": ["hcloud_primary_ip.smuggled.id"]}` (computed `primary_ip` smuggling) | RED |
| 13 | `configuration` sets `expressions.public_net[0].ipv6 = {"references": ["hcloud_primary_ip.smuggled_v6.id"]}` | RED |
| 14 | `configuration` sets unexpected key `expressions.public_net[0].extra = {"constant_value": True}` | RED |
| 15 | `configuration` declares two blocks in `expressions.public_net` (second member after compliant first) | RED |
| 16 | Guard dispatch bypass: `configuration` omitted, `configuration.root_module.resources` non-list, `hcloud_server.conformance` omitted or duplicated in `configuration`, or `expressions.public_net` omitted on `mode=create` | RED |
| 17 | Harness vacuity: `cases` below `MIN_CASES` or broken `pass()`/`fail()` positive control in `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` | RED |

Non-canonical must-PASS inputs (proving the guard is not reject-all):
- Real `hetznercloud/hcloud` shape: `after.public_net = [{"ipv4_enabled": True, "ipv6_enabled": False}]` (omitted `ipv4`/`ipv6`) with `after_unknown.public_net = [{"ipv4": True, "ipv6": True}]` and valid `configuration.root_module.resources` `expressions.public_net`.
- Explicit-null + empty-unknown shape: `after.public_net = [{"ipv4_enabled": True, "ipv6_enabled": False, "ipv4": None, "ipv6": None}]` with `after_unknown.public_net = [{}]`.
- Omitted `after_unknown.public_net` key (`None`).
- Explicit-false boolean keys in `after_unknown.public_net`: `[{"ipv4_enabled": False, "ipv6_enabled": False, "ipv4": True, "ipv6": True}]`.
- Single computed key in `after_unknown.public_net`: `[{"ipv4": True}]`.
- Live `destroy` plan carrying the real `configuration.root_module.resources` block (in addition to `destroy-valid.json` omitting `configuration`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Exact handling of `after_unknown.public_net` (permitting only computed `ipv4`/`ipv6` keys inside a 1-element list of dict, while rejecting unknown `public_net=True`, multi-element lists, unknown `ipv4_enabled`/`ipv6_enabled`, or any other unknown key)" | `Files to Edit` #1 (`scripts/stage0-cpx32-conformance-plan-shape.sh`: `is_allowed_public_net_unknown`), AC-1, AC-2 | mapped |
| 2 | "Checking `after.public_net[0]` (`ipv4_enabled is True`, `ipv6_enabled is False`, `ipv4 is None`, `ipv6 is None`)" | `Files to Edit` #1 (`scripts/stage0-cpx32-conformance-plan-shape.sh`), AC-3 | mapped |
| 3 | "Checking `configuration.root_module.resources` for `hcloud_server.conformance` (`expressions.public_net` must not configure `ipv4` or `ipv6`, blocking computed primary_ip smuggling!)" | `Files to Edit` #1 (`scripts/stage0-cpx32-conformance-plan-shape.sh`: fail-closed `configuration` + `expressions.public_net` allowlist), AC-4 | mapped |
| 4 | "TDD failing test + comprehensive positive and negative mutants in `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`" | `Files to Edit` #2 (`tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`), AC-5, AC-6 | mapped |
| 5 | "do NOT edit any locked feature flags, frozen Stage-3 legal files, or ADR-355; keep #9844, #9859, #14941 OPEN (use Ref, never Closes). Scope strictly to scripts/stage0-cpx32-conformance-plan-shape.sh, tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh, and planning/spec artifacts under knowledge-base/project/{plans,specs}/." | `Files to Edit` (strictly 2 code/test files), AC-7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/stage0-cpx32-conformance-plan-shape.sh` (`is_allowed_public_net_unknown` + `after.public_net[0]` + `configuration.root_module.resources` checks) | asks 1–3 | asked |
| Fail-closed requirement that `configuration.root_module.resources` be a valid `list` with a unique `hcloud_server.conformance` entry on `mode=create` + closed `{"ipv4_enabled", "ipv6_enabled"}` key allowlist on `expressions.public_net[0]` | — | inferred — justification: CTO ruling T2 + plan-review mechanical findings; without requiring `configuration` and duplicate-checking on `mode=create`, stripping or duplicating `configuration` entries silently bypasses both the `public_net` primary-IP anti-smuggling check (ask 3) and the existing `firewall_ids` reference check, and a denylist fails open on `dynamic "public_net"` or unexpected block keys |
| `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (TDD failing test, positive real/alternate shapes, negative mutants, raised `MIN_CASES`) | ask 4 | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `tests` (plus `knowledge-base` planning artifacts)
- Planned files: 2 code/test files (+ 3 planning/spec markdown artifacts) | Estimated changed lines: ~160
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (Real `hetznercloud/hcloud` create plan passes):** `scripts/stage0-cpx32-conformance-plan-shape.sh <plan.json> create` exits `0` with `PASS mode=create ...` when `hcloud_server.conformance` has `after.public_net = [{"ipv4_enabled": true, "ipv6_enabled": false}]` (omitted `ipv4`/`ipv6`, or explicit `null`), `after_unknown.public_net = [{"ipv4": true, "ipv6": true}]`, and `configuration.root_module.resources` declares `expressions.public_net = [{"ipv4_enabled": {"constant_value": true}, "ipv6_enabled": {"constant_value": false}}]`. Also exits `0` for permitted alternates: `after_unknown.public_net = [{}]`, omitted `after_unknown.public_net`, `[{"ipv4_enabled": false, "ipv6_enabled": false, "ipv4": true, "ipv6": true}]`, and `[{"ipv4": true}]`.
- [ ] **AC-2 (`after_unknown.public_net` rejects every disallowed unknown or non-boolean shape):** `scripts/stage0-cpx32-conformance-plan-shape.sh <plan.json> create` exits `1` with a `::error::stage0-cpx32-conformance-plan-shape:` diagnostic on `after_unknown.public_net` equal to `True`, `False`, `[]`, `[{}, {}]`, `[True]`, `[{"ipv4_enabled": True, "ipv4": True, "ipv6": True}]`, `[{"ipv6_enabled": True, "ipv4": True, "ipv6": True}]`, `[{"ipv4": True, "ipv6": True, "extra_attr": True}]`, `[{"extra_attr": False}]`, `[{"ipv4": {"nested": True}}]`, `[{"ipv4": 1}]`, or `[{"ipv4": "true"}]`.
- [ ] **AC-3 (`after.public_net[0]` enforces exact boolean and null invariants):** `scripts/stage0-cpx32-conformance-plan-shape.sh <plan.json> create` exits `1` when `after.public_net[0]` has `ipv4_enabled` other than boolean `True` (e.g. `False`, `1`, `None`), `ipv6_enabled` other than boolean `False` (e.g. `True`, `0`, `None`), or non-`None` `ipv4`/`ipv6` values (e.g. `12345`, `67890`).
- [ ] **AC-4 (`configuration.root_module.resources` blocks computed `primary_ip` smuggling and fails closed on `mode=create`):** On `mode=create`, `scripts/stage0-cpx32-conformance-plan-shape.sh` exits `1` when `configuration`, `root_module`, `resources` (as a `list`), `hcloud_server.conformance` (unique, with `dict` `expressions`), or `expressions.public_net` is missing or malformed; when `expressions.public_net` is not a 1-element list of dict; when `expressions.public_net[0]` configures `"ipv4"` or `"ipv6"` (including a `references` expression while `after.public_net[0]` has `None` and `after_unknown.public_net` has `[{"ipv4": True, "ipv6": True}]`); when `expressions.public_net[0]` contains any key outside `{"ipv4_enabled", "ipv6_enabled"}`; or when any expression value is not a `dict`. `mode=destroy` accepts both plans without `configuration` and plans carrying the real `configuration` block.
- [ ] **AC-5 (TDD & offline unit suite green):** A failing test reproducing the real `after_unknown.public_net = [{"ipv4": true, "ipv6": true}]` shape is written first (verified RED against unmodified script), then all positive and negative test cases pass in `bash tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` with `MIN_CASES` updated and positioned before the `passes + fails != cases` check.
- [ ] **AC-6 (Repo gates clean):** All of the following exit `0`:
  - `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance`
  - `bash tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`
  - `bash tests/scripts/test-stage0-cpx32-conformance-workflow.sh`
  - `shellcheck scripts/stage0-cpx32-conformance-plan-shape.sh tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`
  - `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-30-fix-stage0-plan-shape-public-net-plan.md`
  - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/project/plans/2026-12-30-fix-stage0-plan-shape-public-net-plan.md knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/tasks.md knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/decision-challenges.md`
  - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/decision-challenges.md`
- [ ] **AC-7 (Strict scope & issue hygiene):** Diff touches only `scripts/stage0-cpx32-conformance-plan-shape.sh`, `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`, and `knowledge-base/project/{plans,specs}/`; zero edits to locked feature flags, frozen Stage-3 legal files, or ADR-355; commits and PR body use `Ref #9844, #9859, #14941` and never `Closes`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal infrastructure/tooling plan-shape guard bugfix with zero user-facing, legal, or GTM changes.

## Test Scenarios

All scenarios execute at the `unit` pyramid layer inside `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (deterministic offline fixtures in `mktemp -d`, zero network, zero credentials):

- **TS-1 (`unit`, TDD RED → GREEN, real provider create):** Given a `create` plan JSON matching real `hetznercloud/hcloud` output (`after.public_net = [{"ipv4_enabled": true, "ipv6_enabled": false}]`, `after_unknown.public_net = [{"ipv4": true, "ipv6": true}]`, `configuration` `expressions.public_net = [{"ipv4_enabled": {"constant_value": true}, "ipv6_enabled": {"constant_value": false}}]`), when `stage0-cpx32-conformance-plan-shape.sh <plan.json> create` runs, then it exits `1` before the fix and exits `0` with `PASS mode=create` after the fix.
- **TS-2 (`unit`, permitted alternate valid shapes):** Given valid `create` plan JSONs with (a) `after.public_net` carrying explicit `ipv4: null, ipv6: null` and `after_unknown.public_net = [{}]`, (b) `after_unknown.public_net` omitted, (c) `after_unknown.public_net = [{"ipv4_enabled": false, "ipv6_enabled": false, "ipv4": true, "ipv6": true}]`, or (d) `after_unknown.public_net = [{"ipv4": true}]`, when the guard runs in `create` mode, then each exits `0`.
- **TS-3 (`unit`, disallowed `after_unknown.public_net` shapes):** Given `create` plan JSONs where `after_unknown.public_net` is mutated to `True`, `False`, `[]`, `[{}, {}]`, `[True]`, `[{"ipv4_enabled": true, "ipv4": true, "ipv6": true}]`, `[{"ipv6_enabled": true, "ipv4": true, "ipv6": true}]`, `[{"ipv4": true, "ipv6": true, "extra_attr": true}]`, `[{"extra_attr": false}]`, `[{"ipv4": {"nested": true}}]`, `[{"ipv4": 1}]`, or `[{"ipv4": "true"}]`, when the guard runs in `create` mode, then each exits `1`.
- **TS-4 (`unit`, disallowed `after.public_net[0]` values):** Given `create` plan JSONs where `after.public_net[0]` has `ipv4_enabled: false`, `ipv4_enabled: 1`, `ipv6_enabled: true`, `ipv6_enabled: 0`, `ipv4: 12345`, or `ipv6: 67890`, when the guard runs in `create` mode, then each exits `1`.
- **TS-5 (`unit`, `configuration` computed `primary_ip` smuggling & bypass):** Given `create` plan JSONs with valid `after` and `after_unknown.public_net = [{"ipv4": true, "ipv6": true}]` where (a) `configuration` sets `expressions.public_net[0].ipv4 = {"references": ["hcloud_primary_ip.smuggled.id"]}`, (b) `configuration` sets `expressions.public_net[0].ipv6 = {"references": ["hcloud_primary_ip.smuggled_v6.id"]}`, (c) `configuration` adds unexpected key `expressions.public_net[0].extra`, (d) `configuration` declares two `expressions.public_net` blocks, (e) `configuration` omits `expressions.public_net`, (f) `configuration` omits `hcloud_server.conformance`, (g) `configuration` duplicates `hcloud_server.conformance`, (h) `configuration.root_module.resources` is a non-list, or (i) top-level `configuration` is omitted completely, when the guard runs in `create` mode, then each exits `1`.
- **TS-6 (`unit`, destroy compatibility):** Given `destroy-valid.json` omitting `configuration` AND a `destroy-with-config.json` carrying the real `configuration` block, when the guard runs in `destroy` mode, then both exit `0` while existing destroy mutants (`delete_protection=true`, prod prefix, missing `before.name`) continue to exit `1`.

## References

- Related issues (keep OPEN — `Ref`, never `Closes`): `Ref #9844`, `Ref #9859`, `Ref #14941`
- Originating PR: `#14954` (commit `f706d23f94`)
- Live failing run: `workflow_dispatch` run `52724457907` (`.github/workflows/stage0-cpx32-conformance.yml`, `mode=run`)
- CTO technical rulings: `knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/decision-challenges.md`
- Related learnings:
  - `knowledge-base/project/learnings/2026-09-14-the-birth-gate-refused-the-real-birth-because-its-fixtures-never-showed-it-a-real-plan.md`
  - `knowledge-base/project/learnings/2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`
  - `knowledge-base/project/learnings/2026-12-29-disposable-terraform-root-guardrails-and-live-runner-scope-flags.md`
