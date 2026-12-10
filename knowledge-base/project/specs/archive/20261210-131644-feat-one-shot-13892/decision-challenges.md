# Decision Challenges — `feat-one-shot-13892`

Plan-review taste findings persisted under headless one-shot mode (`plan/SKILL.md` Plan Review routing). No technical forks or operator-only decisions were raised.

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| Replace two-case `unlistable` + `ok-unlistable` loop and `24 -> 25` tally bump with renaming the single fixture to `$WORK/ok-unlistable` (Code Simplicity P2) | taste | Kept default two-case loop (`unlistable` + `ok-unlistable`, `PASS=25`) to preserve original case label alongside dedicated regression case |
| Include `canon='$canon_p'` in `unlistable root` `bad` failure diagnostic (CTO DevEx P2, Architecture Strategist note) | taste | Optional DX enhancement left to implementer discretion; default keeps concise `rc`/`out` format matching sibling `bad` calls |
| Add 1-line URL-free inline comment on `ok-unlistable` and optional mismatch diagnostic on final pass-count line (CTO DevEx P2) | taste | Optional maintenance polish left to implementer discretion; must contain no `http(s)://` URL per `no-egress.test.sh` |
