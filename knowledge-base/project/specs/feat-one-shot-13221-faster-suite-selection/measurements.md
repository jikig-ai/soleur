# Measurements: feat-one-shot-13221-faster-suite-selection

Merge base of the branch at the time of writing: `a88c5da681d2ca6a5de550eb28f9d2ba546e8eeb`. All local runs are capped at one core and 1.5 GB.

## Failing tests before the change (tasks 1.2 to 1.5)

Run on the unchanged runner and cache lib.

| Suite | Rows that fail | Result |
|---|---|---|
| `scripts/test-affected-derive-cache.test.sh` | T13b, T13c, T13d-2, T13d-3, T13d-5, T13d-6, T13d-7 | 23 of 30 pass |
| `scripts/test-affected-derive.test.sh` | W1 to W6, N14 | 157 of 164 pass |

Trace lines at N and 2N: variables 8,717 and 26,957 (3.1x), memo 22,298 and 76,988 (3.5x), store 638 and 1,238 (1.9x).
