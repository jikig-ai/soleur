# Re-measurement 2026-12-25 (before any change)

Source: nine green merge_group ci.yml runs (51759120474 51779433388 51797463371 51801513619 51807096538 51811398841 51816113866 51821778827 51834174175; 51820590455 had no artifacts). Gate runs use the newest five. All output went to scratch.

## Heaviest suites and rows grown >1.5x and >10 s

```text
median9 committed label | per-run s (oldest..newest)
   1046     746 tests/scripts/registry-gate-mutation-battery | 1124 1046 817 1016 1142 749 1115 1114 733
    507     227 tests/scripts/argv-bearer-sweep | 528 469 510 507 466 476 534 600 471
    489     576 scripts/test-all-affected-b | 506 499 345 432 361 352 489 502 502
    485     509 scripts/jump-flip-preflight | 409 468 485 409 397 622 614 512 517
    395     392 plugins/soleur/test/monitor-pr-checks.test.sh | 397 396 393 397 392 395 394 392 396
    359     337 .github/scripts/test/run-all.sh | 351 359 445 279 278 462 441 379 276
    345     289 plugins/soleur/test/cloudflare-readonly.test.sh | 295 517 345 293 412 423 283 283 434
    294     279 plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh | 256 296 243 235 293 296 395 483 294
    292     306 scripts/lint-orphan-test-suites-mutations-b | 246 229 331 405 253 407 323 262 292
    289     363 plugins/soleur/test/ci-head-verdict.test.sh | 278 429 284 285 285 354 292 375 289
    278     255 .claude/hooks/hook-suite-dep-unresolved.test.sh | 274 254 302 317 276 318 308 278 265
    265     257 plugins/soleur/skills/launch-check/test/issues-resume.test.sh | 305 292 259 300 265 249 254 252 353
    235     206 .claude/hooks/pre-merge-rebase.test.sh | 226 206 249 270 228 272 252 235 216
    230     228 scripts/check-web-host-escrow-config | 226 277 200 225 230 237 272 176 234
    228     233 tests/scripts/cf-old-login-token-remint-bootstrap | 266 240 208 265 193 228 228 191 266
    224     278 .claude/hooks/git-commit-secret-scan.test.sh | 220 312 223 225 222 274 224 259 224
    223     159 tests/scripts/bastion-host-replace-workflow | 248 237 189 247 188 223 211 182 245
    212     147 tests/scripts/git-data-birth-readiness-gate | 167 187 168 214 212 243 251 245 210
    206     208 scripts/ci-push-dedupe | 166 186 164 206 192 239 248 238 212
    200     189 plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh | 207 201 183 191 184 185 200 203 204
    194     466 scripts/test-all-infra-coverage-notice | 194 220 161 182 200 186 215 149 202
    191      89 plugins/soleur/test/ready-ratchet-lane-fence.test.sh | 193 191 183 188 179 185 194 192 192
    180     221 scripts/lint-orphan-test-suites-mutations-a | 180 290 179 170 232 238 168 167 260
    174     108 scripts/pre-push-ratchet-lane | 166 212 174 158 191 199 156 155 185
    170     373 scripts/test-all-affected-d | 165 203 170 244 245 165 167 170 245
    169     115 plugins/soleur/test/sync-pr-behind.test.sh | 176 202 144 171 132 170 155 125 169
    167     259 plugins/soleur/test/destructive-command-guard-mutation.test.sh | 159 271 167 160 226 224 156 159 214
    166     167 tests/scripts/betterstack-roundtrip-latency | 166 166 166 167 166 168 170 168 166
    166     154 plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh | 173 170 155 176 158 160 154 166 186
    160     143 scripts/followthroughs/pr-battery-gate-saving-9323 | 165 163 140 151 134 143 160 164 163
    158     159 scripts/cf-tunnel-liveness-gate-mutations | 150 227 155 156 152 200 160 201 158
    154     174 plugins/soleur/scripts/delegation-verify.test.sh | 174 167 137 175 142 154 139 154 193
--- growth >1.5x and >10s
    507     227 measured tests/scripts/argv-bearer-sweep | 528 469 510 507 466 476 534 600 471
    191      89 measured plugins/soleur/test/ready-ratchet-lane-fence.test.sh | 193 191 183 188 179 185 194 192 192
    174     108 measured scripts/pre-push-ratchet-lane | 166 212 174 158 191 199 156 155 185
    113      41 measured plugins/soleur/test/pr-fanout-ledger.test.sh | 119 118 58 93 63 59 113 120 119
     95      28 measured plugins/soleur/test/r2-state-move.test.sh | 84 99 92 119 120 85 87 95 121
     73       2 floor scripts/sentry-events-dataset-pins | 73 72 63 73 72 97 96 102 58
     67       2 floor scripts/bootstrap-customer-github-app | 54 72 57 64 70 67 69 46 80
     61      35 measured tests/scripts/git-data-root-token-census | 71 71 32 55 37 33 61 71 70
     47       2 floor apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh | 12 10 14 16 50 60 53 49 47
     43      24 measured scripts/lint-encryption-posture | 51 49 33 40 34 37 43 50 49
     34       2 floor plugins/soleur/test/r2-p4-fence.test.sh | 32 41 31 33 35 34 40 28 35
     33       2 floor scripts/lib/test-selection-cache.test.sh | 33 33 34 33 33 35 34 34 33
     28       1 measured plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh | 31 30 25 31 23 28 27 22 31
     20       2 floor scripts/required-check-single-hop-14320 | 19 19 22 19 18 25 24 24 20
```

## Drift gate, heavy, newest five runs, no --allow-growth

```text
RUN_MODE heavy jobs=1 source=timings-dir files=15
ERROR: weight drift refusal — committed durations table exceeds thresholds vs merge-base:
  total measured weight 1643814ms → 2067671ms (+423857ms exceeds 10% of baseline)
re-run with --allow-growth to acknowledge (recorded via a # growth-acked= header stamp scoped to these violations)
source: dir:r51834174175,r51821778827,r51816113866,r51811398841,r51807096538
suites: 4 tabled (4 measured, 0 at floor 448176ms)  total: 2067671ms
  leg 1/3: 1114199ms (1114.2s)
  leg 2/3: 517354ms (517.4s)
  leg 3/3: 436118ms (436.1s)
spread: 678081ms (678.1s)
vs incumbent: 1 moved, 0 new, 0 no longer timed
rc=2
```

## Drift gate, light, newest five runs, no --allow-growth

```text
RUN_MODE light jobs=1 source=timings-dir files=60
ERROR: weight drift refusal — committed durations table exceeds thresholds vs merge-base:
  per-suite drift 'plugins/soleur/skills/verification-scaffold/test/generator.test.sh': 9726ms → 23818ms (>1.5x AND >10000ms delta)
  per-suite drift 'plugins/soleur/test/pr-fanout-ledger.test.sh': 40969ms → 113051ms (>1.5x AND >10000ms delta)
  per-suite drift 'plugins/soleur/test/r2-state-move.test.sh': 28236ms → 95163ms (>1.5x AND >10000ms delta)
  per-suite drift 'plugins/soleur/test/ready-ratchet-lane-fence.test.sh': 88614ms → 191944ms (>1.5x AND >10000ms delta)
  per-suite drift 'plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh': 1255ms → 26549ms (>1.5x AND >10000ms delta)
  per-suite drift 'scripts/infra-credentials-loader': 74884ms → 115904ms (>1.5x AND >10000ms delta)
  per-suite drift 'scripts/lint-encryption-posture': 24118ms → 43131ms (>1.5x AND >10000ms delta)
  per-suite drift 'scripts/pre-push-ratchet-lane': 107995ms → 184882ms (>1.5x AND >10000ms delta)
  per-suite drift 'tests/scripts/argv-bearer-sweep': 227198ms → 475566ms (>1.5x AND >10000ms delta)
  per-suite drift 'tests/scripts/git-data-birth-readiness-gate': 146505ms → 243399ms (>1.5x AND >10000ms delta)
  per-suite drift 'tests/scripts/git-data-root-token-census': 34932ms → 60688ms (>1.5x AND >10000ms delta)
re-run with --allow-growth to acknowledge (recorded via a # growth-acked= header stamp scoped to these violations)
source: dir:r51834174175,r51821778827,r51816113866,r51811398841,r51807096538
suites: 892 tabled (892 measured, 0 at floor 2055ms)  total: 16732673ms
  leg 1/12: 1424965ms (1425.0s)
  leg 2/12: 1396845ms (1396.8s)
  leg 3/12: 1378885ms (1378.9s)
  leg 4/12: 1375076ms (1375.1s)
  leg 5/12: 1372360ms (1372.4s)
  leg 6/12: 1416138ms (1416.1s)
  leg 7/12: 1374452ms (1374.5s)
  leg 8/12: 1418363ms (1418.4s)
  leg 9/12: 1361069ms (1361.1s)
  leg 10/12: 1388584ms (1388.6s)
  leg 11/12: 1403501ms (1403.5s)
  leg 12/12: 1422435ms (1422.4s)
spread: 63896ms (63.9s)
vs incumbent: 46 moved, 0 new, 0 no longer timed
rc=2
```

