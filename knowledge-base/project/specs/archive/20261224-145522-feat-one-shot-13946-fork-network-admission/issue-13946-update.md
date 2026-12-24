# Prepared text for #13946 and #14393

Apply at ship. `<PR>` is this branch's pull request.

## #13946 item 4: replace the last two sentences

Old: "Record only the outcomes, the run id and the date. If any read succeeds, fix it before the flag goes on."

New:

> Record only the outcomes, the run id and the date. **Update 2026-12-24:** the public pair was measured (run 51468034918, `no_token_delta`), and the founder decided not to measure a private pair. The broker mint assumes that a read across a private fork network succeeds. It refuses any private repository that is a fork, has forks or allows forking (`<PR>`, ADR-325 amendment of 2026-12-24). Once `<PR>` is live in production, this closes FR-S2 for State B by decision and control, not by measurement.

## #13946 "FR-S2 checklist": replace the "Blocking: FR-S2 private pair" line

Do not tick the old line as measured. Replace it with:

> - [ ] **Blocking before any flag-on, dev included: fork-network admission check live in production (`<PR>`).** It replaces the private-pair measurement (founder decision and CTO ruling, 2026-12-24) and covers State B only. CLO L9b screened the measurement only and lapses unused.
> - [ ] **Blocking before the prd flag goes on:** one brokered dev session is admitted on an organization repository confirmed private, not a fork, with zero forks and forking off. It uses an App installation that already exists: no install or repository change. Evidence: the "Minted scoped installation token" log line. This proves that GitHub's reply for a private repository carries `allow_forking`; until now only a public reply was measured. If the session is refused with `repository-fork-fields-missing`, or dev has no such installation (not checked), this line stays unmet, the prd flag stays off, and the CTO rules again.
> - [ ] **PR 2: retire the FR-S2 probe.** Only after the check is live: run `scripts/fr-s2-fixture-bootstrap.sh retire`, then delete the workflow, both scripts and the suite, and restore TR4 to zero binders. Keep the fork. Includes TS-7, TS-8 and the TR4 file split from #14393. Also tidy the runbook's missing-field exception and lookup (review P3s): keep "resolve the Sentry issue after triage; never archive it" in force there, point the exception to the lookup and say the missing field is not logged, name a change to our own reply schema as a third cause, say the lookup reads the newest event only and that its time should match the page, and add `--redact`.
> - [ ] **PR 3: test-helper fix.** TS-E1, FR1-3 and FR1-5 from #14393.
> - [ ] **Blocking before any flag-on, dev included (CLO, 2026-12-24):** correct the B-11 internal notice (s.1.1, s.1.4). It says allowlisted private repositories can be read with the token, which is false for those the check refuses. Correct it before anyone receives `b11-v1`; if someone already has, the CLO rules on a new version.
> - [ ] **Blocking before any flag-on, dev included (CLO, 2026-12-24):** amend DPIA memo section 15 item 10 with the fork-network condition.
> - [ ] **Before State C (CPO):** decide how customers whose private repositories are forks, have forks or allow forking are told before they connect that `git` and `gh` will be refused, and whether that refusal still stands, using a count of affected connected repositories and covering repositories whose forks were deleted.
> - [ ] **Before State C (CTO):** rule again on the residuals in the ADR-325 amendment, including the tokens the check does not cover: the flag-off session token, the platform tools and host-side git.
> - [ ] **When the prd flag goes on:** say who reads the non-paging `chain-refused` issue (`stage: repository-fork-network`), and how often.

PR 2 replaces the "End of life, when item 4 closes (both pairs)" line; remove that line. Keep the `expires_on: 2027-03-17` line and the iron-proxy re-pin line unchanged.

## #14393: add a comment

> The private-pair PR named as this issue's trigger will not be built (founder decision, 2026-12-24; see #13946 item 4). The items split as follows: TS-7, TS-8 and the TR4 file split go with PR 2, which retires the probe. TS-E1, FR1-3 and FR1-5 go with PR 3. Findings that concern only the probe's own scripts and suite end when PR 2 deletes them. PR 2 must not merge before the admission check is live.
