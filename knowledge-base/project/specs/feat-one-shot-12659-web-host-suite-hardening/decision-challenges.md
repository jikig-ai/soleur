# Decision challenges: web-host suite hardening (#12659)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| #12659 as the startable unit, its IN/OUT scope and the merge hold | technical | Ruled by CTO agent, 2026-11-30: start #12659 only, five suites, test-only, draft until tracker 12931 records step 6 green - the Cloudflare-migration merge freeze stands |
| F1: how to pin the pre-settle runcmd text | technical | Ruled by CTO agent, 2026-11-30: a digest for all five items, from `S[]` before the sandbox rewrite, checked in every rendered variant; drop a whole-line comment only if the previous line does not end in `\` - uniform and small, and a comment inside the arm's `curl … \` chain breaks `_emit` (dissent recorded: digests are opaque in review) |
| F2: fold the two workflow-copy parity blocks | technical | Ruled by CTO agent, 2026-11-30: leave open on #12659 - a refactor that closes no mutation, and both floors already exit 1 |
| F3: the narrowed EU site match hides a fourth site | technical | Ruled by CTO agent, 2026-11-30: accept the narrowing with a sorted multiset of the second arguments (no `sort -u`) plus a failure on an unlisted `contains()` named `location\|region\|datacenter` (any case) or holding a Hetzner code (`fsn1 hel1 nbg1 ash hil sin`) - stricter than today (dissent recorded: an oddly named variable with unknown codes is still missed) |
| F4: origin pin as an exact body or three greps | technical | Ruled by CTO agent, 2026-11-30: exact normalized body in `web-hosts-generic.test.sh`, exactly one block, whole-line comments stripped, mutants for name, address, enabled and an added attribute - an added attribute reds deliberately |
| `grok_dogfood_location` has no EU validation | technical | Ruled by CTO agent, 2026-11-30: outside this PR (`*.tf`), file separately - found while re-checking E1 |
