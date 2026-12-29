#!/usr/bin/env bash
# Egress chain measurement (PR-3b2 of #11637; CTO G11; plan Phases 1.5 and 10). Test path only; not a battery suite:
# it needs the pinned injector binary, so it runs in egress-chain-measure.yml and locally on demand.
#
# Two suites:
#   premise (Phase 1.5, the default): premise-probe.mjs against the REAL pinned binary with a stub transform hook.
#   session (Phase 10): session-rows.ts drives the PRODUCTION chain (egress-forwarder.ts + infra/egress-forwarder.mjs in chain
#            mode, spawnEgressChain called directly (R14), the hook bundle built by scripts/build-egress-bundles.mjs, the
#            injector at the constant /app/bin/egress-injector) against a stub gateway and a stub upstream; the P-c rows
#            reach real GitHub with EGRESS_MEASURE_GITHUB_TOKEN (the workflow's own token; never printed).
#
# Usage: measure.test.sh [--suite premise|session] [--rows <a,b,...>] [--binary <path>] [--out <results.json>] [--summary-out <summary.md>]
#   --binary  the injector binary (default: $IRON_PROXY_BIN, else rebuilt here from the
#             pin's recipe with apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode test, which needs docker
#             with a buildx docker-container builder, and no credential-named variable set: with
#             EGRESS_MEASURE_GITHUB_TOKEN set, pass a binary built before)
#   --rows    a subset of the suite's rows (default: all)
#   --out     where to write the JSON results (default: printed)
# The binary must hash to the fetch script's committed constant: the probe measures the bytes the release bakes.
# Needs: node >= 18, git, gh, curl, openssl, bwrap (one row each suite). The session suite also needs the app's
# node_modules (tsx, esbuild), dpkg-deb and root (or passwordless sudo) to install the binary at /app/bin/egress-injector, git-lfs
# (downloaded and sha256-checked, or $EGRESS_MEASURE_LFS_TARBALL) and infra/lfs-get.sh at /usr/local/lib/soleur (removed on exit), and a
# throwaway stub CA into the system trust store (the injector's Go TLS trusts the system roots only; removed on exit).
# Limits of a session run cut short (deadline or kill): the harness's cleanup is skipped, so
# /dev/shm/soleur-egress-chain (0700) can keep a chain's token and CA key until reboot. No later run removes it:
# delete it by hand when no local server uses it.
# Either suite: Ctrl-C does not reach the harness, and this script waits for it (up to about 520 s); to stop sooner, send TERM to the outer `timeout`.
# Exit: the suite's (0 every row matches its recorded expectation, 1 a row differs, 2 harness error), 64 usage. Either
# suite also exits 124 or 137 when its harness reached the deadline or was killed (the seconds= field tells which); the
# last *_START line names the row. Either suite exits 143 when `timeout` was sent TERM.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WP="$(cd "$HERE/../../.." && pwd)"
FETCH="$WP/infra/fetch-iron-proxy-binary.sh"

SUITE="premise"
ROWS=""
BINARY="${IRON_PROXY_BIN:-}"
OUT=""
SUMMARY_OUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) SUITE="${2:?--suite needs a value}"; shift 2 ;;
    --rows) ROWS="${2:?--rows needs a value}"; shift 2 ;;
    --binary) BINARY="${2:?--binary needs a value}"; shift 2 ;;
    --out) OUT="${2:?--out needs a value}"; shift 2 ;;
    --summary-out) SUMMARY_OUT="${2:?--summary-out needs a value}"; shift 2 ;;
    *) echo "usage: measure.test.sh [--suite premise|session] [--rows <a,b>] [--binary <path>] [--out <results.json>] [--summary-out <summary.md>]" >&2; exit 64 ;;
  esac
done
[[ "$SUITE" == "premise" || "$SUITE" == "session" ]] || { echo "measure.test.sh: --suite is premise or session" >&2; exit 64; }

for tool in node git gh curl openssl sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup missing tool: $tool" >&2; exit 2; }
done

# shellcheck disable=SC2329  # called from cleanup, which the EXIT trap invokes
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
# Root for the session suite's two system writes (the constant injector path, the stub CA), without a prompt.
as_root() { if [[ "$(id -u)" -eq 0 ]]; then "$@"; else sudo -n "$@"; fi; }
STUB_TRUST="/usr/local/share/ca-certificates/soleur-egress-chain-measure.crt"
TRUST_INSTALLED=0
BUNDLE_BUILT=0
# The two files `lfs-get-through-chain` runs, at the paths the runner image has them (Dockerfile). The binary is upstream's
# release build of the version the image carries.
SOLEUR_LIB="/usr/local/lib/soleur"
LFS_VERSION="3.6.1"
LFS_SHA256="2138d2e405a12f1a088272e06790b76699b79cb90d0317b77aafaf35de908d76"
LFS_INSTALLED=0
WORK="$(mktemp -d "${TMPDIR:-/tmp}/egress-chain-measure.XXXXXXXX")"
# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup() {
  # The bundle is a gitignored build artifact; a census scan of infra/ must not find one this run left behind.
  if [[ "$BUNDLE_BUILT" -eq 1 ]]; then rm -f "$WP/infra/egress-hook.mjs"; fi
  if [[ "$TRUST_INSTALLED" -eq 1 ]]; then as_root rm -f "$STUB_TRUST" && as_root update-ca-certificates --fresh >/dev/null 2>&1 || true; fi
  if [[ "$LFS_INSTALLED" -eq 1 ]]; then as_root rm -rf "$SOLEUR_LIB/git-lfs" "$SOLEUR_LIB/lfs-get" || true; fi
  assert_fixture_dir "$WORK"
  rm -rf "$WORK"
}
trap cleanup EXIT

if [[ -z "$BINARY" ]]; then
  bash "$FETCH" --mode test --out "$WORK/bin" >&2
  BINARY="$WORK/bin/iron-proxy"
fi
[[ -f "$BINARY" && -x "$BINARY" ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup not an executable file: $BINARY" >&2; exit 2; }

# The committed constant, read from the fetch script (the one production file that names it besides the Dockerfile).
want="$(sed -n 's/^IRON_PROXY_BINARY_SHA256="\([0-9a-f]\{64\}\)"$/\1/p' "$FETCH")"
[[ "$want" =~ ^[0-9a-f]{64}$ ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot read the binary sha256 constant from the fetch script" >&2; exit 2; }
got="$(sha256sum "$BINARY" | cut -d' ' -f1)"
[[ "$got" == "$want" ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup the binary hashes to $got, not the committed constant" >&2; exit 2; }
echo "EGRESS_CHAIN_MEASURE row=binary sha256=$got"

if [[ "$SUITE" == "session" ]]; then
  # The gh the runner image pins, not the host's: what the rows show about `gh` is what a session's own gh does.
  gh_version="$(sed -n 's/^ARG GH_VERSION=\([0-9.]*\)$/\1/p' "$WP/Dockerfile")"
  [[ "$gh_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot read GH_VERSION from the Dockerfile" >&2; exit 2; }
  gh_sha256="$(sed -n 's/^ARG GH_DEB_SHA256=\([0-9a-f]\{64\}\)$/\1/p' "$WP/Dockerfile")"
  [[ "$gh_sha256" =~ ^[0-9a-f]{64}$ ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot read GH_DEB_SHA256 from the Dockerfile" >&2; exit 2; }
  gh_deb="gh_${gh_version}_linux_amd64.deb"
  command -v dpkg-deb >/dev/null || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup missing tool: dpkg-deb" >&2; exit 2; }
  mkdir -m 0755 "$WORK/gh"
  curl --proto '=https' -fsSL --retry 5 --retry-all-errors -m 120 -o "$WORK/gh/$gh_deb" "https://github.com/cli/cli/releases/download/v${gh_version}/$gh_deb" \
    || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot download $gh_deb" >&2; exit 2; }
  echo "$gh_sha256  $WORK/gh/$gh_deb" | sha256sum -c - >/dev/null \
    || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup $gh_deb does not match the Dockerfile's sha256" >&2; exit 2; }
  dpkg-deb -x "$WORK/gh/$gh_deb" "$WORK/gh/package" || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot unpack $gh_deb" >&2; exit 2; }
  export PATH="$WORK/gh/package/usr/bin:$PATH"
  # The constant spawn path (the hook spawns nothing else): the same bytes, root-owned 0755, as the runner image bakes them.
  inst="/app/bin/egress-injector"
  if [[ ! -f "$inst" ]] || [[ "$(sha256sum "$inst" | cut -d' ' -f1)" != "$want" ]]; then
    as_root install -D -o 0 -g 0 -m 0755 "$BINARY" "$inst" || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot install $inst (needs root or sudo -n)" >&2; exit 2; }
  fi
  # The production hook bundle, from the one options object the Dockerfile uses (Guard 10).
  [[ -e "$WP/infra/egress-hook.mjs" ]] || BUNDLE_BUILT=1
  (cd "$WP" && node scripts/build-egress-bundles.mjs) || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup the hook bundle did not build" >&2; exit 2; }
  # A throwaway stub CA for the stub upstream (inject hosts and other.example.test), trusted system-wide for this run only.
  ca="$WORK/stub-ca"
  mkdir -m 0700 "$ca"
  openssl ecparam -name prime256v1 -genkey -noout -out "$ca/ca.key" 2>/dev/null
  openssl req -x509 -new -key "$ca/ca.key" -sha256 -days 1 -subj "/CN=soleur egress chain measure stub ca" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -out "$ca/ca.pem" 2>/dev/null
  openssl ecparam -name prime256v1 -genkey -noout -out "$ca/leaf.key" 2>/dev/null
  openssl req -new -key "$ca/leaf.key" -subj "/CN=github.com" -out "$ca/leaf.csr" 2>/dev/null
  printf 'subjectAltName=DNS:github.com,DNS:api.github.com,DNS:uploads.github.com,DNS:codeload.github.com,DNS:other.example.test,DNS:github-cloud.githubusercontent.com,DNS:release-assets.githubusercontent.com,DNS:productionresultssa0.blob.core.windows.net,DNS:registry.npmjs.org\nextendedKeyUsage=serverAuth\nbasicConstraints=critical,CA:FALSE\n' > "$ca/leaf.ext"
  openssl x509 -req -in "$ca/leaf.csr" -CA "$ca/ca.pem" -CAkey "$ca/ca.key" -CAcreateserial -days 1 -sha256 -extfile "$ca/leaf.ext" -out "$ca/leaf.pem" 2>/dev/null \
    || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot mint the stub CA" >&2; exit 2; }
  TRUST_INSTALLED=1
  { as_root install -m 0644 "$ca/ca.pem" "$STUB_TRUST" && as_root update-ca-certificates >/dev/null 2>&1; } \
    || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot trust the stub CA (needs root or sudo -n, update-ca-certificates)" >&2; exit 2; }
  # Never over an install that is already there: this script removes what it put.
  if [[ -e "$SOLEUR_LIB/git-lfs" || -e "$SOLEUR_LIB/lfs-get" ]]; then
    echo "EGRESS_CHAIN_MEASURE_FAIL row=setup $SOLEUR_LIB already has git-lfs or lfs-get" >&2
    exit 2
  fi
  tarball="${EGRESS_MEASURE_LFS_TARBALL:-}"
  if [[ -z "$tarball" ]]; then
    tarball="$WORK/git-lfs.tgz"
    curl --proto '=https' -fsSL --retry 3 --retry-all-errors -m 120 -o "$tarball" \
      "https://github.com/git-lfs/git-lfs/releases/download/v${LFS_VERSION}/git-lfs-linux-amd64-v${LFS_VERSION}.tar.gz" \
      || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot download git-lfs" >&2; exit 2; }
  fi
  echo "$LFS_SHA256  $tarball" | sha256sum -c - >/dev/null || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup the git-lfs tarball does not match its sha256" >&2; exit 2; }
  mkdir -m 0700 "$WORK/lfs"
  tar -xzf "$tarball" -C "$WORK/lfs" "git-lfs-${LFS_VERSION}/git-lfs"
  LFS_INSTALLED=1
  { as_root install -D -o 0 -g 0 -m 0755 "$WORK/lfs/git-lfs-${LFS_VERSION}/git-lfs" "$SOLEUR_LIB/git-lfs/git-lfs" \
    && as_root install -D -o 0 -g 0 -m 0755 "$WP/infra/lfs-get.sh" "$SOLEUR_LIB/lfs-get"; } \
    || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot install $SOLEUR_LIB (needs root or sudo -n)" >&2; exit 2; }
  mkdir -m 0700 "$WORK/session"
  sargs=(--work "$WORK/session" --stub-ca "$ca")
  [[ -n "$ROWS" ]] && sargs+=(--rows "$ROWS")
  [[ -n "$OUT" ]] && sargs+=(--out "$OUT")
  [[ -n "$SUMMARY_OUT" ]] && sargs+=(--summary-out "$SUMMARY_OUT")
  # A clean environment plus two synthesized markers the hook must never receive (AC-B11, AC-L3), and, when the caller set
  # them, the P-c token's file and the require-real switch. xtrace stays off: nothing here echoes the token.
  senv=(PATH="$PATH" HOME="$WORK/session-home" TMPDIR="${TMPDIR:-/tmp}" NODE_ENV=test LOG_LEVEL=warn
    SENTRY_USERID_PEPPER="measure-pepper-marker-$(openssl rand -hex 12)" SUPABASE_SERVICE_ROLE_KEY="measure-supabase-marker-$(openssl rand -hex 12)")
  # The token goes through a 0600 file (printf is a builtin: no argv carries it), never through env -i's argv.
  if [[ -n "${EGRESS_MEASURE_GITHUB_TOKEN:-}" ]]; then
    (umask 077 && printf '%s' "$EGRESS_MEASURE_GITHUB_TOKEN" > "$WORK/github-token")
    senv+=(EGRESS_MEASURE_GITHUB_TOKEN_FILE="$WORK/github-token")
  fi
  [[ -n "${EGRESS_MEASURE_REQUIRE_REAL:-}" ]] && senv+=(EGRESS_MEASURE_REQUIRE_REAL="$EGRESS_MEASURE_REQUIRE_REAL")
  # Each `timeout` makes its own process group (--foreground would not; do not add it), so a signal the harness
  # sends to its own group cannot reach this shell or the CI runner (#14571). A SIGSTOP there also stops the
  # inner one; the outer one then ends both. The outer kill delay is the longer one, so on a TERM the inner
  # `timeout` can still kill a harness that ignores it. Both fire before the workflow step's limit.
  rc=0
  SECONDS=0
  (cd "$WP" && timeout -k 20 500 timeout -k 10 480 env -i "${senv[@]}" "$WP/node_modules/.bin/tsx" "$HERE/session-rows.ts" "${sargs[@]}") || rc=$?
  seconds=$SECONDS
  if [[ -n "$SUMMARY_OUT" && -f "$SUMMARY_OUT" && -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    cat "$SUMMARY_OUT" >> "$GITHUB_STEP_SUMMARY"
  fi
  echo "EGRESS_CHAIN_MEASURE row=session-rows rc=$rc seconds=$seconds"
  exit "$rc"
fi

mkdir -m 0700 "$WORK/probe"
args=(--binary "$BINARY" --work "$WORK/probe")
[[ -n "$ROWS" ]] && args+=(--rows "$ROWS")
[[ -n "$OUT" ]] && args+=(--out "$OUT")
# A clean environment: no inherited proxy, git-location or credential variable reaches the probe or its children.
rc=0
SECONDS=0
timeout -k 10 480 env -i PATH="$PATH" HOME="$WORK/probe-home" TMPDIR="${TMPDIR:-/tmp}" EGRESS_MEASURE_REQUIRE_REAL="${EGRESS_MEASURE_REQUIRE_REAL:-}" node "$HERE/premise-probe.mjs" "${args[@]}" || rc=$?
echo "EGRESS_CHAIN_MEASURE row=premise-probe rc=$rc seconds=$SECONDS"
exit "$rc"
