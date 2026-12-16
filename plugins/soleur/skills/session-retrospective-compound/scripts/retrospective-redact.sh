#!/usr/bin/env bash
# Fail-closed ADR-095 redaction gate for retrospective proposal output (#12576).
# Usage:
#   retrospective-redact.sh <input-file> [output-file]
#   retrospective-redact.sh --input <path> [--output <path>] [--mode <file|issue|learning|glossary>] [--check-only]
#   retrospective-redact.sh --discover
# Exit 0 = clean (scrubbed & verified output written), 1 = redaction/invariant failure, 2 = usage/input error.
set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REDACT_ENGINE="${SOLEUR_REDACT_ENGINE_PATH:-$SCRIPT_DIR/../../incident/scripts/redact-engine.py}"

INPUT=""
OUTPUT=""
MODE="file"
CHECK_ONLY=0
DISCOVER=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --input)
      [[ $# -ge 2 ]] || { echo "retrospective-redact: --input requires a value" >&2; exit 2; }
      INPUT="$2"; shift 2 ;;
    --output)
      [[ $# -ge 2 ]] || { echo "retrospective-redact: --output requires a value" >&2; exit 2; }
      OUTPUT="$2"; shift 2 ;;
    --mode)
      [[ $# -ge 2 ]] || { echo "retrospective-redact: --mode requires a value" >&2; exit 2; }
      MODE="$2"; shift 2 ;;
    --check-only)
      CHECK_ONLY=1; shift ;;
    --discover)
      DISCOVER=1; shift ;;
    -h|--help)
      echo "usage: retrospective-redact.sh [--input <path>] [--output <path>] [--mode <file|issue|learning|glossary>] [--check-only] [--discover]"
      exit 0 ;;
    --*)
      echo "retrospective-redact: unknown flag: $1" >&2
      exit 2 ;;
    *)
      POSITIONAL+=("$1"); shift ;;
  esac
done

if [[ "${#POSITIONAL[@]}" -ge 1 && -z "$INPUT" ]]; then
  INPUT="${POSITIONAL[0]}"
fi
if [[ "${#POSITIONAL[@]}" -ge 2 && -z "$OUTPUT" ]]; then
  OUTPUT="${POSITIONAL[1]}"
fi
if [[ "${#POSITIONAL[@]}" -gt 2 ]]; then
  echo "retrospective-redact: too many positional arguments" >&2
  exit 2
fi

if [[ "$DISCOVER" -eq 1 ]]; then
  DISC_TMP="$(mktemp -d -t retroredact-disc.XXXXXXXX)" || { echo "retrospective-redact: mktemp failed" >&2; exit 2; }
  trap 'rm -rf "$DISC_TMP"' EXIT
  printf '# Clean proposal\nUpdate docs/secret-handling.md.\n' > "$DISC_TMP/clean.md"
  tok_a="dp.st."$(printf 'a1b2c3d4e5f6g7h8i9j0k1l2')
  printf '# Dirty proposal\ntoken=%s\n' "$tok_a" > "$DISC_TMP/dirty.md"
  b64_tok="$(printf 'key=%s\n' "$tok_a" | base64 | tr -d '\n')"
  printf '# Encoded proposal\nblob=%s\n' "$b64_tok" > "$DISC_TMP/b64.md"

  rc1=0; bash "${BASH_SOURCE[0]}" --input "$DISC_TMP/clean.md" --output "$DISC_TMP/clean.out" >/dev/null 2>&1 || rc1=$?
  rc2=0; bash "${BASH_SOURCE[0]}" --input "$DISC_TMP/dirty.md" --output "$DISC_TMP/dirty.out" >/dev/null 2>&1 || rc2=$?
  rc3=0; bash "${BASH_SOURCE[0]}" --check-only --input "$DISC_TMP/b64.md" --output "$DISC_TMP/b64.out" >/dev/null 2>&1 || rc3=$?

  if [[ "$rc1" -eq 0 && "$rc2" -eq 0 && "$rc3" -eq 1 && -f "$DISC_TMP/dirty.out" && ! -e "$DISC_TMP/b64.out" ]] \
    && grep -q '\[REDACTED\]' "$DISC_TMP/dirty.out"; then
    echo "ok"
    exit 0
  fi
  echo "retrospective-redact: discover self-test failed (rc1=$rc1 rc2=$rc2 rc3=$rc3)" >&2
  exit 1
fi

case "$MODE" in
  file|issue|learning|glossary) ;;
  *)
    echo "retrospective-redact: invalid --mode '$MODE' (expected file|issue|learning|glossary)" >&2
    exit 2 ;;
esac

if [[ ! -f "$REDACT_ENGINE" || ! -r "$REDACT_ENGINE" ]]; then
  echo "retrospective-redact: ADR-095 redact-engine.py not found or unreadable at $REDACT_ENGINE (set SOLEUR_REDACT_ENGINE_PATH, or run from a full checkout)" >&2
  exit 2
fi

if [[ -z "$INPUT" ]]; then
  echo "retrospective-redact: input file required" >&2
  exit 2
fi

if [[ -L "$INPUT" ]]; then
  echo "retrospective-redact: symlink input refused" >&2
  exit 2
fi

if [[ ! -f "$INPUT" || ! -r "$INPUT" ]]; then
  echo "retrospective-redact: input file required" >&2
  exit 2
fi

if [[ ! -s "$INPUT" ]]; then
  echo "retrospective-redact: empty input file refused" >&2
  exit 2
fi

if [[ -n "$OUTPUT" ]]; then
  if [[ -L "$OUTPUT" ]]; then
    echo "retrospective-redact: symlink output path refused" >&2
    exit 2
  fi
  OUT_DIR="$(dirname "$OUTPUT")"
  if [[ -L "$OUT_DIR" || ! -d "$OUT_DIR" ]]; then
    echo "retrospective-redact: invalid or symlink output directory refused" >&2
    exit 2
  fi
fi

SCRATCH_DIR="$(mktemp -d -t retroredact-work.XXXXXXXX)" || { echo "retrospective-redact: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$SCRATCH_DIR"' EXIT
SCRATCH_FILE="$SCRATCH_DIR/candidate.md"

stage1_rc=0
python3 - "$INPUT" "$SCRATCH_FILE" "$MODE" "$CHECK_ONLY" "${REDACT_MAX_INPUT_BYTES:-1048576}" <<'PY' || stage1_rc=$?
import os
import re
import sys

in_path, scratch_path, mode, check_only_s, max_bytes_s = sys.argv[1:6]
check_only = (check_only_s == "1")
try:
    max_bytes = int(max_bytes_s)
except ValueError:
    sys.stderr.write("retrospective-redact: invalid REDACT_MAX_INPUT_BYTES\n")
    sys.exit(2)

try:
    with open(in_path, "rb") as fh:
        raw = fh.read(max_bytes + 1)
except OSError:
    sys.stderr.write("retrospective-redact: failed to read input\n")
    sys.exit(2)

if len(raw) == 0 or b"\x00" in raw:  # stage1-binary-check
    sys.stderr.write("retrospective-redact: binary or empty input refused\n")
    sys.exit(2)

if len(raw) > max_bytes:
    sys.stderr.write(f"retrospective-redact: input exceeds max byte cap ({len(raw)} > {max_bytes})\n")
    sys.exit(1)

try:
    text = raw.decode("utf-8")
except UnicodeDecodeError:
    sys.stderr.write("retrospective-redact: non-UTF-8 input refused\n")
    sys.exit(2)

F = re.ASCII
PATTERNS = [
    (re.compile(r"https://uploads\.linear\.app/[^\s)\"'>]+", F), "[linear-image: REDACTED]"),
    (re.compile(r"-----BEGIN (?:[A-Z0-9]+(?:-[A-Z0-9]+)* ){0,4}PRIVATE KEY-----[\s\S]*?-----END (?:[A-Z0-9]+(?:-[A-Z0-9]+)* ){0,4}PRIVATE KEY-----", F), "[REDACTED]"),
    (re.compile(r"-----BEGIN (?:[A-Z0-9]+(?:-[A-Z0-9]+)* ){0,4}PRIVATE KEY-----", F), "[REDACTED]"),
    (re.compile(r"\bdp\.(?:st|pt|ct|sa|scim|audit)\.[A-Za-z0-9._-]{16,}", F), "[REDACTED]"),
    (re.compile(r"\bsk-ant-[A-Za-z0-9_-]{20,}\b", F), "[REDACTED]"),
    (re.compile(r"\bsk-soleur-[A-Za-z0-9_-]{16,}\b", F), "[REDACTED]"),
    (re.compile(r"\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}\b", F), "[REDACTED]"),
    (re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9._~+/=-]{16,}|\bgithub_pat_[A-Za-z0-9._~+/=-]{16,}", F), "[REDACTED]"),
    (re.compile(r"\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b", F), "[REDACTED]"),
    (re.compile(r"\bwhsec_[A-Za-z0-9]{16,}\b", F), "[REDACTED]"),
    (re.compile(r"\bacct_[A-Za-z0-9]{16,}\b", F), "[REDACTED]"),
    (re.compile(r"\b(?:cus|pi|seti|sub|in)_[A-Za-z0-9]{14,}\b", F), "[REDACTED]"),
    (re.compile(r"\bsbp_[A-Za-z0-9]{20,}\b|\b(?:sb_secret|sb_publishable)_[A-Za-z0-9]{20,}\b", F), "[REDACTED]"),
    (re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}", F), "[REDACTED]"),
    (re.compile(r"\bxox[baprsce]-[A-Za-z0-9-]{10,}", F), "[REDACTED]"),
    (re.compile(r"https://hooks\.slack\.com/services/T[A-Z0-9]+/[A-Z0-9]+/[A-Za-z0-9_-]{24,}", F), "[REDACTED]"),
    (re.compile(r"https://(?:canary\.|ptb\.)?discord(?:app)?\.com/api/webhooks/[0-9]{17,20}/[A-Za-z0-9_-]{60,}", F), "[REDACTED]"),
    (re.compile(r"\bre_[A-Za-z0-9]{8,}_[A-Za-z0-9]{20,}\b", F), "[REDACTED]"),
    (re.compile(r"\bsntr(?:ys|yu)_[A-Za-z0-9_-]{40,}\b", F), "[REDACTED]"),
    (re.compile(r"\bAKIA[0-9A-Z]{16}\b", F), "[REDACTED]"),
    (re.compile(r"(?i)\b(?:postgres(?:ql)?(?:\+[a-z0-9_]+)?|mysql|mongodb(?:\+srv)?|redis(?:s)?|https?|ftp)://[^:/\s]+:[^/\s]+@[A-Za-z0-9.-]+(?::[0-9]+)?(?:/[^\s\"')]*)?", F), "[REDACTED]"),
    (re.compile(r"(?i)(?:Authorization:\s*(?:Bearer|Basic|Token)\s+|Bearer\s+)[A-Za-z0-9._~+/=-]{16,}", F), "[REDACTED]"),
    (re.compile(r"\b(?:DOPPLER|SENTRY|STRIPE|SUPABASE|OPENAI|ANTHROPIC|GITHUB|VERCEL|CLOUDFLARE|HETZNER|FLAGSMITH|RESEND|TAILSCALE)_[A-Z_]+=\S+", F), "[REDACTED]"),
    (re.compile(r"(?i)\b(?:api[_-]?key|access[_-]?key|secret|token|auth|password|passwd|pwd|cred)[ \t'\"]*[:=][ \t'\"]*[A-Za-z0-9_-]{16,}", F), "[REDACTED]"),
    (re.compile(r"\b[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,255}\.[A-Za-z]{2,}\b", F), "[REDACTED]"),
    (re.compile(r"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b", F), "[REDACTED]"),
    (re.compile(r"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b", F), "[REDACTED]"),
]

CF_RX = re.compile(r"(?<![A-Za-z0-9_+/=-])[A-Za-z0-9_-]{40}(?![A-Za-z0-9_+/=-])", F)

def scrub_cf(s: str) -> str:
    def _repl(m: re.Match) -> str:
        val = m.group(0)
        if re.search(r"[A-Z]", val) and re.search(r"[0-9]", val):
            return "[REDACTED]"
        return val
    return CF_RX.sub(_repl, s)

def scrub_issue_mentions(s: str) -> str:
    # Scrub @username outside backtick code spans
    parts = re.split(r"(`+[^`]*`+)", s)
    out = []
    mention_rx = re.compile(r"(?<![A-Za-z0-9._%+-])@([A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?)\b", F)
    for idx, part in enumerate(parts):
        if idx % 2 == 1:
            out.append(part)
        else:
            out.append(mention_rx.sub("@[redacted-user]", part))
    return "".join(out)

ENABLE_STAGE1_SCRUB = True  # stage1-scrub-apply
if not check_only and ENABLE_STAGE1_SCRUB:
    for rx, repl in PATTERNS:
        text = rx.sub(repl, text)  # stage1-sub-call
    text = scrub_cf(text)
    if mode == "issue":
        text = scrub_issue_mentions(text)

if mode == "learning":
    if not re.match(r"\A---\r?\n[\s\S]+?\r?\n---\r?\n", text):
        sys.stderr.write("retrospective-redact: --mode learning requires valid YAML frontmatter\n")
        sys.exit(1)
elif mode == "glossary":
    if not re.search(r"\*\*[^*\n]+\*\*\s*[:—-]", text):
        sys.stderr.write("retrospective-redact: --mode glossary requires bold term definition (**Term**: ...)\n")
        sys.exit(1)

flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
if hasattr(os, "O_NOFOLLOW"):
    flags |= os.O_NOFOLLOW
fd = os.open(scratch_path, flags, 0o600)
with os.fdopen(fd, "wb") as out_fh:
    out_fh.write(text.encode("utf-8"))
PY

if [[ "$stage1_rc" -ne 0 ]]; then
  exit "$stage1_rc"
fi

# Stage 2: Mandatory ADR-095 post-scrub verification via redact-engine.py
engine_rc=0
python3 "$REDACT_ENGINE" "$SCRATCH_FILE" >/dev/null 2>&1 || engine_rc=$?  # stage2-redact-engine
if [[ "$engine_rc" -ne 0 ]]; then
  echo "retrospective-redact: post-scrub verification failed via ADR-095 redact-engine.py (rc=$engine_rc)" >&2
  if [[ "$engine_rc" -eq 2 ]]; then
    exit 2
  fi
  exit 1
fi

# Stage 3: Atomic output emission in Python (zero bash mv sites)
if [[ -n "$OUTPUT" ]]; then
  python3 - "$SCRATCH_FILE" "$OUTPUT" <<'PY'
import os
import sys

scratch_path, out_path = sys.argv[1:3]
if os.path.islink(out_path):
    sys.stderr.write("retrospective-redact: symlink output path refused\n")
    sys.exit(2)
out_dir = os.path.dirname(os.path.abspath(out_path))
if os.path.islink(out_dir):
    sys.stderr.write("retrospective-redact: symlink output dir refused\n")
    sys.exit(2)
with open(scratch_path, "rb") as fh:
    data = fh.read()
tmp_dest = os.path.join(out_dir, f".retroredact.{os.getpid()}.tmp")
try:
    os.unlink(tmp_dest)
except FileNotFoundError:
    pass
flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
if hasattr(os, "O_NOFOLLOW"):
    flags |= os.O_NOFOLLOW
fd = os.open(tmp_dest, flags, 0o600)
with os.fdopen(fd, "wb") as out_fh:
    out_fh.write(data)
os.chmod(tmp_dest, 0o644)
os.replace(tmp_dest, out_path)
PY
else
  cat "$SCRATCH_FILE"
fi
exit 0
