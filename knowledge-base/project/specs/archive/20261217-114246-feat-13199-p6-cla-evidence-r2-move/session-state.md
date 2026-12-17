# Session state — #13199 P6 review (PR #14284)

panel_sha: d7f5daa2bd574f006426ca4f00ea7bbd3ca004cf
tier: single-user incident; class: code; seats 13/13 returned (canary denied, guard active)

## Dedup ledger (round 1)

| Key | Sev | Seats | Disposition |
|---|---|---|---|
| runbook Step 2 unchained state rm | P2 | agent-native ANR-3, architecture A2 | fixed |
| runbook TF/live-test checkout + creds | P2 | ANR-2, A1 | fixed |
| runbook hold actor labels | P2 | ANR-1 | fixed |
| runbook prose-only steps | P2 | ANR-4 | fixed |
| Branch B legacy proof creds | P2 | ANR-5 | fixed (runbook precondition; READ pair validity) |
| rollback TF state restoration | P2 | A3 | fixed (state left as-is, documented) |
| rollback Lock Rule toggle before legal text published | P2 | user-impact UIR-1 | CLO ruled (b): legal-only exception PR must merge before H5; runbook + audit updated |
| nothing blocks merge before H9 | P2 | UIR-2, A6 | fixed (runbook: draft until H9; PR set to draft) |
| leak canary covers only Soleur creds | P2 | pattern PR1 | fixed |
| README token permission change undocumented | P2 | git-history GH-P2-01 | fixed |
| --cla-json overrides production ledger; prod path untested | P2 | simplicity SIM-1 | fixed |
| failed doppler activity lookup read as none | P2 | code-quality CQA-1 | fixed |
| key-set-differ untested | P2 | test-design TD-1 | fixed |
| sha256 compare masked by ETag | P2 | TD-2 | fixed |
| fake curl accepts unmodelled argv | P2 | TD-3 | fixed |
| P3 fixed inline | P3 | DIG-3, GH-P3-01, PERF-4/TD-6, F6, SIM-8, A4, ANR P3s | fixed |
| other P3 | P3 | see seat files | tracked in follow-up issue |

Fix round 1: suite 447/0; 7 mutation probes red.
