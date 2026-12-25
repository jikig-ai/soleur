#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2015,SC2016,SC1003  # row functions are dispatched indirectly; A && B || C is the assertion idiom; literals are single-quoted on purpose; a trailing backslash inside single quotes is a literal continuation marker
# Guard 1 of #12656 (plan: knowledge-base/project/plans/archive/20261115-130014-2026-11-12-fix-arm-check-drain-prs-product-roadmap-plan.md,
# `## Guard Contract`). Every skill site that arms or re-arms auto-merge binds each arm to the head the
# Review-Evidence arm check set: `--match-head-commit "${H:?...}"` (A1). Only the canonical statement in
# review-evidence-comment.md `## Arm check` sets H (A1-noH), and its body is pinned (A3). There is no exempt arm:
# drain-prs' bot exemption was deleted (CTO ruling R1, 2026-11-13), and A6 keeps its tokens and prose from coming back.
# The admin-merge hatch runs the check and ties it to the head it merges (A7). The two scripts that print re-arm
# instructions route them through the check without an arm of their own, and monitor-pr-checks.sh's
# not-armed line names the check and the hatch by full path (A5).
#
# Two modes:
#   bash arm-check-sites.test.sh              driver: real-tree verdict, then the H8 control, mutation and harness rows
#   bash arm-check-sites.test.sh --root <dir> one assertion run over <dir>; prints FAIL[<id>] lines and a LEDGER line
# --root exit: 0 = ledger is exactly EXPECTED_LEDGER and nothing failed; 1 = an assertion failed;
#              2 = the instrument broke (python error, missing ledger ID). A row counts as caught only on exit 1
#              naming its expected ID and reason; exit 2 or higher is an instrument failure, never a pass.
# A scanner that finds no span at all is caught by A1-floor (every site needs one), so there is no separate zero check.
#
# Contract. This is a TEXT guard over a fixed site list: it proves each listed site's arm text carries the pin outside
# any substitution, and that the hatch's gate lines are present whole and in order. It is not a shell parser and does
# not prove the text runs. The two gate texts every site pastes or runs are pinned as WHOLE BLOCKS (A3: the canonical
# arm-check fence; A7: each hatch readiness fence), so an added, commented or neutered line in them is a red row.
# Stated residuals (a later shape inside one is "covered by R<n>", not a new finding):
#   R1 a gate line or arm hidden by a construct that keeps its text intact (a heredoc, a function never called,
#      an `if false`); R2 quote-state tricks inside a joined line (nested quotes inside a quoted substitution);
#   R3 arm or merge sites outside SITES, LINK_ONLY and the A5 scripts (repo-wide walker: #12739 — cleared by review-evidence-arm-walker.test.sh);
#   R4 runtime properties the canonical check owns (what EV and H resolve to): proven by the dry runs, not here;
#   R5 A6 prose synonyms: A6 matches the deleted design's own phrases (exempt arm/read/PRs, bot exemption) and skips
#      a negated "no exempt arm"; other wordings are not matched, and A1 still catches any arm such prose asks for.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SITES=(
  plugins/soleur/skills/ship/SKILL.md
  plugins/soleur/skills/merge-pr/SKILL.md
  plugins/soleur/skills/drain-prs/SKILL.md
  plugins/soleur/skills/product-roadmap/SKILL.md
  plugins/soleur/skills/ship/references/merge-queue-dequeue.md
)
# Sites that must link the check but run no --auto arm (the admin-merge hatch gates an --admin merge).
LINK_ONLY=(plugins/soleur/skills/ship/references/settle-then-admin-merge.md)
SETTLE="${LINK_ONLY[0]}"
DRAIN=plugins/soleur/skills/drain-prs/SKILL.md
# Prose re-arm sites: presence of the guarded fetch only (prose order cannot be pinned stronger).
ROADMAP=plugins/soleur/skills/product-roadmap/SKILL.md
ROADMAP_FETCH='`git fetch -q origin "pull/<number>/head" || { echo "fetch of PR <number>'"'"'s head failed: not armed"; exit 1; }`'
DEQUEUE=plugins/soleur/skills/ship/references/merge-queue-dequeue.md
DEQUEUE_FETCH='`git fetch -q origin "pull/$N/head" || { echo "fetch of PR $N'"'"'s head failed: not re-armed"; exit 1; }`'
# drain-prs §4's fence opens with this guard (a failed fetch is reported as itself, not as a refusal).
DRAIN_FETCH='git fetch -q origin "pull/<N>/head" || { echo "fetch of PR <N>'"'"'s head failed: not armed"; exit 1; }'
CANON=plugins/soleur/skills/review/references/review-evidence-comment.md
SYNC=plugins/soleur/scripts/sync-pr-behind.sh
MQJ=scripts/merge-queue-jump.sh
MON=plugins/soleur/scripts/monitor-pr-checks.sh
SETTLE_PATH=plugins/soleur/skills/ship/references/settle-then-admin-merge.md
LINK='review-evidence-comment.md#arm-check'
EXPECTED_LEDGER='A1 A1-floor A1-noH A2 A2b A3 A5 A6 A7'
# A1-noH: no site file assigns H. The `-` in the first class keeps `gh api -H=...` quiet (H7).
NOH_RE='(^|[^A-Za-z0-9_-])H(\+?=|\[[^]]*\]=)|\$\{H:?=|(read|declare|typeset|export|local|readonly|mapfile|readarray|for)([[:space:]]+[^;&|]*)?[[:space:]]H([[:space:]=;]|$)|printf[[:space:]]+-v[[:space:]]*H'
CANON_REFUSE='|| { echo "ARM_CHECK refused: no passing evidence covers the PR head; evidence=${EV:-none}; unreviewed=$(echo ${R:-none})"; exit 1; }'
# A3/A7 whole-block pins: the fence's lines with indent stripped, compared line for line.
CANON_FENCE=$(cat <<'EOF'
EV=$(gh pr view PR_NUMBER --json comments --jq '[.comments[].body|select(test("^\\s*review-evidence:";"i"))]|last // ""|split("\n")[0]|select(test("; coverage=full[; ]") and test("; unresolved-P1-P2=0([; ]|$)") and ([scan("coverage=")]|length==1) and ([scan("unresolved-P1-P2=")]|length==1))|capture("^Review-Evidence: head=(?<h>[0-9a-f]{40})[; ]").h') \
&& H=$(gh pr view PR_NUMBER --json headRefOid --jq .headRefOid) \
&& git merge-base --is-ancestor "$EV" "$H" \
&& R=$(git rev-list --first-parent --no-merges "$EV..$H") && [ -z "$R" ] \
|| { echo "ARM_CHECK refused: no passing evidence covers the PR head; evidence=${EV:-none}; unreviewed=$(echo ${R:-none})"; exit 1; }
gh pr merge PR_NUMBER --squash --auto --match-head-commit "${H:?run the arm check in this call}"
EOF
)
# Defined before SETTLE_HEAD and spliced in: a fetch written as a heredoc line reads as a live command to the
# battery tag-authorship census; a quoted literal does not.
SETTLE_FETCH_LINE='git fetch -q origin "pull/<N>/head" || { echo "ADMIN-MERGE ABORTED: could not fetch the PR head"; exit 1; }'
SETTLE_HEAD=$(cat <<'EOF'
_top=$(git rev-parse --show-toplevel 2>/dev/null); [[ "${CLAUDE_PLUGIN_ROOT}" == /* && -r "${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json" && ( -z "$_top" || "$(realpath "${CLAUDE_PLUGIN_ROOT}")/" != "$_top/"* ) ]] || { echo "ADMIN-MERGE ABORTED: plugin root unresolved or inside this checkout"; exit 5; }
SHA=$(gh pr view <N> --json headRefOid --jq .headRefOid)
@SETTLE_FETCH_LINE@
# REPLACE THIS LINE with the arm check's first statement (review-evidence-comment.md#arm-check), PR_NUMBER replaced by <N>
[ "${H:?run the arm check in this call}" = "$SHA" ] || { echo "ADMIN-MERGE ABORTED: evidence head check read a different head"; exit 4; }
EOF
)
SETTLE_HEAD=${SETTLE_HEAD/@SETTLE_FETCH_LINE@/"$SETTLE_FETCH_LINE"}
[[ $SETTLE_HEAD == *"$SETTLE_FETCH_LINE"* && $SETTLE_HEAD != *@SETTLE_FETCH_LINE@* ]] || { printf '[FATAL] SETTLE_HEAD splice failed\n' >&2; exit 2; }
# The <N> token is spliced in: fixture-scan.py reads a literal `<N> "$SHA"` as a redirect to $SHA.
_ntok='<N>'
SETTLE_TAIL_1='bash "${CLAUDE_PLUGIN_ROOT}/scripts/admin-merge-ready.sh" '"$_ntok"' "$SHA" --wait --timeout 3600'
SETTLE_TAIL_2='bash "${CLAUDE_PLUGIN_ROOT}/scripts/admin-merge-ready.sh" '"$_ntok"' "$SHA" --green-sha "$G"'
SETTLE_FENCE_1=$(printf '%s\n%s' "$SETTLE_HEAD" "$SETTLE_TAIL_1")
SETTLE_FENCE_2=$(printf '%s\n%s' "$SETTLE_HEAD" "$SETTLE_TAIL_2")
CANON_ARM='--match-head-commit "${H:?run the arm check in this call}"'
# A3: the check's load-bearing fragments, each a literal that must appear in the canonical file.
CANON_BODY=(
  'EV=$(gh pr view PR_NUMBER --json comments --jq '"'"'[.comments[].body|select(test("^\\s*review-evidence:";"i"))]|last // ""|split("\n")[0]|select(test("; coverage=full[; ]") and test("; unresolved-P1-P2=0([; ]|$)") and ([scan("coverage=")]|length==1) and ([scan("unresolved-P1-P2=")]|length==1))|capture("^Review-Evidence: head=(?<h>[0-9a-f]{40})[; ]").h'"'"') \'
  '&& git merge-base --is-ancestor "$EV" "$H" \'
  '&& R=$(git rev-list --first-parent --no-merges "$EV..$H") && [ -z "$R" ] \'
)
# A6: the deleted exempt arm's tokens (anywhere under plugins/soleur/skills/) and its prose (in the site files and
# the canonical file only, case-insensitive, with a left boundary so "non-exempt arm" elsewhere stays quiet).
TOMB_RE='EXEMPT_HEAD|EXEMPT_ARM|EXEMPT_READ|soleur-exempt-|DOMAIN_SURFACE_RE'
TOMB_PROSE_RE='(^|[^a-z0-9_-])(exempt(ed)?[ -](read|arm|bot prs?|prs?)([^a-z]|$)|bot exemption)'
TOMB_NEG_RE='(^|[^a-z])(no|not an?)[ -]exempt[ -]arm'  # "there is no exempt arm" records the deletion
# A7: the admin-merge hatch's gate lines, in this order, before admin-merge-ready.sh in each readiness fence.
SETTLE_FETCH='git fetch -q origin "pull/<N>/head" || {'
SETTLE_PLACE="# REPLACE THIS LINE with the arm check's first statement (review-evidence-comment.md#arm-check)"
SETTLE_TIE='[ "${H:?run the arm check in this call}" = "$SHA" ] || {'
# A7 compares whole lines (indent stripped), so a commented-out or neutered gate line is a missing one.
SETTLE_TIE_LINE='[ "${H:?run the arm check in this call}" = "$SHA" ] || { echo "ADMIN-MERGE ABORTED: evidence head check read a different head"; exit 4; }'

# scan <root> <relpath>... : one `ARM<TAB>rel<TAB>line<TAB>depth-0 text<TAB>span` line per arm span; exit 3 on a python error.
scan() {
  local root="$1"; shift
  python3 -I - "$root" "$@" <<'PY'
import os, re, sys
root, rels = sys.argv[1], sys.argv[2:]
tok = re.compile(r"(?<![A-Za-z0-9_-])gh\s+pr\s+(?:(?:--repo|-R)(?:\s+|=)\S+\s+)?merge(?![A-Za-z0-9_-])")
SHELLS = {"bash", "sh", "shell", "zsh", "console", ""}  # a bare fence is read as shell
auto = re.compile(r"(?<![A-Za-z0-9_-])--auto(?![A-Za-z0-9_-])")
def joined(text, rel):
    # (first line number, joined line, mode) per logical line. mode: "shell" (a non-comment .sh line, or a
    # bash/sh/shell/zsh/console or bare fence), "code" (any other fence), "prose". An opener is ``` or ~~~ (3+) at
    # any indent (list items nest fences); it closes only on the same character, at least as long, with no info string. A fence line
    # is handled before continuation joining, so a prose hard-break `\` cannot swallow it.
    out, buf, start, fence = [], "", None, None
    is_sh = rel.endswith(".sh")
    for n, line in enumerate(text.split("\n"), 1):
        m = None if is_sh else re.match(r"[ \t]*(`{3,}|~{3,})(.*)$", line)  # any indent: a fence inside a list item
        if m:
            run, info = m.group(1), m.group(2).strip()
            opener = fence is None and not (run[0] == "`" and "`" in info)
            closer = fence is not None and run[0] == fence[0] and len(run) >= fence[1] and not info
            if opener or closer:
                if start is not None:
                    out.append((start, buf, mode)); buf, start = "", None
                fence = (run[0], len(run), (info.split() or [""])[0].lower()) if opener else None
                out.append((n, line, "prose")); continue
        if is_sh:
            mode = "prose" if line.lstrip().startswith("#") else "shell"  # a comment's backticks are inline code
        else:
            mode = "shell" if fence and fence[2] in SHELLS else ("code" if fence else "prose")
        if start is None:
            start = n
        mm = re.search(r"\\[ \t]*$", line)
        if mm:
            buf += line[:mm.start()] + " "
            continue
        out.append((start, buf + line, mode)); buf, start = "", None
    if start is not None:
        out.append((start, buf, mode))
    return out
def span(line, i, nxt, mode):
    # From the token to the first unquoted ; && || | ) or ` #` outside any substitution, an unescaped
    # backtick outside shell mode (inline code), the next token, or the end of the joined line. `$(`, `$((`,
    # `(` and, in shell mode, a backtick outside single quotes open a substitution level (a quote state is
    # saved per level); a backslash escapes the next character outside single quotes. Returns (span, the
    # depth-0 text outside single quotes): a pin inside a substitution aborts only that subshell, and a pin
    # inside single quotes never expands, so neither binds the arm.
    q, j, stack, top = None, i, [], []
    while j < nxt:
        c, d0, qb = line[j], not stack, q
        if c == "`" and (j == 0 or line[j - 1] != "\\"):
            if mode != "shell":
                break
            if q != "'":
                if stack and stack[-1][0] == "`":
                    q = stack.pop()[1]
                else:
                    stack.append(("`", q)); q = None
                j += 1; continue
        if q == "'":
            if c == "'":
                q = None
        elif c == "\\":
            if d0:
                top.append(line[j:j + 2])
            j += 2; continue
        elif line.startswith("$(", j):
            stack.append(("(", q)); q = None; j += 2; continue
        elif q == '"':
            if c == '"':
                q = None
        elif c in "\"'":
            q = c
        elif c == "(":
            stack.append(("(", None)); j += 1; continue
        elif c == ")" and stack and stack[-1][0] == "(":
            q = stack.pop()[1]; j += 1; continue
        elif d0 and (c in ";|)" or line.startswith("&&", j) or (c == "#" and j > 0 and line[j - 1] in " \t")):
            break
        if d0 and qb != "'" and q != "'":
            top.append(c)
        j += 1
    return line[i:j], "".join(top)
for rel in rels:
    p = os.path.join(root, rel)
    if not os.path.isfile(p):
        print("MISSING\t" + rel); continue
    with open(p, encoding="utf-8") as fh:
        text = fh.read()
    for n, line, mode in joined(text, rel):
        hits = [m.start() for m in tok.finditer(line)]
        for k, i in enumerate(hits):
            s, top = span(line, i, hits[k + 1] if k + 1 < len(hits) else len(line), mode)
            if auto.search(s):
                print("ARM\t%s\t%d\t%s\t%s" % (rel, n, top.replace("\t", " "), s.replace("\t", " ")))
PY
  local rc=$?; (( rc == 0 )) || return 3
}

# run_root <root> : the assertion run. Prints FAIL[<id>] lines and `LEDGER <ids>`; returns 0/1/2.
run_root() {
  local root="$1" f=0 out rel n c canon_hits rc kind s l frag got ledger=()
  local -A per_file=()
  out=$(scan "$root" "${SITES[@]}") || { echo "INSTRUMENT scanner (python) failed"; return 2; }

  # A1 -- every arm span carries the H pin.
  ledger+=(A1)
  while IFS=$'\t' read -r kind rel n top s; do
    [[ "$kind" == ARM ]] || continue
    per_file[$rel]=$(( ${per_file[$rel]:-0} + 1 ))
    c=$(grep -o -- '--match-head-commit' <<<"$s" | wc -l)
    if [[ "$top" != *'--match-head-commit "${H:?'* ]]; then echo "FAIL[A1] $rel:$n arm without the \${H:?} pin outside a substitution: $s"; f=1
    elif (( c != 1 )); then echo "FAIL[A1] $rel:$n arm with $c --match-head-commit flags (want 1): $s"; f=1; fi
  done <<<"$out"

  # A1-floor -- set identity: every site present, each with at least one arm span.
  ledger+=(A1-floor)
  for rel in "${SITES[@]}"; do
    if grep -q "^MISSING	$rel\$" <<<"$out"; then echo "FAIL[A1-floor] missing site file: $rel"; f=1
    elif (( ${per_file[$rel]:-0} < 1 )); then echo "FAIL[A1-floor] $rel has no arm span"; f=1; fi
  done

  # A1-noH -- only the canonical statement sets H.
  ledger+=(A1-noH)
  for rel in "${SITES[@]}" "${LINK_ONLY[@]}"; do
    [[ -f "$root/$rel" ]] || continue
    c=$(grep -nE -- "$NOH_RE" "$root/$rel"); rc=$?
    (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A1-noH ($rel)"; return 2; }
    [[ -z "$c" ]] || { while IFS= read -r l; do echo "FAIL[A1-noH] $rel:$l"; done <<<"$c"; f=1; }
  done

  # A2 -- every site links the canonical check.
  ledger+=(A2)
  for rel in "${SITES[@]}" "${LINK_ONLY[@]}"; do
    [[ -f "$root/$rel" ]] || { echo "FAIL[A2] missing site file: $rel"; f=1; continue; }
    grep -qF -- "$LINK" "$root/$rel" || { echo "FAIL[A2] $rel does not link $LINK"; f=1; }
  done

  # A2b -- the refusal statement exists once, in the canonical file.
  ledger+=(A2b)
  canon_hits=$(cd "$root" && grep -rlF 'echo "ARM_CHECK refused:' plugins/soleur/skills/); rc=$?
  (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A2b"; return 2; }
  [[ "$canon_hits" == "$CANON" ]] || { echo "FAIL[A2b] refusal statement files: [$(tr '\n' ' ' <<<"$canon_hits")] (want only $CANON)"; f=1; }

  # A3 -- the canonical file carries the refusal statement and the pinned arm line.
  ledger+=(A3)
  if [[ ! -f "$root/$CANON" ]]; then echo "FAIL[A3] canonical file missing: $CANON"; f=1
  else
    grep -qF -- "$CANON_REFUSE" "$root/$CANON" || { echo "FAIL[A3] canonical refusal statement missing"; f=1; }
    grep -qF -- "$CANON_ARM" "$root/$CANON" || { echo "FAIL[A3] canonical pinned arm line missing"; f=1; }
    grep -qxF -- "$DRAIN_FETCH" "$root/$DRAIN" || { echo "FAIL[A3] drain-prs fetch line missing"; f=1; }
    grep -qF -- "$ROADMAP_FETCH" "$root/$ROADMAP" || { echo "FAIL[A3] product-roadmap fetch guard missing"; f=1; }
    grep -qF -- "$DEQUEUE_FETCH" "$root/$DEQUEUE" || { echo "FAIL[A3] merge-queue-dequeue fetch guard missing"; f=1; }
    for frag in "${CANON_BODY[@]}"; do
      grep -qF -- "$frag" "$root/$CANON" || { echo "FAIL[A3] canonical check fragment missing: $frag"; f=1; }
    done
    c=$(grep -cE -- "$NOH_RE" "$root/$CANON"); rc=$?
    (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A3 H count"; return 2; }
    [[ "$c" == 1 ]] || { echo "FAIL[A3] canonical file sets H $c times (want 1)"; f=1; }
    got=$(WANT="$CANON_FENCE" python3 -I - "$root/$CANON" <<'PY'
import os, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^## Arm check\n(.*?)(?=^## |\Z)", text, re.S | re.M)
if not m:
    print("no ## Arm check section"); sys.exit(0)
fences = re.findall(r"^[ \t]*```bash\n(.*?)^[ \t]*```", m.group(1), re.S | re.M)
if len(fences) != 1:
    print("## Arm check has %d bash fences (want 1)" % len(fences)); sys.exit(0)
got = [l.strip() for l in fences[0].rstrip("\n").split("\n")]
want = os.environ["WANT"].split("\n")
if got != want:
    k = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print("arm-check fence differs from the pinned block at line %d: %s" % (k + 1, got[k] if k < len(got) else "<missing>"))
PY
) || { echo "INSTRUMENT A3 block parser (python) failed"; return 2; }
    [[ -z "$got" ]] || { echo "FAIL[A3] $got"; f=1; }
  fi

  # A5 -- neither script that prints re-arm instructions has an arm span, and each message names the check.
  ledger+=(A5)
  if [[ ! -f "$root/$SYNC" ]]; then echo "FAIL[A5] missing $SYNC"; f=1
  else
    c=$(scan "$root" "$SYNC") || { echo "INSTRUMENT scanner (python) failed on $SYNC"; return 2; }
    [[ -z "$c" ]] || { while IFS=$'\t' read -r _ rel n _ s; do echo "FAIL[A5] $rel:$n arm span: $s"; done <<<"$c"; f=1; }
    c=$(grep -E '^[[:space:]]*tag dequeued 13 ' "$root/$SYNC")
    if [[ -z "$c" ]]; then echo "FAIL[A5] no kind=dequeued message line"; f=1
    else
      [[ "$c" == *merge-queue-dequeue.md* ]] || { echo "FAIL[A5] dequeued message does not name merge-queue-dequeue.md"; f=1; }
      [[ "$c" == *"$LINK"* ]] || { echo "FAIL[A5] dequeued message does not name $LINK"; f=1; }
    fi
  fi
  if [[ ! -f "$root/$MQJ" ]]; then echo "FAIL[A5] missing $MQJ"; f=1
  else
    c=$(scan "$root" "$MQJ") || { echo "INSTRUMENT scanner (python) failed on $MQJ"; return 2; }
    [[ -z "$c" ]] || { while IFS=$'\t' read -r _ rel n _ s; do echo "FAIL[A5] $rel:$n arm span: $s"; done <<<"$c"; f=1; }
    c=$(grep -E '^[[:space:]]*die "PR #\$PR is not in the merge queue and has no auto-merge armed' "$root/$MQJ")
    if [[ -z "$c" ]]; then echo "FAIL[A5] no not-armed die line in $MQJ"; f=1
    else [[ "$c" == *"$LINK"* ]] || { echo "FAIL[A5] $MQJ not-armed message does not name $LINK"; f=1; }; fi
  fi
  if [[ ! -f "$root/$MON" ]]; then echo "FAIL[A5] missing $MON"; f=1
  else
    c=$(scan "$root" "$MON") || { echo "INSTRUMENT scanner (python) failed on $MON"; return 2; }
    [[ -z "$c" ]] || { while IFS=$'\t' read -r _ rel n _ s; do echo "FAIL[A5] $rel:$n arm span: $s"; done <<<"$c"; f=1; }
    c=$(grep -E "^[[:space:]]*printf 'CHECKS SETTLED, ALL GREEN, AUTO-MERGE NOT ARMED" "$root/$MON")
    if [[ -z "$c" ]]; then echo "FAIL[A5] no not-armed printf line in $MON"; f=1
    else
      [[ "$c" == *"plugins/soleur/skills/review/references/$LINK"* ]] || { echo "FAIL[A5] $MON not-armed line does not name $LINK by full path"; f=1; }
      [[ "$c" == *"$SETTLE_PATH"* ]] || { echo "FAIL[A5] $MON not-armed line does not name $SETTLE_PATH"; f=1; }
    fi
    c=$(grep -E "^[[:space:]]*printf 'LEFT THE MERGE QUEUE UNMERGED" "$root/$MON")
    if [[ -z "$c" ]]; then echo "FAIL[A5] no left-the-queue printf line in $MON"; f=1
    else
      [[ "$c" == *"plugins/soleur/skills/ship/references/merge-queue-dequeue.md"* ]] || { echo "FAIL[A5] $MON left-the-queue line does not name merge-queue-dequeue.md"; f=1; }
      [[ "$c" == *"Do NOT merge it by hand or --admin it"* ]] || { echo "FAIL[A5] $MON left-the-queue line lost its do-not-merge clause"; f=1; }
    fi
  fi

  # A6 -- tombstone: the deleted exempt arm's tokens appear nowhere under plugins/soleur/skills/.
  ledger+=(A6)
  c=$(cd "$root" && grep -rnE -- "$TOMB_RE" plugins/soleur/skills/); rc=$?
  (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A6"; return 2; }
  [[ -z "$c" ]] || { while IFS= read -r l; do echo "FAIL[A6] exempt-arm token: $l"; done <<<"$c"; f=1; }
  for rel in "${SITES[@]}" "${LINK_ONLY[@]}" "$CANON"; do
    [[ -f "$root/$rel" ]] || continue
    c=$(grep -niE -- "$TOMB_PROSE_RE" "$root/$rel"); rc=$?
    (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A6 prose ($rel)"; return 2; }
    if [[ -n "$c" ]]; then
      c=$(grep -viE -- "$TOMB_NEG_RE" <<<"$c"); rc=$?
      (( rc <= 1 )) || { echo "INSTRUMENT grep failed on A6 negation filter ($rel)"; return 2; }
    fi
    [[ -z "$c" ]] || { while IFS= read -r l; do echo "FAIL[A6] exempt-arm prose: $rel:$l"; done <<<"$c"; f=1; }
  done

  # A7 -- the hatch: exactly two readiness fences (step 2, carryover), each with fetch, check, tie, then readiness.
  ledger+=(A7)
  if [[ ! -f "$root/$SETTLE" ]]; then echo "FAIL[A7] missing $SETTLE"; f=1
  else
    got=$(FETCH="$SETTLE_FETCH_LINE" PLACE="$SETTLE_PLACE" TIE="$SETTLE_TIE_LINE" B1="$SETTLE_FENCE_1" B2="$SETTLE_FENCE_2" python3 -I - "$root/$SETTLE" <<'PY'
import os, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
fetch, place, tie = os.environ["FETCH"], os.environ["PLACE"], os.environ["TIE"]
fences = re.findall(r"^[ \t]*```bash\n(.*?)^[ \t]*```", text, re.S | re.M)
ready = [b for b in fences if "admin-merge-ready.sh" in b and "gh pr merge" not in b]
print("COUNT %d" % len(ready))
def first(lines, ok):
    return next((i for i, l in enumerate(lines) if ok(l)), -1)
for k, b in enumerate(ready, 1):
    lines = [l.strip() for l in b.split("\n")]
    want = [(fetch, first(lines, lambda l: l == fetch)), (place, first(lines, lambda l: l.startswith(place))),
            (tie, first(lines, lambda l: l == tie)),
            ("admin-merge-ready.sh", first(lines, lambda l: "admin-merge-ready.sh" in l and not l.startswith("#")))]
    for w, p in want:
        if p < 0:
            print("BLOCK %d missing: %s" % (k, w))
    pos = [p for _, p in want]
    if all(p >= 0 for p in pos) and pos != sorted(pos):
        print("BLOCK %d out of order" % k)
    if k <= 2:
        got = [l for l in lines if l != ""]
        exp = os.environ["B%d" % k].split("\n")
        if got != exp:
            i = next((i for i, (g, w) in enumerate(zip(got, exp)) if g != w), min(len(got), len(exp)))
            print("BLOCK %d differs from the pinned fence at line %d: %s" % (k, i + 1, got[i] if i < len(got) else "<missing>"))
PY
) || { echo "INSTRUMENT A7 parser (python) failed"; return 2; }
    [[ "$got" == *"COUNT 2"* ]] || { echo "FAIL[A7] $SETTLE: want 2 readiness fences, got [${got%%$'\n'*}]"; f=1; }
    while IFS= read -r l; do [[ "$l" == BLOCK* ]] && { echo "FAIL[A7] $SETTLE $l"; f=1; }; done <<<"$got"
  fi

  c="$(printf '%s\n' "${ledger[@]}" | sort | tr '\n' ' ' | sed 's/ $//')"
  echo "LEDGER $c"
  [[ "$c" == "$EXPECTED_LEDGER" ]] || { echo "INSTRUMENT ledger is not exactly: $EXPECTED_LEDGER"; return 2; }
  return "$f"
}

if [[ "${1-}" == --root ]]; then
  [[ -n "${2-}" && -d "$2" ]] || { echo "INSTRUMENT --root needs a directory" >&2; exit 2; }
  run_root "$2"; exit $?
fi

# ── driver ─────────────────────────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
command -v python3 >/dev/null || { echo "[FATAL] python3 required" >&2; exit 2; }

passes=0; fails=0; CASES_RUN=0; FAILED=()
pass() { passes=$((passes + 1)); echo "  PASS: $1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); echo "  FAIL: $1" >&2; }
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test: the verdict helpers did not both record\n' >&2; exit 2
fi
passes=0; fails=0; FAILED=()

SANDBOX="$(mktemp -d)"
case "$SANDBOX" in /*/*) ;; *) printf '[FATAL] bad sandbox %s\n' "$SANDBOX" >&2; exit 2 ;; esac
trap 'chmod -R u+w "$SANDBOX" 2>/dev/null; rm -rf "$SANDBOX"' EXIT

echo "== real tree: $REPO_ROOT"
real_out=$(bash "$SELF" --root "$REPO_ROOT" 2>&1); real_rc=$?
printf '%s\n' "$real_out"
if (( real_rc != 0 )); then
  printf '[RED] the real tree fails (rc=%s); mutation and harness rows need a GREEN tree and were not run\n' "$real_rc" >&2
  (( real_rc == 1 )) && exit 1 || exit 2
fi
pass "real tree GREEN with ledger"

# One read-only base copy of the site, canonical and script files; each row gets its own writable copy.
BASE="$SANDBOX/base"
for rel in "${SITES[@]}" "${LINK_ONLY[@]}" "$CANON" "$SYNC" "$MQJ" "$MON"; do
  mkdir -p "$BASE/$(dirname "$rel")" && cp "$REPO_ROOT/$rel" "$BASE/$rel" || { echo "[FATAL] base copy of $rel" >&2; exit 2; }
done
chmod -R a-w "$BASE"

edit() { # <file> <old> <new> : exactly-one replacement, or FATAL
  OLD="$2" NEW="$3" python3 -I - "$1" <<'PY' || { echo "[FATAL] edit did not land exactly once in $1" >&2; exit 2; }
import os, sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read(); o = os.environ["OLD"]
if s.count(o) != 1: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(o, os.environ["NEW"]))
PY
}
# edit_first <file> <old> <new> : replace the FIRST occurrence (for text the file repeats), or FATAL
edit_first() {
  OLD="$2" NEW="$3" python3 -I - "$1" <<'PY' || { echo "[FATAL] edit_first found no occurrence in $1" >&2; exit 2; }
import os, sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read(); o = os.environ["OLD"]
if o not in s: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(o, os.environ["NEW"], 1))
PY
}

# edit_all <file> <old> <new> : replace every occurrence (at least one), or FATAL
edit_all() {
  OLD="$2" NEW="$3" python3 -I - "$1" <<'PY' || { echo "[FATAL] edit_all found no occurrence in $1" >&2; exit 2; }
import os, sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read(); o = os.environ["OLD"]
if o not in s: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(o, os.environ["NEW"]))
PY
}

# row <id> <want: GREEN | assertion id> <fn> [reason: a substring the FAIL[<id>] line must carry; required unless GREEN]
row() {
  CASES_RUN=$((CASES_RUN + 1))
  local id="$1" want="$2" fn="$3" why="${4-}" t out rc
  t="$SANDBOX/row-$id"; rm -rf "$t"; cp -r "$BASE" "$t" && chmod -R u+w "$t" || { echo "[FATAL] row copy $id" >&2; exit 2; }
  "$fn" "$t"
  out=$(bash "$SELF" --root "$t" 2>&1); rc=$?
  if [[ "$want" == GREEN ]]; then
    (( rc == 0 )) && pass "$id GREEN" || fail "$id want GREEN, rc=$rc: $(grep -E '^(FAIL|INSTRUMENT)' <<<"$out" | head -3 | tr '\n' '|')"
  elif (( rc >= 2 )); then fail "$id instrument failure rc=$rc: $(grep INSTRUMENT <<<"$out" | head -2 | tr '\n' '|')"
  else
    [[ -n "$why" ]] || { echo "[FATAL] row $id names no reason" >&2; exit 2; }
    (( rc == 1 )) && grep -qF -- "$why" < <(grep -F "FAIL[$want]" <<<"$out") && pass "$id caught by $want ($why)" \
      || fail "$id want FAIL[$want] naming '$why', rc=$rc: $(grep -E '^FAIL' <<<"$out" | head -3 | tr '\n' '|')"
  fi
}

# H8 -- control on the untouched base copy; anything but exit 0 with the full ledger aborts.
t="$SANDBOX/control"; cp -r "$BASE" "$t"; chmod -R u+w "$t"
ctl_out=$(bash "$SELF" --root "$t" 2>&1); ctl_rc=$?
if (( ctl_rc != 0 )) || ! grep -qxF "LEDGER $EXPECTED_LEDGER" <<<"$ctl_out"; then
  printf '[FATAL] H8 control on the base copy: rc=%s\n%s\n' "$ctl_rc" "$ctl_out" >&2; exit 2
fi
pass "H8 control exit 0 with the full ledger"

DRAIN_ARM='gh pr merge <N> --squash --auto --match-head-commit "${H:?run the arm check in this call}"'
OTHER_PIN_ARM='gh pr merge <N> --squash --auto --match-head-commit "${HEAD_X:?some other variable}"'
RM_ARM='bash "$SS_LIB" with_lock merge-main 600 -- \'
SS_LINE='SS_LIB="${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh"'
DQ_ARM='gh pr merge <pr-number> --squash --auto --match-head-commit "${H:?run the arm check in this call}"'
SHIP_ANCHOR='## Headless Mode Detection'
SETTLE_ANCHOR='## Operator-authorized variant'
SYNC_REARM='(3) re-arm once, only when autoMergeRequest is null, through the arm check ('
MQJ_DIE='arm it first through plugins/soleur/skills/review/references/review-evidence-comment.md#arm-check'

m1()   { edit "$1/$DRAIN" "$DRAIN_ARM" 'gh pr merge <N> --squash --auto'; }
m2()   { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$RM_ARM" "$RM_ARM"$'\n'"gh pr merge <number> --squash --auto && \\"; }
m2b()  { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge 7 --auto; gh pr merge 8 --auto --match-head-commit "${H:?x}"'; }
m3()   { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "$DQ_ARM" "$DQ_ARM"$'\n''gh pr merge "$N" \'$'\n''  --squash --auto'; }
m5()   { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "$LINK" 'review-evidence-comment.md'; }
m5b()  { edit_all "$1/$SETTLE" "$LINK" 'review-evidence-comment.md'; }
m6()   { edit "$1/$DRAIN" "$DRAIN_ARM" "$DRAIN_ARM"$'\n'"$CANON_REFUSE"; }
m7()   { edit "$1/$CANON" "  $CANON_REFUSE"$'\n' ''; }
m7b()  { edit "$1/$CANON" "$CANON_ARM" '--match-head-commit "$H"'; }
m8a()  { rm -f "$1/plugins/soleur/skills/product-roadmap/SKILL.md"; }
m8b()  { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "$DQ_ARM" 'gh pr merge "$N" --squash'; }
m10a() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" 'H=$(gh pr view <number> --json headRefOid --jq .headRefOid)'$'\n'"$SS_LINE"; }
m10b() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" 'read -r PR H'$'\n'"$SS_LINE"; }
m10c() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" ': "${H:=x}"'$'\n'"$SS_LINE"; }
m10d() { edit_first "$1/$SETTLE" "   $SETTLE_TIE" '   H=$SHA'$'\n'"   $SETTLE_TIE"; }
m11a() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" "$OTHER_PIN_ARM"$'\n'"$SS_LINE"; }
m15()  { edit "$1/$SYNC" "$SYNC_REARM" '(3) re-arm once: gh pr merge $PR --squash --auto ('; }
m16()  { edit "$1/$DRAIN" "$DRAIN_ARM" "$DRAIN_ARM"$'\n''Read the head into `EXEMPT_HEAD` first.'; }
m16b() { edit "$1/$SETTLE" "$SETTLE_ANCHOR" 'Read `soleur-exempt-<N>.head` first.'$'\n\n'"$SETTLE_ANCHOR"; }
m16c() { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "When it is armed, do not re-arm." "drain-prs' exempt PRs re-arm through drain-prs §4 instead. When it is armed, do not re-arm."; }
m16d() { edit "$1/$CANON" $'\n## Arm check\n' $'\n'"DOMAIN_SURFACE_RE='(^|/)infra/'"$'\n\n## Arm check\n'; }
m19()  { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "     bash \"\$SS_LIB\" with_lock merge-main 600 -- \\"$'\n'"       gh pr merge <number> --squash --auto --match-head-commit \"\${H:?run the arm check in this call}\"" "     bash \"\$SS_LIB\" with_lock merge-main 600 -- \\"$'\n'"       gh pr merge <number> --squash --auto"; }
m19b() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "     echo \"SOLEUR_SESSION_STATE_UNAVAILABLE path=\$SS_LIB reason=running-unlocked\""$'\n'"     gh pr merge <number> --squash --auto --match-head-commit \"\${H:?run the arm check in this call}\"" "     echo \"SOLEUR_SESSION_STATE_UNAVAILABLE path=\$SS_LIB reason=running-unlocked\""$'\n'"     gh pr merge <number> --squash --auto"; }
m20()  { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge $(gh pr view --json number --jq .number) --squash --auto'; }
m20b() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge 7 --squash --auto # --match-head-commit "${H:?x}"'; }
m20c() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge 7 --squash --auto --match-head-commit "${H:?x}" --match-head-commit "$SHA"'; }
m21a() { edit_first "$1/$SETTLE" "   $SETTLE_TIE" '   :'; }
m21b() { python3 -I -c '
import sys
p, o = sys.argv[1], sys.argv[2]; s = open(p, encoding="utf-8").read(); i = s.find(o); j = s.find(o, i + 1)
if i < 0 or j < 0: sys.exit(1)
open(p, "w", encoding="utf-8").write(s[:j] + "true || {" + s[j + len(o):])' "$1/$SETTLE" "$SETTLE_TIE" || { echo "[FATAL] m21b did not land" >&2; exit 2; }; }
m21c() { edit_first "$1/$SETTLE" "   $SETTLE_PLACE" '   :'; }
m21d() { edit_first "$1/$SETTLE" "$SETTLE_TIE" '[ "${H:?run the arm check in this call}" != "$SHA" ] || {'; }
m21e() { edit_first "$1/$SETTLE" "$SETTLE_FETCH" 'git fetch -q origin "pull/<N>/head"; {'; }
m21f() { edit_first "$1/$SETTLE" "   $SETTLE_TIE_LINE" "   # $SETTLE_TIE_LINE"; }
m21g() { python3 -I -c '
import sys
p, o = sys.argv[1], sys.argv[2]; s = open(p, encoding="utf-8").read(); i = s.find(o); j = s.find(o, i + 1)
if i < 0 or j < 0: sys.exit(1)
open(p, "w", encoding="utf-8").write(s[:j] + o.replace("exit 4; }", "true; }") + s[j + len(o):])' "$1/$SETTLE" "$SETTLE_TIE_LINE" || { echo "[FATAL] m21g did not land" >&2; exit 2; }; }
m21h() { edit_first "$1/$SETTLE" "   $SETTLE_TIE_LINE" "   true || $SETTLE_TIE_LINE"; }
m21i() { edit_first "$1/$SETTLE" "   $SETTLE_TIE_LINE" "   echo '$SETTLE_TIE_LINE'"; }
m21j() { edit_first "$1/$SETTLE" "   $SETTLE_FETCH_LINE" "   ${SETTLE_FETCH_LINE/exit 1; \}/true; \}}"; }
m22a() { edit "$1/$CANON" '  && git merge-base --is-ancestor "$EV" "$H" \'$'\n' ''; }
m22b() { edit "$1/$CANON" '  && R=$(git rev-list --first-parent --no-merges "$EV..$H") && [ -z "$R" ] \'$'\n' ''; }
m22c() { edit "$1/$CANON" '|last // ""|' '|first // ""|'; }
m22d() { edit "$1/$CANON" ' and ([scan("coverage=")]|length==1) and ([scan("unresolved-P1-P2=")]|length==1)' ''; }
m22e() { edit "$1/$CANON" 'capture("^Review-Evidence: head=' 'capture("head='; }
m22f() { edit "$1/$CANON" '(?<h>[0-9a-f]{40})' '(?<h>[0-9a-f]+)'; }
m23()  { edit "$1/$MON" "only through $SETTLE_PATH" 'only through ship/references/settle-then-admin-merge.md'; }
m24a() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" 'gh pr merge `echo <number>` --squash --auto && \'$'\n'"$SS_LINE"; }
m24b() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''```bash'$'\n''gh pr merge `echo 7` --squash --auto'$'\n''```'; }
m24c() { edit "$1/plugins/soleur/skills/product-roadmap/SKILL.md" "$SS_LINE" 'gh pr merge $((7)) --squash --auto && \'$'\n'"$SS_LINE"; }
m24d() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge $((PR)) --squash --auto'; }
m24e() { edit "$1/$DRAIN" "$DRAIN_ARM" 'gh pr merge <N> --squash --auto $(echo --match-head-commit "${H:?run the arm check in this call}")'; }
m24f() { edit "$1/$DRAIN" "$DRAIN_ARM" 'gh pr merge <N> --squash --auto "$(echo --match-head-commit "${H:?run the arm check in this call}")"'; }
m16e() { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "When it is armed, do not re-arm." "Exempt PRs re-arm directly. When it is armed, do not re-arm."; }
m16f() { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "When it is armed, do not re-arm." "The bot exemption re-arms directly. When it is armed, do not re-arm."; }
m25a() { edit "$1/$CANON" "  $CANON_REFUSE" "  # $CANON_REFUSE"; }
m25b() { edit "$1/$CANON" "  $CANON_REFUSE" "  || true \\"$'\n'"  $CANON_REFUSE"; }
m25c() { edit "$1/$CANON" $'\n## Arm check\n' $'\n## Arm check\n\nShort form:\n\n```bash\nH=$(gh pr view PR_NUMBER --json headRefOid --jq .headRefOid)\ngh pr merge PR_NUMBER --squash --auto --match-head-commit "${H:?x}"\n```\n'; }
m25d() { edit_first "$1/$SETTLE" "   $SETTLE_TIE_LINE" "   true || \\"$'\n'"   $SETTLE_TIE_LINE"; }
m25e() { edit_first "$1/$SETTLE" "   $SETTLE_FETCH_LINE" "   trap 'exit 0' EXIT"$'\n'"   $SETTLE_FETCH_LINE"; }
m26a() { edit "$1/$DRAIN" "$DRAIN_ARM" "gh pr merge <N> --squash --auto --body 'pinned: --match-head-commit \"\${H:?run the arm check in this call}\"'"; }
m26b() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''````markdown'$'\n''```'$'\n''````'$'\n\n''```bash'$'\n''gh pr merge `echo 7` --squash --auto'$'\n''```'; }
m26c() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''A hard break here\'$'\n''```bash'$'\n''gh pr merge `echo 7` --squash --auto'$'\n''```'; }
m26d() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''```bash'$'\n''gh pr --repo "$REPO" merge 7 --squash --auto'$'\n''```'; }
m27a() { edit "$1/$MON" "      printf 'CHECKS SETTLED, ALL GREEN, AUTO-MERGE NOT ARMED" "      # printf 'CHECKS SETTLED, ALL GREEN, AUTO-MERGE NOT ARMED"; }
m27b() { edit "$1/$MON" "recovery (ONE re-enqueue): plugins/soleur/skills/ship/references/merge-queue-dequeue.md." "recovery: re-arm it."; }
m27c() { edit "$1/$MON" "AUTO-MERGE NOT ARMED — PR #%s needs an explicit merge" "AUTO-MERGE NOT ARMED — PR #%s needs an explicit merge, or run \`gh pr merge %s --squash --auto\`"; }
m17()  { edit "$1/$MQJ" "$MQJ_DIE" 'arm it first'; }
m18()  { edit "$1/$MQJ" "$MQJ_DIE" 'arm it: gh pr merge $PR --squash --auto'; }
h3() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh pr merge 7 --disable-auto'$'\n''gh pr merge "$N" --auto --squash --match-head-commit "${H:?x}"'; }
h4() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''Run `gh pr merge` unlocked, or `gh pr merge <N> --squash`.'; }
h5() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''See [the check](x/'"$LINK"').'$'\n\n''```bash'$'\n''# comment'$'\n''gh pr merge 9 --squash --auto --match-head-commit "${H:?x}"'$'\n''```'; }
h6() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''bash "$SS_LIB" with_lock merge-main 600 -- gh pr merge 7 --squash --auto --match-head-commit "${H:?x}"'; }
h8() { mkdir -p "$1/plugins/soleur/skills/community/scripts" && printf '%s\n' '# a non-exempt arm of the cap table' > "$1/plugins/soleur/skills/community/scripts/x.sh"; }
h9() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''```bash'$'\n''gh pr merge "$(echo 7)" --squash --auto --match-head-commit "${H:?x}" # see `x`'$'\n''```'; }
h10() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''```markdown'$'\n''`gh pr merge` is armed with `--auto` only after the arm check.'$'\n''```'; }
m28a() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''1. Push and re-queue:'$'\n\n''   - the push:'$'\n\n''      ```bash'$'\n''      gh pr merge `gh pr view --json number --jq .number` --squash --auto'$'\n''      ```'; }
m28b() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''```'$'\n''gh pr merge `echo 7` --squash --auto'$'\n''```'; }
m29a() { edit "$1/$DRAIN" "$DRAIN_FETCH" "${DRAIN_FETCH/exit 1; \}/true; \}}"; }
m29b() { edit "$1/$DRAIN" "$DRAIN_FETCH"$'\n' ''; }
m29c() { edit "$1/$ROADMAP" "$ROADMAP_FETCH" '`git fetch -q origin "pull/<number>/head"`'; }
m29d() { edit "$1/$DEQUEUE" "$DEQUEUE_FETCH" '`git fetch -q origin "pull/$N/head"`'; }
m28c() { edit "$1/$DRAIN" "$DRAIN_ARM" "$DRAIN_ARM"$'\n''Then arm it through the arm check (or the exempt arm below).'; }
h12() { edit "$1/$MON" '#!/usr/bin/env bash' '#!/usr/bin/env bash'$'\n''# This script never arms: `gh pr merge` with `--auto` belongs to the arm check.'; }
h11() { edit "$1/plugins/soleur/skills/ship/references/merge-queue-dequeue.md" "When it is armed, do not re-arm." "No PR is exempt from the arm check, and there is no exempt arm (CTO ruling R1). When it is armed, do not re-arm."; }
h7() { edit "$1/plugins/soleur/skills/ship/SKILL.md" "$SHIP_ANCHOR" "$SHIP_ANCHOR"$'\n\n''gh api -H=Accept:application/json repos/{owner}/{repo}/pulls/7'; }

echo "== mutation rows"
row M1 A1 m1 'drain-prs/SKILL.md:'
row M2 A1 m2 'product-roadmap/SKILL.md:'
row M2b A1 m2b 'ship/SKILL.md:'
row M3 A1 m3 'merge-queue-dequeue.md:'
row M5 A2 m5 'merge-queue-dequeue.md does not link'
row M5b A2 m5b 'settle-then-admin-merge.md does not link'
row M6 A2b m6 'refusal statement files'
row M7 A3 m7 'refusal statement missing'
row M7b A3 m7b 'pinned arm line missing'
row M8a A1-floor m8a 'missing site file'
row M8b A1-floor m8b 'has no arm span'
row M10a A1-noH m10a 'H=$(gh pr view'
row M10b A1-noH m10b 'read -r PR H'
row M10c A1-noH m10c '${H:=x}'
row M10d A1-noH m10d 'H=$SHA'
row M11a A1 m11a 'HEAD_X'
row M15 A5 m15 'sync-pr-behind.sh:'
row M16 A6 m16 'EXEMPT_HEAD'
row M16b A6 m16b 'soleur-exempt-'
row M16c A6 m16c "exempt PRs"
row M16d A6 m16d 'DOMAIN_SURFACE_RE'
row M17 A5 m17 'not-armed message does not name'
row M18 A5 m18 'merge-queue-jump.sh:'
row M19 A1 m19 'product-roadmap/SKILL.md:'
row M19b A1 m19b 'product-roadmap/SKILL.md:'
row M20 A1 m20 'number --jq .number) --squash --auto'
row M20b A1 m20b 'without the'
row M20c A1 m20c '2 --match-head-commit flags'
row M21a A7 m21a 'BLOCK 1 missing: [ "${H:?'
row M21b A7 m21b 'BLOCK 2 missing: [ "${H:?'
row M21c A7 m21c 'BLOCK 1 missing: # REPLACE THIS LINE'
row M21d A7 m21d 'BLOCK 1 missing: [ "${H:?'
row M21e A7 m21e 'BLOCK 1 missing: git fetch'
row M21f A7 m21f 'BLOCK 1 missing: [ "${H:?'
row M21g A7 m21g 'BLOCK 2 missing: [ "${H:?'
row M21h A7 m21h 'BLOCK 1 missing: [ "${H:?'
row M21i A7 m21i 'BLOCK 1 missing: [ "${H:?'
row M21j A7 m21j 'BLOCK 1 missing: git fetch'
row M22a A3 m22a 'merge-base --is-ancestor'
row M22b A3 m22b 'rev-list --first-parent'
row M22c A3 m22c '|last // ""'
row M22d A3 m22d 'length==1'
row M22e A3 m22e '^Review-Evidence: head='
row M22f A3 m22f '(?<h>[0-9a-f]{40})'
row M23 A5 m23 'monitor-pr-checks.sh not-armed line does not name plugins/soleur/skills/ship'
row M24a A1 m24a 'product-roadmap/SKILL.md:'
row M24b A1 m24b 'ship/SKILL.md:'
row M24c A1 m24c 'product-roadmap/SKILL.md:'
row M24d A1 m24d 'ship/SKILL.md:'
row M24e A1 m24e 'outside a substitution'
row M24f A1 m24f 'outside a substitution'
row M16e A6 m16e 'Exempt PRs'
row M16f A6 m16f 'bot exemption'
row M25a A3 m25a 'fence differs from the pinned block at line 5'
row M25b A3 m25b 'fence differs from the pinned block at line 5'
row M25c A3 m25c 'sets H 2 times'
row M25d A7 m25d 'BLOCK 1 differs from the pinned fence at line 5'
row M25e A7 m25e 'BLOCK 1 differs from the pinned fence at line 3'
row M26a A1 m26a 'outside a substitution'
row M26b A1 m26b 'ship/SKILL.md:'
row M26c A1 m26c 'ship/SKILL.md:'
row M26d A1 m26d 'gh pr --repo'
row M27a A5 m27a 'no not-armed printf line'
row M27b A5 m27b 'left-the-queue line does not name merge-queue-dequeue.md'
row M27c A5 m27c 'monitor-pr-checks.sh:'
row M28a A1 m28a 'ship/SKILL.md:'
row M28b A1 m28b 'ship/SKILL.md:'
row M28c A6 m28c 'exempt arm below'
row M29a A3 m29a 'drain-prs fetch line missing'
row M29b A3 m29b 'drain-prs fetch line missing'
row M29c A3 m29c 'product-roadmap fetch guard missing'
row M29d A3 m29d 'merge-queue-dequeue fetch guard missing'

echo "== harness rows (each must stay GREEN: a disarm, a prose mention, a fenced comment, a lock-wrapped pinned arm, gh api -H, non-exempt prose off-site, a fenced pinned arm with a substitution and a trailing comment, a markdown fence, negated exempt prose, a backticked .sh comment)"
row H3 GREEN h3
row H4 GREEN h4
row H5 GREEN h5
row H6 GREEN h6
row H7 GREEN h7
row H8b GREEN h8
row H9 GREEN h9
row H10 GREEN h10
row H11 GREEN h11
row H12 GREEN h12

# ── self-check: the Review-Evidence format parse (plan Phase 7, Guard 6; CTO rulings D11, F10, R1) ──────────
# The parse fence in $CANON `## The comment`, between the two markers, is run verbatim against a stub gh and a
# stub git. It reads the comment by the id in the posted URL (never the latest comment), re-reads once on an
# empty or failed read, requires the comment's issue_url to name the checkout's PR, and checks the first line's
# format only: it never reads the PR head, so an honest comment on the unpushed trailer commit passes. A read it
# cannot make prints `unread` (exit 2), never `bad`, so the remedy never reposts. A missing or ambiguous fence
# fails every row.
SC_START='<!-- review-evidence-format-parse:start -->'
SC_END='<!-- review-evidence-format-parse:end -->'
echo "== self-check rows (the posted-comment format parse)"
SC_FENCE=$(START="$SC_START" END="$SC_END" python3 -I - "$REPO_ROOT/$CANON" <<'PY'
import os, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^## The comment\n(.*?)(?=^## |\Z)", text, re.S | re.M)
sec = m.group(1) if m else ""
s, e = os.environ["START"], os.environ["END"]
if sec.count(s) != 1 or sec.count(e) != 1 or sec.index(s) > sec.index(e):
    sys.exit(0)
fences = re.findall(r"^```bash\n(.*?)^```$", sec[sec.index(s):sec.index(e)], re.S | re.M)
if len(fences) == 1:
    sys.stdout.write(fences[0])
PY
) || { echo "[FATAL] self-check fence extractor (python) failed" >&2; exit 2; }
SC="$SANDBOX/selfcheck"
mkdir -p "$SC/bin" "$SC/work" || { echo "[FATAL] self-check sandbox" >&2; exit 2; }
# Stub gh, argv-exact: `api repos/{owner}/{repo}/issues/comments/<id> --jq <SC_JQ>` (the fence's own expression,
# so dropping or changing --jq is refused) prints $SC_DIR/<id>.issue (default: PR 7's issue_url) then
# $SC_DIR/<id>.body, prints nothing once when <id>.empty-once exists, and 404s with no body file;
# `pr view --json number --jq .number` prints 7 unless $SC_DIR/pr-fail exists; `pr view ... comments` prints the
# latest comment ($SC_DIR/latest.body); `pr view ... headRefOid` prints $SC_REMOTE_HEAD. Anything else is
# refused: logged to $SC_DIR/refused (each row asserts it empty) and exit 64. Every call is logged to $SC_DIR/calls.
cat > "$SC/bin/gh" <<'STUBEOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$SC_DIR/calls"
if [[ $# -eq 4 && "$1" == api && "$2" == 'repos/{owner}/{repo}/issues/comments/'* && "$3" == --jq && "$4" == "$SC_JQ" ]]; then
  id="${2##*/}"
  if [[ -e "$SC_DIR/$id.empty-once" ]]; then rm -f "$SC_DIR/$id.empty-once"; exit 0; fi
  [[ -f "$SC_DIR/$id.body" ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  if [[ -f "$SC_DIR/$id.issue" ]]; then cat "$SC_DIR/$id.issue"; else echo 'https://api.github.com/repos/example-org/example-repo/issues/7'; fi
  cat "$SC_DIR/$id.body"
elif [[ "$*" == "pr view --json number --jq .number" ]]; then
  [[ -e "$SC_DIR/pr-fail" ]] && { echo "gh: no pull requests found for branch" >&2; exit 1; }
  echo 7
elif [[ "$1 $2" == "pr view" && "$*" == *headRefOid* ]]; then
  printf '%s\n' "$SC_REMOTE_HEAD"
elif [[ "$1 $2" == "pr view" && "$*" == *comments* ]]; then
  cat "$SC_DIR/latest.body"
else
  printf 'gh %s\n' "$*" >> "$SC_DIR/refused"; echo "gh stub: unexpected call: $*" >&2; exit 64
fi
STUBEOF
# Stub git: `rev-parse HEAD` prints the local (trailer) head; `merge-base --is-ancestor A B` holds only for A = B;
# `log -1 --format=%(trailers:key=Reviewed-Coverage,valueonly)` (the fence's one trailer read) prints the REAL captured
# shape: no trailer -> a single empty line; a trailer -> its value line(s) from $SC_DIR/trailer plus a blank terminator.
cat > "$SC/bin/git" <<'STUBEOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$SC_DIR/calls"
if [[ "$*" == "rev-parse HEAD" ]]; then printf '%s\n' "$SC_LOCAL_HEAD"
elif [[ "$*" == "log -1 --format=%(trailers:key=Reviewed-Coverage,valueonly)" ]]; then { [[ -f "$SC_DIR/trailer" ]] && cat "$SC_DIR/trailer"; echo; }
elif [[ "$1 $2" == "merge-base --is-ancestor" ]]; then [[ "$3" == "$4" ]]
else printf 'git %s\n' "$*" >> "$SC_DIR/refused"; echo "git stub: unexpected call: $*" >&2; exit 64; fi
STUBEOF
chmod +x "$SC/bin/gh" "$SC/bin/git"
SC_TRAILER=$(printf 'a%.0s' {1..40})    # the reviewed head: the local trailer commit, not yet pushed
SC_PARENT=$(printf 'b%.0s' {1..40})     # the PR head on the remote, the trailer's parent
SC_OTHER=$(printf 'c%.0s' {1..40})
SC_JQ='.issue_url + "\n" + .body'     # the exact --jq expression the fence passes; any other argv is refused
# The harness exports the REAL plugin root: the fence resolves its checker through it. `seats=` values are never typed
# for an honest comment: they are the real generator's output over real registry leaves.
SC_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur"
SC_GEN="$SC_PLUGIN_ROOT/skills/review/scripts/review-seats-token.sh"
sc_gen() { bash "$SC_GEN" "$@"; }
SC_SEATS=$(sc_gen --seats 'security-sentinel,code-quality-analyst' --agents-ran 2) || { echo "[FATAL] the real seats generator failed: $SC_GEN" >&2; exit 2; }
SC_URL='https://github.com/example-org/example-repo/pull/7#issuecomment-1001'
sc_line() { # <head> <coverage> <n> [seats field, default the generator's two-seat line] [missing value, default none] : the template's first line
  printf 'Review-Evidence: head=%s; soleur:review ran; coverage=%s; tier=aggregate pattern; %s; missing=%s; domain-ruling=none; unresolved-P1-P2=%s; merge gate = agent review + green CI; no human approval required for non-production-mutating changes\n' "$1" "$2" "${4-$SC_SEATS}" "${5-none}" "$3"
}
# sc_row <id> <want: ok|bad|unread> <remote head> <setup fn> [reason substring] [posted URL]
# The posted comment is id 1001 on PR 7; setup writes the bodies. ok exits 0, bad exits 1, unread exits 2.
sc_row() {
  CASES_RUN=$((CASES_RUN + 1))
  local id="$1" want="$2" remote="$3" setup="$4" why="${5-}" url="${6-$SC_URL}" d out rc wrc
  [[ -n "$SC_FENCE" ]] || { fail "$id no parse fence between $SC_START and $SC_END in $CANON ## The comment"; return; }
  d="$SC/row-$id"; rm -rf "$d"; mkdir -p "$d" || { echo "[FATAL] self-check row dir $id" >&2; exit 2; }
  : > "$d/calls"; : > "$d/refused"
  "$setup" "$d"
  printf '%s' "${SC_FENCE//POSTED_URL/$url}" > "$d/fence.sh"
  # The plugin root is the real one unless a row's setup writes $d/root: a path, or UNSET to drop the variable.
  local root="$SC_PLUGIN_ROOT" rootenv
  [[ -f "$d/root" ]] && root=$(<"$d/root")
  if [[ "$root" == UNSET ]]; then rootenv=(-u CLAUDE_PLUGIN_ROOT); else rootenv=("CLAUDE_PLUGIN_ROOT=$root"); fi
  out=$(cd "$SC/work" && env "${rootenv[@]}" SC_DIR="$d" SC_JQ="$SC_JQ" SC_LOCAL_HEAD="$SC_TRAILER" SC_REMOTE_HEAD="$remote" PATH="$SC/bin:$PATH" bash "$d/fence.sh" 2>&1); rc=$?
  case "$want" in ok) wrc=0 ;; bad) wrc=1 ;; *) wrc=2 ;; esac
  if [[ -s "$d/refused" ]]; then fail "$id the fence made a call the stubs refuse: $(tr '\n' '|' < "$d/refused")"
  elif (( rc == wrc )) && grep -q "^EVIDENCE_FORMAT $want" <<<"$out" && grep -qF -- "$why" <<<"$out"; then
    pass "$id format parse: $want${why:+ ($why)}"
  else fail "$id want EVIDENCE_FORMAT $want${why:+ naming '$why'} (rc=$wrc), rc=$rc: $(tr '\n' '|' <<<"$out")"
  fi
}
sc_valid()    { sc_line "$SC_TRAILER" full 0 > "$1/1001.body"; printf 'more lines\n' >> "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_degraded() { sc_line "$SC_TRAILER" degraded 2 > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_twocov()   { sc_line "$SC_TRAILER" 'full; coverage=full' 0 > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_short()    { sc_line "${SC_TRAILER:0:10}" full 0 > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_wronghead(){ sc_line "$SC_OTHER" full 0 > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_emptyonce(){ sc_valid "$1"; : > "$1/1001.empty-once"; }
sc_latest()   { sc_valid "$1"; printf 'Review-Evidence: head=%s; coverage=full; coverage=full\n' "${SC_OTHER:0:7}" > "$1/latest.body"; }
sc_twounres() { sc_line "$SC_TRAILER" full '0; unresolved-P1-P2=0' > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_nounres()  { sc_line "$SC_TRAILER" full 0 | sed 's/ unresolved-P1-P2=0;//' > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_nocov()    { sc_line "$SC_TRAILER" full 0 | sed 's/ coverage=full;//' > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; }
sc_noread()   { :; }   # no 1001.body: both reads 404
sc_otherpr()  { sc_valid "$1"; echo 'https://api.github.com/repos/example-org/example-repo/issues/17' > "$1/1001.issue"; }
sc_prfail()   { sc_valid "$1"; : > "$1/pr-fail"; }
# --- seats= rows (SC16-SC26): the value is validated against the registry and, when HEAD carries one, the trailer's N ---
# sc_post <dir> <seats field> [trailer value line(s)] [missing value]: a full, unresolved-0 comment with the given seats field.
sc_post() { sc_line "$SC_TRAILER" full 0 "$2" "${4-none}" > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; if [[ -n "${3-}" ]]; then printf '%s\n' "$3" > "$1/trailer"; fi; return 0; }
sc_s16() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents'; }
sc_s17() { sc_post "$1" "$(sc_gen --seats 'security-sentinel,code-quality-analyst' --fix-round-seats 'performance-oracle,typescript-reviewer' --agents-ran 2)" 'full 2/2 agents'; }
sc_s18() { sc_post "$1" "$(sc_gen --seats '' --agents-ran 0)" 'inline-fallback 0/11 agents'; }
sc_s16b() { sc_post "$1" "$(sc_gen --seats 'test-design-reviewer,agent-native-reviewer,user-impact-reviewer' --agents-ran 3)" 'degraded 3/11 agents (missing: a, b)'; }
sc_s19a() { sc_post "$1" "$SC_SEATS"; }
sc_s19b() { sc_post "$1" "$SC_SEATS" 'unknown'; }
sc_s19c() { sc_post "$1" "$SC_SEATS" $'full 2/2 agents\ndegraded 1/2 agents'; }
sc_s19g() { sc_post "$1" "$SC_SEATS" $'full 2/2 agents\nfull 2/2 agents'; }
sc_s19d() { sc_post "$1" "$SC_SEATS" 'sequential-fallback 5/5 agents'; }
sc_s19e() { sc_post "$1" "$SC_SEATS" 'reduced 9/11 agents'; }
sc_s19f() { sc_post "$1" "$SC_SEATS" 'full 3/3 agents'; }
sc_s20() { sc_post "$1" 'seats=security-sentinel, made-up-reviewer' 'full 2/2 agents'; }
sc_s20b() { sc_post "$1" "$(sc_gen --seats 'security-sentinel,nextjs-react,observability-coverage-reviewer,legal-compliance-auditor' --agents-ran 4)" 'full 4/4 agents'; }
# `escalated` is never a Reviewed-Coverage mode (emit-review-trailer.sh writes it to Reviewed-Fix-Round only), so the
# fence reads such a line as no trailer: unchecked, never N, even when the counts differ.
sc_s21a() { sc_post "$1" "$SC_SEATS" 'escalated 2/2 agents'; }
sc_s21b() { sc_post "$1" "$SC_SEATS" 'escalated 3/3 agents'; }
sc_s21c() { sc_post "$1" "$SC_SEATS" 'full 08/8 agents'; }
sc_s21d() { sc_post "$1" "$SC_SEATS" 'full 1234567/9 agents'; }
sc_s22a() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'code-quality-analyst'; }
sc_s22b() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'git-history-analyzer, performance-oracle'; }
sc_s22d() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'code-quality-analyst (timed out)'; }
sc_s22e() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'a code-quality-analyst'; }
sc_s22f() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'code-quality-analyst: timed out'; }
sc_s22g() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'x:'; }
sc_s20c() { sc_post "$1" 'seats=security-sentinel, soleur:legal:legal-compliance-auditor' 'full 2/2 agents'; }
sc_s22c() { sc_post "$1" "$(sc_gen --seats 'security-sentinel,code-quality-analyst' --fix-round-seats 'performance-oracle' --agents-ran 2)" 'full 2/2 agents' 'performance-oracle'; }
# Q3: `missing=` is bounded by the next field key (`; domain-ruling=`), never by the first `;` inside an annotation, and an
# empty, absent or unbounded field fails closed (`missing-unparseable`), never silently ok.
sc_s27a() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'git-history-analyzer (timed out; then security-sentinel too)'; }
sc_s27b() { printf 'Review-Evidence: head=%s; soleur:review ran; coverage=full; tier=aggregate pattern; domain-ruling=none; unresolved-P1-P2=0; %s; missing=security-sentinel\n' "$SC_TRAILER" "$SC_SEATS" > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; printf '%s\n' 'full 2/2 agents' > "$1/trailer"; }
sc_s27c() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' ''; }
sc_s27d() { sc_post "$1" "$SC_SEATS" 'full 2/2 agents' 'git-history-analyzer (timed out)'; }
sc_s27e() { printf 'Review-Evidence: head=%s; soleur:review ran; coverage=full; tier=aggregate pattern; %s; missing=security-sentinel; unresolved-P1-P2=0; domain-ruling=none\n' "$SC_TRAILER" "$SC_SEATS" > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; printf '%s\n' 'full 2/2 agents' > "$1/trailer"; }
sc_s23() { sc_post "$1" 'seats=security-sentinel, code-quality-analyst, performance-oracle' 'full 2/2 agents'; }
sc_s24d() { sc_post "$1" "$SC_SEATS; $SC_SEATS" 'full 2/2 agents'; }
sc_s24e() { sc_line "$SC_TRAILER" full 0 | sed 's/ seats=[^;]*;//' > "$1/1001.body"; cp "$1/1001.body" "$1/latest.body"; printf '%s\n' 'full 2/2 agents' > "$1/trailer"; }
sc_s24f() { sc_post "$1" 'seats=' 'full 2/2 agents'; }
sc_s25a() { sc_s16 "$1"; printf '%s' UNSET > "$1/root"; }
sc_s25b() { sc_s16 "$1"; mkdir -p "$1/emptyroot" && printf '%s' "$1/emptyroot" > "$1/root"; }
sc_s25c() { sc_s16 "$1"; mkdir -p "$1/silentroot/skills/review/scripts" && : > "$1/silentroot/skills/review/scripts/review-seats-token.sh" && printf '%s' "$1/silentroot" > "$1/root"; }
sc_s25d() { sc_s16 "$1"; mkdir -p "$1/junkroot/skills/review/scripts" && printf '#!/usr/bin/env bash\necho fine\n' > "$1/junkroot/skills/review/scripts/review-seats-token.sh" && printf '%s' "$1/junkroot" > "$1/root"; }
# The proposal-13751-04 first comment's seat line (eleven names, the count matched; two were never main-panel seats and one is no registry leaf).
SC_REPLAY='seats=architecture-strategist, security-sentinel, code-quality-analyst, test-design-reviewer, pattern-recognition-specialist, code-simplicity-reviewer, data-integrity-guardian, performance-oracle, agent-native-reviewer, observability-coverage-reviewer, user-impact-reviewer'
sc_s26() { sc_post "$1" "$SC_REPLAY" 'full 11/11 agents'; }
sc_s26b() { sc_post "$1" "${SC_REPLAY/observability-coverage-reviewer/made-up-reviewer}" 'full 11/11 agents'; }
sc_row SC1-valid-full ok "$SC_TRAILER" sc_valid
sc_row SC2-degraded-honest ok "$SC_TRAILER" sc_degraded
sc_row SC3-unpushed-trailer-head ok "$SC_PARENT" sc_valid
sc_row SC4-two-coverage bad "$SC_TRAILER" sc_twocov
sc_row SC5-short-sha bad "$SC_TRAILER" sc_short
sc_row SC6-wrong-head bad "$SC_TRAILER" sc_wronghead
sc_row SC7-empty-then-reread ok "$SC_TRAILER" sc_emptyonce
sc_row SC8-latest-not-posted ok "$SC_TRAILER" sc_latest
sc_row SC9-two-unresolved bad "$SC_TRAILER" sc_twounres 'unresolved-P1-P2=0; unresolved-P1-P2=0'
sc_row SC10-no-unresolved bad "$SC_TRAILER" sc_nounres 'first-line=Review-Evidence'
sc_row SC11-no-coverage bad "$SC_TRAILER" sc_nocov 'first-line=Review-Evidence'
sc_row SC12-unsubstituted-url unread "$SC_TRAILER" sc_valid 'comment-id=none' 'POSTED_URL'
sc_row SC13-both-reads-fail unread "$SC_TRAILER" sc_noread 'read empty or failed twice'
sc_row SC14-comment-not-on-pr bad "$SC_TRAILER" sc_otherpr 'comment-not-on-pr'
sc_row SC15-pr-number-read-fails unread "$SC_TRAILER" sc_prfail 'pr=none'
sc_row SC16-generated-ok-count-equal ok "$SC_TRAILER" sc_s16 'seat-count=2'
sc_row SC16b-generated-other-leaves-degraded-trailer ok "$SC_TRAILER" sc_s16b 'seat-count=3'
sc_row SC17-generated-with-fix-rounds-clause ok "$SC_TRAILER" sc_s17 'seat-count=2'
sc_row SC18-none-count-zero ok "$SC_TRAILER" sc_s18 'seat-count=0'
sc_row SC19-no-trailer-unchecked ok "$SC_TRAILER" sc_s19a 'seat-count=unchecked'
sc_row SC19b-trailer-unknown-unchecked ok "$SC_TRAILER" sc_s19b 'seat-count=unchecked'
sc_row SC19c-trailer-multi-value-refused bad "$SC_TRAILER" sc_s19c 'seats: duplicate-coverage-trailer'
sc_row SC19g-trailer-same-value-twice-refused bad "$SC_TRAILER" sc_s19g 'seats: duplicate-coverage-trailer'
sc_row SC19d-trailer-sequential-fallback-unchecked ok "$SC_TRAILER" sc_s19d 'seat-count=unchecked'
sc_row SC19e-trailer-reduced-unchecked ok "$SC_TRAILER" sc_s19e 'seat-count=unchecked'
sc_row SC19f-trailer-count-differs bad "$SC_TRAILER" sc_s19f 'seats: count=2 expected=3'
sc_row SC20-unknown-token-main bad "$SC_TRAILER" sc_s20 'seats: unknown-seat:made-up-reviewer'
sc_row SC20b-allow-listed-seats-accepted ok "$SC_TRAILER" sc_s20b 'seat-count=4'
sc_row SC20c-lens-agent-id-accepted ok "$SC_TRAILER" sc_s20c 'seat-count=2'
sc_row SC21a-trailer-escalated-is-not-read-as-n ok "$SC_TRAILER" sc_s21a 'seat-count=unchecked'
sc_row SC21b-trailer-escalated-count-differs-not-read ok "$SC_TRAILER" sc_s21b 'seat-count=unchecked'
sc_row SC21c-trailer-count-leading-zero-refused bad "$SC_TRAILER" sc_s21c 'seats: trailer-count-malformed'
sc_row SC21d-trailer-count-over-long-refused bad "$SC_TRAILER" sc_s21d 'seats: trailer-count-malformed'
sc_row SC22a-seat-in-seats-and-missing bad "$SC_TRAILER" sc_s22a 'seats: seat-in-missing'
sc_row SC22d-missing-annotated-names-the-seat bad "$SC_TRAILER" sc_s22d 'seats: seat-in-missing:code-quality-analyst'
sc_row SC22e-missing-leading-word-names-the-seat bad "$SC_TRAILER" sc_s22e 'seats: seat-in-missing:code-quality-analyst'
sc_row SC22f-missing-colon-reason-names-the-seat bad "$SC_TRAILER" sc_s22f 'seats: seat-in-missing:code-quality-analyst'
sc_row SC22g-missing-empty-word-never-matches ok "$SC_TRAILER" sc_s22g 'seat-count=2'
sc_row SC22b-seats-and-missing-disjoint ok "$SC_TRAILER" sc_s22b 'seat-count=2'
sc_row SC22c-fix-round-seat-also-missing bad "$SC_TRAILER" sc_s22c 'seats: seat-in-missing'
sc_row SC27a-missing-annotation-with-a-semicolon-still-names-the-seat bad "$SC_TRAILER" sc_s27a 'seats: seat-in-missing:security-sentinel'
sc_row SC27b-missing-last-field-is-unparseable bad "$SC_TRAILER" sc_s27b 'seats: missing-unparseable'
sc_row SC27c-empty-missing-fails-closed bad "$SC_TRAILER" sc_s27c 'seats: missing-unparseable'
sc_row SC27d-semicolon-free-annotation-of-another-seat ok "$SC_TRAILER" sc_s27d 'seat-count=2'
sc_row SC27e-missing-before-reordered-fields-fails-closed bad "$SC_TRAILER" sc_s27e 'seats: seat-in-missing:security-sentinel'
sc_row SC23-fix-round-seat-moved-into-main bad "$SC_TRAILER" sc_s23 'seats: count=3 expected=2'
sc_row SC24d-two-seats-fields bad "$SC_TRAILER" sc_s24d 'seats: malformed'
sc_row SC24e-no-seats-field bad "$SC_TRAILER" sc_s24e 'seats: malformed'
sc_row SC24f-empty-seats-field bad "$SC_TRAILER" sc_s24f 'seats: malformed'
sc_row SC25a-plugin-root-unset unread "$SC_TRAILER" sc_s25a 'Base directory'
sc_row SC25b-checker-script-absent unread "$SC_TRAILER" sc_s25b 'Base directory'
sc_row SC25c-checker-prints-nothing unread "$SC_TRAILER" sc_s25c 'Base directory'
sc_row SC25d-checker-prints-no-verdict unread "$SC_TRAILER" sc_s25d 'Base directory'
# The replayed first comment names eleven well-formed seats and the count matches, so the check passes it: it proves
# vocabulary and count, not which seats returned. Swapping one name for a non-seat is what it refuses.
sc_row SC26-replay-11413-seat-line-is-well-formed ok "$SC_TRAILER" sc_s26 'seat-count=11'
sc_row SC26b-replay-with-a-made-up-seat bad "$SC_TRAILER" sc_s26b 'seats: unknown-seat:made-up-reviewer'

# ── posting block: the template that pastes the seats value must call the generator, stop on its failure, and paste it ──
# `${SEATS:?}` and `|| exit 1` are the whole behaviour change of the generator: reverting the block to a typed `seats=`
# keeps every other suite green, so this row reads the block itself. The mutant runs on a sandbox copy, never the tree.
echo "== posting-block rows (the template derives seats= with the generator)"
tw_block() { # <file>: the first bash fence of ## The comment that holds a `gh pr comment` line (the posting block)
  python3 -I - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^## The comment\n(.*?)(?=^## |\Z)", text, re.S | re.M)
fences = re.findall(r"^```bash\n(.*?)^```$", m.group(1) if m else "", re.S | re.M)
f = next((x for x in fences if re.search(r"^gh pr comment ", x, re.M)), "")
sys.stdout.write(f)
PY
}
tw_row() { # <id> <want: ok|red> <file>
  CASES_RUN=$((CASES_RUN + 1))
  local id="$1" want="$2" b gl got=red
  b=$(tw_block "$3") || { fail "$id posting block extractor failed"; return; }
  gl=$(grep -E '^gh pr comment ' <<<"$b")
  # The SEATS= line derives the value; the one `gh pr comment ... --body` line must paste it where `seats=` stands and
  # type no `seats=` of its own. A `${SEATS:?}` left in a comment or another line does not count.
  if grep -qE '^SEATS=\$\(bash .*review-seats-token\.sh .*\) \|\| exit 1$' <<<"$b" && [[ -n "$gl" && "$(wc -l <<<"$gl")" -eq 1 ]] \
     && grep -qF -- '; ${SEATS:?}; missing=' <<<"$gl" && ! grep -qF 'seats=' <<<"$gl"; then got=ok; fi
  if [[ "$got" == "$want" ]]; then pass "$id posting block is $got (want $want)"; else fail "$id posting block is $got, want $want"; fi
}
tw_mutant() { # <out> <mode>: a sandbox copy of $CANON with the posting block altered; the tree is never touched
  MODE="$2" python3 -I - "$REPO_ROOT/$CANON" "$1" <<'MUTPY'
import os, sys
mode = os.environ["MODE"]
out = []
for line in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    if line.startswith("gh pr comment "):
        if mode == "typed-body-comment-keeps-paste":
            # the typed seats= is back, and the paste survives only as a comment line
            out.append(line.replace("${SEATS:?}", "seats=<agents that returned>")); out.append("# ${SEATS:?}"); continue
        if mode == "typed-beside-paste":
            line = line.replace("${SEATS:?}", "seats=typed; ${SEATS:?}")
        if mode == "paste-dropped":
            line = line.replace("${SEATS:?}", "none")
    out.append(line)
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(out))
MUTPY
}
tw_row TW1-posting-block-uses-generator ok "$REPO_ROOT/$CANON"
mkdir -p "$SANDBOX/tw" && sed -e 's/^SEATS=\$(bash .*$/SEATS=typed-from-memory/' "$REPO_ROOT/$CANON" > "$SANDBOX/tw/mutant.md"
tw_row TW1b-typed-seats-mutant-reds red "$SANDBOX/tw/mutant.md"
tw_mutant "$SANDBOX/tw/mutant-c.md" typed-body-comment-keeps-paste
tw_row TW1c-typed-body-with-paste-in-a-comment-reds red "$SANDBOX/tw/mutant-c.md"
tw_mutant "$SANDBOX/tw/mutant-d.md" typed-beside-paste
tw_row TW1d-typed-seats-beside-the-paste-reds red "$SANDBOX/tw/mutant-d.md"
tw_mutant "$SANDBOX/tw/mutant-e.md" paste-dropped
tw_row TW1e-paste-dropped-from-the-body-reds red "$SANDBOX/tw/mutant-e.md"

# ── count predicate parity: the three hand-synced copies of `0|[1-9][0-9]{0,5}` (PR-E1) ─────────────────────────
# One rule (zero, or 1 to 6 digits with no leading zero: octal `08`, 2^64 wrap) is spelled in review-seats-token.sh,
# emit-review-trailer.sh and the parse fence. Each copy is cut by its anchor line from the comment-stripped file and must
# equal the literal; widening or narrowing any one copy reds its row. Mutants run on sandbox copies, never the tree.
echo "== count-predicate parity rows (three copies, byte-identical)"
CP_WANT='0|[1-9][0-9]{0,5}'
CP_TOKEN="$REPO_ROOT/plugins/soleur/skills/review/scripts/review-seats-token.sh"
CP_EMIT="$REPO_ROOT/plugins/soleur/skills/review/scripts/emit-review-trailer.sh"
cp_row() { # <id> <want: ok|red> <file> <anchor ERE>
  CASES_RUN=$((CASES_RUN + 1))
  local id="$1" want="$2" got n
  n=$(grep -vE '^[[:space:]]*#' "$3" | grep -E -- "$4" | grep -oE '0\|\[1-9\]\[0-9\]\{0,[0-9]+\}' || true)
  got=red; [[ -n "$n" && "$n" == "$CP_WANT" ]] && got=ok
  if [[ "$got" == "$want" ]]; then pass "$id count predicate copy is $got (want $want)"; else fail "$id count predicate copy is $got (want $want): '$n'"; fi
}
cp_row CP1-token-copy ok "$CP_TOKEN" '^is_count\(\)'
cp_row CP2-emit-copy ok "$CP_EMIT" '_val" =~'
cp_row CP3-fence-copy ok "$REPO_ROOT/$CANON" "grep -qxE '0\\|"
mkdir -p "$SANDBOX/cp" && sed -e 's/{0,5}/{0,17}/' "$CP_EMIT" > "$SANDBOX/cp/emit.sh" && sed -e "/grep -qxE '0|/s/{0,5}/{0,3}/" "$REPO_ROOT/$CANON" > "$SANDBOX/cp/fence.md"
cp_row CP2b-widened-emit-copy-reds red "$SANDBOX/cp/emit.sh" '_val" =~'
cp_row CP3b-narrowed-fence-copy-reds red "$SANDBOX/cp/fence.md" "grep -qxE '0\\|"

# ── arm check: the evidence head capture takes 40 hex only ─────────────────────────────────────────────────────
# The jq expression is cut from the canonical arm-check fence itself (never retyped) and run by the real jq over a
# synthesized `gh pr view --json comments` payload. A 7- or 39-hex head selects nothing (-> `evidence=none`); a
# 40-hex head selects itself, so the filter is not simply broken.
echo "== arm-check capture rows (a short evidence head selects no head)"
AC_LINE=$(grep -m1 -F 'EV=$(gh pr view PR_NUMBER --json comments --jq ' "$REPO_ROOT/$CANON")
AC_EXPR="${AC_LINE#*--jq \'}"; AC_EXPR="${AC_EXPR%\') \\}"
ac_row() { # <id> <head> <want: the head printed, or empty for "selects nothing">
  CASES_RUN=$((CASES_RUN + 1))
  local id="$1" head="$2" want="$3" body got
  if [[ -z "$AC_EXPR" || "$AC_EXPR" == "$AC_LINE" ]] || ! command -v jq >/dev/null; then fail "$id could not cut the capture expression from $CANON or jq is missing"; return; fi
  body=$(sc_line "$head" full 0)
  got=$(jq -n --arg b "$body" '{comments:[{body:$b}]}' | jq -r "$AC_EXPR" 2>&1) || true
  if [[ "$got" == "$want" ]]; then pass "$id arm-check capture of a ${#head}-hex head: ${want:-selects nothing}"
  else fail "$id want '${want}' from a ${#head}-hex head, got '$got'"; fi
}
ac_row AC1-forty-hex-selected "$SC_TRAILER" "$SC_TRAILER"
ac_row AC2-seven-hex-selects-nothing "${SC_TRAILER:0:7}" ''
ac_row AC3-thirty-nine-hex-selects-nothing "${SC_TRAILER:0:39}" ''

echo
echo "passes=$passes fails=$fails cases=$CASES_RUN"
# The floor is a multi-line block with its bound directly above, so guard-vacuity-floor can build its mutant.
MIN_CASES=150  # 72 mutation rows + 10 harness rows + 55 self-check rows (15 format-parse + 40 seats= rows SC16-SC27) + 5 posting-block rows + 5 count-predicate parity rows + 3 arm-check capture rows, raised in the same edit that adds a row
if (( CASES_RUN < MIN_CASES )); then
  printf '[FATAL] only %s rows ran (want >= %s)\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi
if (( fails > 0 )); then printf 'FAILED: %s\n' "${FAILED[@]}" >&2; exit 1; fi
echo "arm-check-sites: all rows passed"
