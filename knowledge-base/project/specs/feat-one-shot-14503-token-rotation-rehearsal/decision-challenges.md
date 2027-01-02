# Decision Challenges

| Item | Class | Ruling |
|---|---|---|
| Past UTC literal for `previous_client_secret_expires_at` (`"2027-01-01T00:00:00Z"`) in rehearsal PR | taste | Set to 1 day before rehearsal date (2027-01-01T00:00:00Z) — strictly in the past per runbook §3.2 and valid RFC3339 `YYYY-MM-DDTHH:MM:SSZ` literal per `runner-closed-sets.sh` |
| Attended post-merge `runner_apply token-rotation --apply <plan>` execution | operator (production-mutating) | Operator-authorizes: post-merge apply replaces a live Access service token secret; runs only after PR #15156 merges and owner names the exact `--apply` command (tracked on #14503) |
