#!/usr/bin/env python3
"""Apply or verify the published text of #14806 task 1b.16. Every text block is read from clo-addendum-11.md beside this file.

  git fetch origin main                                 # always first
  python3 -I apply-text.py --date YYYY-MM-DD            # dry run: every anchor occurs exactly once
  python3 -I apply-text.py --date YYYY-MM-DD --apply    # write the six documents, the three pins and the audit
  python3 -I apply-text.py --date YYYY-MM-DD --verify   # the working tree is byte for byte what this script writes
  add --only-status-files for the fallback: the sentences on the status files and on what the export leaves out (DPD 5.3(a), GDPR 5.3, PP 8.1 and 4.7) and their own notes
  add --out DIR to a dry run to write the result there

--date is the real merge day, UTC. The input is always origin/main, never the working tree, so a new date, a changed ruling or a
re-merge of main is the same command. During a merge with conflicts in these files, run --apply instead of editing them by hand.
--apply and --verify refuse a branch that does not contain origin/main, because they would drop or miss what other PRs changed.
The ruling is also filed as Addendum 11 in the audit, from the same file.
"""
import argparse, datetime, hashlib, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))


def git(*a):
    return subprocess.check_output(["git", "-C", HERE, *a], text=True)


ROOT = git("rev-parse", "--show-toplevel").strip()
CANON, MIRROR = "docs/legal/", "plugins/soleur/docs/pages/legal/"
SHAS = "apps/web-platform/lib/legal/legal-doc-shas.ts"
AUDIT = "knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md"
PP, DPD, GDPR = "privacy-policy", "data-protection-disclosure", "gdpr-policy"
SECTION = {PP: "5.7", DPD: "4.2", GDPR: "2.2"}

p = argparse.ArgumentParser()
p.add_argument("--date", required=True)
p.add_argument("--apply", action="store_true")
p.add_argument("--verify", action="store_true")
p.add_argument("--only-status-files", action="store_true")
p.add_argument("--out")
a = p.parse_args()
day = datetime.date.fromisoformat(a.date)
today = datetime.datetime.now(datetime.timezone.utc).date()
if (a.apply or a.verify) and day != today:
    sys.exit(f"--date {day} is not today ({today}, UTC): the printed date is the day of the merge")
DATE = f"{day:%B} {day.day}, {day.year}"

ruling = open(f"{HERE}/clo-addendum-11.md").read()
blocks = [b.rstrip("\n") for b in re.findall(r"^```text\n(.*?)^```$", ruling, re.M | re.S)]
if len(blocks) != 22:
    sys.exit(f"expected 22 text blocks in clo-addendum-11.md, found {len(blocks)}")
blocks = [b.replace("<MERGE DATE>", DATE) for b in blocks]
# 3 = text T, 9 and 13 = changelog, 10 = runbook, 12 = note for #14811, 18 and 19 = fallback changelog, 22 = dropped plan: not published by this script
N, P, _, INDEX_NOTE, BULLET, NOTE_PP, NOTE_DPD, NOTE_GDPR, _, _, ALONE_DPD, _ = blocks[:12]
_, GDPR_BULLET, PP81, PP81_NOTE, PP47, _, _, ALONE_GDPR, ALONE_PP, _ = blocks[12:]
PLANNED = "The planned change brings"


def extra(doc, note):
    """The sentence that the supplement (2) adds to the dated note, before PLANNED."""
    m = re.findall(rf'^- \*\*{doc}:\*\* "(Section .*)"$', ruling, re.M)
    if len(m) != 1 or note.count(PLANNED) != 1:
        sys.exit(f"the added sentence for the {doc} note is not where the script expects it")
    return note.replace(PLANNED, m[0] + " " + PLANNED)


NOTE_PP, NOTE_GDPR = extra("PP", NOTE_PP), extra("GDPR Policy", NOTE_GDPR)
for name, block, start in [("N", N, "**Unsaved work at a redeploy (advance"), ("P", P, "**Unsaved work at a redeploy:** Section"),
                           ("INDEX_NOTE", INDEX_NOTE, "*(Amended"), ("BULLET", BULLET, "  - **Not in the bundle:** small"),
                           ("NOTE_PP", NOTE_PP, f"**Amended:** {DATE} — Section 5.7"), ("NOTE_DPD", NOTE_DPD, f"**Amended:** {DATE} — Section 4.2"),
                           ("NOTE_GDPR", NOTE_GDPR, f"**Amended:** {DATE} — Section 2.2"), ("ALONE_DPD", ALONE_DPD, f"**Amended:** {DATE} — Section 5.3(a)"),
                           ("GDPR_BULLET", GDPR_BULLET, "- **Status files beside"), ("PP81", PP81, "We will fulfil the same scope manually and"),
                           ("PP81_NOTE", PP81_NOTE, f"*(Amended {DATE}"), ("PP47", PP47, "See Data Protection Disclosure Section 5.3(a)"),
                           ("ALONE_GDPR", ALONE_GDPR, f"**Amended:** {DATE} — Section 5.3 now"), ("ALONE_PP", ALONE_PP, f"**Amended:** {DATE} — Section 8.1")]:
    if not block.startswith(start) or "\n" in block or "|" in block:
        sys.exit(f"block {name} is not the expected one")

# the exact strings of supplement 2 that are not ```text blocks: pairs of old and new, in its order (W1, five for W6, W10)
second = ruling.split("## Supplement 2, after the review panel\n")
exact = [x.replace("<MERGE DATE>", DATE) for x in re.findall(r"^```\n(.*?)\n```$", second[-1], re.M | re.S)]
if len(second) != 2 or not exact[1].startswith("One exception applies from December 14") or not exact[16].startswith("search this document") or not exact[18].startswith("*(Amended"):
    sys.exit("the exact strings of supplement 2 are not where the script expects them")
W1, W10, W10_NOTE = exact[0:2], exact[16:18], exact[18]
W6 = {DPD: [exact[2:4]], GDPR: [exact[4:6], exact[6:8]], PP: [exact[8:10], exact[10:12]]}

# the exact pairs of supplement 3 for the legal documents: X1 (DPD, GDPR, PP), X2 (its new string is already in W10), X3 (GDPR)
third = ruling.split("## Supplement 3, after the fix round\n")
pairs = [x.replace("<MERGE DATE>", DATE) for x in re.findall(r"^```\n(.*?)\n```$", third[-1], re.M | re.S)][:10]
if len(third) != 2 or not pairs[0].startswith("  - Conversations and messages") or not pairs[2].startswith("for every file") or not pairs[4].startswith("bound to the requesting") or pairs[7] != W10[1] or not pairs[8].startswith("The complete exclusion list"):
    sys.exit("the exact strings of supplement 3 are not where the script expects them")
S3 = {DPD: [pairs[0:2]], GDPR: [pairs[2:4], pairs[8:10]], PP: [pairs[4:6]]}

# the seven exact pairs of supplement 4: PP 4.7 (two), DPD 2.3(l) and 5.3(a) (three), GDPR 5.3; they go in after those of supplement 3
fourth = ruling.split("## Supplement 4, after the second fix round\n")
pairs = [x.replace("<MERGE DATE>", DATE) for x in re.findall(r"^```\n(.*?)\n```$", fourth[-1], re.M | re.S)][:14]
starts = ["Co-uploader attachment metadata is", "This minimization applies only", "The bundle's `manifest.redactions[]`", "the export leaves the text of",
          "co-uploader attachment metadata is", "the canonical Markdown files are", "as far as the rights of other"]
if len(fourth) != 2 or [i for i, x in enumerate(starts) if not pairs[2 * i].startswith(x)]:
    sys.exit("the exact strings of supplement 4 are not where the script expects them")
S4 = {PP: [pairs[0:2], pairs[2:4]], DPD: [pairs[4:6], pairs[6:8], pairs[8:10], pairs[10:12]], GDPR: [pairs[12:14]]}

# the two exact pairs of supplement 5 (DPD 5.3(a), GDPR 5.3); they go in after those of supplement 4
fifth = ruling.split("## Supplement 5, on two points of the verifier\n")
pairs = re.findall(r"^```\n(.*?)\n```$", fifth[-1], re.M | re.S)[:4]
if len(fifth) != 2 or not pairs[0].startswith("The turn summaries keep") or not pairs[2].startswith("Data Protection Disclosure Section 5.3(a) lists"):
    sys.exit("the exact strings of supplement 5 are not where the script expects them")
S5 = {PP: [], DPD: [pairs[0:2]], GDPR: [pairs[2:4]]}

DEC29 = ("*(Amended December 29, 2026, ref #14806: this passage previously said that a copy on another web server stays until that server's next redeploy. "
         "It now says that the server normally deletes a working copy sooner, when it starts a session for the workspace, that some working copies can stay "
         "longer, and that the separate copy made when the repository was connected is not removed by a redeploy.)*")
EXCEPTION = "One exception applies from December 13, 2026: if a session's last save"
errors = []


def one(lines, needle, where):
    hits = [i for i, l in enumerate(lines) if needle in l]
    if len(hits) != 1 or lines[hits[0]].count(needle) != 1:
        errors.append(f"{where}: {needle[:70]!r} occurs on lines {[h + 1 for h in hits]}, expected one place")
        return None
    return hits[0]


def swap(lines, old, new, where):
    i = one(lines, old, where)
    if i is not None:
        lines[i] = lines[i].replace(old, new)


def transform(doc, text, where):
    L = text.split("\n")
    z = SECTION[doc]
    if not a.only_status_files:
        # 1. the notice in the storage entry, and the pointer in the second place (PP 11, DPD 6.4)
        entries = [i for i, l in enumerate(L) if EXCEPTION in l]
        want = 1 if doc == GDPR else 2
        if len(entries) != want:
            errors.append(f"{where}: {len(entries)} storage entries, expected {want}")
            return text
        tail = " | Contract performance (Article 6(1)(b)) | [Hetzner DPA]"
        if doc == DPD:
            i = entries[0]
            if L[i].count(tail) != 1:
                errors.append(f"{where}: the table row of 4.2 has no single end cell")
            L[i] = L[i].replace(tail, " " + N + tail)
        else:
            L[entries[0]] += " " + N
        if want == 2:
            L[entries[1]] += " " + P.replace("<Z>", z)
        for i in entries:
            L[i] = L[i].replace(W1[0], W1[1])
        # 2. the search index sentences
        for old, new in W6[doc]:
            swap(L, old, new, where)
        if doc == PP:
            i = one(L, W10[0], where)
            if i is not None:
                L[i] = L[i].replace(*W10) + " " + W10_NOTE
        hits = [i for i, l in enumerate(L) if "until the next application redeploy," in l]
        if len(hits) != (2 if doc == GDPR else 1) or any(L[i].count("until the next application redeploy,") != 1 for i in hits):
            errors.append(f"{where}: search index sentence on lines {[h + 1 for h in hits]}")
        for i in hits:
            L[i] = L[i].replace("until the next application redeploy,", f"until the next application redeploy that does not keep that copy (Section {z}),")
        if doc == PP:
            swap(L, "until the next redeploy, workspace deletion", f"until the next redeploy that does not keep that copy (Section {z}), workspace deletion", where)
            swap(L, " **Observability and feature gating:**", " " + INDEX_NOTE + " **Observability and feature gating:**", where)
        if doc in (PP, GDPR):
            swap(L, "removed on application redeploy without", "removed on an application redeploy that does not keep that copy, without", where)
        if doc == DPD:
            swap(L, "continues on workspace sync until redeploy or workspace deletion.",
                 "continues on workspace sync for as long as the application uses the working copy that holds the index.", where)
        noted = [i for i, l in enumerate(L) if DEC29 in l and "that does not keep that copy" in l]
        if len(noted) != (2 if doc == GDPR else 1) or any(L[i].count(DEC29) != 1 for i in noted):
            errors.append(f"{where}: December 29 note beside a search index sentence on lines {[h + 1 for h in noted]}")
        for i in noted:
            L[i] = L[i].replace(DEC29, DEC29 + " " + INDEX_NOTE)
    # 3. the status files
    if doc == DPD:
        i = one(L, "  - **Not in the bundle:** the founder legal-acceptance record", where)
        if i is not None:
            if not L[i + 1].startswith("  Excluded from the export, with reason:"):
                errors.append(f"{where}: the exclusion list does not follow the founder record bullet")
            L.insert(i + 1, BULLET)
    if doc == GDPR:
        i = one(L, "- **Pending-erasure records (Section 3.18):**", where)
        if i is not None:
            if not L[i + 1].startswith("- **Internal Jikigai-personnel eligibility"):
                errors.append(f"{where}: the personnel bullet does not follow the pending-erasure bullet")
            L.insert(i + 1, GDPR_BULLET)
    if doc == PP:
        i = one(L, "We will fulfil the same scope manually.", where)
        if i is not None:
            L[i] = L[i].replace("We will fulfil the same scope manually.", PP81) + " " + PP81_NOTE
        swap(L, """See the Data Protection Disclosure's "Excluded from the export, with reason" paragraph for the complete exclusion list.""", PP47, where)
    # 4. what the export leaves out, also in the fallback (supplement 3, X1 and X3; supplements 4 and 5)
    for old, new in S3[doc] + S4[doc] + S5[doc]:
        swap(L, old, new, where)
    # 5. the dated note at the head
    note = ({PP: ALONE_PP, DPD: ALONE_DPD, GDPR: ALONE_GDPR} if a.only_status_files else {PP: NOTE_PP, DPD: NOTE_DPD, GDPR: NOTE_GDPR})[doc]
    i = one(L, '> **Superseded December 8, 2026 (#13311, ADR-337), as to "shipped switched off by default', where)
    if i is not None:
        L[i + 1:i + 1] = ["", note]
    return "\n".join(L)


base = git("rev-parse", "origin/main").strip()
if a.apply or a.verify:
    # MERGE_HEAD exists while a merge with conflicts is open
    heads = ["HEAD"] + (["MERGE_HEAD"] if subprocess.run(["git", "-C", HERE, "rev-parse", "-q", "--verify", "MERGE_HEAD"], capture_output=True).returncode == 0 else [])
    if not any(subprocess.run(["git", "-C", HERE, "merge-base", "--is-ancestor", base, h]).returncode == 0 for h in heads):
        sys.exit(f"origin/main ({base[:10]}) is not merged into this branch: git merge origin/main first")
result, pins = {}, git("show", f"{base}:{SHAS}")
for doc in (PP, DPD, GDPR):
    for d in (CANON, MIRROR):
        f = f"{d}{doc}.md"
        old = git("show", f"{base}:{f}")
        new = transform(doc, old, f)
        added = sum(len(x) for x in new.split("\n")) - sum(len(x) for x in old.split("\n"))
        for bad in ("<MERGE DATE>", "<DATE", "<X>", "<Y>", "<Z>", "Two exceptions apply"):
            if bad in new:
                errors.append(f"{f}: {bad} is in the result")
        # the existing passage, from the exception to the end of the historical sentences, changes only in the date and its note (W1)
        for part in re.findall(r"One exception applies.*?that server is replaced\.", old):
            if (part if a.only_status_files else part.replace(*W1)) not in new:
                errors.append(f"{f}: the existing passage changed")
        if [l for l in old.split("\n") if l.startswith("**Last Updated:**")] != [l for l in new.split("\n") if l.startswith("**Last Updated:**")]:
            errors.append(f"{f}: the Last Updated line changed")
        result[f] = new
        print(f"{f}: +{added} characters")
    sha = hashlib.sha256(result[f"{CANON}{doc}.md"].encode()).hexdigest()
    pins, n = re.subn(rf'("{doc}":\s*")[0-9a-f]{{64}}"', rf'\g<1>{sha}"', pins)
    if n != 1:
        errors.append(f"{SHAS}: {n} pins for {doc}")
result[SHAS] = pins
audit = git("show", f"{base}:{AUDIT}")
if "## Addendum 11" in audit:
    errors.append(f"{AUDIT}: origin/main already has an Addendum 11")
result[AUDIT] = audit.rstrip("\n") + "\n\n" + ruling

if a.verify:
    for f, want in result.items():
        if open(f"{ROOT}/{f}", newline="").read() != want:
            errors.append(f"{f}: the working tree differs from the ruling")
if errors:
    sys.exit("FAILED\n" + "\n".join(errors))
target = ROOT if a.apply else a.out
if target:
    for f, new in result.items():
        os.makedirs(os.path.dirname(f"{target}/{f}"), exist_ok=True)
        open(f"{target}/{f}", "w", newline="").write(new)
print("ALL OK", "(written)" if target else "(verified)" if a.verify else "(dry run)", f"date {DATE}, base {base[:10]}, blocks {len(blocks)}")
