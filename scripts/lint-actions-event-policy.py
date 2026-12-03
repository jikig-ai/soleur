#!/usr/bin/env python3
"""Workflow <-> canonical static guard for the pull_request_target Actions event policies (#13445).

GitHub blocks `pull_request_target` on public repositories unless a repository Actions event
policy allows it, and ANY such policy lifts that default block REPO-WIDE (measured, #13445). So once
the policies in scripts/actions-event-policy-canonical.json exist, nothing on GitHub's side stops a
new `pull_request_target` workflow from running. This guard is the sole control:

  * the set of workflow files under .github/workflows whose parsed `on:` events include
    `pull_request_target` EQUALS the union of the canonical's `workflow_path.include` paths
    (both directions, each with its own message);
  * each included file's full event set EQUALS its policy's `allowed_events`;
  * every policy is `active`, targets `actions`, has exactly one `restrict_action_events` rule, a
    non-empty exact-path include, an empty exclude, and no key outside the allowed list.

Hardening (each measured on PyYAML before this guard existed):
  * enumeration is os.scandir, never glob (glob skips dotfiles such as `.evil.yml`); names are
    matched case-insensitively (`x.YML`); a symlink, or a subdirectory holding YAML, fails closed;
  * the loader rejects duplicate keys at any depth (safe_load keeps the LAST `on:` silently);
  * a quoted `"on"` key beside a bare `on` key (PyYAML reads bare `on` as boolean True) fails closed.

Exit codes: 0 OK; 1 a violation (named, with the remedy block); 2 fail-closed (unreadable or
unparseable input, unsupported directory shape). Never a traceback on bad input.

Usage: python3 -I scripts/lint-actions-event-policy.py [--canonical PATH] [--workflows-dir PATH]
"""

import argparse
import json
import os
import re
import sys

try:
    import yaml
except ImportError:  # pragma: no cover - environment guard
    print("lint-actions-event-policy: ERROR: PyYAML is not importable (python3 -I -c 'import yaml')", file=sys.stderr)
    sys.exit(2)

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_CANONICAL = os.path.join(REPO_ROOT, "scripts", "actions-event-policy-canonical.json")
DEFAULT_WORKFLOWS_DIR = os.path.join(REPO_ROOT, ".github", "workflows")
WORKFLOW_PREFIX = ".github/workflows/"
TRIGGER = "pull_request_target"

TOP_KEYS = {"repository", "policies"}
POLICY_KEYS = {"name", "target", "enforcement", "conditions", "rules"}
CONDITION_KEYS = {"workflow_path"}
WORKFLOW_PATH_KEYS = {"include", "exclude"}
RULE_KEYS = {"type", "parameters"}
PARAMETER_KEYS = {"allowed_events"}

EXACT_PATH = re.compile(r"\.github/workflows/[^/*?\[\]~!]+\.(?i:ya?ml)")

REMEDY = """
  remedy:
    1. Edit scripts/actions-event-policy-canonical.json so each pull_request_target workflow has
       a policy whose allowed_events equals that file's FULL trigger set (a file whose triggers
       differ from its neighbours' needs its own policy), or remove the path once the file no
       longer declares pull_request_target.
    2. An operator then runs `bash scripts/apply-actions-event-policy.sh --apply` (an
       operator-authorized live write; never run by an agent on its own).
    3. See infra/github/README.md#actions-event-policies"""


def fatal(msg):
    """Fail closed (exit 2) with a named message and the remedy pointer."""
    print(f"lint-actions-event-policy: FAIL-CLOSED: {msg}")
    print(REMEDY)
    sys.exit(2)


class StrictLoader(yaml.SafeLoader):
    """SafeLoader that raises on a duplicate mapping key at any depth."""


def _construct_mapping(loader, node, deep=False):
    if isinstance(node, yaml.MappingNode):
        seen = set()
        for key_node, _ in node.value:
            if key_node.tag == "tag:yaml.org,2002:merge":
                continue
            key = loader.construct_object(key_node, deep=True)
            try:
                hash(key)
            except TypeError:
                raise yaml.constructor.ConstructorError(
                    None, None, "unhashable mapping key", key_node.start_mark)
            if key in seen:
                raise yaml.constructor.ConstructorError(
                    None, None, f"duplicate key {key!r}", key_node.start_mark)
            seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep=deep)


StrictLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping)


def is_yaml_name(name):
    return name.lower().endswith((".yml", ".yaml"))


def enumerate_workflows(wf_dir):
    """Every *.yml/*.yaml directly under wf_dir, dotfiles and any extension case included."""
    try:
        entries = sorted(os.scandir(wf_dir), key=lambda e: e.name)
    except OSError as exc:
        fatal(f"cannot list workflows dir {wf_dir!r}: {exc.strerror or exc}")
    files = []
    for entry in entries:
        if entry.is_symlink():
            fatal(f"{WORKFLOW_PREFIX}{entry.name} is a symlink; the guard cannot prove what GitHub "
                  "reads through it")
        if entry.is_dir(follow_symlinks=False):
            for root, _dirs, names in os.walk(entry.path):
                if any(is_yaml_name(n) for n in names):
                    fatal(f"subdirectory {WORKFLOW_PREFIX}{entry.name}/ holds YAML; the guard "
                          "enumerates only the top level, so it refuses a tree it does not cover")
            continue
        if entry.is_file(follow_symlinks=False) and is_yaml_name(entry.name):
            files.append(entry)
    return files


def events_of(rel, doc):
    """The set of event names a parsed workflow document declares."""
    if not isinstance(doc, dict):
        fatal(f"{rel}: top level is not a mapping")
    has_quoted = "on" in doc
    has_bare = True in doc
    if has_quoted and has_bare:
        fatal(f'{rel}: has both a quoted "on" key and a bare on key; the trigger set is ambiguous')
    if not has_quoted and not has_bare:
        return set()
    raw = doc["on"] if has_quoted else doc[True]
    if raw is None:
        return set()
    if isinstance(raw, str):
        return {raw}
    if isinstance(raw, list):
        if not all(isinstance(e, str) for e in raw):
            fatal(f"{rel}: the on: list holds a non-string entry")
        return set(raw)
    if isinstance(raw, dict):
        if not all(isinstance(e, str) for e in raw):
            fatal(f"{rel}: the on: mapping holds a non-string key")
        return set(raw)
    fatal(f"{rel}: on: is neither a string, a list nor a mapping")
    return set()  # unreachable


def parse_workflow(entry):
    rel = WORKFLOW_PREFIX + entry.name
    try:
        with open(entry.path, encoding="utf-8") as fh:
            text = fh.read()
    except (OSError, UnicodeDecodeError) as exc:
        fatal(f"{rel}: cannot be read as UTF-8 ({exc.__class__.__name__})")
    if not text.strip():
        fatal(f"{rel}: is empty")
    try:
        doc = yaml.load(text, Loader=StrictLoader)  # noqa: S506 - StrictLoader subclasses SafeLoader
    except yaml.YAMLError as exc:
        detail = str(exc).splitlines()[0] if str(exc) else exc.__class__.__name__
        if "duplicate key" in str(exc):
            fatal(f"{rel}: duplicate key ({detail}); YAML would silently keep only the last value")
        fatal(f"{rel}: does not parse as YAML ({detail})")
    except (RecursionError, ValueError, TypeError) as exc:
        fatal(f"{rel}: does not parse as YAML ({exc.__class__.__name__})")
    if doc is None:
        fatal(f"{rel}: is empty")
    return rel, events_of(rel, doc)


def check_keys(obj, allowed, where, errors):
    for key in obj:
        if key not in allowed:
            errors.append(f"schema: {where}: unknown key {key!r} (allowed: {sorted(allowed)})")


def check_canonical(canon):
    """Schema checks. Returns (errors, policies) where policies is a list of
    (name, include-list, allowed-events-list) for structurally valid policies."""
    errors = []
    if not isinstance(canon, dict):
        return ["schema: the canonical top level must be an object"], []
    check_keys(canon, TOP_KEYS, "top level", errors)
    repo = canon.get("repository")
    if not isinstance(repo, str) or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo):
        errors.append("schema: repository must be a non-empty 'owner/repo' string")
    policies = canon.get("policies")
    if not isinstance(policies, list) or not policies:
        errors.append("schema: policies must be a non-empty list")
        return errors, []
    out = []
    names = {}
    path_owner = {}
    for idx, pol in enumerate(policies):
        where = f"policies[{idx}]"
        if not isinstance(pol, dict):
            errors.append(f"schema: {where} must be an object")
            continue
        check_keys(pol, POLICY_KEYS, where, errors)
        name = pol.get("name")
        if not isinstance(name, str) or not name.strip():
            errors.append(f"schema: {where}: policy name must be a non-empty string")
            name = f"<{where}>"
        else:
            where = f"policy {name!r}"
            if name in names:
                errors.append(f"duplicate-name: {name!r} is used by more than one policy")
            names[name] = idx
        if pol.get("target") != "actions":
            errors.append(f'schema: {where}: target must be "actions"')
        if pol.get("enforcement") != "active":
            errors.append(f'schema: {where}: enforcement must be "active" (got {pol.get("enforcement")!r})')
        ok = True
        cond = pol.get("conditions")
        include = []
        if not isinstance(cond, dict):
            errors.append(f"schema: {where}: conditions must be an object")
            ok = False
        else:
            check_keys(cond, CONDITION_KEYS, f"{where} conditions", errors)
            wp = cond.get("workflow_path")
            if not isinstance(wp, dict):
                errors.append(f"schema: {where}: conditions.workflow_path is missing or not an object")
                ok = False
            else:
                check_keys(wp, WORKFLOW_PATH_KEYS, f"{where} workflow_path", errors)
                include = wp.get("include")
                if not isinstance(include, list) or not include:
                    errors.append(f"schema: {where}: include must be a non-empty list of exact workflow paths")
                    ok = False
                    include = []
                for path in include:
                    if not isinstance(path, str) or "**" in path or not EXACT_PATH.fullmatch(path):
                        errors.append(f"schema: {where}: not an exact workflow path: {path!r} "
                                      "(no *, ?, [, ~ALL or **; exactly .github/workflows/<name>.yml)")
                        ok = False
                        continue
                    if path in path_owner and path_owner[path] != name:
                        errors.append(f"duplicate-coverage: {path} is included by both "
                                      f"{path_owner[path]!r} and {name!r}")
                    elif path in path_owner:
                        errors.append(f"duplicate-coverage: {path} is listed twice in {name!r}")
                    path_owner.setdefault(path, name)
                if wp.get("exclude", None) != []:
                    errors.append(f"schema: {where}: exclude must be [] (got {wp.get('exclude', '<absent>')!r})")
        rules = pol.get("rules")
        allowed = []
        if not isinstance(rules, list) or len(rules) != 1:
            errors.append(f"schema: {where}: rules must be exactly one rule "
                          "{type: restrict_action_events, parameters: {allowed_events: [...]}}")
            ok = False
        else:
            rule = rules[0]
            if not isinstance(rule, dict):
                errors.append(f"schema: {where}: the rule must be an object")
                ok = False
            else:
                check_keys(rule, RULE_KEYS, f"{where} rule", errors)
                if rule.get("type") != "restrict_action_events":
                    errors.append(f'schema: {where}: rule type must be "restrict_action_events" '
                                  f"(got {rule.get('type')!r})")
                params = rule.get("parameters")
                if not isinstance(params, dict):
                    errors.append(f"schema: {where}: rule parameters must be an object")
                    ok = False
                else:
                    check_keys(params, PARAMETER_KEYS, f"{where} rule parameters", errors)
                    allowed = params.get("allowed_events")
                    if (not isinstance(allowed, list) or not allowed
                            or not all(isinstance(e, str) and e for e in allowed)):
                        errors.append(f"schema: {where}: allowed_events must be a non-empty list of event names")
                        ok = False
                        allowed = []
                    elif TRIGGER not in allowed:
                        errors.append(f"schema: {where}: allowed_events must contain {TRIGGER}")
        if ok:
            out.append((name, list(include), list(allowed)))
    return errors, out


def fmt(items):
    return "[" + ", ".join(sorted(items)) + "]"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--canonical", default=DEFAULT_CANONICAL)
    ap.add_argument("--workflows-dir", default=DEFAULT_WORKFLOWS_DIR)
    args = ap.parse_args()

    try:
        with open(args.canonical, encoding="utf-8") as fh:
            canon = json.load(fh)
    except (OSError, UnicodeDecodeError) as exc:
        fatal(f"cannot read the canonical {args.canonical!r} ({exc.__class__.__name__})")
    except json.JSONDecodeError as exc:
        fatal(f"the canonical {args.canonical!r} is not valid JSON (line {exc.lineno})")

    entries = enumerate_workflows(args.workflows_dir)
    events = {}
    for entry in entries:
        rel, evs = parse_workflow(entry)
        events[rel] = evs

    declarers = {rel for rel, evs in events.items() if TRIGGER in evs}

    # Anti-vacuity: an enumeration or parser that silently yields nothing must never read as OK.
    vacuity = []
    if len(events) < 1 or len(events) != len(entries):
        vacuity.append(f"anti-vacuity: {len(events)} workflow file(s) parsed "
                       f"({len(entries)} enumerated) under {args.workflows_dir}")
    elif len(declarers) < 1:
        vacuity.append(f"anti-vacuity: 0 workflow file(s) declare {TRIGGER}; the guard would "
                       "check nothing")
    if vacuity:
        for line in vacuity:
            print(f"lint-actions-event-policy: {line}")
        print(REMEDY)
        return 1

    errors, policies = check_canonical(canon)
    if not errors:
        covered = {}
        for name, include, _allowed in policies:
            for path in include:
                covered[path] = name
        for path in sorted(declarers - set(covered)):
            errors.append(f"uncovered: {path} declares {TRIGGER} but no canonical policy includes it")
        for path in sorted(set(covered) - declarers):
            if path not in events:
                errors.append(f"missing-file: {path} is included by policy {covered[path]!r} but no "
                              "such workflow file exists")
            else:
                errors.append(f"covers-non-declarer: {path} is included by policy {covered[path]!r} "
                              f"but does not declare {TRIGGER}")
        for name, include, allowed in policies:
            want = set(allowed)
            for path in include:
                if path not in declarers:
                    continue
                got = events[path]
                if got != want:
                    errors.append(
                        f"event-set-mismatch: {path}: workflow triggers {fmt(got)} but policy {name!r} "
                        f"allows {fmt(want)}; only in workflow: {fmt(got - want)}; "
                        f"only in policy: {fmt(want - got)}")

    if errors:
        for line in errors:
            print(f"lint-actions-event-policy: {line}")
        print(REMEDY)
        return 1

    print(f"OK: {len(events)} workflow file(s) parsed, {len(declarers)} declare {TRIGGER}, "
          f"{len(policies)} polic(ies) checked")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as exc:  # never a traceback on bad input: fail closed, named
        print(f"lint-actions-event-policy: FAIL-CLOSED: internal error ({exc.__class__.__name__})")
        print(REMEDY)
        sys.exit(2)
