# Decision challenges: #13130

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 inert shape of the draft file | technical | Ruled by CTO agent, 2026-11-29: `status: draft`, `publish_date: ""`, bare `channels:`, intended channels and the future-edit warning in comments above the first heading, no `pr_reference` - it meets every literal of the brief and an empty channel list fails both posting gates; parked is equally inert but overrides an explicit instruction for no added safety |
| T2 encoding of the second Bluesky post | technical | Ruled by CTO agent, 2026-11-29: `## Bluesky` is post 1 and `## Bluesky Reply` is post 2, posted by script as a reply at publish time - every parser matches the heading exactly so post 2 cannot leak into post 1, while one combined section would be truncated |
| O1 publish date, and the approval to publish | operator (schedule) | Pick the publish date (free slots 2026-12-08 and 2026-12-10; at least 48h from the #13053 thread; not after about 2026-12-12) and authorise the publish edit on #13130 |
| O2 the brief's claim was corrected rather than the post dropped | operator (brand) | Approve, at publish time, the thread with the corrected claim: the hint prints only when gh sees an AI agent, it dates from 2.105.0, hiding the agent variables stops it, and the issue's "three of four branches" became "every branch that matched on OPEN" |
