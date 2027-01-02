---
title: "A script that named no region created the log source in another one"
date: 2027-01-01
category: integration-issues
module: factory-orchestrator-infra
tags: [better-stack, region, vendor-default, stub, runbook, review]
related_issues: [14503]
related_prs: [15122, 14442, 13157]
---

# Learning: A script that named no region created the log source in another one

## Problem

`create-betterstack-source.sh` created the factory runner's log source with a name and a platform only. Better Stack then used
the organization's default region, so the source landed in `us-west-2a`. The privacy documents name `eu-central-1a`, and the
region of a source cannot be changed. The source held no logs, because no host exists yet, but it has to be deleted and made
again.

The suite was green with 535 rows. Its stub always answered with one fixed ingest host, so no row could show that the request
did not ask for a region. The requests for the two sources before it had named the region, but this script was written without looking at them.

## Solution

- The create request names the region and the retention. It uses API v2, as the bastion source did.
- The script reads back the region (from the ingest host), the retention, the table and the token, and refuses a wrong value
  before it writes to Doppler. This holds for a found source and for a created one.
- The Terraform variable that carries the ingest host to the runner accepts only a host in that region.
- The runbook gives a delete command that checks the source's name first, because the same token reaches production sources.

## Key Insight

A vendor setting that cannot be changed later must be in the create request and must be read back from the answer. A default is
a choice that somebody else made, and it can differ per organization.

Review found two gaps in the first fix. It named the region on API v1, where nothing in the repo showed that the field is
honoured; copy the request that is known to have worked, path included. It also guarded only the script that prints the host,
while the value that decides where logs go is a Terraform variable. Guard the value where it is used, not only where it is made.

## Session Errors

1. **The script named no region.** Recovery: PR #15122, then delete and recreate the source. **Prevention:** the plan
   sharp-edges line on settings that cannot be changed later.
2. **The first fix used the region field on an API version where it was unproven.** Recovery: move to v2. **Prevention:** compare
   the whole request, path included, with the last one that worked.
3. **The first delete command in the runbook took a typed id with no check.** Recovery: it reads the source's name first.
   **Prevention:** a delete command in a runbook checks what it is about to delete.
4. **The suite's own list of allowed addresses still named v1.** Recovery: the suite failed and the list was extended.
   **Prevention:** none needed; the guard worked.
5. **A provider download and a push failed on the network; two commands were refused by the commit and push hooks.** Recovery:
   retried, and split into plain commands. **Prevention:** keep pushes and dry runs in their own commands.
