## Summary

Docs and records only (#12867 PR 1). This PR records the bastion connector activation where the records still said
"adopting". It also flips the kernel-marker, PR B and J-log addenda of ADR-327 to live and marks "J-d gated on M4"
superseded. Per the CLO agent's rulings L1-L4, it records that the #10136 zot accepted-risk record has been void since
2026-11-28. That is the day soleur-bastion joined 10.0.1.0/24 as a sixth server. No `.tf`, workflow or script logic
changes, and nothing changes in production.

Ref #12867
Ref #10136
Ref #14368

## Evidence

| What | Where |
|---|---|
| C-b activation after-read passed | #12867 comment 7821190344 |
| Bastion replace (181097155 -> 181384015) at `17e35e35a1` | run `50142777254` |
| Connector census `verdict=ok count=2 pqc_verdict=pq_strict pq_connectors=2` | run `50144948389` (2026-12-17T20:01:35Z) |
| `ssh.` dials, 10/10 success | `jump-dial-probe.yml` `50146293811` to `50148104582` |
| `registry.` dials, 10/10 success | `registry-zot-inventory.yml` `50148272455` to `50156515877` |
| `deploy.` dials, 10/10 success | `canary-status.yml` `50157546363` to `50159161857` |
| PR B replace (178955730 -> 179411088), runbook steps 4 and 5 pass | #12867 comment 7486110320, run `47843776211` |
| J-log first boot (`tail-unproven`, expected) | #12867 comment 7528591360, run `48140425384` |
| J-log tail proof, `reason=none rows=6` | CTO agent read-only, 2026-12-17T23:01Z (ruling D2) |
| Jump holder returned to web-1 for C-b's replace | #14272 (J-c standby drain) |

## What changes

- ADR-327: four `Status: live (...; was: adopting ...)` headers, three dated Activation records, and superseded
  markers on the M4 line and the J-b2 holder sentence.
- ADR-114: three "joined 2026-12-17" markers.
- C4: four descriptions move from future to live. `model.likec4.json` is regenerated, not hand-edited.
- Ledger: the bastion connector's `pqc_evidence` now cites the dated census instead of `[prod-unmeasured]`. Both zot
  rows and the bastion row's `does_not_defend` now record the #10136 void.
- Runbooks: `bastion-host.md` lists the bastion's live roles. `zot-registry-revert.md` now says what `connections=0`
  means with two holders.
- Legal records (append-only): the #10136 record gets markers and a 2026-12-18 addendum. The 2026-11-17 leg-2
  renewal, the 2026-12 counsel review (#12742) and both Article 30 register copies get markers. Nothing in
  `docs/legal/` changes.

Rulings: [`decision-challenges.md`](knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/decision-challenges.md)
and [`clo-ruling.md`](knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/clo-ruling.md).

## Caveat: the zot rows' `expires_on`

The zot rows' `exception.expires_on` stays `2027-01-31`, even though the prose now says the acceptance is void. This
is deliberate: the expiry guard (`guards_pqc.py`, MB-9) fails on any past date. So the structured field reads
"active" until #14368 either renews the acceptance or cures it with TLS. The lint's pre-expiry warning will flag it
before 2027-01-31.

## Follow-on sequence (separate branches)

- PR 2: `jump-flip-preflight.sh` `it_connector_census()` two-connector branch. It waits on #14247 (PR #14248).
- PR 3, J-d: re-flip `jump_holder` to `"bastion"` (R10). Stacked PR 4, J-e: the drain.
- Production holds: each one is an Operator-authorizes act that needs the owner's typed go.
- Close-out sweep: the D7, D10 and D11 items in `decision-challenges.md`.
- Legal: #14368 and the owner's A7 confirmation (CLO L3).

## Changelog

Docs and records only: architecture records, C4 model, encryption-posture ledger evidence, runbooks and legal
records. No runtime change.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
