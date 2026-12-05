# Decision challenges: feat-one-shot-r2-soleur-token-expiry-13505

Ref #13505. Plan: `knowledge-base/project/plans/2026-12-05-chore-r2-soleur-token-expiry-followthrough-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Probe date logic: in-probe 30-day window (exit 2 before 2027-01-31, clock override, exit 3 on bad clock) vs unconditional exit 5 gated by `earliest=2027-02-01` | technical | Ruled by CTO agent, 2026-12-05: unconditional `exit 5`, no date guard, like `legacy-cf-final-charge-13198.sh` - the runbook's "pin the window" rule covers probes that can exit 0 and close the tracker; this one never exits 0, so an edited `earliest=` can only make it warn sooner. |
| Message after the expiry instant: distinct EXPIRED wording vs one fixed message | technical | Ruled by CTO agent, 2026-12-05: one fixed message every day - the probe has no clock; the message states the fixed date both ways (re-mint before 2027-03-02; from that date every default push-apply plan, its manual rerun and the scheduled drift plan fail). |
| Update the "monitored nowhere yet" comment in `apps/web-platform/infra/variables.tf` in this PR | technical | Ruled by CTO agent, 2026-12-05: leave it - any merge under `apps/web-platform/infra/**` starts a production apply, which a comment fix does not justify; the #13505 drift-coverage PR updates it. |
| Retirement and re-mint path in the probe header | technical | Ruled by CTO agent, 2026-12-05: two triggers - on re-mint, one PR updates the recorded expiry (message + header) and the directive's `earliest=` (new expiry minus 30 days); when #13505 closes, remove the label first, then delete every RETIREMENT site. |
| Template: arm-token-revisit-12229 (brief's named model) vs legacy-cf-final-charge-13198 (input-free sibling) | technical | Follows from the Fork-1 ruling above: header/exit-contract shape from 12229, constant body and pinned-text suite from 13198 (no files to read, so 12229's file-member logic has no counterpart). |
| Suite registration (`scripts/test-all.sh` run_suite + incremental shard regen) though the brief says ~2 files | technical | Required by the orphan-suite rule in `scripts/test-all.sh` (an unregistered `.test.sh` never gates); same as both precedents. |
| Deepen review: suite design (simplicity "copy 13198, drop extra checks" vs test-design "13198 mutants were dropped, add date/credential rows") | technical | Resolved 2026-12-05 by merging both (no conflict on substance): copy the full 13198 battery incl. `latetrace`/`stray`, add `expiry` and `credread` rows, drop the separate source scan and the extra must-pass header row; adopt launcher PATH + empty-stderr. |
| Deepen review: message content | technical | Resolved 2026-12-05 (simplicity P2): drop bucket names and what-keeps-working from the pinned public message; #13505's body carries them. |
