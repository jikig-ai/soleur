"""Quote-aware, depth-0 splitting of GitHub Actions `if:` expressions.

One splitter, two consumers (#14319, CTO T12: lift, never copy):
  - scripts/probe-merge-group-coverage.sh imports `_split_top` and `_wrapped_in_parens`
    for its merge_group coverage parser (`_term`, `_conj`, `_expr` stay in the probe);
  - plugins/soleur/test/pr-fanout-ledger.test.sh row A8 (the cancellation census) calls
    only `classify`.

Both callers run their Python from a stdin heredoc, which has no `__file__`, so each
passes its own script directory in and inserts the `scripts/lib` path into `sys.path`.
Never import this module relative to the repo root: the probe's test runs the probe
under `env -i` from a sandbox root.
"""
import re

__all__ = ["_split_top", "_wrapped_in_parens", "classify"]


def _split_top(s, op):
    """Split s on the two-character operator `op` ('&&' or '||') at parenthesis depth 0 and
    outside single/double-quoted strings."""
    parts = []
    depth = 0
    quote = None
    cur = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if quote:
            cur.append(c)
            if c == quote:
                quote = None
            i += 1
            continue
        if c in "'\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        if depth == 0 and s.startswith(op, i):
            parts.append("".join(cur))
            cur = []
            i += 2
            continue
        cur.append(c)
        i += 1
    parts.append("".join(cur))
    return parts


def _wrapped_in_parens(t):
    """True when the whole of t is one parenthesised group `( ... )`."""
    if not (t.startswith("(") and t.endswith(")")):
        return False
    depth = 0
    quote = None
    for i, c in enumerate(t):
        if quote:
            if c == quote:
                quote = None
            continue
        if c in "'\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0 and i != len(t) - 1:
                return False
    return depth == 0


# ── classify: the A8 cancellation census decision (#14319) ──────────────────

_WRAPPER_RE = re.compile(r"\$\{\{|\}\}")
_ALWAYS_RE = re.compile(r"always\s*\(\s*\)", re.I)
# A top-level conjunct that keeps the job off every pull_request run. Exact forms only;
# anything else (contains(), startsWith(), a parenthesised or negated predicate, a
# double-quoted literal, an unparseable string) leaves the job in scope: fail closed.
_NOT_PR_RE = re.compile(r"github\.event_name\s*!=\s*'pull_request'")
_EQ_EVENT_RE = re.compile(r"github\.event_name\s*==\s*'([^']*)'")
_PR_EVENTS = ("pull_request", "pull_request_target")


def _balanced(s):
    """True when parentheses balance and every quote closes, outside quoted strings."""
    depth = 0
    quote = None
    for c in s:
        if quote:
            if c == quote:
                quote = None
            continue
        if c in "'\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth < 0:
                return False
    return depth == 0 and quote is None


def _excludes_pr(conjunct):
    c = conjunct.strip()
    if _NOT_PR_RE.fullmatch(c):
        return True
    m = _EQ_EVENT_RE.fullmatch(c)
    # GitHub compares strings case-insensitively: `== 'Pull_Request'` is true on a PR run.
    return bool(m) and m.group(1).lower() not in _PR_EVENTS


def classify(if_str):
    """Classify one job-level `if:` value for the A8 cancellation census.

    Returns (member, in_scope, complies):
      member    the `${{ }}`-stripped expression contains `always()` (case-insensitive);
      in_scope  the job can run on a pull_request run. False only when the expression has
                no top-level `||` and one top-level `&&` conjunct is exactly
                `github.event_name != 'pull_request'` or `github.event_name == '<x>'` with
                <x> outside {pull_request, pull_request_target}. An unbalanced expression
                is always in scope;
      complies  the expression has no top-level `||` and one top-level `&&` conjunct,
                whitespace-removed and lower-cased, equals `!cancelled()`. An unbalanced
                expression never complies.
    A missing or non-string `if:` (None, the YAML booleans) is not a member. A value that
    holds `${{` but is not exactly one wrapper around the whole expression is a string to
    GitHub (always true, so the job runs after a cancel): in scope, never compliant.
    """
    if not isinstance(if_str, str):
        return (False, False, False)
    raw = if_str.strip()
    if "${{" in raw:
        m = re.fullmatch(r"\$\{\{(.*)\}\}", raw, re.S)
        if m is None or "${{" in m.group(1) or "}}" in m.group(1):
            return (bool(_ALWAYS_RE.search(_WRAPPER_RE.sub("", raw))), True, False)
        raw = m.group(1)
    s = raw.strip()
    member = bool(_ALWAYS_RE.search(s))
    if not _balanced(s):
        return (member, True, False)
    # `( a && b )` as the whole expression is `a && b`; unwrap before splitting.
    while _wrapped_in_parens(s):
        s = s[1:-1].strip()
    conjuncts = _split_top(s, "&&")
    has_or = len(_split_top(s, "||")) > 1
    in_scope = has_or or not any(_excludes_pr(c) for c in conjuncts)
    # `&&` binds tighter than `||`: in `a && !cancelled() || b` the guard is not a top-level
    # conjunct of the whole expression, so a top-level `||` never complies.
    complies = not has_or and any(re.sub(r"\s+", "", c).lower() == "!cancelled()" for c in conjuncts)
    return (member, in_scope, complies)
