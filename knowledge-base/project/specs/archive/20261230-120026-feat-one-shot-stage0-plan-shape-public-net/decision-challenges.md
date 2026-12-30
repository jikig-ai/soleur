# Decision Challenges — `feat-one-shot-stage0-plan-shape-public-net`

Ref `#9844`, `#9859`, `#14941` (all remain OPEN).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 `after_unknown.public_net` allowlist predicate and `after.public_net[0]` checks on `mode=create` | technical | Ruled by CTO agent, 2026-12-30: Option A strict allowlist — permit `after_unknown.get("public_net")` only when `None` or a 1-element list of dict whose truthy/non-empty unknown entries satisfy `k in ("ipv4", "ipv6") and v is True`, and require `after.public_net[0]` to have `ipv4_enabled is True`, `ipv6_enabled is False`, `ipv4 is None`, `ipv6 is None` - preserves defense-in-depth against unknown boolean flags or dynamic blocks at <1 ms CI cost while fixing the false positive on real `hetznercloud/hcloud` plans |
| T2 `configuration.root_module.resources` anti-smuggling enforcement on `mode=create` vs `mode=destroy` | technical | Ruled by CTO agent, 2026-12-30: Option A fail-closed on `mode=create` with closed key allowlist `{"ipv4_enabled", "ipv6_enabled"}` on `hcloud_server.conformance.expressions.public_net[0]` (explicitly rejecting `ipv4`/`ipv6` and any unexpected key, and requiring `configuration.root_module.resources` to contain `hcloud_server.conformance` with a `dict` `expressions` on `create` while keeping `configuration` optional on `destroy`) - closes both computed `hcloud_primary_ip` smuggling and the latent `firewall_ids` fail-open bypass when `configuration` is stripped |
