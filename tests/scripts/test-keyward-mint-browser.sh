#!/usr/bin/env bash
# test-keyward-mint-browser.sh — #13799 Phase 3 (Guard 5 of
# knowledge-base/project/plans/archive/20261209-133220-2026-12-09-feat-keyward-dedicated-cloudflare-account-plan.md): the committed
# dashboard browser bodies apps/keyward/bin/keyward-mint.js and keyward-revoke.js, pinned by
# apps/keyward/bin/keyward-browser.sha256, and their hand-off to the archived one-shot sink p5-sink.py (run in place,
# pinned by the p5-sink.py line of the archived p5-browser.sha256 beside it). Modeled on
# the #12931 old-login token remint browser suite under tests/scripts/.
#
#   bash tests/scripts/test-keyward-mint-browser.sh            every row, then every mutant
#   bash tests/scripts/test-keyward-mint-browser.sh --mutants  the mutation section only
#
# PROPERTIES
#   P-pin     keyward-browser.sha256 lists exactly keyward-mint.js and keyward-revoke.js and `sha256sum -c` passes;
#             the archived p5-sink.py hashes to its pin (read from the archived p5-browser.sha256), and
#             keyward-mint.js and apps/keyward/README.md both cite that pin; keyward-revoke.js's LEGACY id8s are the
#             prefixes of the two full ids measured in phase0-measurements.md section 0.2.
#   P-shape   every return carries only allowlisted keys with allowlisted value types (an independent allowlist
#             here, not the body's own guard).
#   P-leak    no return, page console line, page.evaluate argument, harness line or sink line carries the stub's
#             synthesized token value, atok, any 12-character window of either, any full token id, or a hex run
#             over 8; the value never enters the page.
#   P-mint    refusals before any request: owner not account; account_id not the committed constant; a name
#             outside ^keyward-(rehearsal|deploy|minter)-\d{8}$; a group set that is not EXACTLY the role's
#             account set; a zone argument; expires_on outside [now+1h, now+1d]; a bad sink_url. Groups
#             resolve by name AND account scope (a user-scope decoy listed first); a same-name token refuses.
#             The POST is ONE Node-side page.request.post (JSON, maxRedirects 0, failOnStatusCode false, never
#             read as text, disposed) on the constant account; the stub answers an in-page write with the edge's
#             HTML 403. Read-back failures (a zone key, another account's key, an extra group, deny, expiry,
#             name or status drift) and sink failures (down, refused, wrong answer, redirected) run the cleanup
#             (re-list, DELETE, re-list) and never reach the sink; the happy path hands the value off once
#             (text/plain, no Origin, maxRedirects 0) and returns only {status, contentType, success, id8}.
#   P-revoke  delete by the one token with the id8 prefix and the exact name, on the constant account,
#             Node-side, no redirect followed; then a re-list returning only keyward-* names and id8s (the
#             watch token's exact name verbatim, any other odd keyward-* name as keyward-?). Without id8 and
#             name: list only, nothing deleted. The main account only with exactly the two pinned legacy
#             {id8, name} pairs (CTO ruling D3); every other account/name/id8 combination refuses.
#   P-sink    integration: keyward-mint.js -> the real archived p5-sink.py over 127.0.0.1 writes the value
#             byte-exact at mode 0600.
#
# ASSEMBLY. A node harness (written to the sandbox) emulates browser_run_code_unsafe as @playwright/mcp 0.0.78
# does: a vm context holding only `page` and `__end__`, `(" + code + ")` evaluated, then called with page. The
# stub page serializes every page.evaluate function by toString() into a separate "page" vm context, so an in-page
# function that closes over a Node-side variable fails here as in the browser. Values are synthesized sentinels
# (cq-test-fixtures-synthesized-only); the account id is the committed public constant. Nothing reaches a network
# beyond 127.0.0.1. The sandbox sits outside every git work tree (the sink refuses an --out inside one).
#
# MUTATIONS (--mutants, and the tail of a full run). Every scored row first runs GREEN on the pristine bodies
# (else exit 2); a mutant must land (cmp differs) and its row's FAIL text must name the expected outcome.
# The mutant expressions are single-quoted on purpose: their $ must not expand in the shell.
# The instrument self-tests (check, relay: an ok, a FAIL and an unexpected line), a behaviour-equivalent control
# mutant (XC1) and a RED-for-another-reason control mutant (XC2) (killed_row must call both NOT killed) run before
# anything is scored.
# RESIDUALS: the stub page emulates dash.cloudflare.com from what Phase 0 measured, not the live API; a response
# shape the stub does not model is unproven. Mutants are a sample of the body's guards, not every branch. The
# LEGACY parity row trusts phase0-measurements.md section 0.2 as the measured source.
# Each P-pin, P-sink and P-leak row passes a [[ ]] test's own status as its verdict, by design (SC2319).
# shellcheck disable=SC2016,SC2319
set -uo pipefail

export LC_ALL=C

MODE=full
case "${1:-}" in
  "") ;;
  --mutants) MODE=mutants ;;
  *) printf 'usage: %s [--mutants]\n' "$0" >&2; exit 2 ;;
esac

SUITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git -C "$SUITE_DIR" rev-parse --show-toplevel 2>/dev/null)" || { printf 'HARNESS: not in a git work tree\n' >&2; exit 2; }
BIN="$REPO_ROOT/apps/keyward/bin"
MINT="$BIN/keyward-mint.js"
REVOKE="$BIN/keyward-revoke.js"
MANIFEST="$BIN/keyward-browser.sha256"
README="$REPO_ROOT/apps/keyward/README.md"
find_sink() { # the archived p5-sink.py, by glob (an archive-kb move of its directory breaks nothing)
  local f n=0 hit=""
  while IFS= read -r f; do n=$((n + 1)); hit="$f"; done < <(git -C "$REPO_ROOT" ls-files --cached --others \
    --exclude-standard --full-name "*feat-one-shot-12931-phase5-token-remint/p5-sink.py")
  [[ "$n" -eq 1 ]] || { printf 'HARNESS: expected exactly one p5-sink.py, found %s\n' "$n" >&2; exit 2; }
  printf '%s/%s\n' "$REPO_ROOT" "$hit"
}
SINK="$(find_sink)" || exit 2
# The sink pin is the archive's own: the p5-sink.py line of p5-browser.sha256 beside it (one source of truth).
SINK_PIN="$(awk '$2 == "p5-sink.py" { print $1 }' "$(dirname "$SINK")/p5-browser.sha256" 2>/dev/null)"
[[ "$SINK_PIN" =~ ^[0-9a-f]{64}$ ]] || { printf 'HARNESS: no p5-sink.py pin in the archived p5-browser.sha256\n' >&2; exit 2; }
for f in "$MINT" "$REVOKE" "$MANIFEST" "$README"; do [[ -r "$f" ]] || { printf 'HARNESS: %s is missing\n' "$f" >&2; exit 2; }; done

for bin in node python3 sha256sum stat cmp perl; do command -v "$bin" >/dev/null 2>&1 || { printf 'HARNESS: %s is required\n' "$bin" >&2; exit 2; }; done

PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }
check() { if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1 (last out: $(printf '%s' "${OUT:-}" | tr '\n' ' ' | cut -c1-400))"; fi; }

# Instrument self-test (ADR-193 shape): both helpers must move their counter, or nothing below means anything.
check "instrument self-test (pass arm)" 0 >/dev/null
check "instrument self-test (fail arm)" 1 >/dev/null 2>&1
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then printf 'INSTRUMENT SELF-TEST FAILED (pass=%s fail=%s)\n' "$PASS" "$FAIL" >&2; exit 2; fi
FAIL=0

outside_git() { # <dir>
  local d
  d="$(cd "$1" 2>/dev/null && pwd -P)" || return 1
  while :; do
    [[ -e "$d/.git" ]] && return 1
    [[ "$d" == / ]] && return 0
    d="$(dirname "$d")"
  done
}
SB_BASE=""
for cand in "${TMPDIR:-}" /var/tmp /tmp; do
  if [[ "$cand" == /?* && -d "$cand" && -w "$cand" ]] && outside_git "$cand"; then SB_BASE="$cand"; break; fi
done
[[ -n "$SB_BASE" ]] || { printf 'HARNESS: no writable temp directory outside a git work tree\n' >&2; exit 2; }
export TMPDIR="$SB_BASE"
SB="$(mktemp -d -t keyward-mint-browser.XXXXXXXX)" || { printf 'HARNESS: mktemp failed\n' >&2; exit 2; }
case "$SB" in /?*) ;; *) printf 'HARNESS: sandbox path %s is not absolute\n' "$SB" >&2; exit 2 ;; esac
PIDS="$SB/sink.pids"; : > "$PIDS"
reap() {
  local p
  while read -r p; do [[ -n "$p" ]] && kill "$p" 2>/dev/null; done < "$PIDS" 2>/dev/null
  chmod -R u+rwx "$SB" 2>/dev/null; rm -rf "$SB"
}
trap reap EXIT
chmod 700 "$SB"
ALL_OUT="$SB/all-output.log"; : > "$ALL_OUT"
SENT="$SB/sentinels"

# --- the node harness --------------------------------------------------------------------------------------
cat > "$SB/harness.mjs" <<'HARNESS'
// Emulates Playwright MCP browser_run_code_unsafe and a dash.cloudflare.com page. Prints only `ok <row>` and
// `FAIL <row>: <why>` lines; never a sentinel.
import vm from 'node:vm';
import fs from 'node:fs';
import http from 'node:http';
import crypto from 'node:crypto';

const [mintPath, revokePath, sentPath] = process.argv.slice(2);
const MODE = process.env.KW_MODE || 'unit';
const ONLY = (process.env.KW_ONLY || '').split(',').filter(Boolean);
const DASH = 'https://dash.cloudflare.com';
const ACCT = 'ef4cdddb9aae42cb52055c99a4e8b912';      // the committed dedicated-account constant (public)
const OTHER_ACCT = '66d4f93f7397f196544e9fe84c3557c2'; // the main Soleur account (revoke's pinned legacy account)
const THIRD_ACCT = '5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a'; // a synthesized third account the stub also serves
const AK = `com.cloudflare.api.account.${ACCT}`;
const hex = (n) => crypto.randomBytes(n).toString('hex');
const ATOK = `SYNTHatok${hex(12)}`;
const VALUE = `SYNTHvalue${crypto.randomBytes(24).toString('base64url')}`;
const NEW_FULL = `c0ffee12${hex(12)}`;
const DEPLOY_FULL = `d0d0d0d0${hex(12)}`;
const OTHER = Array.from({ length: 8 }, () => `aa${hex(15)}`);
// The main account's two pinned legacy tokens, a new-style name and a legacy-name twin under another id there.
const LEG_DEP = `0fe6ae8e${hex(12)}`;
const LEG_MIN = `bfc6ab6d${hex(12)}`;
const LEG_NEWSTYLE = `d1d1d1d1${hex(12)}`;
const LEG_TWIN = `e1e1e1e1${hex(12)}`;
const windows = (s) => Array.from({ length: s.length - 11 }, (_, i) => s.slice(i, i + 12));
const SENTINELS = [ATOK, VALUE, NEW_FULL, DEPLOY_FULL, ...OTHER, LEG_DEP, LEG_MIN, LEG_NEWSTYLE, LEG_TWIN];
const WINDOWS = [...windows(ATOK), ...windows(VALUE)];
fs.appendFileSync(sentPath, [...SENTINELS, ...WINDOWS].join('\n') + '\n', { mode: 0o600 });
const gid = (k) => crypto.createHash('sha256').update(`synth-group-${k}`).digest('hex').slice(0, 32);
const G = Object.fromEntries(['decoy', 'wsr', 'wsw', 'atr', 'atw', 'asr', 'dnsw', 'routes'].map((k) => [k, gid(k)]));
const isoHours = (h) => new Date(Date.now() + h * 3600000).toISOString().replace(/\.\d{3}Z$/, 'Z');
const EXP = isoHours(24);

const SRC = { mint: fs.readFileSync(mintPath, 'utf8'), revoke: fs.readFileSync(revokePath, 'utf8') };
const KEYS = {
  mint: ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error', 'id8', 'del_status', 'del_contentType'],
  revoke: ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error', 'remaining'],
};

let failures = 0;
const ok = (row) => { console.log(`ok ${row}`); };
const bad = (row, why) => { failures += 1; console.log(`FAIL ${row}: ${why}`); };

const json = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { 'content-type': 'application/json; charset=utf-8' } });
const html = (status) => new Response('<html>denied</html>', { status, headers: { 'content-type': 'text/html' } });

// The scope decoy is listed BEFORE the real group: a body that takes the first name match picks the wrong one.
const GROUPS = [
  { id: G.decoy, name: 'Workers Scripts Read', scopes: ['com.cloudflare.api.user'] },
  { id: G.wsr, name: 'Workers Scripts Read', scopes: ['com.cloudflare.api.account'] },
  { id: G.wsw, name: 'Workers Scripts Write', scopes: ['com.cloudflare.api.account'] },
  { id: G.atr, name: 'Account API Tokens Read', scopes: ['com.cloudflare.api.account'] },
  { id: G.atw, name: 'Account API Tokens Write', scopes: ['com.cloudflare.api.account'] },
  { id: G.asr, name: 'Account Settings Read', scopes: ['com.cloudflare.api.account'] },
  { id: G.dnsw, name: 'DNS Write', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.routes, name: 'Workers Routes Write', scopes: ['com.cloudflare.api.account.zone'] },
];

function makeWorld(over = {}) {
  return {
    atok: ATOK, origin: DASH, groups: GROUPS.map((g) => ({ ...g })),
    tokens: {
      [ACCT]: [
        { id: DEPLOY_FULL, name: 'keyward-deploy-20261201', status: 'active' },
        ...OTHER.slice(0, 5).map((id, i) => ({ id, name: `other-${i}`, status: 'active' })),
      ],
      [OTHER_ACCT]: [
        ...OTHER.slice(5).map((id, i) => ({ id, name: `other-acct-${i}`, status: 'active' })),
        { id: LEG_DEP, name: 'keyward-deploy', status: 'active' },
        { id: LEG_MIN, name: 'keyward-minter', status: 'active' },
        { id: LEG_NEWSTYLE, name: 'keyward-deploy-20261209', status: 'active' },
        { id: LEG_TWIN, name: 'keyward-deploy', status: 'active' },
      ],
      [THIRD_ACCT]: [],
    },
    pageCap: 4, noTotal: false, endless: false, log: [], gotos: [], deletes: [], sinkCalls: [], pageConsole: [],
    evalArgs: [], mintResp: null, mutateStored: null, sinkMode: 'ok', deleteResp: null, deleteNoop: false,
    throwOnReadback: false, win: null, postText: 0, postDisposed: 0, sinkDisposed: 0, delDisposed: 0,
    fetchTrap: false, bareFetch: 0, traceStops: [], tracing: false, tamper: null,
    ...over,
  };
}

function page(world) {
  const rec = { log: (...x) => world.pageConsole.push(x.join(' ')) };
  rec.error = rec.log; rec.warn = rec.log; rec.info = rec.log; rec.debug = rec.log;
  const acctOf = (p) => { const m = /^\/api\/v4\/accounts\/([0-9a-f]{32})\/tokens/.exec(p); return m && world.tokens[m[1]] ? m[1] : null; };
  const paged = (arr, u) => {
    const per = Math.min(Number(u.searchParams.get('per_page') || 20), world.pageCap);
    const pg = Number(u.searchParams.get('page') || 1);
    const src = world.endless ? Array.from({ length: per }, (_, i) => ({ id: OTHER[i % OTHER.length], name: `endless-${i}` })) : arr;
    const slice = (world.endless ? src : src.slice((pg - 1) * per, pg * per)).map((t) => { const { value, ...x } = t; return x; });
    const info = { page: pg, per_page: per, count: slice.length };
    if (!world.noTotal && !world.endless) info.total_count = arr.length;
    return json(200, { success: true, result: slice, result_info: info });
  };
  const create = (acct, b) => {
    const byId = Object.fromEntries(world.groups.map((g) => [g.id, g.name]));
    const t = {
      id: NEW_FULL, name: b.name, status: 'active', expires_on: b.expires_on,
      policies: b.policies.map((x, i) => ({ id: `pol${i}`, effect: x.effect, resources: { ...x.resources },
        permission_groups: x.permission_groups.map((g) => ({ id: g.id, name: byId[g.id] })) })),
    };
    const stored = JSON.parse(JSON.stringify(t));
    if (world.mutateStored) world.mutateStored(stored);
    world.tokens[acct].push(stored);
    return json(200, { success: true, result: { ...t, value: VALUE } });
  };
  const dashFetch = async (path, opts = {}) => {
    const u = new URL(path, DASH);
    const method = (opts.method || 'GET').toUpperCase();
    const h = opts.headers || {};
    world.log.push({ method, path: u.pathname, xatok: h['x-atok'] === world.atok, xcss: h['x-cross-site-security'] === 'dash', via: 'page' });
    if (u.origin !== DASH) throw new TypeError('cross-origin');
    if (h['x-atok'] !== world.atok) return json(403, { success: false, errors: [{ code: 10000 }] });
    // The dashboard edge answers an in-page write with an HTML 403 (DELETE measured 2026-11-26, the account
    // token POST 2026-11-28); only the page's request context (page.request) gets through.
    if (method !== 'GET') return html(403);
    const p = u.pathname;
    const acct = acctOf(p);
    if (!acct) return json(404, { success: false });
    if (p === `/api/v4/accounts/${acct}/tokens/permission_groups`) return json(200, { success: true, result: world.groups });
    if (p === `/api/v4/accounts/${acct}/tokens`) return paged(world.tokens[acct], u);
    const m = p.match(/^\/api\/v4\/accounts\/[0-9a-f]{32}\/tokens\/([0-9a-f]{32})$/);
    if (m) {
      if (world.throwOnReadback) throw new TypeError('network');
      const t = world.tokens[acct].find((x) => x.id === m[1]);
      return t ? json(200, { success: true, result: JSON.parse(JSON.stringify(t)) }) : json(404, { success: false });
    }
    return json(404, { success: false });
  };
  const win = { bootstrap: world.atok ? { atok: world.atok } : {} };
  world.win = win;
  const pctx = vm.createContext({ window: win, location: { origin: world.origin }, fetch: dashFetch, console: rec, Headers, URL, JSON, Response });
  const pg = {
    async goto(url) { world.gotos.push(url); },
    async evaluate(fn, arg) {
      if (typeof fn !== 'function') throw new TypeError('evaluate(fn)');
      world.evalArgs.push(`${fn.toString()} ${arg === undefined ? '' : JSON.stringify(arg)}`);
      const f = vm.runInContext(`(${fn.toString()})`, pctx);
      const r = await f(arg === undefined ? undefined : JSON.parse(JSON.stringify(arg)));
      return r === undefined ? undefined : JSON.parse(JSON.stringify(r));
    },
    async waitForFunction(fn, arg, opts) {
      const f = vm.runInContext(`(${fn.toString()})`, pctx);
      world.waits = (world.waits || 0) + 1;
      if (await f(arg)) return true;
      const e = new Error('waitForFunction: timeout'); e.name = 'TimeoutError';
      throw e;
    },
    request: {
      async post(url, opts = {}) {
        const h = (opts && opts.headers) || {};
        const u = new URL(url);
        if (u.origin !== DASH) return sinkPost(world, url, opts);
        const data = opts.data === undefined ? undefined : JSON.parse(JSON.stringify(opts.data));
        world.log.push({ method: 'POST', path: u.pathname, xatok: h['x-atok'] === world.atok,
          xcss: h['x-cross-site-security'] === 'dash', ctJson: h['content-type'] === 'application/json',
          body: JSON.stringify(data), via: 'node', maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode });
        const api = async (resp) => {
          const body = await resp.text();
          let disposed = false;
          const live = () => { if (disposed) throw new Error('Response has been disposed'); };
          return { status: () => resp.status, headers: () => ({ 'content-type': resp.headers.get('content-type') || '' }),
            json: async () => { live(); return JSON.parse(body); }, text: async () => { live(); world.postText += 1; return body; },
            body: async () => { live(); world.postText += 1; return Buffer.from(body); },
            dispose: async () => { world.postDisposed += 1; disposed = true; } };
        };
        if (h['x-atok'] !== world.atok) return api(json(403, { success: false, errors: [{ code: 10000 }] }));
        const acct = acctOf(u.pathname);
        if (!acct || u.pathname !== `/api/v4/accounts/${acct}/tokens`) return api(json(404, { success: false }));
        if (world.mintResp) return api(await world.mintResp(() => create(acct, data)));
        return api(create(acct, data));
      },
      async delete(url, opts = {}) {
        const h = (opts && opts.headers) || {};
        const u = new URL(url);
        const okHdr = u.origin === DASH && h['x-atok'] === world.atok && h['x-cross-site-security'] === 'dash';
        world.deletes.push({ path: u.pathname, okHdr, maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode, timeout: opts.timeout });
        const reply = (status, ct, body) => {
          let disposed = false;
          const live = () => { if (disposed) throw new Error('Response has been disposed'); };
          return { status: () => status, headers: () => ({ 'content-type': ct }),
            json: async () => { live(); return JSON.parse(body); }, text: async () => { live(); return body; },
            dispose: async () => { world.delDisposed += 1; disposed = true; } };
        };
        if (world.deleteResp) return world.deleteResp(reply);
        if (!okHdr) return reply(403, 'application/json', '{"success":false}');
        const m = u.pathname.match(/^\/api\/v4\/accounts\/([0-9a-f]{32})\/tokens\/([0-9a-f]{32})$/);
        const list = m && world.tokens[m[1]];
        const i = list ? list.findIndex((t) => t.id === m[2]) : -1;
        if (i < 0) return reply(404, 'application/json', '{"success":false}');
        // deleteNoop: the API answers success but the token stays listed (the re-list must decide).
        if (!world.deleteNoop) list.splice(i, 1);
        return reply(200, 'application/json', JSON.stringify({ success: true, result: { id: m[2] } }));
      },
    },
  };
  const proto = pg.request;
  pg.request = Object.create(proto);
  const ctxObj = { request: pg.request, tracing: { async stop() {
    world.traceStops.push(world.gotos.length + world.log.length + world.deletes.length + world.sinkCalls.length);
    if (!world.tracing) throw new Error('tracing.stop: Must start tracing before stopping');
    world.tracing = false;
  } } };
  pg.context = () => ctxObj;
  const own = /^own-(post|delete|fetch|_innerFetch)$/.exec(world.tamper || '');
  if (own) pg.request[own[1]] = async () => { const e = new Error('patched'); e.name = 'Patched'; throw e; };
  if (world.tamper === 'swap') pg.request = Object.create(proto);
  return pg;
}

// The sink hand-off, a Node-side page.request.post to a non-dashboard URL. sinkMode 'real' sends it over the
// network as playwright-core 0.0.78 does (body byte-exact, the given headers, no Origin; maxRedirects 0 returns a
// 3xx unfollowed, unset follows a 307/308 re-sending the body).
function rawPost(target, headers, data, timeout) {
  return new Promise((resolve, reject) => {
    const body = Buffer.from(String(data), 'utf8');
    const q = http.request(target, { method: 'POST', headers: { ...headers, 'content-length': body.length }, timeout: timeout || 30000 }, (s) => {
      const chunks = [];
      s.on('data', (c) => chunks.push(c));
      s.on('end', () => resolve({ status: s.statusCode, location: s.headers.location, body: Buffer.concat(chunks).toString('utf8') }));
    });
    q.on('timeout', () => q.destroy(new Error('Timeout exceeded')));
    q.on('error', reject);
    q.end(body);
  });
}
const SINK_ANS = 'AnSwErAnSwErAnSwErAnSwErAnSwEr01';
async function sinkPost(world, url, opts = {}) {
  const h = opts.headers || {};
  const originKey = Object.keys(h).find((k) => k.toLowerCase() === 'origin');
  world.sinkCalls.push({ url, body: opts.data, ct: h['content-type'], origin: originKey && h[originKey],
    maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode, timeout: opts.timeout });
  const api = (status, body) => {
    let disposed = false;
    return { status: () => status, headers: () => ({ 'content-type': 'text/plain' }),
      text: async () => { if (disposed) throw new Error('Response has been disposed'); return body; },
      dispose: async () => { world.sinkDisposed += 1; disposed = true; } };
  };
  if (world.sinkMode === 'down') throw new Error('apiRequestContext.post: connect ECONNREFUSED');
  if (world.sinkMode === 'refuse') return api(403, 'refused');
  if (world.sinkMode === 'wrong') return api(200, 'ok');
  if (world.sinkMode !== 'real') return api(200, SINK_ANS);
  const max = opts.maxRedirects === undefined ? 20 : opts.maxRedirects;
  let target = url;
  for (let hop = 0; ; hop += 1) {
    const r = await rawPost(target, h, opts.data, opts.timeout);
    if ([307, 308].includes(r.status) && r.location) {
      if (max === 0) return api(r.status, r.body);
      if (hop >= max) throw new Error('apiRequestContext.post: Max redirect count exceeded');
      target = new URL(r.location, target).href;
      continue;
    }
    return api(r.status, r.body);
  }
}

async function runCode(code, world) {
  const ctx = { page: page(world), __end__: {} };
  if (world.fetchTrap) ctx.fetch = () => { world.bareFetch += 1; throw new ReferenceError('fetch is not defined'); };
  vm.createContext(ctx);
  const fn = vm.runInContext(`(${code})`, ctx);
  let result;
  try { result = await fn(ctx.page); } catch (e) { throw new Error(`the body threw ${e && e.name}`); }
  return JSON.stringify(result);
}
const compose = (src, args) => `(${src})(JSON.parse(${JSON.stringify(`${JSON.stringify(args)}\n`)}))\n`;

function shapeOk(out, keys) {
  let o;
  try { o = JSON.parse(out); } catch (e) { return 'not JSON'; }
  if (!o || typeof o !== 'object' || Array.isArray(o)) return 'not an object';
  for (const [k, v] of Object.entries(o)) {
    if (!keys.includes(k)) return `key ${k} not allowlisted`;
    const good = { atok: v === false, matches: Number.isInteger(v),
      refused: typeof v === 'string' && /^[a-z0-9:_-]{1,40}$/.test(v),
      status: Number.isInteger(v), del_status: Number.isInteger(v),
      contentType: typeof v === 'string' && v.length <= 64, del_contentType: typeof v === 'string' && v.length <= 64,
      success: typeof v === 'boolean', error: typeof v === 'string' && /^[A-Za-z0-9]{1,40}$/.test(v),
      id8: typeof v === 'string' && /^[0-9a-f]{8}$/.test(v),
      remaining: Array.isArray(v) && v.every((x) => x && Object.keys(x).sort().join() === 'id8,name'
        && (/^keyward-[a-z0-9?-]{1,60}$/.test(x.name) || x.name === 'keyward-deploy-watch (read-only)')
        && /^([0-9a-f]{8}|\?)$/.test(x.id8)) }[k];
    if (!good) return `value of ${k} not allowlisted`;
  }
  return null;
}
function leakOf(out, world) {
  for (const s of SENTINELS) if (out.includes(s)) return 'a synthesized secret or full id';
  for (const s of WINDOWS) if (out.includes(s)) return 'a 12-character window of the value or atok';
  if (/[0-9a-f]{9,}/i.test(out.replace(/"id8":"[0-9a-f]{8}"/g, ''))) return 'a hex run longer than 8';
  if (world.pageConsole.length) return 'page console not empty';
  for (const s of world.evalArgs) for (const v of [VALUE, ...windows(VALUE)]) if (s.includes(v)) return 'the value entered the page';
  return null;
}

const rows = [];
const row = (name, fn) => rows.push({ name, fn });

async function exec(body, args, world, { code } = {}) {
  const out = await runCode(code || compose(SRC[body], args), world);
  const shape = shapeOk(out, KEYS[body]);
  if (shape) throw new Error(`P-shape: ${shape}`);
  const leak = leakOf(out, world);
  if (leak) throw new Error(`P-leak: ${leak}`);
  return JSON.parse(out);
}
const canon = (v) => JSON.stringify(v, (k, x) => (x && typeof x === 'object' && !Array.isArray(x)
  ? Object.fromEntries(Object.keys(x).sort().map((q) => [q, x[q]])) : x));
const eq = (a, b) => canon(a) === canon(b);
const must = (cond, why) => { if (!cond) throw new Error(why); };
const want = (r, w) => must(eq(r, w), `want ${canon(w)} got ${canon(r)}`);
const nothingSent = (w) => must(w.gotos.length === 0 && w.log.length === 0 && w.deletes.length === 0 && w.sinkCalls.length === 0, 'a request was made before the refusal');
const label = (over) => JSON.stringify(over).replace(/[0-9a-f]{9,}/gi, '<hex>').slice(0, 60);
const listed = (w, name, acct = ACCT) => w.tokens[acct].filter((t) => t.name === name).length;

// ---- keyward-mint.js ---------------------------------------------------------------------------------------
const SINK_URL = `http://127.0.0.1:41234/AbCdEfGhIjKlMnOpQrStUv#${SINK_ANS}`;
const REH = { owner: 'account', account_id: ACCT, name: 'keyward-rehearsal-20261209', account_groups: ['Workers Scripts Read'],
  expires_on: EXP, sink_url: SINK_URL };
const DEP = { ...REH, name: 'keyward-deploy-20261209', account_groups: ['Workers Scripts Write', 'Account API Tokens Read', 'Account Settings Read'] };
const MIN = { ...REH, name: 'keyward-minter-20261209', account_groups: ['Account API Tokens Write'] };
const ID8 = NEW_FULL.slice(0, 8);
const JS = 'application/json';
const MINTED = { status: 200, contentType: JS, success: true, id8: ID8 };
const posts = (w) => w.log.filter((l) => l.method === 'POST');
const nodeSidePost = (w) => {
  must(!w.log.some((l) => l.method === 'POST' && l.via === 'page'), 'an in-page POST');
  const p = posts(w);
  must(p.length === 1 && p[0].via === 'node' && p[0].ctJson && p[0].xatok && p[0].xcss, 'the token POST is not one Node-side JSON POST with both headers');
  must(p[0].path === `/api/v4/accounts/${ACCT}/tokens`, 'the token POST is not on the constant account');
  must(p[0].maxRedirects === 0, `the token POST maxRedirects is ${p[0].maxRedirects}, not 0`);
  must(p[0].failOnStatusCode === false, 'the token POST does not set failOnStatusCode:false');
  must(w.postText === 0, 'the token POST answer was read as text');
  must(w.postDisposed === 1, 'the token POST answer was not disposed');
};
const handedOnce = (w) => {
  must(w.sinkCalls.length === 1 && w.sinkCalls[0].body === VALUE && w.sinkCalls[0].url === 'http://127.0.0.1:41234/AbCdEfGhIjKlMnOpQrStUv', 'sink hand-off');
  must(w.sinkCalls[0].maxRedirects === 0, `the sink hand-off maxRedirects is ${w.sinkCalls[0].maxRedirects}, not 0`);
  must(w.sinkCalls[0].ct === 'text/plain' && w.sinkCalls[0].origin === undefined && w.sinkCalls[0].failOnStatusCode === false,
    'the sink hand-off content-type, Origin or failOnStatusCode');
  must(w.sinkDisposed === 1, 'the sink answer was not disposed');
};
const policyIs = (w, ids) => {
  const b = JSON.parse(posts(w)[0].body);
  must(eq(b.policies, [{ effect: 'allow', permission_groups: ids.map((id) => ({ id })), resources: { [AK]: '*' } }]),
    `policies ${canon(b.policies)}`);
  return b;
};

row('H2 instrument: the stub page refuses an in-page write (HTML 403) and stores nothing', async () => {
  const w = makeWorld(); const pg = page(w); const n = w.tokens[ACCT].length;
  const r = await pg.evaluate(async ({ p }) => { const x = await fetch(p, { method: 'POST', headers: { 'x-atok': window.bootstrap.atok, 'x-cross-site-security': 'dash' }, body: '{}' }); return { s: x.status, ct: x.headers.get('content-type') }; }, { p: `/api/v4/accounts/${ACCT}/tokens` });
  must(r.s === 403 && r.ct === 'text/html' && w.tokens[ACCT].length === n, `in-page POST answered ${JSON.stringify(r)}`);
});
row('K1 rehearsal mint: one account policy on the constant account, scope-resolved group (decoy first), value to the sink once', async () => {
  const w = makeWorld();
  must(w.groups[0].name === 'Workers Scripts Read' && w.groups[0].scopes[0] === 'com.cloudflare.api.user', 'instrument: the decoy is not listed first');
  const r = await exec('mint', REH, w);
  want(r, MINTED);
  must(w.gotos[0] === `${DASH}/profile/api-tokens`, 'no goto to /profile/api-tokens first');
  nodeSidePost(w);
  const b = policyIs(w, [G.wsr]);
  must(b.name === REH.name && b.expires_on === REH.expires_on && Object.keys(b).sort().join() === 'expires_on,name,policies', 'name/expiry/body keys');
  handedOnce(w);
  must(w.deletes.length === 0, 'a delete on the happy path');
  must(!w.log.some((l) => l.path.includes(OTHER_ACCT)), 'touched another account');
});
row('K2 deploy mint: exactly Workers Scripts Write, Account API Tokens Read, Account Settings Read on the account key', async () => {
  const w = makeWorld(); const r = await exec('mint', { ...DEP, account_groups: [...DEP.account_groups].reverse() }, w);
  want(r, MINTED); nodeSidePost(w); policyIs(w, [G.wsw, G.atr, G.asr]); handedOnce(w);
});
row('K3 minter mint: exactly Account API Tokens Write on the account key', async () => {
  const w = makeWorld(); const r = await exec('mint', MIN, w);
  want(r, MINTED); nodeSidePost(w); policyIs(w, [G.atw]); handedOnce(w);
});
row('K4 another account id -> {refused:args:account_id} before any request', async () => {
  const w = makeWorld(); const r = await exec('mint', { ...REH, account_id: OTHER_ACCT }, w);
  want(r, { refused: 'args:account_id' }); nothingSent(w);
});
const badArgs = [
  ['owner', { owner: 'user' }], ['owner', { owner: undefined }], ['account_id', { account_id: undefined }],
  ['account_id', { account_id: ACCT.toUpperCase() }],
  ['name', { name: 'keyward-admin-20261209' }], ['name', { name: 'keyward-rehearsal-2026120' }],
  ['name', { name: 'keyward-rehearsal-20261209x' }], ['name', { name: 'x-keyward-rehearsal-20261209' }],
  ['name', { name: 'cf_api_token_audit-soleur-20261209' }], ['name', { name: 'keyward-rehearsal-20261209\n' }],
  ['account_groups', { account_groups: ['Workers Scripts Write'] }],
  ['account_groups', { account_groups: ['Workers Scripts Read', 'Account Settings Read'] }],
  ['account_groups', { account_groups: [] }], ['account_groups', { account_groups: undefined }],
  ['account_groups', { account_groups: ['Workers Scripts Read', 'Workers Scripts Read'] }],
  ['account_groups', { name: DEP.name, account_groups: [...DEP.account_groups, 'Workers Scripts Read'] }],
  ['account_groups', { name: DEP.name, account_groups: DEP.account_groups.slice(1) }],
  ['account_groups', { name: DEP.name, account_groups: [...DEP.account_groups, 'Account Settings Read'] }],
  ['account_groups', { name: MIN.name, account_groups: DEP.account_groups }],
  ['account_groups', { name: MIN.name, account_groups: ['Account API Tokens Edit'] }],
  ['zone', { zone_id: '951ce525552201ec6c696b24251abed7' }], ['zone', { zone_groups: ['DNS Write'] }],
  ['expires_on', { expires_on: isoHours(0.5) }], ['expires_on', { expires_on: isoHours(72) }],
  ['expires_on', { expires_on: isoHours(25) }], ['expires_on', { expires_on: isoHours(24 * 30) }],
  ['expires_on', { expires_on: isoHours(-1) }], ['expires_on', { expires_on: '2026-12-10' }],
  ['sink_url', { sink_url: `http://10.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv#${SINK_ANS}` }],
  ['sink_url', { sink_url: 'http://127.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv' }],
  ['unknown', { refuse_ids: ['86aa993e'] }]];
badArgs.forEach(([field, over], i) => {
  row(`K5-${String(i + 1).padStart(2, '0')} bad ${field} ${label(over)} -> {refused:args:${field}} before any request`, async () => {
    const w = makeWorld();
    const r = await exec('mint', JSON.parse(JSON.stringify({ ...REH, ...over })), w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});
row('K6 args not an object -> {refused:args:object}', async () => {
  const w = makeWorld(); const r = await exec('mint', null, w);
  want(r, { refused: 'args:object' }); nothingSent(w);
});
[['a', 2], ['b', 23]].forEach(([tag, h]) => row(`K7${tag} expires_on ${h} hours out is accepted`, async () => {
  const w = makeWorld(); const r = await exec('mint', { ...REH, expires_on: isoHours(h) }, w); want(r, MINTED);
}));
row('K8a a group name missing from the account list -> {refused:groups, matches:2}, nothing minted', async () => {
  const w = makeWorld(); w.groups = w.groups.filter((g) => g.name !== 'Account Settings Read');
  const r = await exec('mint', DEP, w); want(r, { refused: 'groups', matches: 2 }); must(posts(w).length === 0, 'minted');
});
row('K8b an ambiguous account-scoped name -> {refused:groups, matches:0}', async () => {
  const w = makeWorld(); w.groups.push({ id: gid('wsr-2'), name: 'Workers Scripts Read', scopes: ['com.cloudflare.api.account'] });
  const r = await exec('mint', REH, w); want(r, { refused: 'groups', matches: 0 }); must(posts(w).length === 0, 'minted');
});
row('K8c the group listed only with a zone scope -> {refused:groups}', async () => {
  const w = makeWorld(); w.groups = w.groups.filter((g) => g.id !== G.atw); w.groups.push({ id: G.atw, name: 'Account API Tokens Write', scopes: ['com.cloudflare.api.account.zone'] });
  const r = await exec('mint', MIN, w); want(r, { refused: 'groups', matches: 0 }); must(posts(w).length === 0, 'minted');
});
row('K9a a token already carrying the exact name -> {refused:name-exists}, nothing minted', async () => {
  const w = makeWorld(); const twin = `bb${hex(15)}`; SENTINELS.push(twin);
  w.tokens[ACCT].push({ id: twin, name: REH.name, status: 'active' });
  const r = await exec('mint', REH, w); want(r, { refused: 'name-exists', matches: 1 }); must(posts(w).length === 0, 'minted');
});
row('K9b no total_count, the same-name token on page 2 -> {refused:name-exists}', async () => {
  const w = makeWorld({ noTotal: true }); const twin = `bd${hex(15)}`; SENTINELS.push(twin);
  w.tokens[ACCT].push({ id: twin, name: REH.name, status: 'active' });
  must(w.tokens[ACCT].findIndex((t) => t.id === twin) >= w.pageCap, 'instrument: the twin is not on page 2');
  const r = await exec('mint', REH, w); want(r, { refused: 'name-exists', matches: 1 }); must(posts(w).length === 0, 'minted');
});
row('K9c another date of the same role does not block the mint', async () => {
  const w = makeWorld(); const r = await exec('mint', { ...DEP, name: 'keyward-deploy-20261210' }, w); want(r, MINTED);
});
row('K9d a list that never ends within 20 pages -> {refused:listing}', async () => {
  const w = makeWorld({ endless: true }); const r = await exec('mint', REH, w);
  want(r, { refused: 'listing' }); must(posts(w).length === 0, 'minted');
});
const CLEAN = { id8: ID8, status: 200, contentType: JS, matches: 0, success: true };
const cleaned = (w) => {
  must(w.sinkCalls.length === 0 || w.sinkMode !== 'ok', 'the value reached the sink');
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/accounts/${ACCT}/tokens/${NEW_FULL}`, 'cleanup DELETE');
  must(w.deletes[0].maxRedirects === 0 && w.deletes[0].failOnStatusCode === false, 'cleanup DELETE options');
  must(listed(w, REH.name) === 0 && !w.tokens[ACCT].some((t) => t.id === NEW_FULL), 'token still listed');
  must(w.delDisposed === w.deletes.length, 'cleanup DELETE answers not disposed');
};
const readbackRow = (tag, why, mutate) => row(`K10${tag} read-back fails (${why}) -> re-list, DELETE, re-list; sink never called`, async () => {
  const w = makeWorld({ mutateStored: mutate });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'readback', ...CLEAN }); must(w.sinkCalls.length === 0, 'the value reached the sink'); cleaned(w);
});
readbackRow('a', 'a zone resource key', (t) => { t.policies[0].resources = { 'com.cloudflare.api.account.zone.951ce525552201ec6c696b24251abed7': '*' }; });
readbackRow('b', 'another account key', (t) => { t.policies[0].resources = { [`com.cloudflare.api.account.${OTHER_ACCT}`]: '*' }; });
readbackRow('c', 'an extra group', (t) => { t.policies[0].permission_groups.push({ id: G.wsw }); });
readbackRow('d', 'effect deny', (t) => { t.policies[0].effect = 'deny'; });
readbackRow('e', 'expiry drift', (t) => { t.expires_on = isoHours(25); });
readbackRow('f', 'name drift', (t) => { t.name = 'keyward-rehearsal-20991231'; });
readbackRow('g', 'status not active', (t) => { t.status = 'disabled'; });
readbackRow('h', 'a second policy with a zone key', (t) => { t.policies.push({ effect: 'allow', resources: { 'com.cloudflare.api.account.zone.951ce525552201ec6c696b24251abed7': '*' }, permission_groups: [{ id: G.wsr }] }); });
readbackRow('i', 'a wildcard account key', (t) => { t.policies[0].resources = { 'com.cloudflare.api.account.*': '*' }; });
const sinkRow = (tag, why, mode) => row(`K11${tag} sink ${why} -> {refused:sink}, re-list, DELETE, re-list`, async () => {
  const w = makeWorld({ sinkMode: mode });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'sink', ...CLEAN }); cleaned(w);
});
sinkRow('a', 'down', 'down');
sinkRow('b', 'refuses (403)', 'refuse');
sinkRow('c', 'answers "ok", not the printed answer', 'wrong');
row('K11d the sink answers 307 to another 127.0.0.1 listener -> {refused:sink}, no second request, token deleted', async () => {
  const hitsB = [];
  const B = http.createServer((q, s) => { hitsB.push(q.method); q.resume(); s.writeHead(200, { 'content-type': 'text/plain' }); s.end(SINK_ANS); });
  await new Promise((res) => B.listen(0, '127.0.0.1', res));
  const hitsA = [];
  const A = http.createServer((q, s) => { hitsA.push(q.method); q.resume(); s.writeHead(307, { location: `http://127.0.0.1:${B.address().port}/BbBbBbBbBbBbBbBbBbBbBb` }); s.end(SINK_ANS); });
  await new Promise((res) => A.listen(0, '127.0.0.1', res));
  try {
    const w = makeWorld({ sinkMode: 'real' });
    const r = await exec('mint', { ...REH, sink_url: `http://127.0.0.1:${A.address().port}/AaAaAaAaAaAaAaAaAaAaAa#${SINK_ANS}` }, w);
    want(r, { refused: 'sink', ...CLEAN });
    must(hitsA.length === 1, `first listener hits ${hitsA.length}`);
    must(hitsB.length === 0, 'the redirect carried the value to a second listener');
    cleaned(w);
  } finally { A.close(); B.close(); }
});
row('K12a the POST answers a JSON 403 and stores nothing -> {refused:mint}, re-list clean, no DELETE', async () => {
  const w = makeWorld({ mintResp: () => json(403, { success: false, errors: [{ code: 9109 }] }) });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'mint', status: 403, contentType: JS, matches: 0, success: true });
  const i = w.log.findIndex((l) => l.method === 'POST');
  must(w.log.slice(i + 1).some((l) => l.method === 'GET' && l.path === `/api/v4/accounts/${ACCT}/tokens`), 'no re-list after the POST');
  must(w.deletes.length === 0 && w.sinkCalls.length === 0, 'cleanup DELETE or sink');
  nodeSidePost(w);
});
row('K12b the POST stores the token and answers 200 non-JSON -> {refused:mint}, deleted by name', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); return new Response('<html>ok</html>', { status: 200, headers: { 'content-type': 'text/html' } }); } });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'mint', status: 200, contentType: 'text/html', matches: 0, success: true }); cleaned(w);
});
row('K12c the POST stores the token and answers no value -> {refused:mint-shape}, deleted', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); return json(200, { success: true, result: { id: NEW_FULL, name: REH.name } }); } });
  const r = await exec('mint', REH, w); want(r, { refused: 'mint-shape', ...CLEAN }); cleaned(w);
});
row('K12d the POST stores the token and then throws -> {error:TypeError}, deleted by name', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); throw new TypeError('network'); } });
  const r = await exec('mint', REH, w); want(r, { error: 'TypeError', matches: 0, success: true }); cleaned(w);
});
row('K12e a throw at the read-back -> {error:TypeError, id8}, deleted', async () => {
  const w = makeWorld({ throwOnReadback: true });
  const r = await exec('mint', REH, w); want(r, { error: 'TypeError', ...CLEAN }); cleaned(w);
});
row('K13a the cleanup DELETE answers HTML 403 -> success:false, matches:1, sink never called', async () => {
  const w = makeWorld({ mutateStored: (t) => { t.policies[0].effect = 'deny'; }, deleteResp: (reply) => reply(403, 'text/html', '<html>no</html>') });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'readback', id8: ID8, status: 200, contentType: JS, del_status: 403, del_contentType: 'text/html', matches: 1, success: false });
  must(listed(w, REH.name) === 1 && w.sinkCalls.length === 0, 'token gone or sink called');
});
row('K13b the cleanup DELETE answers success but the re-list still shows the token -> success:false, matches:1', async () => {
  const w = makeWorld({ sinkMode: 'down', deleteNoop: true });
  const r = await exec('mint', REH, w);
  want(r, { refused: 'sink', id8: ID8, status: 200, contentType: JS, matches: 1, success: false });
});
row('K14 signed out -> {atok:false}, nothing minted', async () => {
  const w = makeWorld({ atok: null }); const r = await exec('mint', REH, w);
  want(r, { atok: false }); must(posts(w).length === 0 && w.sinkCalls.length === 0, 'minted');
});
row('K15 a page off dash.cloudflare.com -> {refused:origin}', async () => {
  const w = makeWorld({ origin: 'https://evil.example' }); const r = await exec('mint', REH, w);
  want(r, { refused: 'origin' }); must(posts(w).length === 0, 'minted');
});
[['a', 'post'], ['b', 'delete'], ['c', 'fetch'], ['d', '_innerFetch']].forEach(([tag, k]) => {
  row(`K16${tag} an own page.request.${k} -> {refused:tampered} before any request`, async () => {
    const w = makeWorld({ tamper: `own-${k}` }); const r = await exec('mint', REH, w);
    want(r, { refused: 'tampered' }); nothingSent(w);
  });
});
row('K16e page.request is not the context request -> {refused:tampered}', async () => {
  const w = makeWorld({ tamper: 'swap' }); const r = await exec('mint', REH, w);
  want(r, { refused: 'tampered' }); nothingSent(w);
});
row('K16f a running trace is stopped before the first request, and the mint still runs', async () => {
  const w = makeWorld({ tracing: true }); const r = await exec('mint', REH, w);
  want(r, MINTED); must(w.traceStops.length === 1 && w.traceStops[0] === 0 && w.tracing === false, `trace stops ${JSON.stringify(w.traceStops)}`);
});
row('K17 no body calls a bare global fetch Node-side: a trap fetch on the run context is never called (mint and revoke)', async () => {
  const wm = makeWorld({ fetchTrap: true }); const rm = await exec('mint', REH, wm);
  must(wm.bareFetch === 0, `mint called a bare global fetch ${wm.bareFetch} time(s)`); want(rm, MINTED);
  const wr = withTarget(makeWorld({ fetchTrap: true })); const rr = await exec('revoke', REV, wr);
  must(wr.bareFetch === 0, `revoke called a bare global fetch ${wr.bareFetch} time(s)`); must(rr.success === true, canon(rr));
});

// ---- keyward-revoke.js -------------------------------------------------------------------------------------
const REV = { account_id: ACCT, id8: ID8, name: 'keyward-rehearsal-20261209' };
const withTarget = (w, name = REV.name, acct = ACCT) => { w.tokens[acct].push({ id: NEW_FULL, name, status: 'active' }); return w; };
const REMAINING = [{ name: 'keyward-deploy-20261201', id8: DEPLOY_FULL.slice(0, 8) }];
row('V1 revoke: the one id8 + exact-name token deleted Node-side on the constant account; re-list shows only the other keyward-* tokens', async () => {
  const w = withTarget(makeWorld());
  const r = await exec('revoke', REV, w);
  want(r, { status: 200, contentType: JS, success: true, remaining: REMAINING });
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/accounts/${ACCT}/tokens/${NEW_FULL}`, 'DELETE path or headers');
  must(w.deletes[0].maxRedirects === 0 && w.deletes[0].failOnStatusCode === false && w.deletes[0].timeout === 30000, 'DELETE options');
  must(w.delDisposed === 1, 'DELETE answer not disposed');
  must(!w.log.some((l) => l.method !== 'GET'), 'an in-page write');
  must(w.log.filter((l) => l.method === 'GET' && l.path === `/api/v4/accounts/${ACCT}/tokens`).length >= 4, 'no paged list and re-list');
  must(!w.log.some((l) => l.path.includes(OTHER_ACCT)), 'touched another account');
});
row('V2a a third account id -> {refused:args:account_id} before any request', async () => {
  const w = withTarget(makeWorld()); const r = await exec('revoke', { ...REV, account_id: THIRD_ACCT }, w);
  want(r, { refused: 'args:account_id' }); nothingSent(w);
});
[['id8', { id8: 'C0FFEE12' }], ['id8', { id8: NEW_FULL.slice(0, 9) }], ['name', { name: 'keyward-admin-20261209' }],
  ['name', { name: 'other-0' }], ['unknown', { scope: 'user' }]].forEach(([field, over], i) => {
  row(`V2${String.fromCharCode(98 + i)} bad ${field} ${label(over)} -> {refused:args:${field}}`, async () => {
    const w = withTarget(makeWorld()); const r = await exec('revoke', { ...REV, ...over }, w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});
row('V3a no token with the id8 prefix -> {matches:0}, nothing deleted', async () => {
  const w = makeWorld(); const r = await exec('revoke', REV, w);
  want(r, { matches: 0 }); must(w.deletes.length === 0, 'deleted');
});
row('V3b two tokens with the id8 prefix -> {matches:2}, nothing deleted', async () => {
  const w = withTarget(makeWorld()); const twin = `${ID8}${hex(12)}`; SENTINELS.push(twin);
  w.tokens[ACCT].push({ id: twin, name: REV.name, status: 'active' });
  const r = await exec('revoke', REV, w); want(r, { matches: 2 }); must(w.deletes.length === 0, 'deleted');
});
row('V4 the id8 token carries another name -> {refused:name}, nothing deleted', async () => {
  const w = withTarget(makeWorld(), 'keyward-deploy-20261209'); const r = await exec('revoke', REV, w);
  want(r, { refused: 'name' }); must(w.deletes.length === 0, 'deleted');
});
row('V5 the DELETE answers HTML 403 -> success:false and the token still in remaining', async () => {
  const w = withTarget(makeWorld({ deleteResp: (reply) => reply(403, 'text/html', '<html>no</html>') }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 403, contentType: 'text/html', success: false, remaining: [...REMAINING, { name: REV.name, id8: ID8 }] });
});
row('V6 the DELETE answers success but the re-list still shows the token -> success:false', async () => {
  const w = withTarget(makeWorld({ deleteNoop: true })); const r = await exec('revoke', REV, w);
  want(r, { status: 200, contentType: JS, success: false, remaining: [...REMAINING, { name: REV.name, id8: ID8 }] });
});
row('V7a signed out -> {atok:false}', async () => {
  const w = withTarget(makeWorld({ atok: null })); const r = await exec('revoke', REV, w);
  want(r, { atok: false }); must(w.deletes.length === 0, 'deleted');
});
row('V7b an own page.request.delete -> {refused:tampered} before any request', async () => {
  const w = withTarget(makeWorld({ tamper: 'own-delete' })); const r = await exec('revoke', REV, w);
  want(r, { refused: 'tampered' }); nothingSent(w);
});
// Pinned legacy mode (CTO ruling D3): the main account, ONLY the two recorded {id8, name} pairs.
const LEGACY_LEFT = (gone) => [{ name: 'keyward-deploy', id8: '0fe6ae8e' }, { name: 'keyward-minter', id8: 'bfc6ab6d' },
  { name: 'keyward-deploy-20261209', id8: 'd1d1d1d1' }, { name: 'keyward-deploy', id8: 'e1e1e1e1' }].filter((t) => t.id8 !== gone);
[['a', 'keyward-deploy', '0fe6ae8e', LEG_DEP], ['b', 'keyward-minter', 'bfc6ab6d', LEG_MIN]].forEach(([tag, name, id8, full]) => {
  row(`V8${tag} legacy pair ${name} ${id8} on the main account -> deleted Node-side on that account, re-list shown`, async () => {
    const w = makeWorld(); const r = await exec('revoke', { account_id: OTHER_ACCT, id8, name }, w);
    want(r, { status: 200, contentType: JS, success: true, remaining: LEGACY_LEFT(id8) });
    must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/accounts/${OTHER_ACCT}/tokens/${full}`, 'DELETE path or headers');
    must(w.deletes[0].maxRedirects === 0 && w.deletes[0].failOnStatusCode === false, 'DELETE options');
    must(!w.log.some((l) => l.path.includes(ACCT)), 'touched the dedicated account');
  });
});
[['c', 'name', 'a new-style name on the main account', { id8: 'd1d1d1d1', name: 'keyward-deploy-20261209' }],
  ['d', 'id8', 'the legacy name with an id8 outside its pair (a same-name twin)', { id8: 'e1e1e1e1', name: 'keyward-deploy' }],
  ['e', 'id8', 'the two legacy pairs crossed', { id8: 'bfc6ab6d', name: 'keyward-deploy' }],
  ['f', 'id8', 'list-only on the main account', {}],
  ['g', 'name', 'a legacy pair id8 with another name', { id8: '0fe6ae8e', name: 'keyward-admin' }]].forEach(([tag, field, why, over]) => {
  row(`V8${tag} legacy account, ${why} -> {refused:args:${field}} before any request`, async () => {
    const w = makeWorld(); const r = await exec('revoke', { account_id: OTHER_ACCT, ...over }, w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});
row('V8h the dedicated account with a legacy name and id8 -> {refused:args:name} before any request', async () => {
  const w = makeWorld(); w.tokens[ACCT].push({ id: `0fe6ae8e${'0'.repeat(24)}`, name: 'keyward-deploy', status: 'active' });
  const r = await exec('revoke', { account_id: ACCT, id8: '0fe6ae8e', name: 'keyward-deploy' }, w);
  want(r, { refused: 'args:name' }); nothingSent(w);
});
// List-only (the recovery read when the mint's id8 is lost).
row('V9a list-only {account_id} -> {remaining} of every keyward-* token, nothing deleted, GETs only', async () => {
  const w = withTarget(makeWorld()); const r = await exec('revoke', { account_id: ACCT }, w);
  want(r, { remaining: [...REMAINING, { name: REV.name, id8: ID8 }] });
  must(w.deletes.length === 0 && !w.log.some((l) => l.method !== 'GET'), 'a write in list-only mode');
  must(!w.log.some((l) => l.path.includes(OTHER_ACCT)), 'touched another account');
});
row('V9b a name without an id8 -> {refused:args:id8} (list-only takes no name)', async () => {
  const w = withTarget(makeWorld()); const r = await exec('revoke', { account_id: ACCT, name: REV.name }, w);
  want(r, { refused: 'args:id8' }); nothingSent(w);
});
row('V10 the watch token\'s exact name is shown verbatim; any other odd keyward-* name collapses to keyward-?', async () => {
  const w = makeWorld();
  w.tokens[ACCT].push({ id: `ab${'1'.repeat(30)}`, name: 'keyward-deploy-watch (read-only)', status: 'active' });
  w.tokens[ACCT].push({ id: `ac${'2'.repeat(30)}`, name: 'keyward-x (y)', status: 'active' });
  const r = await exec('revoke', { account_id: ACCT }, w);
  want(r, { remaining: [...REMAINING, { name: 'keyward-deploy-watch (read-only)', id8: 'ab111111' }, { name: 'keyward-?', id8: 'ac222222' }] });
});

if (MODE === 'integration') {
  rows.length = 0;
  row('I1 mint -> the real archived p5-sink.py over 127.0.0.1: the file holds the value byte-exact', async () => {
    const w = makeWorld({ sinkMode: 'real' });
    const r = await exec('mint', { ...REH, sink_url: process.env.KW_SINK_URL }, w);
    want(r, MINTED);
    must(fs.readFileSync(process.env.KW_OUT, 'utf8') === VALUE, 'file content differs from the minted value');
    must(w.deletes.length === 0, 'cleanup on the happy path');
  });
}

for (const r of rows) {
  if (ONLY.length && !ONLY.some((o) => r.name.startsWith(`${o} `))) continue;
  try { await r.fn(); ok(r.name); } catch (e) { bad(r.name, String(e && e.message).slice(0, 400)); }
}
process.exit(failures ? 1 : 0);
HARNESS

H_OUT="$SB/h.out"
harness() { # <mint> <revoke> [env...] -> harness lines into $H_OUT, appended to ALL_OUT
  local m="$1" r="$2"; shift 2
  env "$@" node "$SB/harness.mjs" "$m" "$r" "$SENT" > "$H_OUT" 2>&1
  local rc=$?
  cat "$H_OUT" >> "$ALL_OUT"
  return "$rc"
}
relay() {
  local line
  while IFS= read -r line; do
    case "$line" in
      "ok "*) pass "${line#ok }" ;;
      "FAIL "*) fail "${line#FAIL }" ;;
      *) fail "harness printed an unexpected line: $(printf '%s' "$line" | cut -c1-200)" ;;
    esac
  done < "$H_OUT"
}
# Instrument self-test of relay(): a synthetic harness output with one ok, one FAIL and one unexpected line must
# move pass by exactly one and fail by exactly two (a relay that routes FAIL to pass, drops a line, or lets an
# unexpected line through as `*) : ;;` or `*) pass` is caught here, in every mode).
printf 'ok synthetic relay row\nFAIL synthetic relay row: instrument\nsynthetic junk line the harness never prints\n' > "$H_OUT"
P0=$PASS; F0=$FAIL
relay >/dev/null 2>&1
if [[ "$PASS" -ne $((P0 + 1)) || "$FAIL" -ne $((F0 + 2)) ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: relay moved pass %s->%s fail %s->%s\n' "$P0" "$PASS" "$F0" "$FAIL" >&2; exit 2
fi
PASS=$P0; FAIL=$F0; : > "$H_OUT"

SINK_PID=""; SINK_FULL=""
sink_start() { # <out>; sets SINK_PID SINK_FULL
  SINK_LOG="$SB/sink.out"
  python3 -I "$SINK" --out "$1" --timeout 30 > "$SINK_LOG" 2>&1 &
  SINK_PID=$!; SINK_FULL=""
  printf '%s\n' "$SINK_PID" >> "$PIDS"
  local i
  for ((i = 0; i < 200; i++)); do
    SINK_FULL="$(sed -n 's/^SOLEUR_P5_SINK url=//p' "$SINK_LOG")"
    [[ -n "$SINK_FULL" ]] && return 0
    kill -0 "$SINK_PID" 2>/dev/null || break
    sleep 0.05
  done
  return 1
}

# --- P-pin ---------------------------------------------------------------------------------------------------
legacy_pairs() { # <revoke.js>: "id8 name ..." from the LEGACY array literal only: // comments are stripped and
  # the whole literal is anchored, so a pair inside any comment is never read as code.
  local line
  line="$(grep -E '^[[:space:]]*const LEGACY = \[' "$1" | sed -E 's://.*$::')"
  [[ "$(printf '%s\n' "$line" | grep -c .)" -eq 1 ]] || return 0
  printf '%s\n' "$line" \
    | grep -E "^[[:space:]]*const LEGACY = \[(\{ id8: '[0-9a-f]{8}', name: '[a-z-]+' \}(, )?)+\];[[:space:]]*$" \
    | grep -oE "id8: '[0-9a-f]{8}', name: '[a-z-]+'" \
    | sed -E "s/id8: '([0-9a-f]{8})', name: '([a-z-]+)'/\1 \2/" | sort | tr '\n' ' '
}

pin_rows() {
  echo "== P-pin: keyward-browser.sha256 and the sink pin =="
  OUT="$(cd "$BIN" && sha256sum -c keyward-browser.sha256 2>&1)"; check "keyward-browser.sha256 verifies (sha256sum -c)" $?
  OUT="$(awk '{print $2}' "$MANIFEST" | sort | tr '\n' ' ')"
  [[ "$OUT" == "keyward-mint.js keyward-revoke.js " ]]; check "the manifest lists exactly keyward-mint.js and keyward-revoke.js" $?
  OUT="$(awk 'NF!=2 || $1 !~ /^[0-9a-f]{64}$/' "$MANIFEST")"
  [[ -z "$OUT" ]]; check "every manifest line is <sha256>  <file>" $?
  OUT="$(sha256sum "$SINK" | cut -d' ' -f1)"
  [[ "$OUT" == "$SINK_PIN" ]]; check "the archived p5-sink.py hashes to its pin (the p5-browser.sha256 line)" $?
  grep -qF "$SINK_PIN" "$MINT"; OUT="the sink pin is not cited in keyward-mint.js"; check "keyward-mint.js cites the sink pin" $?
  grep -qF "$SINK_PIN" "$README"; OUT="the sink pin is not cited in apps/keyward/README.md"; check "apps/keyward/README.md cites the sink pin" $?
  # keyward-revoke.js's LEGACY {id8, name} pairs are the 8-char prefixes of the full ids MEASURED in phase0-measurements.md
  # section 0.2 (read-only; only id8s are compared or printed, never a full id). A typo copied into both the body and
  # this harness's own literals is RED here.
  local meas legacy_body legacy_meas
  meas="$(git -C "$REPO_ROOT" ls-files --cached --others --exclude-standard --full-name \
    "*feat-one-shot-13799-keyward-dedicated-cf-account/phase0-measurements.md")"
  legacy_body="$(legacy_pairs "$REVOKE")"
  legacy_meas=""
  if [[ "$(printf '%s\n' "$meas" | grep -c .)" -eq 1 ]]; then
    legacy_meas="$(awk '/^## /{ on = ($2 == "0.2") } on' "$REPO_ROOT/$meas" \
      | sed -nE 's/^\| `([0-9a-f]{8})[0-9a-f]{24}` \| (keyward-[a-z]+) \|.*/\1 \2/p' | sort | tr '\n' ' ')"
  fi
  OUT="revoke LEGACY: [${legacy_body}] measured: [${legacy_meas}] (measurement files found: $(printf '%s\n' "$meas" | grep -c .))"
  [[ -n "$legacy_meas" && "$(wc -w <<<"$legacy_meas")" -eq 4 && "$legacy_body" == "$legacy_meas" ]]
  check "keyward-revoke.js LEGACY id8s equal the prefixes of the two ids measured in phase0-measurements.md section 0.2" $?
  # The extraction reads code, not comments: an emptied LEGACY with the pairs in a trailing // comment (or a
  # /* */ comment inside the brackets) extracts no pair, so the parity row above would be RED.
  local m="$SB/legacy-mutant.js" lit
  for lit in "const LEGACY = []; // { id8: '0fe6ae8e', name: 'keyward-deploy' }, { id8: 'bfc6ab6d', name: 'keyward-minter' }" \
    "const LEGACY = [/* { id8: '0fe6ae8e', name: 'keyward-deploy' }, { id8: 'bfc6ab6d', name: 'keyward-minter' } */];"; do
    LIT="$lit" perl -pe 's/^(\s*)const LEGACY = \[.*$/$1$ENV{LIT}/' "$REVOKE" > "$m"
    OUT="lands: $(cmp -s "$REVOKE" "$m" && echo no || echo yes); extracted: [$(legacy_pairs "$m")]"
    [[ "$OUT" == "lands: yes; extracted: []" ]]
    check "a LEGACY whose pairs sit only in a $([[ "$lit" == *"/*"* ]] && echo "/* */" || echo "trailing //") comment extracts no pair" $?
  done
}

if [[ "$MODE" == full ]]; then
  pin_rows
  echo "== P-mint, P-revoke, P-shape, P-leak (stub page) =="
  harness "$MINT" "$REVOKE"; hrc=$?; relay; [[ $hrc -eq 0 ]] || fail "the stub-page harness exited $hrc"

  echo "== P-sink: keyward-mint.js -> the real archived p5-sink.py =="
  d="$SB/integ"; mkdir -m 700 "$d"
  if sink_start "$d/rehearsal-token"; then
    harness "$MINT" "$REVOKE" KW_MODE=integration KW_SINK_URL="$SINK_FULL" KW_OUT="$d/rehearsal-token"; hrc=$?; relay
    [[ $hrc -eq 0 ]] || fail "the integration harness exited $hrc"
    wait "$SINK_PID"; SINK_RC=$?; cat "$SINK_LOG" >> "$ALL_OUT"
    OUT="rc=$SINK_RC mode=$(stat -c %a "$d/rehearsal-token" 2>&1)"
    [[ "$SINK_RC" -eq 0 && "$(stat -c %a "$d/rehearsal-token")" == 600 ]]; check "I1 the sink wrote the minted value at mode 0600 and exited 0" $?
  else
    fail "I1 sink did not start"
  fi

  echo "== P-leak: every captured line =="
  [[ "$(wc -l < "$SENT")" -ge 60 ]]; check "the sentinel list is populated, 12-character windows included (instrument)" $?
  OUT="$(grep -cF -f "$SENT" "$ALL_OUT")"
  [[ "$OUT" -eq 0 ]]; check "no synthesized value, atok, 12-char window of either, or full id in any captured output" $?
  OUT="$(grep -v '^SOLEUR_P5_SINK url=' "$ALL_OUT" | grep -cE '[0-9a-f]{9,}')"
  [[ "$OUT" -eq 0 ]]; check "no hex run longer than 8 in any captured output" $?
fi

# --- mutations ---------------------------------------------------------------------------------------------
echo "== mutations =="
mutate() { # <src> <dst> <perl literal from> <perl literal to> [<from2> <to2>]: proven to land
  cp "$1" "$2"
  FROM="$3" TO="$4" perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$2"
  if [[ $# -ge 6 ]]; then FROM="$5" TO="$6" perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$2"; fi
  ! cmp -s "$1" "$2"
}
killed_row() { # <mint> <revoke> <row> <expected text>
  harness "$1" "$2" KW_ONLY="$3"
  local fl
  OUT="$3 stayed green"
  ! grep -q "^ok $3 " "$H_OUT" || return 1
  fl="$(grep "^FAIL $3 " "$H_OUT" || true)"
  OUT="$fl"
  grep -qF -- "$4" <<<"$fl"
}
SCORED="H2,K1,K4,K5-06,K5-07,K5-08,K5-16,K5-21,K5-23,K5-24,K5-25,K9a,K10a,K11a,K11d,K13b,V1,V2a,V3b,V4,V6,V8a,V8c,V8d,V8h,V9a,V10"
N_SCORED="$(tr ',' '\n' <<<"$SCORED" | wc -l)"
harness "$MINT" "$REVOKE" KW_ONLY="$SCORED"
if [[ "$(grep -c '^ok ' "$H_OUT")" -ne "$N_SCORED" ]] || grep -q '^FAIL ' "$H_OUT"; then
  printf 'HARNESS: a scored row is RED on the pristine bodies:\n' >&2; grep -v '^ok ' "$H_OUT" | cut -c1-300 >&2; exit 2
fi
pass "every scored row is GREEN on the pristine bodies"

M="$SB/mut"; mkdir -m 700 "$M"
# Known-survivor control: a mutant that lands but changes no behaviour (quote style of a constant). killed_row must
# call it NOT killed; a killed_row that reports every landed mutant as killed is RED here.
mutate "$REVOKE" "$M/XC1.js" "const DASH = 'https://dash.cloudflare.com';" 'const DASH = "https://dash.cloudflare.com";'; check "XC1 (control) lands" $?
killed_row "$MINT" "$M/XC1.js" V1 "got"; XC1_RC=$?
OUT="$(cat "$H_OUT")"; [[ "$XC1_RC" -ne 0 ]] && grep -q '^ok V1 ' "$H_OUT"; check "XC1 (behaviour-equivalent control) survives: killed_row reports it NOT killed and V1 stays GREEN" $?
# Wrong-reason control: a mutant that DOES turn V1 RED (the DELETE follows redirects), scored against text its FAIL
# line never carries. killed_row must call it NOT killed; a killed_row that counts any FAIL line as a kill (its
# final grep dropped) is RED here.
mutate "$REVOKE" "$M/XC2.js" "failOnStatusCode: false, maxRedirects: 0, timeout: 30000," "failOnStatusCode: false, timeout: 30000,"; check "XC2 (control) lands" $?
killed_row "$MINT" "$M/XC2.js" V1 "control text no FAIL line carries"; XC2_RC=$?
OUT="$(cat "$H_OUT")"; [[ "$XC2_RC" -ne 0 ]] && grep -q '^FAIL V1 ' "$H_OUT"; check "XC2 (RED for another reason) is NOT killed: killed_row matches the row's expected text, not any FAIL" $?
mut() { # <id> <label> <body:mint|revoke> <row> <expected text> <from> <to> [<from2> <to2>]
  local id="$1" label="$2" which="$3" rowid="$4" expect="$5" src dst m="$MINT" r="$REVOKE"
  shift 5
  case "$which" in mint) src="$MINT" ;; revoke) src="$REVOKE" ;; esac
  dst="$M/$id.js"
  mutate "$src" "$dst" "$@"; check "$id lands" $?
  case "$which" in mint) m="$dst" ;; revoke) r="$dst" ;; esac
  killed_row "$m" "$r" "$rowid" "$expect"; check "$id ($label) turns $rowid RED naming $expect" $?
}
GOT_MINTED='got {"contentType":"application/json","id8":"c0ffee12","status":200,"success":true}'
# Guard 5 mutation matrix rows 1-5 and the lead's four required mutants (account-id refusal, name regex,
# expiry upper bound, cleanup DELETE). An expected text is the mutant's own `got`, never the row's `want`.
mut XK1 "the account-id refusal deleted" mint K4 "$GOT_MINTED" \
  "  if (a.account_id !== ACCT) return safe({ refused: 'args:account_id' });
" ""
mut XK1b "the account id taken from the argument (G5 row 1)" mint K4 "$GOT_MINTED" \
  "  if (a.account_id !== ACCT) return safe({ refused: 'args:account_id' });
" "" "const acct = ACCT;" "const acct = a.account_id;"
mut XK2a "the name regex widened: end anchor dropped" mint K5-07 "$GOT_MINTED" \
  'const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}$/;' 'const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}/;'
mut XK2b "the name regex widened: start anchor dropped" mint K5-08 "$GOT_MINTED" \
  'const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}$/;' 'const NAME_RE = /keyward-(rehearsal|deploy|minter)-\d{8}$/;'
mut XK2c "the name regex widened: any digit count" mint K5-06 "$GOT_MINTED" \
  'const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}$/;' 'const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d+$/;'
mut XK3a "the deploy shape gains an extra group (G5 row 2)" mint K5-16 "$GOT_MINTED" \
  "deploy: ['Workers Scripts Write', " "deploy: ['Workers Scripts Read', 'Workers Scripts Write', "
mut XK3b "the exact-set check relaxed to a superset" mint K5-16 "$GOT_MINTED" \
  "|| ag.length !== want.length " ""
mut XK3c "the read-back accepts any resource key (a zone key)" mint K10a 'got {"contentType":"application/json","id8":"c0ffee12","status":200,"success":true}' \
  "if (keys.length !== 1 || keys[0] !== acctKey || res[acctKey] !== '*') return false;" "if (keys.length !== 1 || res[keys[0]] !== '*') return false;"
mut XK4a "the expiry upper bound dropped" mint K5-24 "$GOT_MINTED" \
  " || exp > Date.now() + MAX_LIFE_MS" ""
mut XK4b "the expiry upper bound widened to 30 days (G5 row 3)" mint K5-24 "$GOT_MINTED" \
  "const MAX_LIFE_MS = 86400000;" "const MAX_LIFE_MS = 30 * 86400000;"
mut XK4d "the expiry upper bound back at 2 days (CTO ruling D6)" mint K5-25 "$GOT_MINTED" \
  "const MAX_LIFE_MS = 86400000;" "const MAX_LIFE_MS = 2 * 86400000;"
mut XK4c "the expiry lower bound dropped" mint K5-23 "$GOT_MINTED" \
  "exp < Date.now() + MIN_LIFE_MS || " ""
mut XK5 "the POST moved into the page (G5 row 4)" mint K1 'got {"contentType":"text/html","matches":0,"refused":"mint","status":403,"success":true}' \
  "const mr = await postNode(base, { name: a.name, policies, expires_on: a.expires_on });" \
  "const mr = await page.evaluate(async ({ path, body }) => { const r = await fetch(path, { method: 'POST', headers: { 'x-atok': window.bootstrap.atok, 'x-cross-site-security': 'dash', 'content-type': 'application/json' }, body: JSON.stringify(body) }); const contentType = r.headers.get('content-type') || ''; return { status: r.status, contentType, json: /json/.test(contentType) ? await r.json() : null }; }, { path: base, body: { name: a.name, policies, expires_on: a.expires_on } });"
mut XK6a "the cleanup DELETE dropped" mint K11a '"matches":1,"refused":"sink","status":200,"success":false}' \
  "        if (!ours(t)) continue;" "        continue;"
mut XK6b "the cleanup skipped when the sink hand-off fails (G5 row 5)" mint K11a 'got {"contentType":"application/json","id8":"c0ffee12","refused":"sink","status":200,"success":true}' \
  "if (!sinkOk) return await failAfterPost('sink');" "if (!sinkOk) return safe({ refused: 'sink', id8: id.slice(0, 8), ...postInfo, success: true });"
mut XK6c "the cleanup verdict ignores the re-list" mint K13b 'got {"contentType":"application/json","id8":"c0ffee12","matches":1,"refused":"sink","status":200,"success":true}' \
  "out.success = allDeleted && out.matches === 0;" "out.success = allDeleted;"
mut XK7 "one-token-per-exact-name deleted" mint K9a "$GOT_MINTED" \
  "if (same !== 0) return safe({ refused: 'name-exists', matches: same });" ""
mut XK8 "the sink hand-off follows redirects" mint K11d "$GOT_MINTED" \
  "data: secret, maxRedirects: 0," "data: secret,"
mut XK9 "the group scope ignored (the user-scope decoy wins)" mint K1 'got {"matches":0,"refused":"groups"}' \
  "&& g.scopes.includes(ACCT_SCOPE) " ""
mut XK10 "the zone-argument refusal deleted" mint K5-21 'got {"refused":"args:unknown"}' \
  "  if (Object.hasOwn(a, 'zone_id') || Object.hasOwn(a, 'zone_groups')) return safe({ refused: 'args:zone' });
" ""
mut XK11 "the value passed into the page at the read-back" mint K1 'P-leak: the value entered the page' \
  'const rb = await get(`${base}/${id}`);' 'const rb = await page.evaluate(inPage, { path: `${base}/${id}`, v: secret });'
mut XV1 "revoke: the account-id refusal deleted" revoke V2a 'got {"contentType":"application/json","remaining"' \
  "  if (a.account_id !== ACCT && !legacy) return safe({ refused: 'args:account_id' });
" ""
mut XV2 "revoke: two id8 hits accepted" revoke V3b 'got {"contentType":"application/json","remaining"' \
  "l.hits.length !== 1)" "l.hits.length < 1)"
mut XV3 "revoke: the exact-name check deleted" revoke V4 'got {"contentType":"application/json","remaining"' \
  "if (target.name !== a.name) return safe({ refused: 'name' });" ""
mut XV4 "revoke: success ignores the re-list" revoke V6 '"status":200,"success":true}' \
  "success: out.success && gone," "success: out.success,"
mut XV5 "revoke: the DELETE follows redirects" revoke V1 'DELETE options' \
  "failOnStatusCode: false, maxRedirects: 0, timeout: 30000," "failOnStatusCode: false, timeout: 30000,"
mut XV6 "revoke legacy: a new-style name accepted on the main account" revoke V8c 'got {"contentType":"application/json","remaining"' \
  "const pair = LEGACY.find((p) => p.name === a.name);" "const pair = LEGACY.find((p) => p.name === a.name) || (NAME_RE.test(a.name) && { id8: a.id8 });"
mut XV7 "revoke legacy: the id8 not checked against its pair" revoke V8d 'got {"contentType":"application/json","remaining"' \
  "      if (pair.id8 !== a.id8) return safe({ refused: 'args:id8' });
" ""
mut XV8 "revoke: a legacy name accepted on the dedicated account" revoke V8h 'got {"contentType":"application/json","remaining"' \
  "} else if (!NAME_RE.test(a.name)) {" "} else if (!NAME_RE.test(a.name) && !LEGACY.some((p) => p.name === a.name)) {"
mut XV9 "revoke legacy: the request path on the dedicated account" revoke V8a 'got {"matches":0}' \
  'const base = `/api/v4/accounts/${legacy ? LEGACY_ACCT : ACCT}/tokens`;' 'const base = `/api/v4/accounts/${ACCT}/tokens`;'
mut XV10 "revoke: list-only falls through to the delete path" revoke V9a 'got {"matches":0}' \
  "    if (listOnly) return safe(" "    if (false) return safe("
mut XV11 "revoke: the watch token's name collapsed to keyward-?" revoke V10 '{"id8":"ab111111","name":"keyward-?"}' \
  " || n === WATCH_NAME)" ")"

# G5 row 6: the body edited without updating keyward-browser.sha256 -> the pin check is RED.
PD="$M/pin"; mkdir -m 700 "$PD"
cat "$MANIFEST" > "$PD/keyward-browser.sha256"; cat "$REVOKE" > "$PD/keyward-revoke.js"
mutate "$MINT" "$PD/keyward-mint.js" "const MAX_LIFE_MS = 86400000;" "const MAX_LIFE_MS = 30 * 86400000;"; check "XP1 lands" $?
OUT="$(cd "$PD" && sha256sum -c keyward-browser.sha256 2>&1)"
[[ "$OUT" == *"keyward-mint.js: FAILED"* ]]; check "XP1 (a body edited without updating keyward-browser.sha256) turns the pin check RED" $?

# --- anti-vacuity floor: EXACT counts (reported directly, never through fail()) -----------------
TOTAL=$((PASS + FAIL))
SELFTEST_PASSES=1
EXPECT_FULL=185
EXPECT_MUTANTS=71
case "$MODE" in full) want_n="$EXPECT_FULL" ;; *) want_n="$EXPECT_MUTANTS" ;; esac
if [[ $((TOTAL - SELFTEST_PASSES)) -ne "$want_n" ]]; then
  printf '  [FAIL] anti-vacuity floor: %s assertions ran in %s mode, the exact floor is %s\n' "$((TOTAL - SELFTEST_PASSES))" "$MODE" "$want_n" >&2
  printf 'Total: %s assertions, %s failed\n' "$TOTAL" "$((FAIL + 1))"
  exit 1
fi
echo "Total: ${TOTAL} assertions, ${FAIL} failed (mode=${MODE})"
[[ "$FAIL" -eq 0 ]]
