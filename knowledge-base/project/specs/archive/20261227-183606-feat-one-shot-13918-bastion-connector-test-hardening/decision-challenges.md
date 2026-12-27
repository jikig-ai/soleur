# Decision record: bastion connector test hardening (#13918)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| 4-metrics: ship the connector metrics now or defer | technical | Ruled by CTO agent, 2026-12-27: defer to a #13918 comment, deliver with the next planned bastion replace, gate #12868's after-read on it - it edits live bytes, and the counters have no hostname label and are zero at start-up. The comment must say the gap is still open |
| 6-sandboxing: scope of unit hardening | technical | Ruled by CTO agent, 2026-12-27: pin the four existing directives (once each, exact value, inside `[Service]`), defer any new directive - no test starts the real cloudflared under the unit, so a too-tight directive would first fail on the live replace |
| 8-retries: retry the guard's reads | technical | Ruled by CTO agent, 2026-12-27: add `--retry 2 --retry-max-time 60` to both reads, never `--retry-all-errors`, with real-curl rows for 503-then-200, persistent 503 and a cut 200 body - no path was found where a retry turns a bad response into a pass |
| 7-F8-23: fold both rows or one | technical | Ruled by CTO agent, 2026-12-27: fold F8-24 only and delete `r_f824` - F8-23 passes expected holders 2 and is the only row that kills guard mutation G4-M2 |
| 3-match: exact or substring match in C1 | technical | Ruled by CTO agent, 2026-12-27: exact equality through a new predicate mode, no whitespace stripping, harness error over 200 bytes - a substring stays green on an extra origin or trailing text |
| 3-unit: probe parity row design | technical | Ruled by CTO agent, 2026-12-27: adopt, with both prototype faults as permanent mutants, non-empty floors, handshakes checked by content and fakes that refuse unexpected argv - the probe can print `ok` with wrong dials |
| skip-apply: use `[skip-web-platform-apply]` on the merge | technical | Ruled by CTO agent, 2026-12-27: do not use it - it does not stop the web app release and it breaks a preflight item; check first that the newest push apply converged |
| Merge of PR #14800 | operator (production-mutating) | Not authorized yet. Any file under `apps/web-platform/**` makes the merge redeploy the web app to production and run the routine infrastructure apply (expected: no changes). It does not replace the bastion. Recorded under `## Operator Holds` in the plan |

## Dissents recorded by the CTO agent

- 4-metrics: until it ships, a bastion connector that serves nothing could pass an after-read.
- 6-sandboxing: the root id oneshot stays unsandboxed.
- 8-retries: the census is read before Sentry, and retries can widen that existing gap to about a minute.
- skip-apply: such a redeploy is routine for every merge of this kind, but the brief's words "the merge itself must not cause a
  production act" still cover it, and the CTO agent cannot waive them.

## Review findings that touch a ruling

- 3-unit: the simplicity reviewer showed that `main` already catches both mutants the CTO made permanent. The egress lint rejects the
  split row and the connector suite rejects the non-global `sed`. Kept, because the ruling is binding and they are cheap. The mutant
  nothing catches today, origins joined without a space, was added first. Measured: that render passes the egress lint.
- 8-retries: the reviewers asked to cut the 401 rows, which the ruling never required. Cut. They also found that removing the
  Sentry read's shape check is only visible on a `{"data":{}}` body. Added.

- 8-retries, code review: a restart of the bastion's connector between the census and a retried Sentry read turned a refusal into a
  PASS. The retries stay as ruled. The guard now reads the clock before the census and refuses an id sent at or after it.
- 6-sandboxing, code review: a `+` prefix, a second `User=`, `ReadWritePaths=`, a line continuation or a boot command could undo the
  four pinned directives. Rows added. They only assert on the current unit, so no directive is added to it.

## Follow-up suggested, not filed

- `web-platform-release.yml` has no path exclusion for `apps/web-platform/infra/`, so test-only infrastructure changes redeploy the
  web app. The CTO ruled this out of the PR because it changes the deploy gate.
