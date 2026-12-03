---
title: "The guard reused a helper whose safe direction was the other caller's"
date: 2026-12-03
category: test-failures
module: apps/web-platform/test/seo-config-rules.test.ts
tags: [guard-contract, fail-open, encryption-posture-ledger, inngest, legal-record, review]
issues: ["#12742", "#13203", "#10538"]
pr: "#13479"
---

# Learning: the guard reused a helper whose safe direction was the other caller's

## Problem

PR #13479 converted the encryption-posture ledger row for the dedicated Inngest host's `sdk_url` poll (leg 2) from an
accepted-risk exception to `cert_verification: "on"`, and added a guard meant to prove "while the row claims
verification, the host polls only a public https `sdk_url`, and the row's label names it".

The 9-seat review panel drove sandbox mutations against it. Every one of these stayed green:

- row set back to `off` with the old exception restored (nothing coupled a public URL back to an `on` row);
- `sdk_url` = `https://169.254.169.254/...`, `https://[::1]:3000/...`, `https://app`, and an `https://app.soleur.ai/...` URL carrying `10.0.1.10` as its userinfo component, between the scheme and the host (the `userinfo in front of the public host` must-FAIL row in `seo-config-rules.test.ts`);
- a label naming `https://app.soleur.ai/api/inngest-old`, or the public URL plus the old private one;
- cloud-init hardcoding `SDK_URL=http://10.0.1.10:3000/...`, or a second `--sdk-url` appended to the systemd unit;
- a `merge({...}, { sdk_url = "http://..." })` override in `inngest-host.tf`.

## Root cause

Four separate narrowings, all invisible to the author's own mutation battery (M1-M3 all killed):

1. **A reused predicate with the wrong fail direction.** `sdkUrlIsPublic()` treats an unknown host as public. For its
   original caller (the strict-to-flexible rollback test, where "public" is the *violation*) that is the safe default.
   The new guard used it where "public" is the *pass*, so the same default became fail-open.
2. **Substring standing in for identity.** `rowLabel.includes(sdkUrl)` accepts any prefix of the URL and any label that
   names the URL plus something else.
3. **One direction only.** The guard asked "row on ⇒ URL public", never "measured URL ⇒ row on, no exception".
4. **First link of a chain.** It read `inngest-host.tf` only. The value reaches the CLI through cloud-init's
   `"SDK_URL=${sdk_url}"`, the bootstrap's default and diagnostic assignments, the unit's `--sdk-url @@SDK_URL@@` and the
   launch script's argv; any of them could carry a private URL past the check.

## Solution

The guard was renamed the **SDK POLL ROW guard** (the file already had a "Guard 1") and now checks, each with must-FAIL
rows asserting the violation message and must-PASS rows:

- row `on` ⇔ `sdk_url` equals the measured `https://app.soleur.ai/api/inngest` exactly, and that URL ⇒ row `on` with no
  exception (identity, not "looks public");
- the label's `(…)` slot equals the declared `sdk_url`, and the label names no second target;
- wiring: one `sdk_url` token in `inngest-host.tf`, one `"SDK_URL=${sdk_url}"` in cloud-init, one `--sdk-url @@SDK_URL@@`
  in the bootstrap, no `-u` on the launch path, every bootstrap `SDK_URL` assignment (including `export`/`local` forms)
  starting `http://127.0.0.1`;
- hop-1 scope: the row's "verified for Inngest vX linux <arch> only" must match the `inngest.tf` pin and the arch derived
  from `inngest_server_type`, or `does_not_defend` must name the pinned version with a tracker.

Real-tree mutations in a sandbox now red; the unmutated tree is green (82/82). Runtime routes a static guard cannot see
(Doppler `INNGEST_SDK_URL` / `INNGEST_SERVE_ORIGIN`, a second `serve()` handler, a hand-run `createApp`) are named in the
row's `does_not_defend`, with the fact that the probe field showing them has no alert.

## Key Insight

When a guard reuses an existing predicate, write down which way that predicate fails on an unknown input, and check that
it is the safe direction **for the new caller**. A default that is conservative in one caller is permissive in a caller
whose pass and fail are swapped. A guard that ties two artifacts together must couple them in both directions and read
every hop the value travels, not only the file where it is declared.

The same session produced a second instance of a known class: a legal-record sentence ("each PUT returns public function
metadata, with no user content and no key material") was copied from the #10538 issue body. The pinned SDK
(`inngest` 4.26.0, `InngestCommHandler` `introspectionBody`) returns `event_key_hash` and a signing-key-hash prefix under an
in-band sync. The CLO agent blocked on it. A sentence inherited from an issue reads as established because it was
established somewhere else; check it against the code that is pinned now.

## Session Errors

1. **A plan edit script failed on an indentation mismatch** (forwarded). Recovery: fixed and re-run. **Prevention:** none needed; one-off.
2. **The sharp-edges catalogue (~280 KB) did not fit in context** (forwarded). Recovery: applied by keyword search. **Prevention:** search the catalogue by the plan's nouns rather than loading it whole.
3. **deepen-plan ran a targeted subset of agents** (forwarded). Recovery: disclosed in session-state. **Prevention:** none; a recorded scope choice.
4. **CLO BLOCKED the pre-merge read (B1 cadence sentence unscoped to v1.45.1; B2 addendum attributed the public sdk_url to a comment instead of a configuration read).** Recovery: both fixed as worded (2de6f761df). **Prevention:** label every claim measured / inferred / configuration read at the moment it is written.
5. **The affected-gate `--print-selection` preview hung for more than 7 minutes.** Recovery: killed own processes, ran the gate directly under setsid. **Prevention:** run the gate directly and read `.soleur/runs/affected-gate.rc`; do not wait on the preview.
6. **The affected gate exited 1 on suites unrelated to the diff (kb-semantic AT4, pencil-adapter).** Recovery: re-ran the web-platform failures in isolation (168/168), confirmed main CI green. **Prevention:** none; environment contention.
7. **`git stash list` was chained into diagnostic commands twice and the hook blocked both.** Recovery: re-ran without it. **Prevention:** already hook-enforced (`guardrails:block-stash-in-worktrees`); never put `git stash` in a compound command in a worktree.
8. **The guard was narrower than its stated property (four narrowings above).** Recovery: guard rework, 46 review findings fixed inline. **Prevention:** route the reused-predicate and both-directions rule to `plan-sharp-edges.md` (done in this PR).
9. **"Live since (measured …)" in the ledger overclaimed; the CLO's B2 fix had been applied to the addendum only.** Recovery: the ledger now says "inferred from a configuration read". **Prevention:** when a ruling corrects a claim, grep every artifact carrying the same claim's subject (the correction-sweep rule in compound Phase 0.5).
10. **A legal sentence inherited from the #10538 issue body was false against the pinned SDK; CLO BLOCKED a second time.** Recovery: rewritten as worded by the CLO in the addendum, ledger and plan (c6e99f3dec). **Prevention:** covered by compound's "framing inherited from a sibling artifact" bullet; check payload claims against the pinned code.
11. **A Python edit script's own assertion was over-broad and aborted before writing.** Recovery: dropped the assertion. **Prevention:** none; one-off.
12. **A slice edit duplicated a closing `});`, failing the TypeScript transform.** Recovery: removed the duplicate. **Prevention:** re-run the suite immediately after every scripted source edit (done; caught at once).
13. **`tsc --noEmit` aborted with an out-of-memory core dump on the default heap.** Recovery: `NODE_OPTIONS=--max-old-space-size=8192`. **Prevention:** typecheck apps/web-platform with the larger heap locally.
14. **Two `.ts` test files were run with `bash`.** Recovery: re-ran with `bun test` (76/76). **Prevention:** dispatch by extension.
15. **The user-impact reviewer was spawned on an `aggregate pattern` plan, outside its trigger tier.** Recovery: it ran the enumeration anyway and found two real gaps. **Prevention:** none; the brief asked for it.

## Tags

category: test-failures
module: apps/web-platform/test/seo-config-rules.test.ts
