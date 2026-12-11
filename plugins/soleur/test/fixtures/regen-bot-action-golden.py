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

doc = yaml.safe_load(action.open(encoding="utf-8"))
# The census counts every step carrying a `run` key regardless of value type:
# PyYAML is YAML 1.1 (plain `yes` types as bool) but the runner reads scalars
# with the YAML 1.2 core schema, where they are strings that EXECUTE.
all_steps = doc["runs"]["steps"]
run_steps = [s for s in all_steps if isinstance(s, dict) and "run" in s]
if len(run_steps) != 1 or len(all_steps) != 1:
    print(
        f"expected exactly 1 total step (the run-keyed one) in {action}, "
        f"found {len(all_steps)} steps / {len(run_steps)} run-keyed — the byte binding "
        "covers the single run block; added steps of any kind require conscious review",
        file=sys.stderr,
    )
    sys.exit(1)
if not isinstance(run_steps[0]["run"], str):
    print(f"run value in {action} is not a string scalar — parser differential, refusing", file=sys.stderr)
    sys.exit(1)
shell_text = run_steps[0]["run"]
if "${{" in shell_text:
    print(
        f"run block in {action} contains a ${{{{ }} expression — the byte binding "
        "certifies unevaluated template text, not the bytes production executes",
        file=sys.stderr,
    )
    sys.exit(1)
golden.write_text(shell_text, encoding="utf-8")
print(f"regenerated {golden}")
