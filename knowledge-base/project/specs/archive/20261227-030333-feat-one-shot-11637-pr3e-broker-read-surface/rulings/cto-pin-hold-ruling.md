# CTO ruling: merge while main pins v0.56.0 (2026-12-26)

Applies only if the owner lifts the merge condition of the brief. Given on the report that no published iron-proxy release meets the CVE bar.

**Ruled by CTO agent, 2026-12-26: yes, if the owner lifts the condition, merging #14745 whole while main pins v0.56.0 is technically sound - E15 wanted proof on the shipped binary, and v0.56.0 is that binary.** It is already baked into the image on main, so this PR adds no exposure to its CVEs while the flag is 0. M1's upgrade refusal covers its WebSocket hole. This proves nothing for a later version. "Flag 0 everywhere" is your statement; the attestation re-reads it.

**1. Amendments**
- **E15/N12:** merge needs #14744 on main, main merged here, and `egress-chain-measure.yml` green on the **final** head, all rows run, on the binary main pins. Run 52004881350 counts only if `ddf7db9d36` stays the head.
- **E16:** stays one PR; the "M1 and E13 alone" split is not used.
- **CLO:** L13 and the round-2 order also require #14436 on main. The CLO must amend both before attesting; I cannot. L13 already re-opens on another version, so the re-pin gets its own re-screen.

**2. Moves out**

*Re-pin PR (#14436):*
- all probe and session rows green on the new binary, including `replace-*`, `replace-host-spelling`, `upgrade-relay` and output scrub
- `require_tls` rendered on every rule, with its test (guard 2 row 6)
- if a Guard 1 row fails: E7's fallback, in that PR
- version text in ADR-325, `model.c4` and code comments; CLO re-screen

*#13946, blocking any flag-on, Jikigai's own workspaces included:*
- re-pin merged on a release that meets the CVE bar, never v0.56.0
- its measurement run green on the commit to be deployed
- CLO re-attestation; B-2 on the deployed versions

**3. Changes in this branch**
- **ADR-325 "Not proven yet":** replace "must pass on that version before merge" with "proven on v0.56.0, the pinned version; must pass on any new pin before that pin merges, and before flag-on".
- **Acceptance criterion 2:** "on the pinned iron-proxy binary".
- **Criterion 16:** drop #14436 and the `! grep v0.56.0` command; require #14744 plus the green final-head run.
- **Phase 9 steps 1 to 3 and task 9.1:** same wording. Guard 2 row 6: "moved to #14436".
- **`decision-challenges.md`:** record the owner's answer as an operator row, and amend the E15/N12 row.
- **Guard:** mostly there. The workflow already triggers on the provenance file, fetch script, cosign env and Dockerfile. Guard 4 in `iron-proxy-image-pin.test.ts` already goes red on a new digest, but its message speaks of the retired spike. Rename it and add a measured-run constant beside the digest, with the failure text "re-pin: run every probe and session row on this binary, then update digest and run id". Assert the four trigger paths there if no test does. The workflow is not a required check, so #14436's merge gate must also query the run's conclusion for its head.

These edits, except the test, are text. The test edit triggers no measurement run by itself: dispatch one on the final head.

**4. Cost of holding**
- No date exists, so the hold is open-ended.
- The branch changes 97 files. In the last 14 days, 69 commits on main touched 66 of them.
- Each merge of main that touches the measured paths needs a new run, and possibly a new review and attestation.
- You report about 30 files overlapping with #14747: whichever lands second resolves them, in security code.
- Holding also delays the re-pin's own test: its rows for the path rules exist only here.
- Benefit of holding: none in production while the flag is 0. What it buys is one attestation instead of two.

**Dissent:** none. **Unverified:** the peer session's CVE finding and its source comparison; neither carries this ruling.

**Operator only:** lifting "do not merge before that update is on main".
