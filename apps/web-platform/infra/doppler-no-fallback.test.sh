#!/usr/bin/env bash
# shellcheck disable=SC2016  # single-quoted mutation bodies are LITERAL shell/unit text written into
# fixture copies by design: $D / ${DOPPLER_BIN} must NOT expand here, they are what the scanner reads.
#
# Guard 1 / Guard 2 (#13634) — host `doppler run` never uses the fallback file.
#
# WHY THIS FILE EXISTS
# ====================
# `doppler run` and `doppler secrets download --format json` write an ENCRYPTED COPY OF THE WHOLE
# CONFIG to disk (the "fallback file") unless `--no-fallback` is passed. `--no-file` does not stop it.
# On a host, that file sits on the root disk next to the key that decrypts it, so a LUKS passphrase
# fetched at boot outlives the boot. #13634 added `--no-fallback` to the git-data and inngest
# cloud-init calls; this suite keeps every other host call honest.
#
# GUARD 1 — PROPERTY. Every `doppler run` / `doppler secrets download` invocation in a file under
# apps/web-platform/infra/ passes `--no-fallback` as a DOPPLER flag (before the child command), with
# no later `--no-fallback=false`, or its site is named in ACK_REASONS with a category whose reason
# names a tracking issue. ACK_CARDINALITY pins the escape hatch so it cannot grow silently.
#
# GUARD 2 — PROPERTY. The two git-data first-boot calls inject exactly {GIT_DATA_LUKS_KEY}, and every
# name of the git-data Doppler config (doppler_secret resources in git-data*.tf) that their children
# read is either in that bound or in OPTIONAL_NAMES with a stated fallback.
#
# ONE PATH. enumerate_files() (tracked tree, split by extension) -> logical_lines() (comments dropped
# FIRST, then continuations joined, then terraform `$$` un-escaped) -> doppler_invocations() (every
# match on a line, literal and variable spellings, flag prefix ends at `--` / `--command` / the first
# non-flag token). Every surface — runcmd, heredoc bodies, write_files content, unit files, .tf
# heredocs — reaches the check only through those three stages.
#
# HOW TO FIX A RED
# ================
#   FINDING, real call:   add `--no-fallback` to the doppler flags, BEFORE the `--` separator.
#   FINDING, mere text:   reword it so it no longer reads as an invocation (e.g. "the Doppler CLI
#                         run step"); a text mention that cannot be reworded here is an ack with the
#                         `mention` category.
#   STALE-ACK:            the acked site was fixed or removed — delete its ACK_REASONS entry and
#                         lower ACK_CARDINALITY in the same commit.
#   ACK-ANCHOR:           the acked site's line changed — re-anchor the entry on its new text.
#   UNPARSED:             a line names Doppler right before `run`/`secrets download` but the
#                         scanner could not parse it as a call (a list-form argv, an unknown
#                         spelling, or a call in an excluded extension). Rewrite it as a shell call,
#                         or teach INVOKE_RE the spelling AND add a mutation row for it.
#   G2_FAIL:              the git-data bound changed, or a bounded child now reads an unlisted name.
#   An ack, concretely:   '<site key from --census>': ('<substring of the flagged line>',
#                         '<category>') in ACK_REASONS (the category carries the issue number),
#                         and ACK_CARDINALITY + 1.
#   Fixing an ACKED site: rows 17-20, H6 and some identity pins name acked sites and the pinned
#                         count; when a follow-up fixes those sites, move each row to a site that is
#                         still acked (or to a synthetic file) in the same commit.
#   New acks are for DEFERRED calls with a tracking issue, reviewed like any guard change.
#
# WHAT IT DOES NOT SEE (accepted at the #13634 review; reviewer-owned, no live instance in the tree
# on 2026-12-18): a call reached only through indirection a line scanner cannot resolve (an alias,
# a wrapper function, an array `"${CMD[@]}"`, a variable named without DOPPLER, set in another file
# and called without --project/--config), and an argv split across lines (a multi-line YAML or .py
# list, a folded YAML scalar with the binary and the verb on different lines). Within ONE logical
# line, every shape that names the binary is parsed or reds (call_shapes(), call by call).
#
# THE ANCHOR, STATED. ACK_REASONS and its cardinality live in the same file, so one diff can widen
# both: the guard proves consistency, review is the outside anchor (same stance as
# doppler-injection-bound.test.sh). A merge-base comparison was considered and rejected (#13634 plan).
#
# MODES. `bash doppler-no-fallback.test.sh --census` scans the real tree once and prints the census
# and findings (exit 0 when clean). With no argument it runs the full battery.
#
# Self-contained: pure bash + python3. No network, root, docker, terraform or doppler needed.
# COPIED, NOT SOURCED: infra suites are inlined by policy (ADR-177 §A3).
set -euo pipefail

# /tmp on the dev host is a shared tmpfs; /var/tmp is disk-backed.
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_ROOT="${DOPPLER_NO_FALLBACK_INFRA_ROOT:-$SCRIPT_DIR}"

PASS=0
FAIL=0
# fail() MUST return 0 so `set -e` does not abort at the first failing assertion. The sole exit
# chokepoint is the final `[[ "$FAIL" -eq 0 ]] || exit 1`.
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; [[ -n "${2:-}" ]] && echo "        $2"; return 0; }

# INSTRUMENT SELF-TEST (copied from doppler-injection-bound.test.sh). Prove both counters move, then
# reset; a neutered fail() would otherwise report a clean run. Output suppressed on purpose.
pass "instrument self-test" >/dev/null
fail "instrument self-test" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'FATAL: assertion counters are broken (PASS=%s FAIL=%s, expected 1/1).\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0
FAIL=0

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT INT TERM HUP

# ── the scanner ───────────────────────────────────────────────────────────────────────────────
SCANNER="$TMPROOT/scanner.py"
cat > "$SCANNER" <<'PYEOF'
#!/usr/bin/env python3
"""Guard 1 / Guard 2 scanner (#13634). Usage: scanner.py <infra root>
                                              scanner.py --freeze <src> <dst>"""
import os
import re
import shutil
import subprocess
import sys

# ── stage 1: enumerate_files() ───────────────────────────────────────────────────────────────
ADMITTED = ('.yml', '.yaml', '.sh', '.service', '.timer', '.tf', '.tmpl', '.conf', '.toml', '.sudoers', '.py', '.awk')
# Each excluded extension says why nothing in it reaches a host as an executed Doppler call.
EXCLUDED = {
    '.md': 'documentation',
    '.golden': 'test fixture (expected output)',
    '.json': 'data',
    '.jsonl': 'data',
    '.tsv': 'suite registration data',
    '.txt': 'data and allowlists',
    '.pub': 'public keys',
    '.lock': 'lockfiles',
    '.hcl': 'terraform lock and test files, never rendered to a host',
    '.sql': 'database migrations',
    '.mjs': 'Worker / node sources, not host shell',
    '.bpf': 'filter source',
    '.tfvars': 'terraform variable values',
    '.gitignore': 'git metadata',
    '.fingerprint': 'data',
    '.env': 'example env values',
    '.pr4a-baseline': 'data',
    '.local': 'data',
    '.profile': 'data',
}
# Named files excluded by PATH, each with its reason. Pinned: a listed path that no longer exists
# is a STALE-EXCLUSION, so the list cannot outlive the file it excuses.
EXCLUDED_PATHS = {
    'cloud-init-inngest-doppler-checks.py':
        'test helper driven by cloud-init-inngest-bootstrap.test.sh; it quotes CLI install lines as data',
}
TEMPLATEFILE_EXT = ('.yml', '.yaml', '.tf', '.tmpl')
# The one excluded extension the UNPARSED check also skips: documentation is never delivered to a
# host and quotes operator command lines by design. Every other excluded extension is still read
# for call shapes (a .mjs copied into an image, a .json hook carrying a command).
DOC_EXT = ('.md',)


def ext_of(name):
    base = os.path.basename(name)
    if base.startswith('.') and base.count('.') == 1:
        return base
    return os.path.splitext(base)[1]


def tracked_listing(root):
    """`git ls-files` when the root is in a work tree, else a walk (a sandbox is a frozen copy of
    the tracked tree, so the walk sees exactly the tracked files)."""
    try:
        out = subprocess.run(['git', '-C', root, 'ls-files', '-z', '.'], capture_output=True, check=True)
        names = [n for n in out.stdout.decode('utf-8', 'replace').split('\0') if n]
        if names:
            return names
    except (OSError, subprocess.CalledProcessError):
        pass
    names = []
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if x not in ('.terraform', '.git')]
        for f in files:
            names.append(os.path.relpath(os.path.join(d, f), root))
    return names


def enumerate_files(root):
    out = []
    for rel in sorted(tracked_listing(root)):
        if rel.endswith('.test.sh') or rel in EXCLUDED_PATHS:
            continue
        path = os.path.join(root, rel)
        e = ext_of(rel)
        if os.path.islink(path):
            out.append((rel, e, 'symlink'))
            continue
        if not os.path.isfile(path):
            continue
        if e in ADMITTED:
            cls = 'admitted'
        elif e in EXCLUDED:
            cls = 'excluded'
        elif e == '':
            with open(path, 'rb') as fh:
                cls = 'admitted' if fh.read(2) == b'#!' else 'unclassified'
        else:
            cls = 'unclassified'
        out.append((rel, e, cls))
    return out


# ── stage 2: logical_lines() ─────────────────────────────────────────────────────────────────
COMMENT_RE = re.compile(r'^[ \t]*#')


def logical_lines(text, ext):
    """Comment lines go FIRST: in shell a comment ending in a backslash does not continue."""
    kept = [(i, l) for i, l in enumerate(text.split('\n'), 1) if not COMMENT_RE.match(l)]
    out, parts, start = [], None, None
    for i, line in kept:
        if parts is None:
            parts, start = [line], i
        else:
            parts.append(line.lstrip())
        if parts[-1].endswith('\\'):
            parts[-1] = parts[-1][:-1]
            continue
        out.append((start, ' '.join(parts)))
        parts = None
    if parts is not None:
        out.append((start, ' '.join(parts)))
    if ext in TEMPLATEFILE_EXT:
        out = [(n, l.replace('$$', '$')) for n, l in out]
    return out


# ── stage 3: doppler_invocations() ───────────────────────────────────────────────────────────
# The binary: the literal (bare, quoted, by path, or as `ExecStart=-doppler`), a @@SENTINEL@@ a
# unit template substitutes later, `$(command -v doppler)`, or a variable holding it (`$V`, `"$V"`,
# `${V}`, `${V:-doppler}`, `${var.v}`), optionally followed by Doppler GLOBAL flags, then the verb.
# Every match on the line is reported, not the first. `(?!-)` after the dashes keeps the flag group
# linear: without it `-{1,2}[\w-]+` can split `--x` two ways and backtracks exponentially on a line
# with many flags and no verb.
INVOKE_RE = re.compile(
    r'(?:(?:(?<![\w.-])|(?<==-))["\']?(?:/usr/(?:local/)?bin/)?doppler["\']?(?![\w-])'
    r'|@@\w*DOPPLER\w*@@'
    r'|"?\$\((?:command[ \t]+-v|which)[ \t]+doppler\)"?'
    r'|"\$\{?(?P<v1>\w+)\}?"|"?\$\{(?:(?:var|local)\.)?(?P<v2>\w+)(?::?[-=+?][^}]*)?\}"?|\$(?P<v3>\w+))'
    r'(?:[ \t]+-{1,2}(?!-)[\w-]+(?:=\S+)?(?:[ \t]+(?!run\b|secrets\b|-)'
    r'(?:"[^"\n]*"|\'[^\'\n]*\'|\$\([^)\n]*\)|[^\s;|&]+))?)*?'
    r'[ \t]+(?P<verb>run|secrets[ \t]+download)\b')
# The INDEPENDENT enumerator (totality, not a second spelling list): call_shapes() walks the
# line's shell words (a quote- and $( )-aware tokenizer, linear, no regex backtracking) and reports
# every word that names Doppler (the lowercase CLI name, or DOPPLER inside a $VAR, ${...} or
# @@SENTINEL@@) and is followed, past flags and their values, by `run` or `secrets download`. It is
# applied to every tracked file, excluded extensions included (only DOC_EXT is skipped), and each
# shape must coincide with a parsed INVOKE_RE call on the same line, CALL BY CALL: a compliant call
# on a line cannot hide an unparsed one beside it.
SPLIT = set(' \t,[]();|&')


def shell_words(line):
    """(offset, word) pairs, split on whitespace, commas, brackets and ; | & outside quotes and
    outside $( ... ). Linear in the line; an unbalanced quote just runs to the end."""
    out, start, q, depth, i, n = [], None, None, 0, 0, len(line)
    while i < n:
        c = line[i]
        if q:
            if c == '\\' and q == '"':
                i += 2
                continue
            if c == q:
                q = None
        elif c in '\'"':
            q = c
            if start is None:
                start = i
        elif c == '$' and i + 1 < n and line[i + 1] == '(':
            depth += 1
            if start is None:
                start = i
            i += 2
            continue
        elif c == ')' and depth:
            depth -= 1
        elif depth == 0 and c in SPLIT:
            if start is not None:
                out.append((start, line[start:i]))
                start = None
            if c in ';|&':
                out.append((i, c))
            i += 1
            continue
        elif start is None:
            start = i
        i += 1
    if start is not None:
        out.append((start, line[start:]))
    return out


def names_doppler(w):
    """The word IS the binary: `doppler`, a path or assignment ending in it, or an expansion /
    @@SENTINEL@@ naming it. Prose such as `doppler:` or `soleur-doppler-fetch.sh` is not."""
    b = w.strip('\'"').lstrip('-')
    if '$' in b or '@@' in b:
        return 'DOPPLER' in b or 'doppler' in b
    return b == 'doppler' or b.endswith(('/doppler', '=doppler', '=-doppler'))


QUOTED_RE = re.compile(r'"([^"\n]*)"|\'([^\'\n]*)\'')


def call_shapes(line, depth=0):
    """Offsets of words that name Doppler and are followed, past Doppler-style flags and their
    values, by `run` or `secrets download`. A quoted word is searched once more inside (a
    `bash -c '...'` body, a JSON command string)."""
    if 'oppler' not in line and 'OPPLER' not in line:
        return []
    ws = shell_words(line)
    out = []
    for k, (off, w) in enumerate(ws):
        if depth == 0 and ('"' in w or "'" in w):
            for qm in QUOTED_RE.finditer(w):
                inner = qm.group(1) if qm.group(1) is not None else qm.group(2)
                out += [(off + qm.start() + 1 + o, ln) for o, ln in call_shapes(inner, 1)]
        if not names_doppler(w):
            continue
        j = k + 1
        while j < len(ws):
            t = ws[j][1].strip('\'"')
            if t.startswith('-') and t != '--':
                j += 1
                if '=' not in t and j < len(ws):
                    nt = ws[j][1].strip('\'"')
                    if not nt.startswith('-') and nt not in ('run', 'secrets') and ws[j][1] not in (';', '|', '&'):
                        j += 1
                continue
            break
        if j < len(ws):
            t = ws[j][1].strip('\'"')
            if t == 'run' or (t == 'secrets' and j + 1 < len(ws) and ws[j + 1][1].strip('\'"') == 'download'):
                out.append((off, len(w)))
    return out


def strip_comment(line):
    """The line up to an unquoted `#` that starts a word (a trailing shell comment)."""
    q = None
    for i, c in enumerate(line):
        if q:
            if c == q:
                q = None
        elif c in '\'"':
            q = c
        elif c == '#' and (i == 0 or line[i - 1] in ' \t'):
            return line[:i]
    return line


VALUE_FLAGS = {
    '--project', '-p', '--config', '-c', '--only-secrets', '--config-dir', '--token', '-t',
    '--fallback', '--mount', '--mount-format', '--mount-template', '--mount-max-reads',
    '--name-transformer', '--format', '--fallback-passphrase', '--api-host', '--dashboard-host',
    '--scope', '--configuration', '--passphrase', '--dynamic-ttl', '--attempts', '--timeout',
    '--watch-timeout', '--forward-signals', '--no-exit-on-missing-only-secrets-value',
    '--dns-resolver-address', '--dns-resolver-proto', '--dns-resolver-timeout',
    '--dns-resolver-concurrency',
}
SEP_RE = re.compile(r'(?<=\s)--(?=\s)|(?<![-\w])--command(?=[= ])')


def flag_prefix(rest):
    """The Doppler flags after the verb: ends at `--`, `--command`, or the first non-flag token."""
    toks = rest.split()
    prefix, i = [], 0
    while i < len(toks):
        t = toks[i].strip('\'"')
        if t == '--' or t.startswith('--command') or not t.startswith('-'):
            break
        prefix.append(t)
        if '=' not in t and t in VALUE_FLAGS and i + 1 < len(toks):
            prefix.append(toks[i + 1].strip('\'"'))
            i += 1
        i += 1
    return prefix


BOOL_TRUE = ('1', 't', 'T', 'TRUE', 'true', 'True')


def no_fallback_state(prefix):
    """Last word wins, as in the CLI's flag parser (Go strconv.ParseBool spellings). True only if
    the final setting is true; a value ParseBool would not read as true fails closed."""
    state = False
    for t in prefix:
        if t == '--no-fallback':
            state = True
        elif t.startswith('--no-fallback='):
            state = t.split('=', 1)[1] in BOOL_TRUE
    return state


def doppler_invocations(line, file_text):
    out = []
    for m in INVOKE_RE.finditer(line):
        var = m.group('v1') or m.group('v2') or m.group('v3')
        prefix = flag_prefix(line[m.end():])
        if var:
            # Fail closed: a variable counts when it is assigned a doppler path in the same file,
            # when its name says DOPPLER, or when the call carries --project/--config.
            if not (re.search(r'\b%s=[^;\n]*doppler' % re.escape(var), file_text)
                    or 'DOPPLER' in var.upper()
                    or any(p in ('--project', '-p', '--config', '-c') for p in prefix)):
                continue
        verb = 'secrets download' if m.group('verb').startswith('secrets') else 'run'
        out.append({'verb': verb, 'prefix': prefix, 'flagged': no_fallback_state(prefix),
                    'start': m.start()})
    return out


HEREDOC_TAG_RE = re.compile(r"<<-?\s*['\"]?\.?([A-Za-z_][A-Za-z0-9_]*)")
INTERPRETERS = ('bash', 'sh', 'dash', 'env')


def site_label(line, inv):
    """The stable half of a site id: the child's heredoc tag, else the basename of the first
    non-interpreter path among the child's first three words, else its first word. A call with no
    `--`/`--command` has no child: `secrets-download`, or `mention` for a `run` (text naming the
    CLI that runs nothing)."""
    tail = line[inv['start']:]
    sep = SEP_RE.search(tail)
    if not sep:
        return 'secrets-download' if inv['verb'] == 'secrets download' else 'mention'
    child = tail[sep.end():].lstrip('= ')
    t = HEREDOC_TAG_RE.search(child)
    if t:
        return t.group(1)
    words = [w.strip('\'"();,') for w in child.split()[:3]]
    for w in words:
        if '/' in w and not w.startswith('-'):
            b = w.rstrip('/').rsplit('/', 1)[-1]
            if b and b not in INTERPRETERS:
                return b
    for w in words:
        w = re.sub(r'[^\w.@-]', '', w.rsplit('/', 1)[-1])
        if w:
            return w
    return 'text'


# ── the ack table ────────────────────────────────────────────────────────────────────────────
# category -> (tracking issue, reason). Issue state is not checked offline.
ACK_CATEGORIES = {
    'registry': (14369, 'registry host: an edit to cloud-init-registry.yml replaces the production '
                        'registry host, so its fix is an operator-authorized merge'),
    'registry-text': (14369, 'echo text naming the CLI, not a call; reworded in the registry PR'),
    'inngest-image': (14370, 'staged into the inngest host image: needs an image rebuild, a digest pin '
                             'bump and one operator-dispatched inngest-host-replace'),
    'web': (7775, 'web host unit or script, fixed with the web-host doppler units'),
    'web-docker': (7775, '`secrets download --format docker` writes no fallback at 3.75.3; the flag is '
                         'added there only for uniformity'),
    'mention': (13634, 'text that names the CLI and runs nothing (echo, printf help, a description, '
                       'a match pattern), or an operator/CI command line, never delivered to a host'),
}
# site key -> (content anchor on the site's logical line, category)
ACK_REASONS = {
    'cloud-init-registry.yml::zot-disk-heartbeat.sh': ('--config prd -- /usr/local/bin/zot-disk-heartbeat.sh', 'registry'),
    'cloud-init-registry.yml::REGOPENEOF': ('--project soleur-registry --config prd -- bash -s', 'registry'),
    'cloud-init-registry.yml::soleur-private-nic-guard.sh': ('--config prd -- /usr/local/bin/soleur-private-nic-guard.sh', 'registry'),
    'cloud-init-registry.yml::REGLUKSEOF': ('--project soleur-registry --config prd -- bash -s', 'registry'),
    'cloud-init-registry.yml::ZOTEOF': ('--project soleur-registry --config prd -- bash -s', 'registry'),
    'cloud-init-registry.yml::zot-disk-heartbeat.sh#2': ('-- bash /usr/local/bin/zot-disk-heartbeat.sh || true', 'registry'),
    'cloud-init-registry.yml::soleur-private-nic-guard.sh#2': ('-- bash /usr/local/bin/soleur-private-nic-guard.sh || true', 'registry'),
    'cloud-init-registry.yml::ZLSBOOTEOF': ('--project soleur-registry --config prd -- bash -s', 'registry'),
    'cloud-init-registry.yml::mention': ('SOLEUR_ZOT_DISK not shipped', 'registry-text'),
    'cloud-init-registry.yml::mention#2': ('SOLEUR_PRIVATE_NIC not shipped', 'registry-text'),
    'inngest-bootstrap.sh::inngest-server-launch.sh': ('-- /usr/local/bin/inngest-server-launch.sh', 'inngest-image'),
    'inngest-bootstrap.sh::inngest-server-flip-guard.sh': ('-- /usr/local/bin/inngest-server-flip-guard.sh', 'inngest-image'),
    'inngest-bootstrap.sh::inngest-trace-retention.sh': ('inngest-trace-retention.lock @@DOPPLER_BIN@@ run --config', 'inngest-image'),
    'inngest-bootstrap.sh::@@HEARTBEAT_SCRIPT@@': ('ExecStart=@@DOPPLER_BIN@@ run --config @@DOPPLER_CONFIG@@ --', 'inngest-image'),
    'inngest-bootstrap.sh::inngest-trace-retention.sh#2': ('"$DOPPLER_BIN" run --config "$DOPPLER_CONFIG" --', 'inngest-image'),
    'inngest-bootstrap.sh::vector': ('-- /usr/local/bin/vector --config /etc/vector/vector.toml', 'inngest-image'),
    'inngest-cutover-flip.service::inngest-cutover-flip.sh': ('--only-secrets INNGEST_CUTOVER_FLIP', 'inngest-image'),
    'inngest-redis.service::inngest-redis-acl.sh': ('--only-secrets INNGEST_REDIS_PASSWORD -- /usr/local/bin/inngest-redis-acl.sh', 'inngest-image'),
    'ci-deploy.sh::secrets-download': ('doppler secrets download --no-file --format docker --project soleur --config prd', 'web-docker'),
    'soleur-doppler-fetch.sh::secrets-download': ('doppler secrets download --no-file --format docker --project soleur --config prd', 'web-docker'),
    'container-restart-monitor.service::container-restart-monitor.sh': ('-- /usr/local/bin/container-restart-monitor.sh', 'web'),
    'cron-egress-alarm@.service::cron-egress-alarm.sh': ('-- /usr/local/bin/cron-egress-alarm.sh %i', 'web'),
    'cron-egress-firewall.service::cron-egress-nftables.sh': ('-- /usr/local/bin/cron-egress-nftables.sh', 'web'),
    'cron-egress-resolve.service::cron-egress-resolve.sh': ('-- /usr/local/bin/cron-egress-resolve.sh', 'web'),
    'inngest-consumer-probe.service::inngest-consumer-probe.sh': ('-- /usr/local/bin/inngest-consumer-probe.sh', 'web'),
    'soleur-host-bootstrap.sh::vector': ('"$D" run --project soleur --config prd -- /usr/local/bin/vector', 'web'),
    'web-bash-synthetic.service::web-bash-synthetic.sh': ('--project soleur --config prd -- /bin/bash -p /usr/local/bin/web-bash-synthetic.sh', 'web'),
    'web-git-data-probe.service::web-git-data-probe.sh': ('-- /usr/local/bin/web-git-data-probe.sh', 'web'),
    'web-private-nic-guard.service::web-private-nic-guard.sh': ('-- /usr/local/bin/web-private-nic-guard.sh', 'web'),
    'web-zot-consumer-probe.service::web-zot-consumer-probe.sh': ('-- /usr/local/bin/web-zot-consumer-probe.sh', 'web'),
    'cutover-verify.sh::n': ("printf '#   doppler run -p soleur -c prd_terraform", 'mention'),
    'git-data-luks-reopen-failure.service::git-data-emit': ('doppler run, exec, or start timeout', 'mention'),
    'heredoc-hazard-units.awk::mention': ('doppler run /)', 'mention'),
    'infra-config-gate.sh::betterstack-query.sh': ('-c prd_terraform -- scripts/betterstack-query.sh', 'mention'),
    'modules/git-data-userdata/variables.tf::mention': ('exits 1 before the LUKS heredoc', 'mention'),
    'modules/git-data-userdata/variables.tf::mention#2': ('invocations name', 'mention'),
    'resend-inbound-bootstrap.sh::bash': ('-- bash $0" >&2', 'mention'),
    'web-private-nic-guard.sh::mention': ('SOLEUR_PRIVATE_NIC', 'mention'),
    'web-zot-consumer-probe.sh::mention': ('an anonymous probe gets 401', 'mention'),
}
# Pinned: adding an ack without raising this is a CARDINALITY red, and so is fixing a site without
# removing its ack (STALE-ACK). Lower it in the same commit that removes acks.
ACK_CARDINALITY = 39

# ── floors (real-tree scan; a sandbox is a copy of the real tree) ────────────────────────────
# About 90% of the measured values (2026-12-18, after the #13634 review: 292 admitted files, 58
# invocations), so a partial collapse of the walk or the matcher reds, not only a total one. Lower a
# floor only if you removed files or call sites.
MIN_FILES = 260
MIN_INVOCATIONS = 52

REMEDY = ('        remedy: real call -> add --no-fallback before the child command; text that merely '
          'mentions the command -> reword it (e.g. "the Doppler CLI run step"); new acks are for '
          'deferred calls with a tracking issue, reviewed like any guard change: add '
          "'<site key>': ('<substring of the flagged line>', '<category>') to ACK_REASONS (the category "
          'carries the issue number) and raise ACK_CARDINALITY by 1. `bash doppler-no-fallback.test.sh '
          '--census` lists every site.')


def scan(root):
    files = enumerate_files(root)
    sites, findings, nadmitted = [], [], 0
    for rel, e, cls in files:
        if cls == 'symlink':
            findings.append('FINDING site=%s reason=a tracked symlink is not scanned — commit the file '
                            'itself, or exclude it by path with a reason' % rel)
            continue
        if cls == 'admitted':
            nadmitted += 1
        with open(os.path.join(root, rel), encoding='utf-8', errors='replace') as fh:
            text = fh.read()
        seen = {}
        for n, line in logical_lines(text, e):
            if e in DOC_EXT:
                break
            shapes = call_shapes(line)
            invs = doppler_invocations(line, text) if shapes and cls != 'excluded' else []
            unparsed = [o for o, ln in shapes if cls == 'excluded'
                        or not any(o - 1 <= iv['start'] < o + ln for iv in invs)]  # -1: INVOKE_RE may start on a quote
            if unparsed:
                findings.append('FINDING site=%s line=%d reason=UNPARSED doppler call shape (%s) — write '
                                'it as a shell call the scanner parses (`doppler run --no-fallback ... --`), '
                                'or teach INVOKE_RE the spelling with a mutation row'
                                % (rel, n, 'excluded extension %r' % e if cls == 'excluded' else 'unknown spelling'))
            if cls == 'excluded':
                continue
            # Every INVOKE_RE match ends in the verb `run` or `download`; a line holding neither
            # cannot match, so skipping it changes no verdict, only the time.
            if 'run' not in line and 'download' not in line:
                continue
            for inv in doppler_invocations(line, text):
                if cls == 'unclassified':
                    findings.append('FINDING site=%s line=%d reason=unclassified extension %r — add it to '
                                    'ADMITTED or EXCLUDED (with a reason)' % (rel, n, e or '(none)'))
                    continue
                k0 = '%s::%s' % (rel, site_label(line, inv))
                seen[k0] = seen.get(k0, 0) + 1
                key = k0 if seen[k0] == 1 else '%s#%d' % (k0, seen[k0])
                sites.append({'key': key, 'rel': rel, 'line': n, 'text': line, 'inv': inv})
    return nadmitted, sites, findings


# ── Guard 2 ──────────────────────────────────────────────────────────────────────────────────
G2_TEMPLATE = 'cloud-init-git-data.yml'
G2_BOUND = {'GIT_DATA_LUKS_KEY'}
G2_CONFIG = 'prd_git_data'
# name -> the fallback the child uses when the name is absent from its environment
OPTIONAL_NAMES = {'BETTERSTACK_LOGS_TOKEN': 'the baked /etc/default/git-data-betterstack copy'}
NAME_RE = re.compile(r'\$\{?!?([A-Z][A-Z0-9_]{2,})')


def bound_of(prefix):
    names = set()
    for i, t in enumerate(prefix):
        if t.startswith('--only-secrets='):
            names.update(x for x in t.split('=', 1)[1].split(',') if x)
        elif t == '--only-secrets' and i + 1 < len(prefix):
            names.update(x for x in prefix[i + 1].split(',') if x)
    return names


def tf_blocks(text, kind):
    for m in re.finditer(r'^resource "%s" "(\w+)" \{\n(.*?)^\}' % kind, text, re.M | re.S):
        yield m.group(1), m.group(2)


def config_names(root):
    """doppler_secret names Terraform assigns to G2_CONFIG, resolving literal, doppler_config and
    local references across the root module. An unresolvable config is a G2_FAIL (fail closed)."""
    alltf = ''
    for f in sorted(os.listdir(root)):
        if f.endswith('.tf'):
            with open(os.path.join(root, f), encoding='utf-8') as fh:
                alltf += fh.read() + '\n'
    cfgs = {r: re.search(r'^\s*name\s*=\s*"([^"]+)"', b, re.M) for r, b in tf_blocks(alltf, 'doppler_config')}
    names, bad = set(), []
    for f in sorted(os.listdir(root)):
        if not (f.startswith('git-data') and f.endswith('.tf')):
            continue
        with open(os.path.join(root, f), encoding='utf-8') as fh:
            text = fh.read()
        for r, b in tf_blocks(text, 'doppler_secret'):
            c = re.search(r'^\s*config\s*=\s*(\S+)', b, re.M)
            n = re.search(r'^\s*name\s*=\s*"([^"]+)"', b, re.M)
            if not (c and n):
                bad.append(r)
                continue
            expr = c.group(1)
            val = None
            if expr.startswith('"'):
                val = expr.strip('"')
            elif expr.startswith('doppler_config.'):
                m = cfgs.get(expr.split('.')[1])
                val = m.group(1) if m else None
            elif expr.startswith('local.'):
                m = re.search(r'^\s*%s\s*=\s*"([^"]+)"' % re.escape(expr.split('.', 1)[1]), alltf, re.M)
                val = m.group(1) if m else None
            if val is None:
                bad.append(r)
            elif val == G2_CONFIG:
                names.add(n.group(1))
    return names, bad


def read_set(root):
    """A LOWER BOUND of the env names the bounded children read: the LUKSEOF heredoc body, the
    git-data-emit write_files block, and git-data-bootstrap.sh."""
    with open(os.path.join(root, G2_TEMPLATE), encoding='utf-8') as fh:
        lines = fh.read().split('\n')
    body = []
    i = next((k for k, l in enumerate(lines) if 'doppler run' in l and re.search(r'<<.LUKSEOF.\s*$', l)), None)
    if i is not None:
        for l in lines[i + 1:]:
            if re.match(r'^\s*LUKSEOF\s*$', l):
                break
            body.append(l)
    j = next((k for k, l in enumerate(lines) if l.strip() == '- path: /usr/local/bin/git-data-emit'), None)
    emit = []
    if j is not None:
        for l in lines[j + 1:]:
            if re.match(r'^  - path: ', l) or re.match(r'^\S', l):
                break
            emit.append(l)
    with open(os.path.join(root, 'git-data-bootstrap.sh'), encoding='utf-8') as fh:
        boot = fh.read()
    text = '\n'.join(body + emit).replace('$$', '$') + '\n' + boot
    return set(NAME_RE.findall(text)), len(body), len(emit)


def guard2(root, sites):
    out = []
    gd = [s for s in sites if s['rel'] == G2_TEMPLATE]
    groups = {
        'LUKSEOF': [s for s in gd if s['key'].split('::', 1)[1].split('#')[0] == 'LUKSEOF'],
        'git-data-bootstrap.sh': [s for s in gd if '/usr/local/bin/git-data-bootstrap.sh' in s['text']],
    }
    for name, g in groups.items():
        if len(g) != 1:
            out.append('G2_FAIL call=%s reason=expected exactly one such call, found %d' % (name, len(g)))
            continue
        b = bound_of(g[0]['inv']['prefix'])
        if b != G2_BOUND:
            out.append('G2_FAIL call=%s reason=bound is %s, expected exactly %s'
                       % (name, sorted(b) or 'absent (whole config)', sorted(G2_BOUND)))
    cfg, bad = config_names(root)
    for r in bad:
        out.append('G2_FAIL tf=doppler_secret.%s reason=config or name unresolvable — fail closed' % r)
    if not G2_BOUND <= cfg or len(cfg) < 2:
        out.append('G2_FAIL reason=git-data config census is %s — the tf parse reaches nothing' % sorted(cfg))
    reads, nbody, nemit = read_set(root)
    if nbody < 20 or nemit < 5:
        out.append('G2_FAIL reason=read-set extraction too small (heredoc=%d emit=%d lines)' % (nbody, nemit))
    uncovered = (reads & cfg) - G2_BOUND - set(OPTIONAL_NAMES)
    for n in sorted(uncovered):
        out.append('G2_FAIL name=%s reason=a bounded git-data child reads this %s name but it is neither '
                   'in --only-secrets nor in OPTIONAL_NAMES' % (n, G2_CONFIG))
    print('G2: config=%s bound=%s optional=%s read_in_config=%s'
          % (sorted(cfg), sorted(G2_BOUND), sorted(OPTIONAL_NAMES), sorted(reads & cfg)))
    return out


def main(root):
    nadmitted, sites, findings = scan(root)
    problems = list(findings)
    keys = {s['key']: s for s in sites}
    for s in sites:
        print('SITE: %s line=%d flagged=%s' % (s['key'], s['line'], s['inv']['flagged']))
        if not s['inv']['flagged'] and s['key'] not in ACK_REASONS:
            problems.append('FINDING site=%s line=%d reason=no --no-fallback in the doppler flags\n%s'
                            % (s['key'], s['line'], REMEDY))
    for k, (anchor, cat) in sorted(ACK_REASONS.items()):
        if cat not in ACK_CATEGORIES:
            problems.append('ACK-CATEGORY site=%s reason=unknown category %r' % (k, cat))
        s = keys.get(k)
        if s is None:
            problems.append('STALE-ACK site=%s reason=site not found — delete the ack and lower '
                            'ACK_CARDINALITY' % k)
        elif s['inv']['flagged']:
            problems.append('STALE-ACK site=%s reason=now compliant — delete the ack and lower '
                            'ACK_CARDINALITY' % k)
        elif anchor not in strip_comment(s['text']):
            problems.append('ACK-ANCHOR site=%s reason=anchor %r is not on the site line — re-anchor it'
                            % (k, anchor))
    if len(ACK_REASONS) != ACK_CARDINALITY:
        problems.append('ACK_CARDINALITY mismatch: %d entries, pinned %d' % (len(ACK_REASONS), ACK_CARDINALITY))
    for p in EXCLUDED_PATHS:
        if not os.path.isfile(os.path.join(root, p)):
            problems.append('STALE-EXCLUSION path=%s reason=file is gone; delete the entry' % p)
    problems += guard2(root, sites)
    flagged = sum(1 for s in sites if s['inv']['flagged'])
    print('CENSUS: files_scanned=%d min=%d' % (nadmitted, MIN_FILES))
    print('CENSUS: invocations=%d min=%d' % (len(sites), MIN_INVOCATIONS))
    print('CENSUS: flagged=%d acked=%d cardinality=%d' % (flagged, len(ACK_REASONS), ACK_CARDINALITY))
    if nadmitted < MIN_FILES:
        problems.append('FLOOR_FAIL files_scanned=%d < %d — the enumeration scans nothing' % (nadmitted, MIN_FILES))
    if len(sites) < MIN_INVOCATIONS:
        problems.append('FLOOR_FAIL invocations=%d < %d — the matcher finds nothing' % (len(sites), MIN_INVOCATIONS))
    for p in problems:
        print(p)
    print('CENSUS: findings=%d' % len(problems))
    return 1 if problems else 0


def freeze(src, dst):
    """Copy the tracked files the scan can read. Suites and EXCLUDED extensions are never read, so
    they are left out: the copy is made once per mutation row and must stay small."""
    for rel in tracked_listing(src):
        if rel.endswith('.test.sh') or ext_of(rel) in EXCLUDED:
            continue
        s = os.path.join(src, rel)
        if os.path.isfile(s) and not os.path.islink(s):
            os.makedirs(os.path.dirname(os.path.join(dst, rel)), exist_ok=True)
            shutil.copyfile(s, os.path.join(dst, rel))


if __name__ == '__main__':
    if sys.argv[1] == '--freeze':
        freeze(sys.argv[2], sys.argv[3])
        sys.exit(0)
    sys.exit(main(sys.argv[1]))
PYEOF

if [[ "${1:-}" == "--census" ]]; then
  _t0=$SECONDS
  rc=0
  census_out="$(python3 "$SCANNER" "$REAL_ROOT" 2>&1)" || rc=$?
  grep -vE '^SITE: ' <<<"$census_out" || true
  echo "CENSUS: seconds=$((SECONDS - _t0)) rc=$rc"
  exit "$rc"
fi

# FROZEN_ROOT: the tracked tree, snapshotted ONCE, so a sibling suite writing into this directory
# mid-run cannot turn a row red. Every sandbox copies FROZEN_ROOT, never the live tree.
FROZEN_ROOT="$TMPROOT/frozen"
mkdir -p "$FROZEN_ROOT"
python3 "$SCANNER" --freeze "$REAL_ROOT" "$FROZEN_ROOT"

echo ""
echo "--- control: the UNMUTATED tree ---"
CONTROL_OUT="$TMPROOT/control.txt"
if python3 "$SCANNER" "$FROZEN_ROOT" >"$CONTROL_OUT" 2>&1; then
  pass "baseline: the real tree is GREEN (a red baseline would void every mutation row)"
else
  # A red baseline voids every row below, and running them only buries the real finding under
  # cascading row failures and a floor message. Print the findings WITH their remedy lines and stop.
  printf 'FAIL: baseline: the real tree is RED. The findings, with their remedies (full list: bash %s --census; how to fix: the HOW TO FIX A RED block at the top of this file):\n' \
    "${BASH_SOURCE[0]##*/}" >&2
  grep -vE '^(SITE|CENSUS|G2):' "$CONTROL_OUT" | head -40 >&2
  exit 1
fi
grep -E '^(CENSUS|G2):' "$CONTROL_OUT" | sed 's/^/  /'

# Floors, reported DIRECTLY (printf + exit), never through fail(): a floor routed through the
# counter it protects is disarmed by the same edit (ADR-193).
for _c in files_scanned invocations; do
  _line="$(grep -E "^CENSUS: ${_c}=" "$CONTROL_OUT" || true)"
  _got="$(sed -nE "s/.*${_c}=([0-9]+).*/\1/p" <<<"$_line")"
  _min="$(sed -nE 's/.*min=([0-9]+).*/\1/p' <<<"$_line")"
  if [[ -z "$_got" || -z "$_min" ]] || (( _min < 1 || _got < _min )); then
    printf 'FATAL: census %s=%s floor=%s — lower this floor only if you removed call sites; it exists to catch an enumeration that scans nothing.\n' \
      "$_c" "${_got:-absent}" "${_min:-absent}" >&2
    exit 1
  fi
done

# IDENTITY, not just cardinality: pin the members each extraction shape is about.
_pin_site() {
  if grep -qE "^SITE: $2 line=[0-9]+ flagged=$3\$" "$CONTROL_OUT"; then
    pass "scan saw $1 (flagged=$3)"
  else
    fail "scan did NOT see $1 with flagged=$3 — the extraction for this shape is gone" \
      "$(grep -cE '^SITE: ' "$CONTROL_OUT") sites enumerated in total"
  fi
}
_pin_site "the git-data LUKS heredoc call (runcmd, templatefile \$\$)" 'cloud-init-git-data\.yml::LUKSEOF' True
_pin_site "the git-data bootstrap call" 'cloud-init-git-data\.yml::env' True
_pin_site "the inngest redactor's secrets download" 'cloud-init-inngest\.yml::secrets-download' True
_pin_site "the inngest refresh unit (write_files unit text)" 'cloud-init-inngest\.yml::inngest-config-refresh\.sh' True
_pin_site "a \"\$D\" run unit (resolved-binary spelling)" 'container-restart-monitor\.service::container-restart-monitor\.sh' False
_pin_site "a \${DOPPLER_BIN} spelling (\"\$DOPPLER_BIN\" run)" 'inngest-bootstrap\.sh::inngest-trace-retention\.sh#2' False
_pin_site "a unit-template @@DOPPLER_BIN@@ sentinel" 'inngest-bootstrap\.sh::@@HEARTBEAT_SCRIPT@@' False
_pin_site "the inngest boot isolation check (CHKEOF heredoc)" 'cloud-init-inngest\.yml::CHKEOF' True
_pin_site "a \"\$DOPPLER\" spelling that is compliant" 'keyward-enroll\.sh::sh' True
_pin_site "a .tf / module description mention" 'modules/git-data-userdata/variables\.tf::mention' False
# The two Inngest token relays (#14331): the printed init remedy (env) and the state read (env#2).
for _relay in flip-read write; do
  _pin_site "the ${_relay} relay's init remedy" "scripts/relay-inngest-${_relay}-token\.sh::env" True
  _pin_site "the ${_relay} relay's Tier-B state read" "scripts/relay-inngest-${_relay}-token\.sh::env#2" True
done

# ── mutation battery ──────────────────────────────────────────────────────────────────────────
echo ""
echo "--- mutation battery: each row must independently drive the expected verdict, attributed ---"

# pyedit <file> <old> <new>: replace exactly one occurrence; \xNN escapes are decoded so no literal
# heredoc opener appears in this file (guard-vacuity-floor's heredoc blanker would read one).
pyedit() {
  python3 - "$@" <<'PY'
import codecs, os, sys
p, old, new = sys.argv[1], *(codecs.decode(a, 'unicode_escape') for a in sys.argv[2:4])
s = open(p, encoding='utf-8').read()
if s.count(old) != 1:
    sys.exit('pyedit: %r occurs %d times in %s' % (old, s.count(old), p))
with open(p + '.pyedit', 'w', encoding='utf-8') as fh:
    fh.write(s.replace(old, new, 1))
os.replace(p + '.pyedit', p)
PY
}
# Every write goes to a NEW inode (a new file, or write-then-rename): the sandbox is a hardlink copy
# of FROZEN_ROOT, and an in-place write would change the frozen tree under every later row.
addfile() { mkdir -p "$(dirname "$1")"; printf '%b' "$2" > "$1.new"; mv -f "$1.new" "$1"; }
appendto() { { cat "$1"; printf '%b' "$2"; } > "$1.new"; mv -f "$1.new" "$1"; }

SCN="$TMPROOT/scanner.mut.py"
run_row() {
  # run_row <label> <red|green> <attribution-substring> <mutate-fn>
  local label="$1" want="$2" attrib="$3" fn="$4" sbx out rc
  rm -rf "$TMPROOT"/sbx.*
  sbx="$(mktemp -d "$TMPROOT/sbx.XXXXXX")"
  cp -lR "$FROZEN_ROOT"/. "$sbx"/
  cp "$SCANNER" "$SCN"
  if ! "$fn" "$sbx"; then
    fail "$label: the mutation itself failed to apply"
    return 0
  fi
  # A mutation that does not land reports the baseline, which reads as a pass.
  if diff -rq "$FROZEN_ROOT" "$sbx" >/dev/null 2>&1 && cmp -s "$SCANNER" "$SCN"; then
    fail "$label: mutation did not change the tree or the scanner (it pins nothing)"
    return 0
  fi
  out="$(python3 "$SCN" "$sbx" 2>&1)" && rc=0 || rc=$?
  if [[ "$want" == green ]]; then
    if [[ "$rc" -eq 0 ]]; then pass "$label (stayed GREEN)"; else
      fail "$label: went RED (false positive, rc=$rc)" "$(grep -vE '^(SITE|CENSUS|G2):' <<<"$out" | head -3)"; fi
    return 0
  fi
  if [[ "$rc" -eq 0 ]]; then
    fail "$label: guard stayed GREEN on the mutated tree (VACUOUS)"
  elif grep -qF -- "$attrib" <<<"$out"; then
    pass "$label (RED rc=$rc, attributed)"
  else
    fail "$label: RED (rc=$rc) not attributed to '$attrib'" "$(grep -vE '^(SITE|CENSUS|G2):' <<<"$out" | head -3)"
  fi
}

# Guard 1 rows
m1() { pyedit "$1/cloud-init-git-data.yml" '--only-secrets GIT_DATA_LUKS_KEY --no-fallback -- bash -s' '--only-secrets GIT_DATA_LUKS_KEY -- bash -s'; }
run_row "1 --no-fallback removed from the git-data LUKSEOF call" red 'FINDING site=cloud-init-git-data.yml::LUKSEOF ' m1
m2() { pyedit "$1/cloud-init-inngest.yml" 'INNGEST_LUKS_ACTIVE_VOLUME_ID --no-exit-on-missing-only-secrets --no-fallback -- bash -s' 'INNGEST_LUKS_ACTIVE_VOLUME_ID --no-exit-on-missing-only-secrets -- --no-fallback bash -s'; }
run_row "2 --no-fallback moved after the separator on the inngest LUKSEOF call" red 'FINDING site=cloud-init-inngest.yml::LUKSEOF ' m2
m3() { appendto "$1/cloud-init-inngest.yml" '  - doppler run --project soleur-inngest --config prd -- true\n'; }
run_row "3 a second, unflagged runcmd entry appended to cloud-init-inngest.yml" red 'FINDING site=cloud-init-inngest.yml::true ' m3
m4() { addfile "$1/r4.service" '[Service]\nExecStart=/bin/sh -c '"'"'D="$(command -v doppler)"; exec "$D" run --project p --config c -- /bin/true'"'"'\n'; }
run_row "4 a unit running \"\$D\" run without the flag" red 'FINDING site=r4.service::true ' m4
m5() { addfile "$1/r5.sh" '#!/bin/sh\n${DOPPLER_BIN} run --project p --config c -- /bin/true\n'; }
run_row "5 \${DOPPLER_BIN} run without the flag" red 'FINDING site=r5.sh::true ' m5
m6() { addfile "$1/r6.sh" '#!/bin/sh\ndoppler run --project p \\\n  --config c -- /bin/r6-target\n'; }
run_row "6 a backslash-continued call without the flag" red 'FINDING site=r6.sh::r6-target ' m6
m7() { addfile "$1/r7.sh" '#!/bin/sh\ndoppler run --no-fallback --project p --no-fallback=false -- /bin/r7-target\n'; }
run_row "7 --no-fallback then --no-fallback=false on one call" red 'FINDING site=r7.sh::r7-target ' m7
m8() { addfile "$1/r8.sh" '#!/bin/sh\ndoppler run --no-fallback -- /bin/r8-a; doppler run -- /bin/r8-b\n'; }
run_row "8 two calls on one line, the second unflagged" red 'FINDING site=r8.sh::r8-b ' m8
m9() { addfile "$1/r9.sh" '#!/bin/sh\nD=$(command -v doppler)\necho start\n"$D" run --project p -- /bin/r9-target\n'; }
run_row "9 D=\$(command -v doppler), then \"\$D\" run on a later line" red 'FINDING site=r9.sh::r9-target ' m9
m10() { addfile "$1/r10.sh" '#!/bin/sh\ndoppler --no-check-version run --project p -- /bin/r10-target\n'; }
run_row "10 a global flag before the verb" red 'FINDING site=r10.sh::r10-target ' m10
m11() { addfile "$1/r11.sh" '#!/bin/sh\ndoppler run --command "/bin/r11-target --no-fallback"\n'; }
run_row "11 --no-fallback only inside --command's string" red 'FINDING site=r11.sh::r11-target ' m11
m12() { addfile "$1/r12.sh" '#!/bin/sh\n# a note ending in a backslash \\\ndoppler run --project p -- /bin/r12-target\n'; }
run_row "12 a comment ending in a backslash, then an unflagged call" red 'FINDING site=r12.sh::r12-target ' m12
m13() { pyedit "$1/cloud-init-inngest.yml" 'secrets download --no-file --no-fallback --format json' 'secrets download --no-file --format json'; }
run_row "13 --no-fallback removed from the inngest redactor's secrets download" red 'FINDING site=cloud-init-inngest.yml::secrets-download ' m13
m14a() { addfile "$1/bin/r14-tool" '#!/bin/sh\ndoppler run --project p -- /bin/r14-target\n'; }
run_row "14a an extensionless file with a shebang and an unflagged call" red 'FINDING site=bin/r14-tool::r14-target ' m14a
m14b() { addfile "$1/r14.newext" 'doppler run --project p -- /bin/r14b\n'; }
run_row "14b a .newext file with a call" red "FINDING site=r14.newext line=1 reason=unclassified extension '.newext'" m14b
m15() { pyedit "$SCN" "ADMITTED = ('.yml'," "ADMITTED = (); _UNUSED = ('.yml',"; }
run_row "15 the admitted-extension tuple emptied" red 'FLOOR_FAIL files_scanned=' m15
m16() { pyedit "$SCN" '    kept = [(i, l) for i, l in' '    return []\n    kept = [(i, l) for i, l in'; }
run_row "16 logical_lines() drops every line" red 'FLOOR_FAIL invocations=' m16
m17() { pyedit "$SCN" 'ACK_REASONS = {\n' 'ACK_REASONS = {\n    \x27r17.sh::x\x27: (\x27x\x27, \x27mention\x27),\n'; }
run_row "17 one ACK_REASONS entry added" red 'ACK_CARDINALITY mismatch: 40 entries, pinned 39' m17
m18() { pyedit "$1/cloud-init-registry.yml" 'prd -- bash -s <<\x27ZOTEOF\x27' 'prd --no-fallback -- bash -s <<\x27ZOTEOF\x27'; }
run_row "18 an acked registry call fixed without removing its ack" red 'STALE-ACK site=cloud-init-registry.yml::ZOTEOF reason=now compliant' m18
m19() { rm "$1/web-bash-synthetic.service"; }
run_row "19 an acked site deleted" red 'STALE-ACK site=web-bash-synthetic.service::web-bash-synthetic.sh reason=site not found' m19
m20() { pyedit "$1/web-bash-synthetic.service" 'doppler run --project soleur --config prd --' 'doppler run --config prd --project soleur --'; }
run_row "20 an acked line edited without re-anchoring its ack" red 'ACK-ANCHOR site=web-bash-synthetic.service::web-bash-synthetic.sh' m20
m21() { addfile "$1/r21.service" '[Service]\nExecStart=@@DOPPLER_BIN@@ run --config @@DOPPLER_CONFIG@@ -- /bin/r21-target\n'; }
run_row "21 a @@DOPPLER_BIN@@ unit-template sentinel without the flag" red 'FINDING site=r21.service::r21-target ' m21
m22() { addfile "$1/r22.sh" '#!/bin/sh\n"/usr/bin/doppler" run --project p -- /bin/r22-target\n'; }
run_row "22 a quoted absolute path without the flag" red 'FINDING site=r22.sh::r22-target ' m22
m23() { addfile "$1/r23.sh" '#!/bin/sh\n"${CLI:-doppler}" run --project p -- /bin/r23-target\n'; }
run_row "23 \${CLI:-doppler} with a default, without the flag" red 'FINDING site=r23.sh::r23-target ' m23
m24() { addfile "$1/r24.sh" '#!/bin/sh\n"$(command -v doppler)" run -- /bin/r24-target\n'; }
run_row "24 \"\$(command -v doppler)\" run without the flag" red 'FINDING site=r24.sh::r24-target ' m24
m25() { addfile "$1/r25.sh" '#!/bin/sh\ndoppler run --no-fallback=0 --project p -- /bin/r25-target\n'; }
run_row "25 --no-fallback=0 (ParseBool false)" red 'FINDING site=r25.sh::r25-target ' m25
m26() { addfile "$1/r26.yml" 'runcmd:\n  - [ doppler, run, --project, p, --, /bin/r26-target ]\n'; }
run_row "26 a YAML list-form argv (no parser for it)" red 'FINDING site=r26.yml line=2 reason=UNPARSED' m26
m27() { addfile "$1/r27.json" '{"execute-command": "doppler run --project p -- /bin/r27-target"}\n'; }
run_row "27 a call shape inside an excluded extension (.json)" red "FINDING site=r27.json line=1 reason=UNPARSED doppler call shape (excluded extension '.json')" m27
m28() { ln -s cloud-init-inngest.yml "$1/r28.yml"; }
run_row "28 a tracked-tree symlink" red 'FINDING site=r28.yml reason=a tracked symlink' m28
m29() { pyedit "$SCN" "    r'|@@\\\\w*DOPPLER\\\\w*@@'\n" "    r''\n"; }
run_row "29 the sentinel arm deleted from INVOKE_RE (the totality check still reds)" red 'reason=UNPARSED doppler call shape (unknown spelling)' m29
m30() { pyedit "$SCN" "(?P<verb>run|secrets[ \\\\t]+download)" "(?P<verb>run)"; }
INNGEST_REDACTOR_LINE="$(awk '/^SITE: cloud-init-inngest\.yml::secrets-download line=[0-9]+ flagged=True$/ { sub(/^.*line=/, ""); sub(/ .*/, ""); print; exit }' "$CONTROL_OUT")"
[[ "$INNGEST_REDACTOR_LINE" =~ ^[1-9][0-9]*$ ]] || { printf 'FATAL: could not resolve cloud-init-inngest.yml::secrets-download line from baseline census\n' >&2; exit 1; }
run_row "30 the secrets-download verb arm deleted from INVOKE_RE (the totality check reds the redactor)" red "FINDING site=cloud-init-inngest.yml line=${INNGEST_REDACTOR_LINE} reason=UNPARSED" m30
m31() { addfile "$1/r31.sh" '#!/bin/sh\ndoppler run --no-fallback -- /bin/ok || "$(type -P doppler)" run -- /bin/r31\n'; }
run_row "31 a compliant call cannot hide an unparsed one on the same line" red 'FINDING site=r31.sh line=2 reason=UNPARSED' m31
m32() { addfile "$1/r32.sh" '#!/bin/sh\ndoppler --token "$(cat /run/tok)" run --project p -- /bin/r32-target\n'; }
run_row "32 a global flag with a quoted \$( ) value before the verb" red 'FINDING site=r32.sh::r32-target ' m32
m33() {
  pyedit "$SCN" 'ACK_REASONS = {\n' 'ACK_REASONS = {\n    \x27r33.sh::r33-target\x27: (\x27R33ANCHOR\x27, \x27mention\x27),\n'
  pyedit "$SCN" 'ACK_CARDINALITY = 39' 'ACK_CARDINALITY = 40'
  addfile "$1/r33.sh" '#!/bin/sh\ndoppler run --project p -- /bin/r33-target # R33ANCHOR\n'
}
run_row "33 an ack anchor carried only by a trailing comment does not ack" red "ACK-ANCHOR site=r33.sh::r33-target" m33

# Harness rows
h2() { addfile "$1/h2.sh" '#!/bin/sh\ndoppler run --no-fallback --only-secrets X --project p --config c -- /bin/h2\n'; }
run_row "H2 flags reordered, --no-fallback first" green - h2
h3() { addfile "$1/h3.sh" '#!/bin/sh\n# doppler run --project p -- /bin/h3\n'; }
run_row "H3 a comment line naming the command" green - h3
h4() { addfile "$1/h4.sh" '#!/bin/sh\ndoppler run --project p \\\n  --no-fallback -- /bin/h4\n'; }
run_row "H4 the flag on a continuation line" green - h4
h5() { addfile "$1/h5.sh" '#!/bin/sh\ndoppler run --no-fallback=true --project p -- /bin/h5\n'; }
run_row "H5 --no-fallback=true" green - h5
h7() { addfile "$1/h7.sh" '#!/bin/sh
doppler run --attempts 3 --no-fallback=1 --project p -- /bin/h7
'; }
run_row "H7 a value flag before --no-fallback=1" green - h7
h8() { addfile "$1/h8.sh" '#!/bin/sh
echo "FATAL: Doppler secrets download failed; doppler read FAILED, run aborted"
'; }
run_row "H8 log text naming Doppler near the verbs" green - h8
h10() { addfile "$1/h10.sh" '#!/bin/sh\necho "doppler: run aborted; the soleur-doppler-fetch.sh run failed" >&2\n'; }
run_row "H10 lowercase log text inside one quoted word" green - h10
h6() {
  m20 "$1"
  pyedit "$SCN" "('--project soleur --config prd -- /bin/bash -p /usr/local/bin/web-bash-synthetic.sh', 'web')" \
    "('--config prd --project soleur -- /bin/bash -p /usr/local/bin/web-bash-synthetic.sh', 'web')"
}
run_row "H6 an acked line edited AND its ack re-anchored in place (key unchanged)" green - h6

# H1: neuter fail() in a copy of this file; the instrument self-test must refuse to continue.
H1_COPY="$TMPROOT/h1.test.sh"
sed 's/^fail() { FAIL=\$((FAIL + 1));/fail() { return 0;/' "${BASH_SOURCE[0]}" > "$H1_COPY"
if cmp -s "${BASH_SOURCE[0]}" "$H1_COPY"; then
  fail "H1: the fail() neutering did not land"
else
  h1_rc=0
  h1_out="$(DOPPLER_NO_FALLBACK_INFRA_ROOT="$FROZEN_ROOT" bash "$H1_COPY" 2>&1)" || h1_rc=$?
  if [[ "$h1_rc" -ne 0 ]] && grep -qF 'FATAL: assertion counters are broken' <<<"$h1_out"; then
    pass "H1 a neutered fail() is refused by the instrument self-test (rc=$h1_rc)"
  else
    fail "H1 a neutered fail() was NOT refused (rc=$h1_rc)" "$(head -3 <<<"$h1_out")"
  fi
fi

# H9: the red-baseline early exit must stay an exit 1 (an `exit 0` there would pass a red tree).
H9_ROOT="$TMPROOT/h9root"
rm -rf "$H9_ROOT"; mkdir -p "$H9_ROOT"; cp -lR "$FROZEN_ROOT"/. "$H9_ROOT"/
pyedit "$H9_ROOT/cloud-init-git-data.yml" '--only-secrets GIT_DATA_LUKS_KEY --no-fallback -- bash -s' '--only-secrets GIT_DATA_LUKS_KEY -- bash -s'
h9_rc=0
h9_out="$(DOPPLER_NO_FALLBACK_INFRA_ROOT="$H9_ROOT" bash "${BASH_SOURCE[0]}" 2>&1)" || h9_rc=$?
if [[ "$h9_rc" -eq 1 ]] && grep -qF 'FAIL: baseline: the real tree is RED' <<<"$h9_out" \
   && grep -qF 'FINDING site=cloud-init-git-data.yml::LUKSEOF ' <<<"$h9_out" && grep -qF 'remedy:' <<<"$h9_out"; then
  pass "H9 a red real tree exits 1 early, naming the finding and its remedy"
else
  fail "H9 a red real tree did NOT exit 1 with the finding and remedy (rc=$h9_rc)" "$(head -3 <<<"$h9_out")"
fi

# Guard 2 rows
g1() { pyedit "$1/cloud-init-git-data.yml" '--only-secrets GIT_DATA_LUKS_KEY --no-fallback -- /usr/bin/env' '--only-secrets GIT_DATA_LUKS_KEY,BETTERSTACK_LOGS_TOKEN --no-fallback -- /usr/bin/env'; }
run_row "G2-1 BETTERSTACK_LOGS_TOKEN added to the bootstrap call's bound" red 'G2_FAIL call=git-data-bootstrap.sh reason=bound is' g1
g2() { pyedit "$1/cloud-init-git-data.yml" '--only-secrets GIT_DATA_LUKS_KEY --no-fallback -- bash -s' '--no-fallback -- bash -s'; }
run_row "G2-2 --only-secrets dropped from the LUKS heredoc call" red "G2_FAIL call=LUKSEOF reason=bound is absent" g2
g3() { appendto "$1/git-data-bootstrap.sh" '\n: "${GIT_DATA_HOST_HEARTBEAT_URL:-}"\n'; }
run_row "G2-3 the bootstrap script reads an unlisted prd_git_data name" red 'G2_FAIL name=GIT_DATA_HOST_HEARTBEAT_URL' g3
g4() { pyedit "$1/cloud-init-git-data.yml" '--only-secrets GIT_DATA_LUKS_KEY --no-fallback -- bash -s' '--only-secrets GIT_DATA_LUKS_KEY --only-secrets GIT_DATA_LUKS_KEY --no-fallback -- bash -s'; }
run_row "G2-4 the bound split into repeated --only-secrets flags, same set" green - g4

# ── suite-level anti-vacuity floor ────────────────────────────────────────────────────────────
# The merge gate reads FAIL alone, so deleting rows would report FAIL=0 and exit 0. Set to the
# measured green count; bump it deliberately when adding rows, never lower it to make a run pass.
TOTAL=$((PASS + FAIL))
MIN_ASSERTIONS=63
if [[ "$PASS" -lt "$MIN_ASSERTIONS" ]]; then
  # printf + exit, NOT fail() (ADR-193).
  printf 'FAIL: assertion count %s < floor %s — the battery silently stopped running. An assertion was deleted or an early return skipped a block; this is not a count to lower.\n' \
    "$PASS" "$MIN_ASSERTIONS" >&2
  exit 1
fi

echo ""
echo "=== doppler-no-fallback: Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]] || exit 1
