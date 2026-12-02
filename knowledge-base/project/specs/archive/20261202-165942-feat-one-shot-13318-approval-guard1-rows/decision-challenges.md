# Decision Challenges — feat-one-shot-13318-approval-guard1-rows

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 whether #13318 passes its critical-path go/no-go condition | technical | Ruled by CTO agent, 2026-12-02: GO under the forecast branch — approval is not the umbrella critical path in the fresh sample, but its 1185s minimum already exceeds the 900s merge-queue goal and it binds once the latest test-scripts leg improves by more than the observed 264–475s margin. The plan must not claim immediate umbrella p90 improvement. |
| T2 arm count and initial contiguous ranges | technical | Ruled by CTO agent, 2026-12-02: use three arms `1-148`, `149-241`, `242-374`; two arms can exceed 900s on the slow sample and four arms buy little wall-clock for another runner plus duplicated setup/control cost. |
| T3 matrix topology | technical | Ruled by CTO agent, 2026-12-02: keep one `test-webplat-mutations` job and add rows-aware matrix entries rather than a separate job name, subject to verifying that no ruleset requires an expanded matrix-child context. |
| T4 control-file scope per arm | technical | Ruled by CTO agent, 2026-12-02: run all control files in every arm; the measured 28–51s saving from selective controls is not binding and the row-to-control selection map adds a vacuity risk. |
| T5 correctness constraints for the split | technical | Ruled by CTO agent, 2026-12-02: impose matrix expansion, contiguous tiling, per-arm execution accounting, stable row order, exact arm-set aggregation, per-arm markdown-only green skip, rows-aware artifact/concurrency identity, timeout tightening, runner-pool measurement, and same-SHA equivalence proof. The advisor's shorthand `killed equals executed` is interpreted as `killed equals selected must-kill rows`, because this battery intentionally has equivalent and residual survivors. |
