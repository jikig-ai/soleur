#!/usr/bin/env python3
"""Guard 1 YAML enumerator (#14288): the parser-backed second opinion on check-buildx-pins.sh.

WHY. check-buildx-pins.sh is line-based. A YAML parser decodes spellings that a line matcher never
sees as a setup-buildx step or as a pin: a quoted key (`"uses":`), a space before the colon
(`uses :`), a folded `uses: >-` with the ref on the next line, `\\x2d` / `\\x40` escapes in a
double-quoted value, an explicit `? uses` key, a pin line swallowed by a sibling input's
multi-line quoted value, and a folded `run: >` that splits `docker buildx` / `create` across lines.
Patching those one spelling at a time never closes the class, so this file enumerates the same
property from the DECODED document, and the live suite requires both enumerators to agree.

USAGE. python3 -I buildx-pins-yaml.py <root> <file>...
  <file> paths are relative to <root> (an absolute path under <root> is reported relative). Only the
  checker's clause 1-4 population is read: *.yml|*.yaml under .github/workflows/ or .github/actions/,
  plus any file named action.yml|action.yaml. Missing files are skipped, as in the line checker.
  Prints one line per violation, then `<N> setup-buildx steps (yaml)`.
  rc 0 = no violation and N >= 1; rc 1 = at least one violation (N == 0 is one); rc 2 = usage
  error or PyYAML not importable.

PROPERTY (per file).
  - The file parses with yaml.safe_load (an unparseable file is a violation: it cannot be checked).
  - Steps are every jobs.<id>.steps[*] and the composite runs.steps[*]. A step is setup-buildx when
    its decoded `uses` string contains `setup-buildx-action@` (case-insensitive).
  - Each such step has a `with` mapping whose `driver-opts` value, stripped, is exactly
    `image=<pin>`, <pin> = mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<64 lowercase hex>, and no key
    driver/endpoint/append/buildkitd-config/buildkitd-config-inline/buildkitd-flags/config/
    config-inline. Keys are compared case-insensitively (GitHub's own key comparison).
  - Every pin is byte-identical across all files.
  - Every decoded string holding `setup-buildx-action@` is a step's `uses` value (a reference
    anywhere else means a step this walk did not recognise).
  - No step `run` string, with comment lines dropped and newlines / backslash-newlines collapsed to
    spaces, matches the clause-5 create pattern (`buildx|builder`, optional -flag[=v] [v] tokens,
    then the word `create`).
"""

import os
import re
import sys

PIN_RE = re.compile(r"image=(mirror\.gcr\.io/moby/buildkit:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64})")
CREATE_RE = re.compile(
    r"(^|[^A-Za-z0-9_])(buildx|builder)"
    r"([ \t]+-{1,2}[A-Za-z][A-Za-z0-9-]*(=[^ \t]*)?([ \t]+[^- \t][^ \t]*)?)*"
    r"[ \t]+create([^A-Za-z0-9_-]|$)"
)
DENIED_KEYS = (
    "driver", "endpoint", "append", "buildkitd-config", "buildkitd-config-inline",
    "buildkitd-flags", "config", "config-inline",
)
TOKEN = "setup-buildx-action@"
RUNBOOK = "knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md"


def in_scope(rel):
    base = rel.rsplit("/", 1)[-1]
    if base in ("action.yml", "action.yaml"):
        return True
    return rel.startswith((".github/workflows/", ".github/actions/")) and rel.endswith((".yml", ".yaml"))


def get_ci(mapping, name):
    """Case-insensitive key lookup -> (found, value, duplicate)."""
    hits = [v for k, v in mapping.items() if isinstance(k, str) and k.lower() == name]
    if not hits:
        return False, None, False
    return True, hits[0], len(hits) > 1


def iter_strings(node):
    if isinstance(node, str):
        yield node
    elif isinstance(node, dict):
        for k, v in node.items():
            yield from iter_strings(k)
            yield from iter_strings(v)
    elif isinstance(node, list):
        for v in node:
            yield from iter_strings(v)


def step_lists(doc):
    """Yield (label, steps) for every jobs.<id>.steps and the composite runs.steps."""
    if not isinstance(doc, dict):
        return
    found, jobs, _ = get_ci(doc, "jobs")
    if found and isinstance(jobs, dict):
        for jid, job in jobs.items():
            if isinstance(job, dict):
                ok, steps, _ = get_ci(job, "steps")
                if ok and isinstance(steps, list):
                    yield "jobs.%s.steps" % jid, steps
    found, runs, _ = get_ci(doc, "runs")
    if found and isinstance(runs, dict):
        ok, steps, _ = get_ci(runs, "steps")
        if ok and isinstance(steps, list):
            yield "runs.steps", steps


def normalise_run(text):
    text = text.replace("\\\r\n", " ").replace("\\\n", " ")
    kept = [ln for ln in text.splitlines() if not ln.lstrip().startswith("#")]
    return " ".join(kept)


def short(value):
    s = repr(value)
    return s if len(s) <= 160 else s[:157] + "..."


def main(argv):
    if len(argv) < 2 or not os.path.isdir(argv[1]):
        print("buildx-pins-yaml: usage: buildx-pins-yaml.py <root> <file>... (root %s is not a directory)"
              % (argv[1] if len(argv) > 1 else "<empty>"), file=sys.stderr)
        return 2
    try:
        import yaml
    except ImportError as exc:
        print("buildx-pins-yaml: PyYAML is not importable under python3 -I (%s); the YAML cross-check "
              "cannot run, so it reports nothing as a pass. Install python3-yaml." % exc, file=sys.stderr)
        return 2

    root = os.path.realpath(argv[1]).rstrip("/")
    out = []
    pins = []  # (rel, label, value)
    steps = 0

    def v(rel, where, what, fix):
        out.append("%s: %s: %s. Fix: %s. Rotation: %s" % (rel, where, what, fix, RUNBOOK))

    for f in argv[2:]:
        rel = f
        if os.path.isabs(rel):
            rel = os.path.relpath(os.path.realpath(rel), root)
        if rel.startswith("./"):
            rel = rel[2:]
        path = os.path.join(root, rel)
        if not in_scope(rel) or not os.path.isfile(path):
            continue
        try:
            with open(path, "r", encoding="utf-8") as fh:
                doc = yaml.safe_load(fh)
        except (yaml.YAMLError, UnicodeDecodeError, OSError) as exc:
            msg = " ".join(str(exc).split())
            v(rel, "file", "does not parse as YAML, so no setup-buildx step in it can be checked (%s)" % msg[:200],
              "make the file valid YAML")
            continue

        uses_hits = 0
        for label, lst in step_lists(doc):
            for idx, step in enumerate(lst):
                where = "%s[%d]" % (label, idx)
                if not isinstance(step, dict):
                    continue
                ok, run, _ = get_ci(step, "run")
                if ok and isinstance(run, str):
                    norm = normalise_run(run)
                    m = CREATE_RE.search(norm)
                    if m:
                        v(rel, where, "run: decodes to a hand-rolled 'buildx create' / 'builder create' (%s), which "
                          "bypasses the pinned setup-buildx BuildKit image" % short(norm[max(0, m.start() - 20):m.end() + 40]),
                          "use a setup-buildx step instead of buildx/builder create")
                ok, uses, dup = get_ci(step, "uses")
                if not (ok and isinstance(uses, str) and TOKEN in uses.lower()):
                    continue
                steps += 1
                uses_hits += 1
                where = "%s (setup-buildx, uses %s)" % (where, short(uses))
                if dup:
                    v(rel, where, "step has more than one uses key", "keep one uses: key")
                ok, with_, dup = get_ci(step, "with")
                if not ok or not isinstance(with_, dict):
                    v(rel, where, "has no with: mapping (found: %s), so BuildKit is pulled from anonymous Docker Hub"
                      % short(with_ if ok else "<absent>"),
                      "add with: driver-opts: image=<pin> to this step")
                    continue
                if dup:
                    v(rel, where, "step has more than one with key", "keep one with: key")
                for key in DENIED_KEYS:
                    if get_ci(with_, key)[0]:
                        v(rel, where, "with: carries key '%s', which can bypass or replace the pinned BuildKit builder" % key,
                          "remove the key")
                ok, dopts, dup = get_ci(with_, "driver-opts")
                if not ok:
                    v(rel, where, "with: has no driver-opts input (decoded inputs: %s), so BuildKit is pulled from "
                      "anonymous Docker Hub" % short(sorted(str(k) for k in with_)),
                      "add driver-opts: image=<pin> as its own line under this step's with:")
                    continue
                if dup:
                    v(rel, where, "with: has more than one driver-opts key", "keep exactly one driver-opts input")
                m = PIN_RE.fullmatch(dopts.strip()) if isinstance(dopts, str) else None
                if not m:
                    v(rel, where, "driver-opts decodes to %s, not exactly image=mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<64 hex>"
                      % short(dopts), "write exactly that one value, with no other driver option")
                    continue
                pins.append((rel, where, m.group(1)))

        strings = sum(1 for s in iter_strings(doc) if TOKEN in s.lower())
        if strings != uses_hits:
            v(rel, "file", "%d decoded string(s) hold setup-buildx-action@ but only %d are a recognised step uses: value; "
              "a setup-buildx reference sits where this walk does not look" % (strings, uses_hits),
              "put setup-buildx only in a jobs.<id>.steps[] or runs.steps[] uses: key")

    values = sorted({p[2] for p in pins})
    if len(values) > 1:
        for rel, where, val in pins:
            v(rel, where, "pinned BuildKit images disagree across setup-buildx steps (%d distinct values: %s); this "
              "does not say which one is correct" % (len(values), ", ".join(values)),
              "rotate EVERY setup-buildx site to one intended pin per the runbook")
    if steps == 0:
        v(".github/workflows", "census", "no setup-buildx step decoded in the given files; the cross-check would pass vacuously",
          "check the file list handed to buildx-pins-yaml.py")

    for line in out:
        print(line)
    print("%d setup-buildx steps (yaml)" % steps)
    return 0 if not out and steps >= 1 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
