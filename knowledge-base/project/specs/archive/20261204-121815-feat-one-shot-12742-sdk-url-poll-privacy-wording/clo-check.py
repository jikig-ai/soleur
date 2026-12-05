#!/usr/bin/env python3
"""Apply or verify the CLO-drafted edits for #12742 item 7 (spans in clo-drafts.py, same directory).

Usage (from anywhere inside the worktree, after `git fetch origin main && git rebase origin/main`):
  python3 -I clo-check.py --date YYYY-MM-DD             # dry run against origin/main: every span applies exactly once
  python3 -I clo-check.py --date YYYY-MM-DD --apply     # write the target files from origin/main + both LEGAL_DOC_SHAS pins
  python3 -I clo-check.py --date YYYY-MM-DD --verify-applied   # check the WORKING TREE after apply

--date is the publish (merge) day, UTC, and is required: it dates the Last Updated entries, the mirror heroes and the
in-section *(Updated ...)* notes (CLO-Q3). The script always reads its inputs from origin/main, so re-dating, a rebase
after PR #13387 / #13416 or after the #13203 session's ledger edit are all the same command. It does NOT duplicate
the CI gates (coupling counts, date equality, JSON validity): Phase 4 of the plan runs those.
Exit 0 = ALL OK.
"""
import datetime, hashlib, os, re, subprocess, sys

R = subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip() + "/"
HERO = re.compile(r"(\| Last Updated )[A-Z][a-z]+ \d{1,2}, \d{4}(</p>)")
PAST = re.compile(r"\*\((?:Corrected|Added|Updated|Changed|Removed)\b")  # PAST_NOTE in seo-config-rules.test.ts
SHAS = "apps/web-platform/lib/legal/legal-doc-shas.ts"
RETIRED = "including some traffic between our web servers and our job scheduler"
PUBLISHED = ["docs/legal/privacy-policy.md", "plugins/soleur/docs/pages/legal/privacy-policy.md",
             "docs/legal/data-protection-disclosure.md", "plugins/soleur/docs/pages/legal/data-protection-disclosure.md"]


def strip_past_notes(t):
    """Remove *( Corrected|Added|Updated|Changed|Removed ...)* notes (balanced parentheses), as the test does."""
    out, i = [], 0
    for m in PAST.finditer(t):
        s = m.start()
        if s < i:
            continue
        d, e = 0, -1
        for j in range(s + 1, len(t)):
            if t[j] == "(":
                d += 1
            elif t[j] == ")":
                d -= 1
                if d == 0:
                    e = j + 2 if t[j + 1:j + 2] == "*" else -1
                    break
        if e > 0:
            out.append(t[i:s]); i = e
    out.append(t[i:])
    return "".join(out)


args = sys.argv[1:]
_known = {"--date", "--apply", "--verify-applied", "--allow-past-date"}
_unknown = [a for k, a in enumerate(args) if a not in _known and not (k > 0 and args[k - 1] == "--date")]
if _unknown or ("--apply" in args and "--verify-applied" in args):
    sys.exit(f"unknown or conflicting arguments {_unknown or ['--apply', '--verify-applied']}; usage: clo-check.py --date YYYY-MM-DD [--apply | --verify-applied] [--allow-past-date]")
if "--date" not in args:
    sys.exit("usage: clo-check.py --date YYYY-MM-DD [--apply | --verify-applied]  (--date is required: the merge day, UTC)")
i = args.index("--date") + 1
if i >= len(args):
    sys.exit("--date needs a value: YYYY-MM-DD")
date = args[i]
try:
    d = datetime.date.fromisoformat(date)
except ValueError:
    sys.exit(f"--date must be YYYY-MM-DD, got {date!r}")
if date != d.isoformat():
    sys.exit(f"--date must be YYYY-MM-DD, got {date!r}")  # fromisoformat also takes 20261205 / 2026-W49-6
long_date = f"{d.strftime('%B')} {d.day}, {d.year}"
# P-1: the spans are dated the MERGE day (UTC). --apply and --verify-applied are merge-day steps, so a --date that is not
# today's UTC date is refused unless --allow-past-date says the caller is checking an old tree on purpose.
_today = datetime.datetime.now(datetime.timezone.utc).date()
if ("--apply" in args or "--verify-applied" in args) and d != _today and "--allow-past-date" not in args:
    sys.exit(f"--date {date} is not today's UTC date ({_today.isoformat()}); P-1 dates the spans the merge day. Re-run with --date {_today.isoformat()}, or pass --allow-past-date to check an old tree on purpose.")

g = {}
exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "clo-drafts.py")).read(), g)
for name in g["DATE_BOUND"]:  # a re-date must not silently no-op on a span whose sentinel text was edited
    if "Updated 2026-12-04, ref #12742" not in g[name] and "December 4, 2026" not in g[name]:
        sys.exit(f"DATE_BOUND span {name} carries no 2026-12-04 sentinel; re-dating would be a no-op")
edits = []
for path, old, new in g["EDITS"]:
    for name in g["DATE_BOUND"]:
        v = g[name]
        new = new.replace(v, v.replace("Updated 2026-12-04, ref #12742", f"Updated {date}, ref #12742").replace("December 4, 2026", long_date))
    edits.append((path, old, new))
ok = True

if "--verify-applied" in args:
    tree = {}
    for path, old, new in edits:
        t = tree.setdefault(path, open(R + path, encoding="utf-8").read())
        n = t.count(new)
        if n != 1:
            print("NEW SPAN COUNT", n, path, new[:90]); ok = False
        if old not in new and t.count(old) != 0:  # a replaced span must be gone (e.g. kept by a conflict resolution)
            print("OLD SPAN SURVIVES", t.count(old), path, old[:90]); ok = False
    for path in g["HERO_MIRRORS"]:
        if f"| Last Updated {long_date}</p>" not in tree[path]:
            print("HERO DATE MISSING", long_date, path); ok = False
    for path in PUBLISHED:
        r = re.sub(r"\s+", " ", strip_past_notes(tree[path])).count(RETIRED)
        print(f"{path}: retired-outside-notes={r}")
        ok &= r == 0
    print("ALL OK" if ok else "FAIL")
    sys.exit(0 if ok else 1)

apply = "--apply" in args
if apply and subprocess.run(["git", "-C", R, "merge-base", "--is-ancestor", "origin/main", "HEAD"]).returncode != 0:
    sys.exit("refusing --apply: origin/main is not an ancestor of HEAD; run `git fetch origin main && git rebase origin/main` first")
span_drift = False
files = {}
for path, old, new in edits:
    if path not in files:
        files[path] = subprocess.check_output(["git", "-C", R, "show", f"origin/main:{path}"], text=True)
    c = files[path].count(old)
    if c != 1:
        print("SPAN COUNT", c, path, old[:90]); ok = False; span_drift = True; continue
    files[path] = files[path].replace(old, new)
for path in g["HERO_MIRRORS"]:
    files[path], n = HERO.subn(lambda m: m.group(1) + long_date + m.group(2), files[path])
    if n != 1:
        print("HERO COUNT", n, path); ok = False
shas = subprocess.check_output(["git", "-C", R, "show", f"origin/main:{SHAS}"], text=True)
for key, path in (("privacy-policy", g["PP"]), ("data-protection-disclosure", g["DPD"])):
    digest = hashlib.sha256(files[path].encode("utf-8")).hexdigest()
    shas, n = re.subn(rf'("{key}":\s*\n\s*")[0-9a-f]{{64}}(")', lambda m: m.group(1) + digest + m.group(2), shas)
    if n != 1:
        print("SHA KEY COUNT", n, key); ok = False
files[SHAS] = shas
if span_drift:
    print("SPAN COUNT != 1 means origin/main changed a drafted span (CTO-T3): STOP. Do not hand-patch the target files. Get a new CLO ruling, put the corrected span in clo-drafts.py, re-run --apply, then a new CLO read is required.")
if ok and apply:
    _targets = sorted(files)
    if subprocess.run(["git", "-C", R, "diff", "--quiet", "HEAD", "--", *_targets]).returncode != 0:
        sys.exit("refusing --apply: a target file has uncommitted edits that --apply would overwrite; commit or discard them first (corrections belong in clo-drafts.py)")
    for path, s2 in files.items():
        with open(R + path, "w", encoding="utf-8") as fh:
            fh.write(s2)
    print("APPLIED", len(edits), "span edits + 2 heroes + 2 sha pins to", len(files), "files")
print(("ALL OK" if apply else "ALL OK (dry run: nothing written)") if ok else "FAIL")
sys.exit(0 if ok else (3 if span_drift else 1))
