# Tasks: fix stage0-cpx32 plan-shape guard for computed `public_net` `ipv4`/`ipv6`

Plan: `knowledge-base/project/plans/2026-12-30-fix-stage0-plan-shape-public-net-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-stage0-plan-shape-public-net/decision-challenges.md`
Tracking: `Ref #9844, #9859, #14941` (keep all three OPEN — never `Closes`).

## Phase 1: TDD Red Baseline

- [ ] 1.1 Update `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` to reproduce the real `hetznercloud/hcloud` create plan shape (`after.public_net = [{"ipv4_enabled": True, "ipv6_enabled": False}]`, `after_unknown.public_net = [{"ipv4": True, "ipv6": True}]`, `configuration` `expressions.public_net = [{"ipv4_enabled": {"constant_value": True}, "ipv6_enabled": {"constant_value": False}}]`) and run `bash tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` to confirm RED failure against the unmodified guard before editing production code.

## Phase 2: Core Guard Implementation (`scripts/stage0-cpx32-conformance-plan-shape.sh`)

- [ ] 2.1 Implement `is_allowed_public_net_unknown(val)` in `scripts/stage0-cpx32-conformance-plan-shape.sh`:
  - [ ] 2.1.1 Return `True` when `val is None`; otherwise require `isinstance(val, list) and len(val) == 1 and isinstance(val[0], dict)`.
  - [ ] 2.1.2 For every `(k, v)` in `val[0].items()`, permit `v is True` only for `k in ("ipv4", "ipv6")`, permit `v is False` only for `k in ("ipv4_enabled", "ipv6_enabled", "ipv4", "ipv6")`, and return `False` for any other key or non-boolean value (`1`, `"true"`, `None`, dicts, lists).
- [ ] 2.2 Update the `mode == "create"` `hcloud_server.conformance` `public_net` check in `scripts/stage0-cpx32-conformance-plan-shape.sh`:
  - [ ] 2.2.1 Replace `is_nonempty_unknown(after_unknown.get("public_net"))` with `not is_allowed_public_net_unknown(after_unknown.get("public_net"))`.
  - [ ] 2.2.2 Enforce `pnet[0].get("ipv4_enabled") is True`, `pnet[0].get("ipv6_enabled") is False`, and `pnet[0].get("ipv4") is None and pnet[0].get("ipv6") is None`.
- [ ] 2.3 Harden `configuration.root_module.resources` validation in `scripts/stage0-cpx32-conformance-plan-shape.sh`:
  - [ ] 2.3.1 Fail closed on `mode == "create"` if `configuration` is missing; whenever `configuration` is present (both `create` and `destroy`), require `isinstance(cfg, dict)`, `isinstance(root_mod, dict)`, and `isinstance(resources, list)` with duplicate `raddr` rejection via `seen_cfg_addrs`.
  - [ ] 2.3.2 For `hcloud_server.conformance`, require `isinstance(res.get("expressions"), dict)` (on `create`, and whenever `"expressions"` is present on `destroy`), retain the `firewall_ids` reference check, and validate `expressions.get("public_net")` is a 1-element list of dict with keys `<= {"ipv4_enabled", "ipv6_enabled"}` (explicitly rejecting `ipv4`/`ipv6` primary-IP smuggling and unexpected keys) and `dict` values.
  - [ ] 2.3.3 Require `"hcloud_server.conformance" in seen_cfg_addrs` when `mode == "create"`, while keeping omitted `configuration` valid on `mode == "destroy"`.

## Phase 3: Comprehensive Unit Mutants & Verification

- [ ] 3.1 Expand `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` with all positive and negative test cases from the Guard Contract mutation matrix:
  - [ ] 3.1.1 Positive must-PASS cases: real `hcloud` omitted-`ipv4`/`ipv6` + `[{"ipv4": True, "ipv6": True}]`, explicit-null + `[{}]`, omitted `after_unknown.public_net`, explicit-false `[{"ipv4_enabled": False, "ipv6_enabled": False, "ipv4": True, "ipv6": True}]`, partial `[{"ipv4": True}]`, and `destroy` with the real `configuration` block.
  - [ ] 3.1.2 Negative `after_unknown.public_net` mutants: `True`, `False`, `[]`, `[{}, {}]`, `[True]`, unknown `ipv4_enabled`, unknown `ipv6_enabled`, unexpected `extra_attr: True`, unexpected `extra_attr: False`, nested `{"ipv4": {"nested": True}}`, non-boolean `{"ipv4": 1}`, non-boolean `{"ipv4": "true"}`.
  - [ ] 3.1.3 Negative `after.public_net[0]` mutants: `ipv4_enabled=False`, `ipv4_enabled=1`, `ipv6_enabled=True`, `ipv6_enabled=0`, `ipv4=12345`, `ipv6=67890`.
  - [ ] 3.1.4 Negative `configuration` mutants on `mode=create`: `expressions.public_net[0].ipv4` reference smuggling, `expressions.public_net[0].ipv6` reference smuggling, unexpected key in `expressions.public_net[0]`, multi-block `expressions.public_net`, missing `expressions.public_net`, missing `hcloud_server.conformance`, duplicate `hcloud_server.conformance`, non-list `resources`, and omitted top-level `configuration`.
  - [ ] 3.1.5 Raise `MIN_CASES` to match the exact total case count and confirm `MIN_CASES` remains above the `passes + fails != cases` accounting check.
- [ ] 3.2 Run affected local verification gates:
  - [ ] 3.2.1 `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance` (expect `PASS reason=stage0_cpx32_root_verified`)
  - [ ] 3.2.2 `bash tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (expect `PASS`)
  - [ ] 3.2.3 `bash tests/scripts/test-stage0-cpx32-conformance-workflow.sh` (expect `PASS`)
  - [ ] 3.2.4 `shellcheck scripts/stage0-cpx32-conformance-plan-shape.sh tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`
  - [ ] 3.2.5 Confirm `git diff --name-only` touches strictly `scripts/stage0-cpx32-conformance-plan-shape.sh`, `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`, and `knowledge-base/project/{plans,specs}/`, and verify CI's required `test` check on the pushed head.
