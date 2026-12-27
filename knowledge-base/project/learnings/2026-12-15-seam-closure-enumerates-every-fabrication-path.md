---
module: OpenCode sandbox engine (web-platform agent engines)
date: 2026-12-15
problem_type: security_issue
component: service_object
symptoms:
  - "Named seams (routeTable/binaryPath) closed on the factory, but equivalent injection seams survived on the dispatch wrapper options type (transport/spawnImpl/createOpencode/providers) via ...rest spread"
  - "Deny-read builder branded and tested, yet had zero production callers — constructed config never reached a dispatch path"
  - "tenantRoots/rootsFor override let a fabricated self-consistent (tenantKey, roots) pair bind another tenant's attribution"
  - "Two further fix rounds each found the previous round's seam reopened at a lower layer (optional sandboxConfig, exported brand mint, ALLOW-before-gate)"
root_cause: logic_error
resolution_type: code_fix
severity: high
tags: [guard-contract, chokepoint, branded-config, seam-closure, structural-enumeration, default-deny]
synced_to: [review]
---

# Learning: closing a named seam is not closing the seam class — enumerate every fabrication path

## Problem

The production-dispatch wiring for the OpenCode sandbox engine (issue #14188)
started from a precise list: remove `routeTable`/`binaryPath` from the public
factory, derive `euTenant`/`capWithinLimit`, route through selection, wire
deny-read roots at the tenant-base seam, add read-only eligibility enumeration.

The first implementation closed the named seams on the factory and passed its
own suites — and the 12-seat review found the seam class still open:

- **Wrapper options re-admitted everything the factory deleted.**
  `OpencodeDispatchRuntimeOptions` spread `...rest` into the factory, so
  `transport`, `spawnImpl`, `createOpencode`, and caller credential providers
  survived on the production dispatch type. A caller transport replaces the
  real one wholesale, bypassing binary-pin resolution and the verdict/lease
  re-checks inside it (architecture A1, P1).
- **The deny-read builder was branded, frozen-ish, and tested — and orphaned.**
  `buildOpencodeSandboxConfig` had zero production callers; no dispatch path
  ever built or passed its output (pattern P1-01). This is the deleted
  test-only `opencodeDenyReadRoots` pattern recreated by its replacement.
- **Fix round 1 reopened the class at lower layers:** `sandboxConfig` stayed
  optional on production/prepared/transport paths (absent ⇒ ungated spawn);
  the brand mint was exported, so any caller could brand any object; branded
  configs were mutable after minting; the ALLOW audit emitted before the
  deny-read refusal.
- **Fix round 2's verification found the deepest copy:** a
  `tenantRoots`/`rootsFor` override on the adapter. The transport gate checked
  only that supplied roots appeared in `denyRead`, and the builder accepted
  supplied roots while ignoring `tenantBase`/`tenantKey` — a fabricated
  self-consistent pair passed every check under another workspace's
  attribution.

Each round's fix was correct at the layer it touched. The defect class —
"a caller can fabricate the inputs a guard checks" — kept one more layer down.

## Solution

- Delete injection seams from every public production type (factory **and**
  dispatch wrappers), and runtime-reject smuggled keys (`as never`) per key
  with RED tests — including each key **alone** (a test that smuggles
  `spawnImpl` only alongside `binaryPath` pins nothing about `spawnImpl`).
- A branded config must be **required** on production paths (absent or
  unbranded refuses; only the test seam is exempt), minted only by the
  base-owning builder, frozen at mint (object, arrays, and nested
  credential/network fields), and consumed on the dispatch path that spawns.
  Un-export the mint; a WeakSet brand over a public mint function proves only
  that someone called it.
- Roots are **derived from `(tenantBase, tenantKey)` at the builder and at
  the gate** — never accepted as supplied objects. Deleting the supplied-roots
  parameter beats comparing supplied roots against derived ones, because the
  comparison site becomes the next seam.
- Emit ALLOW only after the gate passes; refusal leaves DENY, never
  ALLOW-then-throw.
- Pin the wiring, not just the endpoints: a test that reds when the
  factory→transport forwarding line is deleted (verified by deleting it).
- The structural-enumeration seat's map (21 paths) separated this issue's
  seams from pre-existing all-engine seams; the residuals were filed as one
  follow-up issue rather than silently absorbed or silently dropped.

## Key Insight

A seam list written in an issue enumerates the seams the author could see.
The guard's property — "production construction cannot accept fabricated
facts" — quantifies over **every** path to the same sink: factory options,
wrapper `...rest` types, exported test constructors, brand mints, supplied
root objects, and optional-config branches. Review must enumerate paths to
the sink (the structural-enumeration seat), and each closure must land at the
lowest layer that still admits fabrication — or the next layer down reopens
it, as it did three rounds running here. Type deletion alone is bypassable
by JS/`as never` callers; runtime rejection plus a required branded input
plus derivation-by-construction is the closure shape.

## Session Errors

- **Planning child omitted `tasks.md`; completion floor reported `missing=tasks-md`.** Recovery: leader generated it from the plan phases before `work`. — **Prevention:** already covered by `completion-floor.sh --phase plan`; no new rule (one-off, gate caught it).
- **`git grep` with repo-root pathspecs run from a subdirectory silently returned nothing** (twice; read as census-clean). Recovery: re-ran from worktree root. — **Prevention:** run censuses from the worktree root, or assert the pathspec resolves (`git grep` exit/output sanity) before reading empty as clean. Recurring footgun; recorded here, no hook proposed.
- **Typo `2>&1-s7` broke one seat-mapping invocation** (ambiguous redirect). Recovery: re-ran. — **Prevention:** none proportionate (one-off).
- **`bunx tsc` run from repo root** resolved/downloaded deps instead of using the package `typecheck` script. Recovery: ran package script from `apps/web-platform/`; tree stayed clean. — **Prevention:** run toolchain commands from the package directory that owns the script.
- **Seat-liveness sweep reported `crash` for all 12 panel seats despite completed returns and findings files.** Recovery: verified seat files directly; coverage claimed from files, not liveness JSON. — **Prevention:** file-tracked tooling noise (liveness JSON is not updated by harness subagent returns); do not use sweep output alone as coverage evidence on this harness.
- **Brief cited retrospective proposal IDs (`retro-14165-p*`) absent from the live proposal queue.** Recovery: presented by brief descriptions, disclosed the discrepancy, operator deferred all five. — **Prevention:** verify queue IDs live before presenting them; queue contents are checkout/session-scoped facts, not brief facts.

## Tags
category: security
module: web-platform agent engines (OpenCode sandbox)
