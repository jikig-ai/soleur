# Decisions: preflight web-2 replace after the rehearsal (#14586)

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| Telling another web host's replace or birth from web-2's | technical | Ruled by CTO agent, 2026-12-27: count every web-host apply as web-2's and say so in the evidence - the API carries no key, and a log parser would only save one read-only rehearsal; it can give a false `bad`, never a false `ok` |
| A cancelled bastion replace job | technical | Ruled by CTO agent, 2026-12-27: `bad` unless its apply step is `skipped`, or it has no steps and no runner (never started) - a cancelled apply may have destroyed the bastion, and boot-verify does not run on a cancel |
| A cancelled bastion job with a runner and no steps (1 of 328 cancelled jobs) | technical | Ruled by CTO agent, 2026-12-27: `bad` - missing steps do not prove that nothing ran |
| Which job conclusions `_live_load` looks at | technical | Ruled by CTO agent, 2026-12-27: key on the apply step, not on `cancelled`; a success or failure job that applied without a boot-verify line is also `bad` - a runner can die mid-apply |
| `_live_load` reads only the latest attempt | technical | Ruled by CTO agent, 2026-12-27: read every attempt in this PR - a "Re-run" click on a cancelled replace would otherwise hide it |
| How `_live_load` reads every attempt | technical | Ruled by CTO agent, 2026-12-27: its own `_api` read, `_jobs` untouched - shared code stays alone for the #14706 merge, and an all-attempts list stays out of a cache file other items can read |
| A bastion job list shorter than its `total_count` | technical | Ruled by CTO agent, 2026-12-27: `unverified`, as in the git-data check, and a missing `total_count` is an error too - a missing bastion job would otherwise be passed over |
| Which jobs the web half of the workflow pin covers | technical | Ruled by CTO agent, 2026-12-27: only jobs that name `hcloud_server.web` itself - the plan gates of the push apply and `apply-deploy-pipeline-fix` refuse a host create |
| Reboots of git-data or web-2, and hosts changed outside the workflow runs | technical | Ruled by CTO agent, 2026-12-27: state them in the header - a reboot keeps host, disk and key |
| The push apply's second plan has no host-create check | technical | Ruled by CTO agent, 2026-12-27: separate hardening, not this PR; the plan leaves it as a comment on #14586 |
| A bastion job that lists only the "Set up job" step | technical | Ruled by CTO agent, 2026-12-27: "never ran" only when that step is `cancelled`; any other set-up conclusion is `bad` - a job stopped inside set-up cannot have reached its own steps, other short lists may be incomplete |
| A bastion replace run that has not finished is not in `_live_load`'s list | technical | Ruled by CTO agent, 2026-12-27: accept, limit Guard 2 to completed runs and name both effects in the header - `staleness_tuple` and `f7_no_inflight` stop the act meanwhile |
| Step names in `GD_Q`: a map per job, or one list | technical | Ruled by CTO agent, 2026-12-27: one shared list of the three apply step names in `GD_Q`, and `gd_pin` counts the steps that match any of the three and requires exactly one in each of the four jobs - today each job has exactly one, a second match already reads `unverified`, and a map would only help if a job's step took another job's step name |
| Number of new test rows | technical | Ruled by CTO agent, 2026-12-27: 10 new script runs, rows A to H plus I and J, and the changed rows as planned, not about 26 - two single edits, dropping the `total_count` type check in `BR_Q` and dropping the `^` in the `jb` match, pass rows A to H; each edit in the matrices is still made once on a scratch copy |
