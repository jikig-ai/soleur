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

import sys
from pathlib import Path

import yaml

repo = Path(__file__).resolve().parents[4]
action = repo / ".github/actions/bot-pr-with-synthetic-checks/action.yml"
golden = repo / "plugins/soleur/test/fixtures/bot-pr-with-synthetic-checks-run-block.golden.sh"

doc = yaml.safe_load(action.open(encoding="utf-8"))
runs = [s["run"] for s in doc["runs"]["steps"] if isinstance(s, dict) and isinstance(s.get("run"), str)]
if len(runs) != 1:
    print(f"expected exactly 1 run step in {action}, found {len(runs)}", file=sys.stderr)
    sys.exit(1)
golden.write_text(runs[0], encoding="utf-8")
print(f"regenerated {golden}")
