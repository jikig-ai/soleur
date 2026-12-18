---
title: A withhold-by-stem loader needs every spelling and every carrier, and the stem rule covered only the spellings
date: 2026-12-17
category: security-issues
module: .github/actions/infra-credentials (Tier-B loader), tests/scripts/test-infra-privileged-tier-census.sh, apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh
tags: [adr-241, tier-b, doppler, loader, withhold, census, relay, review-fix-rounds]
issue: 12158
pr: 14328
---

# Learning: a withhold-by-stem loader needs every spelling and every carrier

## Problem

PR #14328 (#12158 D2-3, PR 1) made the inngest flip-read Doppler token seedable into
`soleur-infra-privileged/prd` (Tier B). The loader must keep the token out of every job that has not
opted in, while it is still being seeded. The spelling problem was settled before any code: plan
v1 (`23089fbe7d`) and loader v1 (`471386c9e5`) already withheld every key that contains the stem
`INNGEST_FLIP_READ`, with an ASCII case fold under `LC_ALL=C` and a refusal
(`inngest_flip_read_token_aliased`) when another key holds the same value (plan-phase CTO rulings
D9 and E1). The review panel (13 seats; see Session Error 10) and its two fix rounds then found
fifteen P2 findings. Each was a carrier or surface the stem rule did not reach on its own:

- **State.** "withheld" alone could not tell apart *the canonical key held a value* and *only a copy
  held one*. The Tier-B arm's notice now has a `withheld_copy` state that lets an operator see
  which (OBS-3, OBS-5). The deploy-channel and legacy-arm notices still print a fixed `withheld`.
- **Carrier.** The census read the `inngest-flip-read-token` input key case-sensitively, so
  `Inngest-Flip-Read-Token: true` bypassed it (SE-1/SEC-9). The fix was `with_ci()`, which matches
  keys through `ci_key()` (`k.upper()`). That is a full Unicode fold, deliberately wider than the
  loader's ASCII fold, because the runner matches input keys with OrdinalIgnoreCase, which maps
  `ı` (U+0131) and `ſ` (U+017F) to `I` and `S`; only `.upper()` reproduces that (SEC-9).
- **Consumer.** The `INFRA_RE` list in `battery-owed.sh` did not include the loader path, so a
  loader-only diff would not owe the full battery (ARCH-F1).
- **Relay.** The `verify` stage ignored in-flight runs. It now refuses while any queued or running
  run on main sits on a commit that predates PR 1, or on a commit it cannot judge (SEC-7).

## Solution

- Withhold by the stem, under the case fold, in both loader loops. On the Tier-B arm, report a
  four-value state: `delivered`, `withheld`, `withheld_copy`, `absent`.
- Delivery is opt-in only (`inngest-flip-read-token: true`, Tier-B arm). The census
  (`tests/scripts/test-infra-privileged-tier-census.sh`) pins `IFR_OPTIN_EXPECTED` as empty until PR 2.
- The relay script is a durable v2 operator script at
  `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, not in the spec dir. D2-2's relay
  had been broken by the ship-time KB archive move. The owner seed is the stage chain
  `preflight → relay-tierb-secret (plan) → --apply --plan-digest → verify`.

## Key Insight

When a guard withholds a secret *by name*, the property it can enforce is "no carrier of this value
that the loader writes to `$GITHUB_ENV` reaches an un-opted job". A name is one carrier among
several. List the carriers before you write the withhold: spellings, case, aliases holding the same
value, an input key that matches only case-insensitively, the operator-facing state the notice
reports, and every consumer path list that must name the new file. The stem rule covered the first
three at plan time; the review found the rest one seat at a time, even though a
structural-enumeration seat ran in that panel (Session Error 10). Brief that seat with the carrier
list above, so it maps carriers rather than one surface. (This learning records that remedy; no
agent or skill file was changed in this PR.)

The loader does not make the token unreachable. Three residuals stay open by decision (ADR-241,
2026-12-17 entry): a holder of the privileged Tier-B token reaches `soleur-inngest/prd` in one hop
(R9); owner-side `tf-var` runs carry a `TF_VAR_doppler_token_inngest_flip_read` copy (D14); and a
privileged Doppler writer who renames the only copy and leaves no stem-named key defeats both
the name match and the alias check, whose reference set is then empty (E1). Separately, re-running a Tier-B run that
predates PR 1 after the seed runs the old loader, which exports every key; the runbook
(`infra-credential-tiers-8209.md`) forbids it and the relay's `verify` stage checks for it.

## Session Errors

1. **Hook and lint rejections in plan and work** (an issue label, the wording of a Doppler
   command, the shape of a technical-ruling gate, a guard-contract row floor, an encryption-posture
   lint invocation). Recovery: each was fixed in-session. **Prevention:** none needed. The hooks
   did their job.
2. **The branch fell behind main.** Recovery: one `origin/main` merge (`8835932f17`), which needed
   no conflict resolution. **Prevention:** none needed; the review step's `git merge-tree` check
   already detects a conflicting merge before the panel.
3. **ARCH-F1, the loader was missing from `battery-owed.sh` INFRA_RE.** Recovery: added
   (b00f64e9a8). **Prevention:** when a PR adds a file under `.github/actions/`, grep every path-list
   consumer (`battery-owed.sh`, `test-affected-paths.sh`) for its sibling directory.
4. **A process-kill loop matched my own shell.** Recovery: it killed only my own processes.
   **Prevention:** match on a PID recorded at spawn, never on `pgrep -f` with a pattern that the
   killing command line also contains.
5. **The loader suite timed out under host load.** Recovery: a re-run passed 610/0.
   **Prevention:** give long suites `timeout -k 5 900` when the host is shared.
6. **The local affected gate refused (rc 4).** Recovery: the runner edit forced full mode while
   sibling full-gate runs were in flight. CI's full battery at ready is the gate. **Prevention:**
   already covered. rc 4 is not a pass, and was not reported as one.
7. **The `Reviewed-*` trailers were emitted only at review synthesis, after the fix rounds.**
   Recovery: both trailers were emitted, then pushed. **Prevention:** already enforced by ship's
   trailer gate.
8. **The Review-Evidence comment was blocked by the unpushed-commits hook.** Recovery: ran the
   secret scan, pushed, then posted. **Prevention:** already enforced by the hook. Push before the
   evidence post.
9. **A false QA alarm on AC9: a grep keyed on the dir stem matched the corrected archive path.**
   Recovery: re-ran the AC's exact live-path string (0 hits) and confirmed the archived target
   exists. **Prevention:** check an AC with the exact string it names, never a looser substring
   (qa Notes: "tick an AC only by running the command it names").
10. **Seat count: 13 seats returned, but the trailer recorded 12/12.** structural-enumeration was
    not counted. Recovery: disclosed in the evidence comment, and the format check printed
    `seat-count=unchecked`. **Prevention:** pass `--agents-ran` from the spawn records, not from
    the planned roster.
