#!/usr/bin/env python3
"""Constructor-bound scanner for the fixed Sentry organization-events dataset corpus (#14247).

This is not a general shell parser and not a future-caller lint. It is a deliberately small
lexical scanner for the finite manifest in scripts/sentry-events-dataset-pins.test.sh:
full-line and shell-style inline comments do not count as constructors, here-doc bodies do
not count as executable lines, only a backslash immediately before newline is folded, and a
URL assignment must be referenced by a known curl/helper consumer before it counts.
"""

import re
import sys

# A token inside an echo/printf argument is text, not a producer. The fixed corpus invokes curl
# and helpers at command position: logical start, after a shell separator, or inside command
# substitution. This is deliberately narrow rather than a general shell grammar.
INVOCATION_COMMAND_RE = re.compile(
    r"(?:^|[;|&]|\$\()\s*[\"']?\s*"
    r"(?:curl|bc_curl|_sentry_get|read_sentry)(?![A-Za-z0-9_])"
)
ASSIGN_RE = re.compile(
    r"^\s*(?:(?:local|readonly|declare|typeset|export)\s+(?:-[A-Za-z]+\s+)*)?"
    r"([A-Za-z_][A-Za-z0-9_]*)(\+?)="
)
HEREDOC_RE = re.compile(
    r"(?<!<)<<(-?)\s*(?:(['\"])([A-Za-z_][A-Za-z0-9_]*)\2|([A-Za-z_][A-Za-z0-9_]*))"
)
DATASET_RE = re.compile(r"[?&]dataset=")
URLENCODE_DATASET_RE = re.compile(
    r"--data-urlencode(?:\s+|=)([\"']?)dataset=([^\"'\s]+)\1"
)
G_RE = re.compile(r"(?<!\S)(?:-G|--get)(?=\s|$)")
EXPLICIT_POST_RE = re.compile(
    r"(?:^|\s)(?:-XPOST|-X\s+POST|--request(?:=|\s+)POST)(?=\s|$)",
    re.IGNORECASE,
)
BODY_WRITE_RE = re.compile(
    r"(?:^|\s)(?:--data(?:\s|=)|--data-binary(?:\s|=)|--data-raw(?:\s|=)|--data-ascii(?:\s|=)|--form(?:\s|=))"
)


def _explicit_non_query_write(line):
    return EXPLICIT_POST_RE.search(line) is not None or BODY_WRITE_RE.search(line) is not None


def _strip_comment(raw, state):
    out = []
    escaped = False
    for i, ch in enumerate(raw):
        if escaped:
            out.append(ch)
            escaped = False
            continue
        if ch == "\\" and not state["single"]:
            out.append(ch)
            escaped = True
            continue
        if ch == "'" and not state["double"]:
            state["single"] = not state["single"]
            out.append(ch)
            continue
        if ch == '"' and not state["single"]:
            state["double"] = not state["double"]
            out.append(ch)
            continue
        if (
            ch == "#"
            and not state["single"]
            and not state["double"]
            and (i == 0 or raw[i - 1].isspace() or raw[i - 1] in ";&|()")
        ):
            break
        out.append(ch)
    return "".join(out)


def _odd_trailing_backslashes(s):
    n = 0
    for ch in reversed(s):
        if ch != "\\":
            break
        n += 1
    return n % 2 == 1


def _heredoc_delimiter(line):
    match = HEREDOC_RE.search(line)
    if not match:
        return None
    return (match.group(3) or match.group(4), bool(match.group(1)))


def logical_lines(path):
    """Return executable-ish logical lines with continuations folded shell-fashion.

    Shell fidelity boundary: quote tracking exists to keep comments/continuations honest;
    command substitution, alias expansion, and full shell grammar are outside scope. The
    fixed corpus uses simple assignments, arrays, curl invocations, and helper consumers.
    """
    state = {"single": False, "double": False}
    lines = []
    buf = ""
    continuing = False
    heredoc = None

    with open(path, encoding="utf-8") as f:
        physical = f.read().splitlines()

    for raw in physical:
        if heredoc is not None:
            delimiter, strip_tabs = heredoc
            candidate = raw.lstrip("\t") if strip_tabs else raw
            if candidate == delimiter:
                heredoc = None
            continue

        stripped = _strip_comment(raw, state)
        continuation = (
            _odd_trailing_backslashes(raw)
            and not state["single"]
            and _odd_trailing_backslashes(stripped)
        )
        piece = stripped[:-1] if continuation else stripped

        if continuing:
            buf += piece
        else:
            buf = piece

        if continuation:
            continuing = True
            continue

        lines.append(buf)
        buf = ""
        continuing = False

        marker = _heredoc_delimiter(lines[-1])
        if marker is not None:
            heredoc = marker

    if continuing:
        lines.append(buf)
    return lines


def _var_ref_re(var):
    return re.compile(r"\$(?:\{%s\}|%s(?![A-Za-z0-9_]))" % (re.escape(var), re.escape(var)))


def _var_operand_re(var):
    return re.compile(
        r"(?:^|[\s(;&|])[\"']?\$(?:\{%s\}|%s(?![A-Za-z0-9_]))[\"']?(?=$|[\s);;&|])"
        % (re.escape(var), re.escape(var))
    )


def _consumer_reference_index(lines, var, own_index):
    operand = _var_operand_re(var)
    for i in range(own_index + 1, len(lines)):
        line = lines[i]
        if INVOCATION_COMMAND_RE.search(line) and operand.search(line):
            return i
    return None


def _executable_constructor(lines, index):
    line = lines[index]
    if not line.strip() or line.lstrip().startswith("#"):
        return False
    if INVOCATION_COMMAND_RE.search(line):
        return True
    match = ASSIGN_RE.match(line)
    if match:
        return _consumer_reference_index(lines, match.group(1), index) is not None
    return False


def _array_assignment_re(var):
    return re.compile(
        r"^\s*(?:(?:local|readonly|declare|typeset|export)\s+(?:-[A-Za-z]+\s+)*)?"
        r"%s\[[^]]+\]\+?=" % re.escape(var)
    )


def _printf_assignment_re(var):
    return re.compile(
        r"^\s*printf\s+-v(?:\s+%s|%s)(?![A-Za-z0-9_])"
        % (re.escape(var), re.escape(var))
    )


def _unset_variable_re(var):
    return re.compile(
        r"^\s*unset(?:\s+-[A-Za-z]+)*\s+%s(?![A-Za-z0-9_])" % re.escape(var)
    )


def _read_assigns_variable(line, var):
    stripped = line.strip()
    if not re.match(r"^read(?:\s|$)", stripped):
        return False
    # A shell word named exactly like the variable is a read target in this finite corpus.
    # Quoted prompt text normally retains quote characters in this deliberately simple split.
    return any(token == var for token in stripped.split()[1:])


def _is_variable_mutation(line, var, allow_append=False):
    match = ASSIGN_RE.match(line)
    if match and match.group(1) == var:
        return not (allow_append and match.group(2) == "+")
    return (
        _array_assignment_re(var).match(line) is not None
        or _printf_assignment_re(var).match(line) is not None
        or _unset_variable_re(var).match(line) is not None
        or _read_assigns_variable(line, var)
    )


def _producer_mutations(lines, var, assignment_index, consumer_index, allow_append=False):
    mutations = []
    for i in range(assignment_index + 1, consumer_index):
        if _is_variable_mutation(lines[i], var, allow_append=allow_append):
            mutations.append(i)
    return mutations


def _producer_binding_errors(lines, constructor_index):
    errors = []
    match = ASSIGN_RE.match(lines[constructor_index])
    if not match:
        return errors
    var = match.group(1)
    consumer = _consumer_reference_index(lines, var, constructor_index)
    if consumer is None:
        return errors
    mutations = _producer_mutations(lines, var, constructor_index, consumer)
    if mutations:
        errors.append(
            "producer variable %s is reassigned before consumption at logical line(s) %s"
            % (var, ", ".join(str(j + 1) for j in mutations))
        )
    return errors


def _org_events_constructors(lines, require_consumer=True):
    indexes = []
    for i, line in enumerate(lines):
        if "/organizations/" not in line or "/events/" not in line:
            continue
        if require_consumer and not _executable_constructor(lines, i):
            continue
        if not require_consumer and (not line.strip() or line.lstrip().startswith("#")):
            continue
        indexes.append(i)
    return indexes


def _dataset_key_count(line):
    return len(DATASET_RE.findall(line))


def _scan_direct(path, needle, want):
    lines = logical_lines(path)
    errors = []
    constructors = _org_events_constructors(lines)
    matches = [i for i in constructors if needle in lines[i]]
    exact_count = sum(lines[i].count(needle) for i in matches)
    if exact_count != want:
        errors.append(
            "wanted %s executable constructor occurrence(s) of exact endpoint fragment %s, found %s"
            % (want, needle, exact_count)
        )
    if len(constructors) != want:
        errors.append(
            "wanted exactly %s executable organization /events/ constructor(s), found %s"
            % (want, len(constructors))
        )
    for i in constructors:
        count = _dataset_key_count(lines[i])
        if count != 1:
            errors.append(
                "constructor line %s has %s dataset query keys; exactly one is required"
                % (i + 1, count)
            )
        errors.extend(_producer_binding_errors(lines, i))
    return errors


def scan_direct(path, needle, want):
    return _scan_direct(path, needle, int(want))


def scan_control(path, needle, want):
    base = path.rsplit("/", 1)[-1]
    if base != "dispatch-recovery-sweeper-11211.sh":
        return _scan_direct(path, needle, int(want))

    lines = logical_lines(path)
    errors = []
    constructors = _org_events_constructors(lines)
    if len(constructors) != 2:
        errors.append(
            "dispatch control wanted exactly 2 executable organization /events/ constructors, found %s"
            % len(constructors)
        )
    exact = [
        "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-enqueue&start=2026-10-26T00%3A00%3A00&end=${END_ISO}&dataset=errors",
        "/organizations/jikigai-eu/events/?query=feature%3Aspawn-agent%20op%3Ainngest-replay-stale&start=2026-10-26T00%3A00%3A00&end=${END_ISO}&dataset=errors",
    ]
    for fragment in exact:
        count = sum(1 for i in constructors if fragment in lines[i])
        if count != 1:
            errors.append("dispatch control wanted exactly one constructor carrying %s, found %s" % (fragment, count))
    for i in constructors:
        count = _dataset_key_count(lines[i])
        if count != 1:
            errors.append("dispatch constructor line %s has %s dataset query keys" % (i + 1, count))
        errors.extend(_producer_binding_errors(lines, i))
    return errors


def scan_fresh(path, needle, want):
    errors = _scan_direct(path, needle, int(want))
    lines = logical_lines(path)
    project = [
        i
        for i, line in enumerate(lines)
        if "/api/0/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/" in line
        and _executable_constructor(lines, i)
    ]
    if len(project) != 1:
        errors.append(
            "fresh-host project-events negative control: wanted exactly one executable project-scoped constructor, found %s"
            % len(project)
        )
    elif "dataset=" in lines[project[0]]:
        errors.append("fresh-host project-events negative control: project-scoped constructor gained dataset=")
    return errors


def _array_assignment_bodies(lines, var):
    """Return the fixed-corpus logical contents of each simple multiline array assignment.

    Shell arrays in the rotate probe table use `probes=(` on one line and `)` on a later
    line. This is deliberately not a general array grammar; it binds exactly that audited
    table shape so inert text outside the array cannot pose as a probe row.
    """
    bodies = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if not match or match.group(1) != var:
            continue
        body = [line]
        if re.search(r"=\s*\(\s*$", line):
            for j in range(i + 1, len(lines)):
                body.append(lines[j])
                if lines[j].strip() == ")":
                    break
        bodies.append((i, body))
    return bodies


def scan_rotate(path):
    lines = logical_lines(path)
    errors = []
    org_lines = [
        line
        for line in lines
        if "/organizations/${ORG}/events/" in line and line.strip() and not line.lstrip().startswith("#")
    ]
    expected = [
        "${CONTROL_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&per_page=1&field=title&field=timestamp",
        "${ORG_HOST}/api/0/organizations/${ORG}/events/?dataset=errors&field=count()&statsPeriod=1h",
    ]
    if len(org_lines) != 2:
        errors.append("rotate org rows: wanted exactly 2 organization /events/ probe rows, found %s" % len(org_lines))
    for fragment in expected:
        count = sum(line.count(fragment) for line in org_lines)
        if count != 1:
            errors.append("rotate org rows: wanted exactly one distinct probe %s, found %s" % (fragment, count))
    for line in org_lines:
        count = _dataset_key_count(line)
        if count != 1:
            errors.append("rotate org probe row has %s dataset query keys; exactly one is required" % count)

    project = [
        line
        for line in lines
        if "/projects/${ORG}/${PROJECT}/events/?per_page=1" in line and line.strip() and not line.lstrip().startswith("#")
    ]
    if len(project) != 1:
        errors.append("rotate project row: wanted exactly one project-scoped /events/ probe, found %s" % len(project))
    elif "dataset=" in project[0]:
        errors.append("rotate project row: project-scoped /events/ probe gained dataset=")

    loop_indexes = [
        i for i, line in enumerate(lines) if re.search(r"\bfor\s+u\s+in\s+\"\$\{probes\[@\]\}\"", line)
    ]
    if len(loop_indexes) != 1:
        errors.append('rotate probes array is not iterated exactly once as for u in "${probes[@]}"')
    if not any(re.search(r"\bget\s+\"\$u\"", line) for line in lines):
        errors.append('rotate probe loop variable is not consumed as get "$u"')

    readonly_literal = "readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes"
    readonly_indexes = [i for i, line in enumerate(lines) if line.strip() == readonly_literal]
    if len(readonly_indexes) != 1:
        errors.append("rotate probe table is not sealed exactly once by readonly PROFILE SECRET_NAME INTEGRATION EXPECTED_SCOPES probes")
    probe_assignments = _assignment_entries(lines, "probes")
    if len(probe_assignments) != 2:
        errors.append("rotate probe table does not contain exactly the ro and iac probes array assignments (found %s)" % len(probe_assignments))
    probe_text = "\n".join(
        line
        for _index, body in _array_assignment_bodies(lines, "probes")
        for line in body
    )
    for fragment in expected:
        count = probe_text.count(fragment)
        if count != 1:
            errors.append("rotate probe table carries %s inside probes array assignments exactly %s time(s), wanted 1" % (fragment, count))
    project_in_table = probe_text.count("/projects/${ORG}/${PROJECT}/events/?per_page=1")
    if project_in_table != 1:
        errors.append("rotate project probe is not carried inside probes array assignments exactly once (found %s)" % project_in_table)
    if len(readonly_indexes) == 1 and len(loop_indexes) == 1:
        readonly_index = readonly_indexes[0]
        loop_index = loop_indexes[0]
        if not readonly_index < loop_index:
            errors.append("rotate readonly probe-table seal does not precede the probe loop")
        late = [
            i
            for i in range(readonly_index + 1, loop_index)
            if _is_variable_mutation(lines[i], "probes")
        ]
        if late:
            errors.append("rotate probes array is reassigned after its readonly seal at logical line(s) %s" % ", ".join(str(i + 1) for i in late))
        body_indexes = {
            i
            for _start, body in _array_assignment_bodies(lines, "probes")
            for i in range(_start, _start + len(body))
        }
        early_mutations = [
            i
            for i in range(0, readonly_index)
            if i not in body_indexes and _is_variable_mutation(lines[i], "probes", allow_append=True)
        ]
        if early_mutations:
            errors.append("rotate probes array is overwritten outside its ro/iac table assignments at logical line(s) %s" % ", ".join(str(i + 1) for i in early_mutations))
    return errors


def scan_builder(path, dataset):
    lines = logical_lines(path)
    errors = []
    constructors = _org_events_constructors(lines)
    if len(constructors) != 1:
        return [
            "%s: wanted exactly one executable curl -G organization /events/ constructor, found %s"
            % (path, len(constructors))
        ]
    line = lines[constructors[0]]
    if not re.search(r"(?:^|[;|&]|\$\()\s*[\"']?\s*(?:curl|bc_curl)(?![A-Za-z0-9_])", line):
        errors.append("%s: organization /events/ --data-urlencode constructor is not a command-position curl/helper invocation" % path)
    g_count = len(G_RE.findall(line))
    if g_count != 1:
        errors.append("%s: organization /events/ --data-urlencode constructor carries curl -G/--get %s time(s), wanted exactly one" % (path, g_count))
    if _explicit_non_query_write(line):
        errors.append("%s: organization /events/ constructor carries an explicit POST/body-write mode" % path)
    entries = URLENCODE_DATASET_RE.findall(line)
    if len(entries) != 1:
        errors.append(
            "%s: constructor carries %s dataset entries; exactly one is required" % (path, len(entries))
        )
    elif entries[0][1] != dataset:
        errors.append(
            "%s: constructor dataset is %r, wanted %r" % (path, entries[0][1], dataset)
        )
    return errors


def scan_sentry(path):
    lines = logical_lines(path)
    text = "\n".join(lines)
    errors = []

    path_literal = 'PATH_PART="/api/0/organizations/${PINNED_ORG}/events/"'
    if text.count(path_literal) != 1:
        errors.append("wanted exactly one pinned organization-events PATH_PART, found %s" % text.count(path_literal))

    entries = URLENCODE_DATASET_RE.findall(text)
    if len(entries) != 1 or entries[0][1] != "errors":
        values = [value for _quote, value in entries]
        errors.append("wanted exactly one dataset=errors QARGS entry, found values %r" % values)

    outer = 'if [[ "$MODE" == "host-events" || "$MODE" == "liveness" ]]; then'
    first = text.find(outer)
    second = text.find(outer, first + len(outer)) if first >= 0 else -1
    if second < 0:
        errors.append("could not find the second outer host-events|liveness mode gate")
    else:
        inner = text.find('if [[ "$MODE" == "host-events" ]]; then', second)
        qpos = text.find("QARGS=(--data-urlencode", second)
        if qpos < 0 or inner < 0 or not second < qpos < inner:
            errors.append("initial QARGS assignment is not inside the outer mode gate before the inner host-events split")
        else:
            line = text[qpos:text.find("\n", qpos)]
            correct = [value for _quote, value in URLENCODE_DATASET_RE.findall(line) if value == "errors"]
            if len(correct) != 1:
                errors.append("dataset=errors is not the sole dataset entry on the initial shared QARGS assignment")
            if 'dataset=errors' not in line.split('--data-urlencode "project=', 1)[0]:
                errors.append("dataset=errors is not ahead of the project entry on the shared QARGS assignment")

    pinned_url_literal = 'URL="https://${PINNED_HOST}${PATH_PART}"'
    unpinned_url_literal = 'URL="https://${HOST}${PATH_PART}"'
    if text.count(pinned_url_literal) != 1:
        errors.append("organization-events URL is not built exactly once from the pinned host and PATH_PART")
    url_entries = _assignment_entries(lines, "URL")
    if len(url_entries) != 2 or text.count(pinned_url_literal) != 1 or text.count(unpinned_url_literal) != 1:
        errors.append("organization-events URL producer shape is not exactly the pinned/unpinned host alternatives")

    case_path_re = re.compile(r"^\s*(?:issue|latest-event|tag-values|host-events\|liveness)\)\s+PATH_PART=")
    path_entries = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if case_path_re.search(line) or (match and match.group(1) == "PATH_PART"):
            path_entries.append((i, line))
    if len(path_entries) != 4:
        errors.append("wanted exactly four mode-case PATH_PART assignments, found %s" % len(path_entries))
    if path_entries and url_entries:
        path_assignment_indexes = {i for i, _line in path_entries}
        first_path_index = min(path_assignment_indexes)
        first_url_index = min(i for i, _line in url_entries)
        path_mutations = [
            i
            for i in range(first_path_index + 1, first_url_index)
            if i not in path_assignment_indexes and _is_variable_mutation(lines[i], "PATH_PART")
        ]
        if path_mutations:
            errors.append("PATH_PART producer is overwritten before URL construction at logical line(s) %s" % ", ".join(str(i + 1) for i in path_mutations))

    curl_indexed = [
        (i, line) for i, line in enumerate(lines) if "curl" in line and "${QARGS[@]}" in line and '"$URL"' in line
    ]
    if len(curl_indexed) != 1:
        errors.append("wanted exactly one curl invocation consuming QARGS and URL, found %s" % len(curl_indexed))
    elif not G_RE.search(curl_indexed[0][1]):
        errors.append("sentry-issue organization-events curl invocation is missing -G")
    elif _explicit_non_query_write(curl_indexed[0][1]):
        errors.append("sentry-issue organization-events curl invocation carries an explicit POST/body-write mode")

    qargs_entries = _assignment_entries(lines, "QARGS")
    nonappend_qargs = []
    for i, line in qargs_entries:
        match = ASSIGN_RE.match(line)
        if match and match.group(2) != "+":
            nonappend_qargs.append(i)
    if len(nonappend_qargs) != 1:
        errors.append("wanted exactly one non-append initial QARGS assignment, found %s" % len(nonappend_qargs))
    if len(curl_indexed) == 1:
        curl_index = curl_indexed[0][0]
        after_curl = [i for i, _line in qargs_entries if i > curl_index]
        if after_curl:
            errors.append("QARGS assignment after its curl consumption at logical line(s) %s" % ", ".join(str(i + 1) for i in after_curl))
        if len(nonappend_qargs) == 1:
            qargs_mutations = _producer_mutations(
                lines,
                "QARGS",
                nonappend_qargs[0],
                curl_index,
                allow_append=True,
            )
            if qargs_mutations:
                errors.append(
                    "QARGS producer is overwritten or unset before curl consumption at logical line(s) %s"
                    % ", ".join(str(i + 1) for i in qargs_mutations)
                )

    if len(curl_indexed) == 1 and url_entries:
        curl_index = curl_indexed[0][0]
        url_assignment_indexes = {i for i, _line in url_entries}
        first_url_index = min(url_assignment_indexes)
        late_url = [
            i
            for i in range(first_url_index + 1, curl_index)
            if i not in url_assignment_indexes and _is_variable_mutation(lines[i], "URL")
        ]
        if late_url:
            errors.append("URL producer is overwritten after the pinned/unpinned host selection before curl at logical line(s) %s" % ", ".join(str(i + 1) for i in late_url))

    modes = {
        "issue": re.compile(r"^\s*issue\)\s+PATH_PART="),
        "latest-event": re.compile(r"^\s*latest-event\)\s+PATH_PART="),
        "tag-values": re.compile(r"^\s*tag-values\)\s+PATH_PART="),
    }
    for mode, pattern in modes.items():
        rows = [line for line in lines if pattern.search(line)]
        if len(rows) != 1:
            errors.append("%s mode PATH_PART control is not present exactly once (found %s)" % (mode, len(rows)))
        elif "dataset=" in rows[0]:
            errors.append("%s mode PATH_PART gained dataset=" % mode)
    return errors


def _assignment_entries(lines, var):
    out = []
    for i, line in enumerate(lines):
        match = ASSIGN_RE.match(line)
        if match and match.group(1) == var:
            out.append((i, line))
    return out


def _bound_query_assignment(lines, errors, constructor_index):
    query_entries = _assignment_entries(lines, "QUERY")
    if len(query_entries) != 1:
        errors.append("wanted exactly one executable QUERY assignment, found %s" % len(query_entries))
    elif "is_transaction:true" not in query_entries[0][1]:
        errors.append("the sole QUERY assignment does not carry is_transaction:true")

    query_ref = _var_ref_re("QUERY")
    enc_entries = _assignment_entries(lines, "QUERY_ENC")
    if len(enc_entries) != 1:
        errors.append("wanted exactly one QUERY_ENC derivation, found %s" % len(enc_entries))
    elif not query_ref.search(enc_entries[0][1]):
        errors.append("the sole QUERY_ENC derivation does not reference QUERY")

    if len(query_entries) == 1 and len(enc_entries) == 1:
        query_index = query_entries[0][0]
        enc_index = enc_entries[0][0]
        if not query_index < enc_index:
            errors.append("QUERY_ENC is not derived after the sole QUERY assignment")
        else:
            query_mutations = _producer_mutations(lines, "QUERY", query_index, enc_index)
            if query_mutations:
                errors.append("QUERY is overwritten before the QUERY_ENC derivation at logical line(s) %s" % ", ".join(str(i + 1) for i in query_mutations))
        if constructor_index is not None and not enc_index < constructor_index:
            errors.append("QUERY_ENC is not derived before the organization /events/ constructor")
        elif constructor_index is not None:
            enc_mutations = _producer_mutations(lines, "QUERY_ENC", enc_index, constructor_index)
            if enc_mutations:
                errors.append("QUERY_ENC is overwritten before the organization /events/ constructor at logical line(s) %s" % ", ".join(str(i + 1) for i in enc_mutations))


def scan_spans(path, needle, want):
    errors = _scan_direct(path, needle, int(want))
    lines = logical_lines(path)
    base = path.rsplit("/", 1)[-1]
    executable_text = "\n".join(line for line in lines if line.strip() and not line.lstrip().startswith("#"))

    constructors = _org_events_constructors(lines)
    constructor_index = constructors[0] if len(constructors) == 1 else None
    _bound_query_assignment(lines, errors, constructor_index)

    count = executable_text.count("is_transaction:true")
    if count != 1:
        errors.append("%s: wanted exactly one executable is_transaction:true query term, found %s" % (base, count))
    count = executable_text.count("field=title")
    if count != 0:
        errors.append("%s: retired field=title remains (%s occurrence(s))" % (base, count))

    if base == "cwv-field-rum-9178.sh":
        fragment = "field=transaction&field=timestamp&field=transaction.op"
        if executable_text.count(fragment) != 1:
            errors.append("%s: transaction field shape is not present exactly once" % base)
        for field in ("measurements.lcp", "measurements.fcp", "measurements.cls", "measurements.inp", "measurements.ttfb"):
            token = "field=" + field
            if executable_text.count(token) != 1:
                errors.append("%s: measurement %s is not present exactly once" % (base, field))
    elif base == "dashboard-cold-tiers-8978.sh":
        fragment = "field=transaction&field=timestamp&field=span.duration"
        if executable_text.count(fragment) != 1:
            errors.append("%s: transaction/duration field shape is not present exactly once" % base)
        count = executable_text.count("transaction.duration")
        if count != 0:
            errors.append("%s: retired transaction.duration remains (%s occurrence(s))" % (base, count))
    else:
        errors.append("%s: unknown spans manifest file" % base)
    return errors


SCANNERS = {
    "direct": scan_direct,
    "control": scan_control,
    "fresh": scan_fresh,
    "rotate": scan_rotate,
    "builder": scan_builder,
    "sentry": scan_sentry,
    "spans": scan_spans,
}


def main(argv):
    if len(argv) < 3:
        print("usage: sentry-events-dataset-scan.py <type> <file> [needle] [want]", file=sys.stderr)
        return 2
    kind, path = argv[1], argv[2]
    if kind not in SCANNERS:
        print("unknown scan type %s" % kind, file=sys.stderr)
        return 2
    args = argv[3:]
    if kind in ("direct", "control", "fresh", "spans"):
        if len(args) != 2:
            print("%s scan requires <needle> <want>" % kind, file=sys.stderr)
            return 2
    elif kind == "builder":
        if len(args) != 1:
            print("builder scan requires <dataset>", file=sys.stderr)
            return 2
    elif args:
        print("%s scan takes no needle arguments" % kind, file=sys.stderr)
        return 2

    errors = SCANNERS[kind](path, *args)
    if errors:
        print("\n".join(errors))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
