## Guard mutation rows (applied by hand, 2026-12-11)

Each row edits the shipped file, runs the named suite, restores the file. RED = the suite failed as the row expects.

| Guard | Row | Mutation | Suite | Result |
|---|---|---|---|---|
| 1 | 1, 7 | drop the `age_r` hash comparison | admin-cli.test.js | RED (2 fail: substituted age_r; newline exact hash) |
| 1 | 2 | hash `age_r.trim()` | admin-cli.test.js | RED (1) |
| 1 | 3 | `--expect-age-r-sha256` optional in parseArgs | admin-cli.test.js | RED (2: parseArgs exit 64; subprocess exit 64) |
| 1 | 4 | decrypted-R compare after `write()` | admin-cli.test.js | RED (1) |
| 1 | 5 | keyward `r_sha256` back in the message | admin-cli.test.js | RED (1) |
| 1 | 6 | core skips comparisons when `expect*` undefined | admin-cli.test.js | RED (1) |
| 2 | 1 | drop the `pinned_ipv4` compare | admin-cli.test.js | RED (3) |
| 2 | 2 | loose `window_not_after` compare | admin-cli.test.js | RED (2) |
| 2 | 3 | print the POST response before the status read | admin-cli.test.js | RED (8) |
| 2 | 4 | skip verification when status throws | admin-cli.test.js | RED (1) |
| 2 | 5 | return at the first matching field | admin-cli.test.js | RED (6) |
| 3 | 1 | skip F1 | admin-cli.test.js | RED (2) |
| 3 | 2 | rename before the deployed-key status | admin-cli.test.js | RED (9) |
| 3 | 3 | `rename(k, k.old)` instead of link | admin-cli.test.js | RED (3) |
| 3 | 4 | unrelated `.old` accepted as resume | admin-cli.test.js | RED (3) |
| 3 | 5 | rotationMode normal when nothing matches | admin-cli.test.js | RED (2) |
| 3 | 6 | F1 covers only the full key | admin-cli.test.js | RED (1) |
| 3 | 7 | promote after smoke | admin-cli.test.js | RED (2) |
| 3 | 8 | statusJson falls back to `.new` | admin-cli.test.js | RED (1) |
| 3 | 9 | rotationMode ignores the lock `.new` | admin-cli.test.js | RED (1) |
| 3 | 10 | lost-key promote as link + unlink | admin-cli.test.js | RED (2) |
| 3 | 11 | no-change rotation straight to smoke | admin-cli.test.js | RED (1) |
| 3 | 12 | normal-mode AppliedError text in rotation mode | admin-cli.test.js | RED (3) |
| 3 | 13 | `.old` refusal before the in-flight check | admin-cli.test.js | RED (1) |
| 3 | 14 | pre-apply loads `admin-full.key` in rotation mode | admin-cli.test.js | RED (1) |
| 3 | 15 | retry count 5 | admin-cli.test.js | RED (1) |
| 3 | 16 | non-signature 401/403 retried | admin-cli.test.js | RED (3) |
| 3 | 17 | exhausted retries say "deploy first" | admin-cli.test.js | RED (1) |
| 3 | 18 | rotation smoke without `retrySignature` | admin-cli.test.js | RED (2) |
| 4 | 1 | check (6) reads the first step ceiling (no sum) | main-health-monitor-workflow.test.sh | RED (6-C1, 6-C3) |
| 4 | 2 | suite ceiling = first step ceiling (not `id: suite`) | main-health-monitor-workflow.test.sh | RED ((6): test-bun suite 5 < floor) |
| 4 | 5 | M12 positional again | main-health-monitor-workflow.test.sh | RED (PAR-M12 did not land) |
| 4 | 6 | stale_paths ignores setup-go | main-health-monitor-workflow.test.sh | RED (PAR-M12b survived) |
| 4 | H1 | M12 returns True without editing | main-health-monitor-workflow.test.sh | RED (did not change either document) |
| 6 | 1 | readResponse without sanitizeRemote | admin-cli.test.js | RED (1) |
| 6 | 2 | window prints `pinned_ipv4` without its type check | admin-cli.test.js | RED (1) |
| 6 | 3 | sanitizer strips C0 only | admin-cli.test.js | RED (4) |
| 6 | 4 | home accepts 0755 | admin-cli.test.js | RED (4) |
| 6 | 5 | classifyKey without assertKeywardHome | admin-cli.test.js | survived first, RED (1) after bedf5b5a8b added a no-key 0755-home case |
| 6 | 6 | readSecretFile drops the uid check | admin-cli.test.js | RED (1) |
