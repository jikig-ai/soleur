---
title: Many passages described one export, and each review round corrected only the one it found
date: 2026-12-31
category: workflow-issues
tags: [legal-docs, dsar, review, fix-rounds, documentation-claims, test-gate]
issue: 14806
pr: 15058
---

# Many passages described one export, and each review round corrected only the one it found

## Problem

PR #15058 publishes an advance notice in three privacy documents. While checking one neighbouring sentence, the review found that the self-serve data export leaves the text of a person's own chat messages blank (#15069). The first ruling corrected the sentence that the finding named. The next round then found the next one: "your own messages and attachments are returned in full" stood in another section of the Privacy Policy. After a sweep, one of the new sentences was too wide itself: "The turn summaries keep their text" does not hold for the summaries of other members of a shared workspace.

It took several supplements to the ruling, two fix rounds, a verification pass and a second full panel. The code had not changed in between.

## Solution

- At the second finding, the CLO agent was asked for a sweep: every statement about the export in the three documents, the app, the runbook and the release note, each compared with the export code. The ruling answered the open questions in one go, and the sweep found two more differences that no review seat had reported: the search index goes along in the export, and the export of a shared workspace holds other members' conversation records.
- All texts are written by one script from the ruling, so both copies of a document and the fallback version cannot differ.
- What the sweep found outside this PR (texts in the app, defects in the code) went into #15069 with exact strings and a date.

## Key insights

1. **The first false sentence about a feature is a finding about all sentences on that feature.** List every statement about it, in every document and in the app, and rule on them together. The list costs one search; each round that finds the next sentence costs a panel.
2. **Check a sentence about exported or deleted data for each kind of reader.** At least: the only user of a workspace, a member of a shared workspace, and another member's rows in the same table. The last false sentence was right for the first reader and wrong for the third.
3. **"Lists everything" is a claim about completeness.** Say where the details are, not that they are all there.
4. **A corrected text needs the same check as the text it replaces.** Two of the false sentences were written during the correction.

## Session Errors

1. **The first ruling on the export corrected one sentence, and other false ones stayed.** Recovery: the sweep of supplement 4. **Prevention:** insight 1; bullet added to `plugins/soleur/agents/legal/clo.md`.
2. **A new sentence was wrong for other members' rows.** Recovery: supplement 5, applied before the merge. **Prevention:** insight 2, in the same bullet.
3. **The local test gate ended without a result: 232 of 359 suites were not measured.** It had waited about 17 minutes for another session's run, and that wait counted against its 40 minutes. Recovery: a full CI run on the branch (`gh workflow run ci.yml --ref <branch>`). **Prevention:** with a sibling run in progress, use the CI run from the start; noted on #14699.
4. **Two test files were red only because of the test run itself.** A mutation suite keeps a copy of the repository inside the worktree, and a scan read it. Two other tests ran into a time limit under load. Recovery: both files pass alone. **Prevention:** #14699.
5. **A monitor on the test log stayed silent for 30 minutes**, because its pattern matched no line of this log format. Recovery: read the log and set a new pattern. **Prevention:** try the pattern on the log before arming the monitor.
6. **A restart of the computer stopped five agents and emptied the scratch folder.** Recovery: the agents were continued, scripts written again. **Prevention:** keep what must last in the run directory of the worktree.
7. **The script for supplement 4 stopped twice before it wrote anything.** The shell stood in another folder, and its check matched an older heading. Recovery: both fixed. **Prevention:** start each call in the worktree root, and look for a heading together with its text.
8. **A count in the plan dropped to 0 after a correction**, because the counted phrase had been replaced. Recovery: a new phrase. **Prevention:** run the plan's own counts after each change of the text; the check script now does.
9. **Hooks refused a merge, a file read and a script read from a pipe.** Recovery: push first; save the script to a file. **Prevention:** scan and push right after each commit.
10. **`git fetch` failed twice and one dependency install failed on the network.** Recovery: repeated. **Prevention:** none needed; one-off.
11. **The PR text would have closed #15066 at the merge.** A sentence had a closing word, a colon and then the issue number. GitHub links that form, and `auto-close-scan.sh` looks only for white space between the two. Recovery: `closingIssuesReferences` was read after the edit and was not empty; the sentence was reworded, and it reads `[]` again. **Prevention:** read that field after every edit of a PR text; the scanner should also accept a colon (`KW` followed by `:?`), which goes to the housekeeping task 1b.4 of #14806.

## Related

- `knowledge-base/project/learnings/2026-12-28-every-corrected-limit-sentence-was-untrue-again-until-it-stopped-counting.md`: corrected sentences that were untrue again, in the test runner.
- `knowledge-base/project/learnings/2026-05-22-dpa-template-pre-draft-and-cross-document-disclosure-drift.md`: statements that differ between documents.
- Open points: #15069.
