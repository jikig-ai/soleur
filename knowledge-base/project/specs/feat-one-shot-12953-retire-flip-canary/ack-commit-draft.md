# Ack commit: DRAFT text only

Do not create this commit before the owner's typed go (plan Phase 3.7, 3.8). It must be the LAST commit on the branch
after the rebase, and no other commit message or the PR body may carry the token.

Subject: `chore(infra): authorize the flip-silence canary destroy (Ref #12878)`

Evidence the commit cites (filled from the Phase 3 plan read; the owner's go names the same list): head SHA of the plan run,
the full address-and-action list, and the vendor ids, exploration 905828 and alert 2988798454.

Body:

```text
This push plans the delete of exactly two addresses, and nothing else: the Logs alert
logtail_exploration_alert.inngest_cutover_flip_silent_canary and its exploration
logtail_exploration.inngest_cutover_flip_silent_canary. Both have no configuration in this tree and are still
targeted bare in the MAIN plan, which is what plans the delete. The production pair is untouched.

Plan evidence: head <planned head SHA>, run <run id>, exit 0, not truncated: baseline (a) plus exactly the two deletes
above (vendor ids: exploration 905828, alert 2988798454).

The token is not address-scoped; any other destroy, replace or reboot in the apply plan is unauthorised.

[ack-destroy]

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01GFjtgDbj4cz2fiPXM47KoJ
```

Checks at enqueue time (plan 2.7): the rendered squash body carries the token alone on one line, once.
