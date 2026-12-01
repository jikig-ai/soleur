# Ack commit: DRAFT text only

Do not create this commit before the owner's typed go (plan Phase 3.7, 3.8). It must be the LAST commit on the branch
after the rebase, and no other commit message or the PR body may carry the token.

Subject: `chore(infra): authorize the flip-silence canary destroy (Ref #12878)`

Evidence the commit cites (filled from the Phase 3 plan read; the owner's go names the same list): head SHA of the plan run,
the full address-and-action list, and the vendor ids, exploration 905828 and alert 2988798454.

"(a)" is the standing drift of the web-platform root that `cloudflare-account-migration.md` Phase 3 step 6 defines: 8 to add,
1 to change, 6 to destroy. Its addresses, read in #10835 comment 7289684996 (2026-11-30 19:37Z) and re-read for the go, are
the first nine rows of the list in the body. The ack does not authorise any of (a).

Body:

```text
This push plans the delete of exactly two addresses, and nothing else: the Logs alert
logtail_exploration_alert.inngest_cutover_flip_silent_canary and its exploration
logtail_exploration.inngest_cutover_flip_silent_canary. Both have no configuration in this tree and are still
targeted bare in the MAIN plan, which is what plans the delete. The production pair is untouched.

Plan evidence: head <planned head SHA>, run <run id>, exit 0, not truncated, summary line <Plan: line>. The full
address-and-action list, standing drift first, then this push's two deletes:
- hcloud_firewall_attachment.git_data: update in place
- hcloud_server.git_data: replace
- hcloud_server.inngest: replace
- hcloud_server_network.git_data: replace
- hcloud_server_network.inngest: replace
- hcloud_volume_attachment.git_data_luks: replace
- hcloud_volume_attachment.inngest_redis_luks: replace
- terraform_data.host_kernel_marker_install: create
- terraform_data.host_kernel_marker_install_web2: create
- logtail_exploration_alert.inngest_cutover_flip_silent_canary: delete (vendor alert 2988798454)
- logtail_exploration.inngest_cutover_flip_silent_canary: delete (vendor exploration 905828)

The token is not address-scoped; any other destroy, replace or reboot in the apply plan is unauthorised.

[ack-destroy]

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01GFjtgDbj4cz2fiPXM47KoJ
```

Checks at enqueue time (plan 2.7). They read the rendered squash message, not only this commit: the repo squashes with
`COMMIT_MESSAGES`, so every commit message on the branch is in it. It

- carries the ack token alone on one line, once;
- holds no unfilled placeholder: `grep -nE '<[^<>@]+>'` finds nothing (the `@` keeps the trailer's address out of the match);
- holds no line that is the apply's own skip token. The preflight of `apply-web-platform-infra.yml` matches
  `(^|$'\n')\[skip-web-platform-apply\]($|$'\n')`, so only a whole line fires;
- holds no CI skip token (the `skip ci` family in brackets) **anywhere**, mid-line included: per GitHub's documentation these
  count at any position of the message (not measured here).

The ack commit's tree is the planned head's: `git diff --quiet <planned head> <ack commit>` returns 0 (1 = they differ; a plain
`git diff` returns 0 either way).
