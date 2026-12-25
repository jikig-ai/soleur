# Decision challenges: feat-one-shot-14460-worker-runner-residuals

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Q1a. When an acknowledged purge receipt is kept (DI-4) | technical | Ruled by CTO agent, 2026-12-25: keep it against an unacknowledged write only when the tombstone is readable, hash-matched, has a finite `erasedAtIso`, and `erasedAtIso <= prior.lastAt`; otherwise the new write wins - losing an acknowledgement is safe, hiding an unacknowledged erase is not. |
| Q1b. Conditional put (DI-4) | technical | Ruled by CTO agent, 2026-12-25 (changed after plan review): one read, decide and conditional put, then throw; `etagMatches` or `etagDoesNotMatch: "*"`; a separate port method - the Workflow step already retries 5 times by default and reads again. First ruling: a loop of 3 rounds. Flips back to a loop if the step ever gets a config with fewer retries. |
| Q1c. Event when the stored receipt stays acknowledged (DI-4) | technical | Ruled by CTO agent, 2026-12-25: `runner_purge_unacknowledged` still fires at `error`, with `extra.storedResult` - that instance really got no acknowledgement. |
| Q2. Atomic git writes (DI-5) | technical | Ruled by CTO agent, 2026-12-25: one temp-then-rename helper, no fsync - the workspace is a tmpfs. Flips to fsync if a workspace moves to a persistent disk. |
| Q3. Callback send cap (PERF-1) | technical | Ruled by CTO agent, 2026-12-25 (confirmed after plan review): FIFO abortable semaphore of 8 (`2 * ADMISSION_CAP`) - `maxSockets` would wait after signing and use up the send timeout. Dissent: 4 is defensible, nothing measured separates them. |
| Q4. Backoff after a restart (PERF-1r) | technical | Ruled by CTO agent, 2026-12-25 (changed after plan review): derive it in `deliver()` as `now - (row.completedMs ?? now)`, no option and no wiring - simpler, and a dropped option cannot fail silently. First ruling: a seed option passed by recovery. |
| Q5. Retry log sampling (PERF-1r) | technical | Ruled by CTO agent, 2026-12-25 (changed after plan review): count per reason in a `Map` local to `deliver()`, log the 1st and every 20th; leave the mount check of `server.ts` as it is - the shared helper's contract no longer changes. First ruling: fold the mount check in. |
| Q6. Separators in canonical fields (S-01) | technical | Ruled by CTO agent, 2026-12-25 (changed after plan review): the verifier returns `invalid_signature` for method, path and domain; the builder does not throw - the verifier check is complete on its own. First ruling: the builder throws too. Dissent: a future caller bug shows as a remote refusal. |
| Q7. Privacy golden vectors (A5) | technical | Ruled by CTO agent, 2026-12-25 (changed after plan review): one vector (erase) in the same file, 17 to 18 - both routes sign through one function. First ruling: two vectors. Flips if a route gets its own signing code. |
| Q8. Duration rows (GH-5) | technical | Ruled by CTO agent, 2026-12-25: no table change in this PR - rows exist, and a measured price gives the same 300 s bound. The full regeneration must merge before the next PR that edits `runner-scripts.test.sh`, because that suite took 465.6 s locally. |
| Q9. Anchors (CV4-1) | technical | Ruled by CTO agent, 2026-12-25: anchor `SEGMENT_ID_RE`, `PRIVACY_HMAC_DOMAIN` and the `direction:` assertion - all three pass today on a commented-out line. |
| Q10. Import scan and tsconfig (A1, TS-2) | technical | Ruled by CTO agent, 2026-12-25: accepted; refuse unquoted `import(`, `require(` and `createRequire`; pin tsconfig coverage by what Node runs - closes the accidental case without a parser. |
| Q11. ADR record | technical | Ruled by CTO agent, 2026-12-25: one short ADR-352 addendum with three points (A10, D5 callbacks, D4) - these change what the ADR states. |
