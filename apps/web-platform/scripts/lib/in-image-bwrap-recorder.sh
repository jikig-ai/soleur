#!/usr/bin/env bash
# in-image-bwrap-recorder.sh APP_DIR [--record-env NAME] - make the Claude CLI in THIS throwaway container start a recorder instead
# of bubblewrap, so a paid model turn beside a real key can run no command at all.
#
# Used by sandbox-canary-verify-in-image.sh and plugin-root-propagation-verify-in-image.sh, after their own `npm ci`. It
#   1. removes the real bwrap and checks that none is left,
#   2. writes two recorders to /opt/soleur-capture: `bwrap` records the argv the CLI passed and starts the production shim;
#      `bwrap-real` stands where the shim expects bubblewrap, records the argv the shim passed on, and exits 0,
#   3. writes /etc/claude-code/managed-settings.json, which names the first recorder. The CLI takes its sandbox binary from there, not
#      from PATH (test/helpers/bwrap-log.ts).
# Every path is written into the recorders; none comes from the environment. scripts/sandbox-canary.mjs (captureRecorder) reads all of
# this back before it starts a model turn. It ships in the production image, so it never writes these files itself.
#
# Any `--args` is refused: its payload could hold a mount this capture would miss.
set -euo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

APP_DIR="${1:?usage: in-image-bwrap-recorder.sh APP_DIR [--record-env NAME]}"
RECORD_ENV=""
if [ "${2:-}" = --record-env ]; then RECORD_ENV="${3:?--record-env needs a name}"; fi

die() { printf 'in-image-bwrap-recorder: %s\n' "$1" >&2; exit 1; }

# It deletes /usr/bin/bwrap and redirects every Claude CLI on the machine, so it runs only as root in a container started for it.
[ -e /.dockerenv ] && [ "$(id -u)" = 0 ] && [ "${SOLEUR_CAPTURE_CONTAINER:-}" = 1 ] \
  || die "refusing: not root in a container started with SOLEUR_CAPTURE_CONTAINER=1"
case "$APP_DIR$RECORD_ENV" in *[!A-Za-z0-9_/.-]*) die "unexpected character in an argument" ;; esac
SHIM="$APP_DIR/infra/bwrap-shim/bwrap"
BPF="$APP_DIR/infra/bwrap-userns-clone3-deny.bpf"
[ "${SHIM#/}" != "$SHIM" ] && [ -x "$SHIM" ] && [ -r "$BPF" ] || die "no shim or filter under $APP_DIR"
[ ! -e /etc/claude-code/managed-settings.json ] || die "an admin file already exists"

ROOT=/opt/soleur-capture
rm -f /usr/bin/bwrap /usr/local/bin/bwrap
hash -r
if command -v bwrap >/dev/null 2>&1; then die "a bwrap is still on PATH: $(command -v bwrap)"; fi

mkdir -p "$ROOT"
mkdir -m 0700 "$ROOT/records"

cat > "$ROOT/bwrap" <<EOF
#!/usr/bin/bash
# Written by scripts/lib/in-image-bwrap-recorder.sh.
set -u
NEXT='$ROOT/bwrap-real'
OUT='$ROOT/records'
refuse() { printf '%s\n' "\$1" >> "\$OUT/refused"; printf 'soleur-capture: %s\n' "\$1" >&2; exit 65; }
# The shim falls back to /usr/bin/bwrap when it is given no other binary, so the second recorder must be there.
[[ "\$NEXT" == /* && -f "\$NEXT" && -x "\$NEXT" ]] || refuse next_recorder_missing
for tok in "\$@"; do
  case "\$tok" in --) break ;; --args) refuse args_payload ;; esac
done
rec="\$(mktemp "\$OUT/call.XXXXXXXXXX")" || exit 65 # lint-trap-ownership: ok the record must outlive this process, in a throwaway container
printf '%s\0' "\$@" > "\$rec.vendor" || exit 65
export SOLEUR_BWRAP_REAL="\$NEXT" SOLEUR_BWRAP_SECCOMP_BPF='$BPF' SOLEUR_CAPTURE_CALL="\${rec##*/}"
exec '$SHIM' "\$@"
EOF

cat > "$ROOT/bwrap-real" <<EOF
#!/usr/bin/bash
# Written by scripts/lib/in-image-bwrap-recorder.sh. Stands in for bubblewrap and runs nothing.
set -u
OUT='$ROOT/records'
call="\${SOLEUR_CAPTURE_CALL:-}"
[[ "\$call" =~ ^call\.[A-Za-z0-9]{10}\$ && -f "\$OUT/\$call" ]] || exit 65
printf '%s\0' "\$@" > "\$OUT/\$call.passed" || exit 65
RECORD_ENV='$RECORD_ENV'
if [ -n "\$RECORD_ENV" ] && [ -n "\${!RECORD_ENV+x}" ]; then printf '%s' "\${!RECORD_ENV}" > "\$OUT/\$call.env" || exit 65; fi
if [ "\$#" -eq 1 ] && [ "\$1" = --version ]; then echo 'bubblewrap 0.11.1'; fi
exit 0
EOF
chmod 0755 "$ROOT/bwrap" "$ROOT/bwrap-real"

mkdir -p /etc/claude-code
# Byte for byte the CAPTURE_ADMIN_FILE_TEXT of scripts/sandbox-canary.mjs.
printf '{"sandbox":{"bwrapPath":"%s"}}\n' "$ROOT/bwrap" > /etc/claude-code/managed-settings.json
chmod 0644 /etc/claude-code/managed-settings.json
