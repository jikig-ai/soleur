#!/usr/bin/env python3
"""Regenerate the byte-pin golden for bot-pr-with-synthetic-checks' run block.

The parity suite (required-checks-canonical-parity.test.sh Test 6) byte-binds
the composite action's production shell text to the golden fixture so the
behavioral parser/posting fixtures certify the exact bytes production runs —
no textual reachability inference. After any legitimate
.github/actions/bot-pr-with-synthetic-checks/action.yml run-block edit:

    python3 plugins/soleur/test/fixtures/regen-bot-action-golden.py

Then review the semantic diff of the run block itself — the byte pin exists to
surface exactly that diff, and regenerating without reviewing it reintroduces
the silent-fabrication class the binding closed (#12885 round-2 review).
"""

import os
import sys
from pathlib import Path

# Import-shadowing hygiene: this script lives in a checked-in directory, and
# its directory is sys.path[0], so a committed sibling yaml.py would shadow
# PyYAML. Strip cwd/script-dir entries before importing.
sys.path[:] = [p for p in sys.path if p not in ("", os.getcwd(), str(Path(__file__).resolve().parent))]

import yaml

repo = Path(__file__).resolve().parents[4]
action = repo / ".github/actions/bot-pr-with-synthetic-checks/action.yml"
golden = repo / "plugins/soleur/test/fixtures/bot-pr-with-synthetic-checks-run-block.golden"

raw_src = action.open(encoding="utf-8").read()
# Validation duplicated from the parity suite extractor (which is heredoc-
# embedded and cannot be imported): anchors/aliases are runner-rejected
# syntax detected on the event stream; merge keys and duplicate mapping keys
# are compose-graph structural properties; the execution envelope is pinned
# because the byte binding covers only the run scalar while the runner
# executes the envelope around it. Keep the copies in sync — a lax regen
# cannot weaken the pin itself (the suite re-validates), but drifting
# diagnostics waste a round-trip.
events = list(yaml.parse(raw_src))
if any(
    type(e).__name__ == "AliasEvent" or getattr(e, "anchor", None) is not None
    for e in events
):
    print("action.yml uses YAML anchors/aliases — runner rejects them, refusing", file=sys.stderr)
    sys.exit(1)
node_graph = yaml.compose(raw_src)
_seen = set()
_bad = False
def _walk(n):
    global _bad
    if id(n) in _seen:
        _bad = True
        return
    _seen.add(id(n))
    if isinstance(n, yaml.MappingNode):
        keys = []
        for k, v in n.value:
            if getattr(k, "value", None) == "<<":
                _bad = True
            keys.append(getattr(k, "value", None))
            _walk(k)
            _walk(v)
        if len(keys) != len(set(keys)):
            _bad = True
    elif isinstance(n, yaml.SequenceNode):
        for c in n.value:
            _walk(c)
_walk(node_graph)
if _bad:
    print("action.yml uses merge keys or duplicate mapping keys — runner rejects them, refusing", file=sys.stderr)
    sys.exit(1)
doc = yaml.safe_load(raw_src)
runs_section = doc.get("runs")
if not isinstance(runs_section, dict) or set(runs_section.keys()) != {"using", "steps"} or runs_section.get("using") != "composite":
    print("action.yml runs envelope is not exactly {using: composite, steps} — refusing", file=sys.stderr)
    sys.exit(1)
# The census counts every step carrying a `run` key regardless of value type:
# PyYAML is YAML 1.1 (plain `yes` types as bool) but the runner reads scalars
# with the YAML 1.2 core schema, where they are strings that EXECUTE.
all_steps = runs_section["steps"]
run_steps = [s for s in all_steps if isinstance(s, dict) and "run" in s]
if len(run_steps) != 1 or len(all_steps) != 1:
    print(
        f"expected exactly 1 total step (the run-keyed one) in {action}, "
        f"found {len(all_steps)} steps / {len(run_steps)} run-keyed — the byte binding "
        "covers the single run block; added steps of any kind require conscious review",
        file=sys.stderr,
    )
    sys.exit(1)
the_step = run_steps[0]
if set(the_step.keys()) != {"name", "shell", "env", "run"}:
    print("action step keys diverge from the pinned {name, shell, env, run} set — refusing", file=sys.stderr)
    sys.exit(1)
if the_step.get("shell") != "bash":
    print("action step shell is not bash — the behavioral fixtures execute bash, refusing", file=sys.stderr)
    sys.exit(1)
env_map = the_step.get("env")
if not isinstance(env_map, dict) or set(env_map.keys()) != {
    "PR_TOKEN", "GATE_TOKEN", "ADD_PATHS", "BRANCH_PREFIX", "COMMIT_MESSAGE",
    "PR_TITLE_PREFIX", "PR_BODY", "CHANGE_SUMMARY", "DRAFT",
    "SKIP_AUTO_MERGE", "LABELS", "REPO",
}:
    print("action step env keys diverge from the pinned input-pass-through set — refusing", file=sys.stderr)
    sys.exit(1)
if not isinstance(the_step["run"], str):
    print(f"run value in {action} is not a string scalar — parser differential, refusing", file=sys.stderr)
    sys.exit(1)
shell_text = the_step["run"]
if "${{" in shell_text:
    print(
        f"run block in {action} contains a ${{{{ }} expression — the byte binding "
        "certifies unevaluated template text, not the bytes production executes",
        file=sys.stderr,
    )
    sys.exit(1)
golden.write_text(shell_text, encoding="utf-8")
print(f"regenerated {golden}")
