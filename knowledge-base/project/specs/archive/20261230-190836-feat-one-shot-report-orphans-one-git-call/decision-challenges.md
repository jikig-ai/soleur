# Decisions: orphan scan with one git call (PR 15022)

| Item | Class | Ruling |
|---|---|---|
| Merge a diff under `infra/` with agent review and green CI | technical | Ruled by CTO agent, 2026-12-30: yes - `report_orphans()` only prints and cannot change which suites run. Conditions: Infra Validation green on the exact final head, no open P1 or P2, and the lead watches the Terraform apply and the release run on main |
| Merge without a measured CI gain | technical | Ruled by CTO agent, 2026-12-30: yes - it removes a cost of one git process per suite and fixes the cause of the #13060 flake. The closing comment says that no CI time gain is shown |
