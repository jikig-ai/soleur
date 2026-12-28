# Decision challenges: iron-proxy follow-ups (#14828)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| A package deleted for an unknown reason | technical | Ruled by CLO agent, 2026-12-27: an unknown reason counts as public, so the CLO ruling (L6 (b), R-L8) comes before any write to GHCR - carried forward from #14828 with its wording unchanged |
| A re-run after the package was deleted | technical | Ruled by CLO agent, 2026-12-28: add, reworded - a go given before the package was deleted does not cover a write after it; a new run needs the deletion check and a new go |
| Case 1 when the run did not read the package | technical | Ruled by CLO agent, 2026-12-28: add, reworded - case 1 may be used only when the run read the package's visibility; possible tamper keeps its priority |
| What is recorded on #14436 | technical | Ruled by CLO agent, 2026-12-28: add, reworded - an unknown reason is recorded like a public one, and the ruling is recorded before anything is written to GHCR |
| A `public` reading in case 4 and steps 3 and 4 | technical | Ruled by CLO agent, 2026-12-28: add in all three places - it always goes to the last section, and in step 4 nothing more is copied |
| The longer path of a never-published candidate | technical | Ruled by CLO agent, 2026-12-28: leave - flow only, both paths still meet the ruling before any write to GHCR; note it on #14436 |
| The deletion check had nothing to check | technical | Ruled by CLO agent, 2026-12-28: change (in the review) - read the package with an owner's token before the go and before a re-run of the publishing job; a 404 with that token means deleted |
| A run that still waits for its click when the package is deleted | technical | Ruled by CLO agent, 2026-12-28: change (in the review) - cancel every run that has not ended; the old go does not cover it. Accepted risk: a deletion during the wait that nobody notices before the click |
| Order in case 4, the way into the last section, where the ruling is recorded, step 3 with no copy at zot | technical | Ruled by CLO agent, 2026-12-28: change (in the review) - four small texts |
| `reason=incomplete` on a never-published candidate | technical | Ruled by CLO agent, 2026-12-28: leave (in the review) - the line's own instruction wins and names the tamper case |
| HTTP 404 with a known reason other than "public" | technical | Ruled by CLO agent, 2026-12-28: change (in the review) - no ruling is needed, but the pin's copy is restored first |
| Access missing, and any other answer in case 4 | technical | Ruled by CLO agent, 2026-12-28: leave (in the review) - nothing is written and the reader reaches the right step |

The sentences of 2026-12-28 go beyond the wording quoted in the issue; the quoted wording itself is unchanged. No open owner decision. The first publishing run needs the owner's go; it is not part of this pull request.
