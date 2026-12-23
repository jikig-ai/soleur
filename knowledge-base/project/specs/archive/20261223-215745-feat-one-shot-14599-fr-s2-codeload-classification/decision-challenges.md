# Decisions: FR-S2 codeload classification (#14599)

All five were ruled in one CTO spawn during planning. The plan's Design section applies them.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 which Location is accepted | technical | Ruled by CTO agent, 2026-12-23: accept exactly one Location equal to `$CODELOAD/<repo>/legacy.tar.gz/<sha>`, optionally with a query in a conservative charset, judged under `LC_ALL=C` - the path was exact in every measurement and a changed path reads inconclusive, never wrong. Dissent: this checks what was requested, not what came back, so it must not be called equal to the REST and git object checks. |
| T2 how non-200/404 answers read | technical | Ruled by CTO agent, 2026-12-23: inconclusive for a missing, repeated or refused Location, a second redirect, 403, 429, 5xx, transport failure and 200 without gzip; no extra retry and no second hop; the old 302 success arm is deleted and a non-zero curl exit reads 000 - only a 404 may be a deny. Dissent: one codeload blip may cost another approval. |
| T3 what the read line prints | technical | Ruled by CTO agent, 2026-12-23: `http=302 follow=<word> grant=<none or present>` (no `grant=` when nothing was fetched) from a closed vocabulary - a failed run names its cause, and `grant` settles the unmeasured App-token Location shape in the same approved run. Dissent: `grant` goes beyond the issue. |
| T4 how the URL reaches curl | technical | Ruled by CTO agent, 2026-12-23: one `anon_get` helper for both anonymous callers, URL through `--config -` - a private-pair grant would otherwise sit in the process list, and the one-anonymous-site pin keeps holding. Dissent: the existing anonymous leg gains nothing and its stub must change. |
| T5 codeload cannot show token_delta when the Location has no grant | technical | Ruled by CTO agent, 2026-12-23: state it in the script header, the plan and the #13946 comment, worded on `grant=none`, with no verdict change (superseded on that point by the next row) - `no_token_delta` stays true and the public pair cannot discharge FR-S2. Dissent: a reader of only the final line may credit codeload with evidence it did not give. |
| T5 amended after review dissent (architecture seat) | technical | Ruled by CTO agent, 2026-12-23: a codeload `token_delta` with `grant=none` becomes `inconclusive`, in `measure_shape` - both deciding requests were anonymous, so the result cannot show a token effect; it still exits 1. Dissent: a real anonymous exposure on one codeload path would read only `inconclusive`; the read lines still show it. |

## Review notes

The advisor consult asked for a redacted fingerprint of a refused Location and one retry on a codeload 5xx. Neither was applied: T3 closes the printed vocabulary and T2 rules out a new retry. The simplicity seat asked to merge the three `location_*` words and drop `200_not_gzip`. Not applied, for the same reason (T3).

> **Correction, 2026-12-23 (verifier seat).** Two sentences written with the T5 amendment say too much; the ruling and the code are unchanged.
>
> - "it still exits 1": before the amendment that case exited 2, and a run still exits 2 when another shape reads `token_delta`.
> - The plan's outcome table says codeload prints `token_delta` only with `grant=present`. A direct API 200 with a gzip body has no `grant=` field and can also read `token_delta`. Read it as "never with `grant=none`".
