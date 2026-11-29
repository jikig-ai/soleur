#!/usr/bin/env bash
# test-cf-old-login-token-remint-browser.sh — the #12931 Phase 5 token slice's committed dashboard browser
# bodies (CTO rulings D1, D7, D8, D9): p5-mint.js, p5-revoke.js, p5-read.js and the one-shot hand-off sink
# p5-sink.py, all beside bootstrap.sh in the feat-one-shot-12931-phase5-token-remint spec directory, pinned by
# p5-browser.sha256.
#
#   bash tests/scripts/test-cf-old-login-token-remint-browser.sh            every row, then every mutant
#   bash tests/scripts/test-cf-old-login-token-remint-browser.sh --mutants  the mutation section only
#
# PROPERTIES
#   P-pin     p5-browser.sha256 lists exactly the four files and `sha256sum -c` passes; the runbook is
#             readable and carries at least 5 sha256 citations (`<file> sha256=<hex>` or the hold form
#             `` `<file>` (sha256=<hex>) ``), each equal to that file's sha256.
#   P-shape   every return of every body carries only allowlisted keys with allowlisted value types (an
#             independent allowlist here, not the body's own guard).
#   P-leak    no return, page console line, sink line or harness line carries the stub's synthesized token
#             value, atok, any 12-character window of either, or any full token id (nor any hex run over 8).
#   P-revoke  (#13137 rulings B, H, R, S) refusals before any request: pin != old_id, old_id == new_id; after the
#             list: a name equal to new_name, no single listed active replacement, a target that is not the same
#             key's earlier token; 0 or 2 prefix matches; paging without total_count; user and account
#             endpoints; DELETE Node-side with both headers, no redirect followed, 30 s, disposed. Retire mode (D8):
#             exact retire_name, never old_id, and old_id listed as that key's one live, no-later token.
#   P-mint    group resolution by name AND scope (decoy listed first) from the owner's own list; one token per EXACT name (a different
#             date suffix does not block); paging without total_count; expires_on >= now + 30 days; owner
#             account|user (D7) with the old-owner pin refusal and (user) a usable list; read-back failures (account-wide resource,
#             another zone, another account, extra group, deny, non-"*" value, expiry, name or status drift)
#             and sink failures (down, refused, not "ok", redirected) run the cleanup and never reach the sink;
#             the cleanup re-lists by name after ANY post-POST failure (error, non-JSON, bad id, throw) and
#             reports success:true only on a verified-clean re-list; the happy path hands the value off once.
#             The token POST is ONE Node-side page.request.post (JSON body, maxRedirects 0, failOnStatusCode
#             false, answer never read as text, disposed); the stub answers an in-page POST or DELETE with the
#             dashboard edge's HTML 403 (measured 2026-11-26 and 2026-11-28), so an in-page write cannot pass.
#             The sink hand-off is ONE Node-side page.request.post (text/plain, no Origin, maxRedirects 0,
#             failOnStatusCode false, timeout 15000, answer disposed): the run context of @playwright/mcp
#             0.0.78 has no global fetch (measured 2026-11-28), and the emulation exposes no host global.
#   P-noglobal N1: a trap fetch on the run context is never called on the mint, revoke and read happy paths.
#   P-session T1-T3 (CTO R2): an own post, delete, fetch or _innerFetch on page.request (post and delete call fetch,
#             which calls _innerFetch), or a page.request that is not the context's, refuses `tampered` before any
#             request; a running trace is stopped before the first request (R15a-R15d, R15g, R15h: the same in p5-revoke.js). M9d (CTO R3):
#             a sink answering "ok" instead of the url fragment's answer is refused and the token deleted.
#   P-read    p5-read.js: groups (account and user scope), policies (names, counts, key kinds only), every
#             refusal, GET only.
#   P-sink    binds 127.0.0.1 only; serves one request then no listener; refuses a 127.0.0.2 peer, a wrong
#             path, an Origin header, a GET, a short Content-Length, a bad body; times out; a failed fsync
#             unlinks the file and refuses `write`; writes mode 0600; refuses an --out that exists, is
#             relative, has no parent, or sits in a git work tree (a .git directory or a .git FILE).
#   P-wait    each body waits once, after its last goto, for window.bootstrap.atok (set ~283 ms after
#             DOMContentLoaded, measured 2026-11-28, recorded in
#             knowledge-base/project/plans/archive/20261128-131628-2026-11-28-fix-p5-browser-bodies-wait-for-atok-plan.md) with a
#             timeout in [1000, 30000] ms, interval polling below it, and a condition that is true only when
#             the atok is set (L1-L3); a signed-out page still returns {atok:false} (M3, R6, D7).
#   P-holds   (#13137 rulings E, I) every runbook `- Hold:` line starts Operator-authorizes; exactly three carry a
#             p5-mint.js object; each, with its placeholders filled, is accepted by p5-mint.js and posted to the
#             endpoint its key needs; a user-owned mint's refuse_ids is non-empty, disjoint from the bootstrap's
#             P5-MANIFEST pins and listed in section 2. Each mint stores to <KEY>_NEXT; the three revoke objects and
#             every retire object run through p5-revoke.js; the record lookup and the rollback conditions are read.
#   P-compose the runbook's section 5 composition line (read from the runbook, placeholders filled) yields a
#             run file that the browser_run_code_unsafe wrapping runs, byte-equal to
#             `(<body>)(JSON.parse(<json string>))`; a JavaScript-expression argument is DATA: refused at jq
#             or received as a string, and no side effect runs (CTO D9).
#
# ASSEMBLY. A node harness (written to the sandbox) emulates browser_run_code_unsafe exactly as @playwright/mcp
# 0.0.78 does: a vm context holding only `page` and `__end__` (no host global), `(" + code + ")` evaluated, then
# called with page and JSON.stringify'd. The stub page serializes every page.evaluate function by toString()
# into a separate "page" vm context (window.bootstrap.atok, location.origin, a stub dash fetch), so a body that
# closes over a Node-side variable inside an in-page function fails here as it would in the browser. In-page
# DELETE answers the HTML 403 the dashboard edge gave on 2026-11-26. Values are synthesized sentinels
# (cq-test-fixtures-synthesized-only); the account and zone ids are the runbook's public id table. Nothing
# reaches a network beyond 127.0.0.1. The sandbox is created under the first of $TMPDIR, /var/tmp, /tmp that
# sits outside every git work tree (the sink refuses an --out inside one); the EXIT trap reaps every sink.
#
# MUTATIONS (--mutants, and the tail of a full run). Every scored row first runs GREEN on the pristine bodies
# (else exit 2); a mutant must land (cmp differs) and its row's FAIL text must name the expected outcome.
#
# LOCATION: finds its files by glob, so an archive-kb move of the spec directory breaks nothing.
# The pristine and mutant sink runs reset FAIL inside a ( ) subshell on purpose: their rows must not count.
# The hold_mut perl expressions are single-quoted on purpose: their $ must not expand in the shell.
# shellcheck disable=SC2030,SC2031,SC2016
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
find_one() { # <name> -> absolute path, exactly one match (bash-3.2 safe: no mapfile)
  local f n=0 hit=""
  while IFS= read -r f; do n=$((n + 1)); hit="$f"; done < <(git -C "$REPO_ROOT" ls-files --cached --others \
    --exclude-standard --full-name "*feat-one-shot-12931-phase5-token-remint/$1")
  [[ "$n" -eq 1 ]] || { printf 'HARNESS: expected exactly one %s, found %s\n' "$1" "$n" >&2; exit 2; }
  printf '%s/%s\n' "$REPO_ROOT" "$hit"
}
MINT="$(find_one p5-mint.js)" || exit 2
REVOKE="$(find_one p5-revoke.js)" || exit 2
READ="$(find_one p5-read.js)" || exit 2
SINK="$(find_one p5-sink.py)" || exit 2
MANIFEST="$(find_one p5-browser.sha256)" || exit 2
BOOTSTRAP="$(find_one bootstrap.sh)" || exit 2
RUNBOOK="${REPO_ROOT}/knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md"
export P5_HOLDS="$RUNBOOK" P5_BOOTSTRAP="$BOOTSTRAP"   # the H rows read both by path

for bin in node python3 sha256sum stat cmp perl jq; do command -v "$bin" >/dev/null 2>&1 || { printf 'HARNESS: %s is required\n' "$bin" >&2; exit 2; }; done

PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }
check() { if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1 (last out: $(printf '%s' "${OUT:-}" | tr '\n' ' ' | cut -c1-400))"; fi; }

# Instrument self-test (ADR-193 shape): both helpers must move their counter, or nothing below means anything.
check "instrument self-test (pass arm)" 0 >/dev/null
check "instrument self-test (fail arm)" 1 >/dev/null 2>&1
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then printf 'INSTRUMENT SELF-TEST FAILED (pass=%s fail=%s)\n' "$PASS" "$FAIL" >&2; exit 2; fi
FAIL=0

# The sandbox sits outside every git work tree: the sink refuses an --out inside one, and a TMPDIR inside a
# checkout would turn every sink row red for the wrong reason.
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
SB="$(mktemp -d -t cf-p5-browser.XXXXXXXX)" || { printf 'HARNESS: mktemp failed\n' >&2; exit 2; }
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
SENT="$SB/sentinels"   # the harness writes its synthesized secrets here (mode 0600) for the P-leak grep

# --- the node harness --------------------------------------------------------------------------------------
cat > "$SB/harness.mjs" <<'HARNESS'
// Emulates Playwright MCP browser_run_code_unsafe and a dash.cloudflare.com page. Prints only `ok <row>` and
// `FAIL <row>: <why>` lines; never a sentinel.
import vm from 'node:vm';
import fs from 'node:fs';
import http from 'node:http';
import crypto from 'node:crypto';

const [mintPath, revokePath, readPath, sentPath] = process.argv.slice(2);
const MODE = process.env.P5_MODE || 'unit';
const ONLY = (process.env.P5_ONLY || '').split(',').filter(Boolean);
const DASH = 'https://dash.cloudflare.com';
const NA = '66d4f93f7397f196544e9fe84c3557c2';
const NZ = '951ce525552201ec6c696b24251abed7';
const ZK = `com.cloudflare.api.account.zone.${NZ}`;
const AK = `com.cloudflare.api.account.${NA}`;
const hex = (n) => crypto.randomBytes(n).toString('hex');
const ATOK = `SYNTHatok${hex(12)}`;
const VALUE = `SYNTHvalue${crypto.randomBytes(24).toString('base64url')}`;
const NEW_FULL = `c0ffee12${hex(12)}`;
const PIN_P = '86aa993e';
const OLD_P = `${PIN_P}${hex(12)}`;
const OLD_A = `dd6d1427${hex(12)}`;
const OTHER = Array.from({ length: 12 }, () => `aa${hex(15)}`);
const windows = (s) => Array.from({ length: s.length - 11 }, (_, i) => s.slice(i, i + 12));
const SENTINELS = [ATOK, VALUE, NEW_FULL, OLD_P, OLD_A, ...OTHER];
const WINDOWS = [...windows(ATOK), ...windows(VALUE)];
fs.writeFileSync(sentPath, [...SENTINELS, ...WINDOWS].join('\n') + '\n', { mode: 0o600 });
const gid = (k) => crypto.createHash('sha256').update(`synth-group-${k}`).digest('hex').slice(0, 32);
const G = Object.fromEntries(['pagerules', 'decoy', 'analytics', 'zonesettings', 'dns', 'ssl', 'fw', 'acctsettings',
  'notif', 'dnsedit'].map((k) => [k, gid(k)]));
const isoDays = (d) => new Date(Date.now() + d * 86400000).toISOString().replace(/\.\d{3}Z$/, 'Z');
const EXP = isoDays(60);

const SRC = { mint: fs.readFileSync(mintPath, 'utf8'), revoke: fs.readFileSync(revokePath, 'utf8'), read: fs.readFileSync(readPath, 'utf8') };
const KEYS = {
  mint: ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error', 'id8', 'del_status', 'del_contentType'],
  revoke: ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error'],
  read: ['atok', 'refused', 'status', 'contentType', 'success', 'error', 'matches', 'groups', 'policies', 'skipped'],
};
// The browser_run_code_unsafe vm context of @playwright/mcp 0.0.78 (playwright-core coreBundle.js runCode, read
// 2026-11-28) holds `page` and `__end__` only: no fetch, AbortSignal, setTimeout, URL, Buffer, console or other
// host global, just the ECMAScript built-ins of every vm context. A Node-side call to a host global throws
// ReferenceError there (the 2026-11-28 sink hand-off did, and the cleanup deleted a good token), so the
// emulation exposes none. (The server also sets `__fn__`; V8 gives every vm context its own `console`.)

let failures = 0;
const ok = (row) => { console.log(`ok ${row}`); };
const bad = (row, why) => { failures += 1; console.log(`FAIL ${row}: ${why}`); };

const json = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { 'content-type': 'application/json; charset=utf-8' } });
const html = (status) => new Response('<html>denied</html>', { status, headers: { 'content-type': 'text/html' } });

// The scope decoy is listed BEFORE the real group: a body that takes the first name match picks the wrong one.
const GROUPS = [
  { id: G.decoy, name: 'Page Rules Read', scopes: ['com.cloudflare.api.user'] },
  { id: G.pagerules, name: 'Page Rules Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.analytics, name: 'Analytics Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.zonesettings, name: 'Zone Settings Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.dns, name: 'DNS Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.ssl, name: 'SSL and Certificates Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.fw, name: 'Firewall Services Read', scopes: ['com.cloudflare.api.account.zone'] },
  { id: G.acctsettings, name: 'Account Settings Read', scopes: ['com.cloudflare.api.account'] },
  { id: G.notif, name: 'Notifications Read', scopes: ['com.cloudflare.api.account'] },
  { id: G.dnsedit, name: 'DNS Write', scopes: ['com.cloudflare.api.account.zone'] },
];

function makeWorld(over = {}) {
  return {
    atok: ATOK, origin: DASH, groups: GROUPS.map((g) => ({ ...g })), userGroups: null,
    userTokens: [
      ...OTHER.slice(0, 7).map((id, i) => ({ id, name: `other-${i}`, status: 'active' })),
      { id: OLD_P, name: 'cf_api_token_pagerules_read-soleur-20261101', status: 'active' },
    ],
    acctTokens: [
      { id: OLD_A, name: 'cf_api_token_audit-soleur-20261101', status: 'active' },
      ...OTHER.slice(7).map((id, i) => ({ id, name: `acct-other-${i}`, status: 'active' })),
    ],
    pageCap: 5, noTotal: false, endless: false, log: [], gotos: [], deletes: [], sinkCalls: [], pageConsole: [],
    mintResp: null, mutateStored: null, sinkMode: 'ok', deleteResp: null, listFail: false, throwOnReadback: false,
    onGetToken: null, onList: null, win: null, lateAtok: false, waits: [], postText: 0, postDisposed: 0,
    sinkDisposed: 0, fetchTrap: false, bareFetch: 0, delDisposed: 0, traceStops: [], tracing: false, tamper: null,
    listResp: null, delRedirect: false,
    ...over,
  };
}

function page(world) {
  const rec = { log: (...x) => world.pageConsole.push(x.join(' ')) };
  rec.error = rec.log; rec.warn = rec.log; rec.info = rec.log; rec.debug = rec.log;
  const paged = (arr, u) => {
    const per = Math.min(Number(u.searchParams.get('per_page') || 20), world.pageCap);
    const pg = Number(u.searchParams.get('page') || 1);
    const src = world.endless ? Array.from({ length: per }, (_, i) => ({ id: OTHER[i % OTHER.length], name: `endless-${i}` })) : arr;
    const slice = (world.endless ? src : src.slice((pg - 1) * per, pg * per)).map((t) => { if (!t) return t; const { value, ...x } = t; return x; });
    const info = { page: pg, per_page: per, count: slice.length };
    if (world.onList) world.onList(world, !world.endless && pg * per >= arr.length);   // (world, last page)
    if (!world.noTotal && !world.endless) info.total_count = arr.length;
    return json(200, { success: true, result: slice, result_info: info });
  };
  const tokenList = (p) => (p.startsWith('/api/v4/user/') ? world.userTokens : world.acctTokens);
  const create = (p, b) => {
    const byId = Object.fromEntries(world.groups.map((g) => [g.id, g.name]));
    const t = {
      id: NEW_FULL, name: b.name, status: 'active', expires_on: b.expires_on,
      policies: b.policies.map((x, i) => ({ id: `pol${i}`, effect: x.effect, resources: { ...x.resources },
        permission_groups: x.permission_groups.map((g) => ({ id: g.id, name: byId[g.id] })) })),
    };
    const stored = JSON.parse(JSON.stringify(t));
    if (world.mutateStored) world.mutateStored(stored);
    tokenList(p).push(stored);
    return json(200, { success: true, result: { ...t, value: VALUE } });
  };
  const dashFetch = async (path, opts = {}) => {
    const u = new URL(path, DASH);
    const method = (opts.method || 'GET').toUpperCase();
    const h = opts.headers || {};
    world.log.push({ method, path: u.pathname, xatok: h['x-atok'] === world.atok, xcss: h['x-cross-site-security'] === 'dash', body: opts.body, via: 'page' });
    if (u.origin !== DASH) throw new TypeError('cross-origin');
    if (h['x-atok'] !== world.atok) return json(403, { success: false, errors: [{ code: 10000 }] });
    // The dashboard edge answers an in-page write with an HTML 403 (DELETE measured 2026-11-26, the account
    // token POST 2026-11-28); only the page's request context (page.request) gets through.
    if (method !== 'GET') return html(403);
    const p = u.pathname;
    if (world.listFail && method === 'GET' && /\/tokens$/.test(p)) return json(403, { success: false, errors: [{ code: 9109 }] });
    if (world.listResp && method === 'GET' && /\/tokens$/.test(p)) return world.listResp(tokenList(p));
    if (method === 'GET' && p === `/api/v4/accounts/${NA}/tokens/permission_groups`) return json(200, { success: true, result: world.groups });
    if (method === 'GET' && p === '/api/v4/user/tokens/permission_groups') return json(200, { success: true, result: world.userGroups || world.groups });
    if (method === 'GET' && p === `/api/v4/accounts/${NA}/tokens`) return paged(world.acctTokens, u);
    if (method === 'GET' && p === '/api/v4/user/tokens') return paged(world.userTokens, u);
    const m = p.match(new RegExp(`^/api/v4/(?:accounts/${NA}|user)/tokens/([0-9a-f]{32})$`));
    if (method === 'GET' && m) {
      if (world.onGetToken) world.onGetToken(world);
      if (world.throwOnReadback) throw new TypeError('network');
      const t = tokenList(p).find((x) => x.id === m[1]);
      return t ? json(200, { success: true, result: JSON.parse(JSON.stringify(t)) }) : json(404, { success: false });
    }
    return json(404, { success: false });
  };
  // lateAtok: the page loads with no window.bootstrap at all; the dashboard sets it only after
  // DOMContentLoaded (measured 2026-11-28: ~283 ms later). Only waitForFunction installs it, after its first
  // falsy poll, and every goto drops it again (a navigation is a new page), so a body that reads the atok
  // without waiting, waits before its goto, navigates again after the wait, or waits on an unguarded
  // condition (it throws on the missing key) cannot pass by accident.
  const win = world.lateAtok ? {} : { bootstrap: world.atok ? { atok: world.atok } : {} };
  world.win = win;
  const pctx = vm.createContext({ window: win, location: { origin: world.origin }, fetch: dashFetch, console: rec, Headers, URL, JSON, Response });
  const pg = {
    async goto(url) { world.gotos.push(url); if (world.lateAtok) delete win.bootstrap; },
    async evaluate(fn, arg) {
      if (typeof fn !== 'function') throw new TypeError('evaluate(fn)');
      const f = vm.runInContext(`(${fn.toString()})`, pctx);
      const r = await f(arg === undefined ? undefined : JSON.parse(JSON.stringify(arg)));
      return r === undefined ? undefined : JSON.parse(JSON.stringify(r));
    },
    // Playwright's signature: waitForFunction(pageFunction, arg, options). Options are read from the THIRD
    // parameter only, as Playwright does; a two-argument call records an undefined timeout and fails the L rows.
    async waitForFunction(fn, arg, opts) {
      if (typeof fn !== 'function') throw new TypeError('waitForFunction(fn)');
      const f = vm.runInContext(`(${fn.toString()})`, pctx);
      const wrec = { timeout: opts && opts.timeout, polling: opts && opts.polling, resolved: false,
        src: fn.toString(), arg };
      world.waits.push(wrec);
      for (let i = 0; i < 3; i += 1) {
        if (await f(arg === undefined ? undefined : JSON.parse(JSON.stringify(arg)))) { wrec.resolved = true; return true; }
        if (i === 0 && world.lateAtok) win.bootstrap = { atok: world.atok };
      }
      const e = new Error('waitForFunction: timeout'); e.name = 'TimeoutError';
      throw e;
    },
    request: {
      // The Node-side token POST. Records the request (in world.log, in order with the in-page calls) and answers
      // a Playwright APIResponse; text() and dispose() are counted so a row can see a body read as text.
      async post(url, opts = {}) {
        const h = (opts && opts.headers) || {};
        const u = new URL(url);
        if (u.origin !== DASH) return sinkPost(world, url, opts);
        const data = opts.data === undefined ? undefined : JSON.parse(JSON.stringify(opts.data));
        world.log.push({ method: 'POST', path: u.pathname, xatok: h['x-atok'] === world.atok,
          xcss: h['x-cross-site-security'] === 'dash', ctJson: h['content-type'] === 'application/json',
          body: JSON.stringify(data), via: 'node', maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode });
        // As Playwright does, a disposed response's body can no longer be read.
        const api = async (resp) => {
          const body = await resp.text();
          let disposed = false;
          const live = () => { if (disposed) throw new Error('Response has been disposed'); };
          return { status: () => resp.status, headers: () => ({ 'content-type': resp.headers.get('content-type') || '' }),
            json: async () => { live(); return JSON.parse(body); }, text: async () => { live(); world.postText += 1; return body; },
            body: async () => { live(); world.postText += 1; return Buffer.from(body); },
            dispose: async () => { world.postDisposed += 1; disposed = true; } };
        };
        if (u.origin !== DASH) throw new TypeError('cross-origin');
        if (h['x-atok'] !== world.atok) return api(json(403, { success: false, errors: [{ code: 10000 }] }));
        const p = u.pathname;
        if (!(p === `/api/v4/accounts/${NA}/tokens` || p === '/api/v4/user/tokens')) return api(json(404, { success: false }));
        if (world.mintResp) return api(await world.mintResp(() => create(p, data)));
        return api(create(p, data));
      },
      async delete(url, opts = {}) {
        const h = (opts && opts.headers) || {};
        const u = new URL(url);
        const okHdr = u.origin === DASH && h['x-atok'] === world.atok && h['x-cross-site-security'] === 'dash';
        const hit = { path: u.pathname, okHdr, maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode, timeout: opts.timeout };
        world.deletes.push(hit);
        const reply = (status, ct, body) => {
          let disposed = false;
          const live = () => { if (disposed) throw new Error('Response has been disposed'); };
          return { status: () => status, headers: () => ({ 'content-type': ct }),
            json: async () => { live(); return JSON.parse(body); }, text: async () => { live(); return body; },
            dispose: async () => { world.delDisposed += 1; disposed = true; } };
        };
        if (world.deleteResp) return world.deleteResp(reply);
        // A 307: Playwright returns it unfollowed with maxRedirects 0, else repeats the DELETE at the new place.
        if (world.delRedirect && opts.maxRedirects === 0) return reply(307, 'application/json', '{"success":true}');
        if (world.delRedirect) world.deletes.push({ ...hit, followed: true });
        if (!okHdr) return reply(403, 'application/json', '{"success":false}');
        let m = u.pathname.match(/^\/api\/v4\/user\/tokens\/([0-9a-f]{32})$/);
        let list = world.userTokens;
        if (!m) { m = u.pathname.match(new RegExp(`^/api/v4/accounts/${NA}/tokens/([0-9a-f]{32})$`)); list = world.acctTokens; }
        const i = m ? list.findIndex((t) => t && t.id === m[1]) : -1;
        if (i < 0) return reply(404, 'application/json', '{"success":false}');
        list.splice(i, 1);
        return reply(200, 'application/json', JSON.stringify({ success: true, result: { id: m[1] } }));
      },
    },
  };
  // playwright-core 0.0.78: page.request is an OWN property (the Page constructor assigns the context's request)
  // whose post/delete/fetch/_innerFetch are PROTOTYPE methods; page.context().request is the same object. tamper (rows
  // T1/T2, R15) models an earlier run_code call: an own method on it, or a different object put on page.request.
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

// The sink hand-off, a Node-side page.request.post to a non-dashboard URL (2026-11-28: the run context has no
// fetch). Records the request and answers a Playwright APIResponse whose text() fails once disposed. sinkMode
// 'real' sends it over the network as playwright-core 0.0.78's fetch does: the string body byte-exact, the given
// headers and no Origin; maxRedirects 0 becomes -1 there (coreBundle.js), so a 3xx comes back UNFOLLOWED as an
// ordinary response; with maxRedirects unset it follows a 307/308 (re-sending the body), and returns any other
// status as is. The stub sink answers the sink_url fragment (SINK_ANS), as p5-sink.py answers its printed one.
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
async function sinkPost(world, url, opts = {}) {
  const h = opts.headers || {};
  const originKey = Object.keys(h).find((k) => k.toLowerCase() === 'origin');
  world.sinkCalls.push({ url, body: opts.data, method: 'POST', ct: h['content-type'], origin: originKey && h[originKey],
    maxRedirects: opts.maxRedirects, failOnStatusCode: opts.failOnStatusCode, timeout: opts.timeout });
  const api = (status, body) => {
    let disposed = false;
    return { status: () => status, headers: () => ({ 'content-type': 'text/plain' }),
      text: async () => { if (disposed) throw new Error('Response has been disposed'); return body; },
      dispose: async () => { world.sinkDisposed += 1; disposed = true; } };
  };
  if (world.sinkMode === 'down') throw new Error('apiRequestContext.post: connect ECONNREFUSED');
  if (world.sinkMode === 'refuse') return api(403, 'refused');
  if (world.sinkMode === 'notok') return api(200, 'nope');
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

// browser_run_code_unsafe, as @playwright/mcp 0.0.78 implements it (coreBundle.js runCode): a fresh vm context
// with `page` and `__end__` only, `(" + code + ")`, called with page, JSON.stringify'd.
async function runCode(code, world, ctxOut) {
  const ctx = { page: page(world), __end__: {} };
  // fetchTrap (row N1): a fetch that counts each call and throws as the real context's missing global does.
  if (world.fetchTrap) ctx.fetch = () => { world.bareFetch += 1; throw new ReferenceError('fetch is not defined'); };
  vm.createContext(ctx);
  if (ctxOut) ctxOut.ctx = ctx;
  const fn = vm.runInContext(`(${code})`, ctx);
  const result = await fn(ctx.page);
  return JSON.stringify(result);
}
// The ruled composition (CTO D9): the argument object as ONE JSON string literal, parsed inside the run file.
const compose = (src, args) => `(${src})(JSON.parse(${JSON.stringify(`${JSON.stringify(args)}\n`)}))\n`;

const NAME_RE = /^[A-Za-z0-9 ,&:()\/.'+_-]{1,100}$/;
function shapeOk(out, keys) {
  let o;
  try { o = JSON.parse(out); } catch (e) { return 'not JSON'; }
  if (!o || typeof o !== 'object' || Array.isArray(o)) return 'not an object';
  const groupGood = (g) => g && typeof g === 'object' && Object.keys(g).every((k) => ['name', 'scopes', 'id8'].includes(k))
    && NAME_RE.test(g.name) && Array.isArray(g.scopes) && g.scopes.every((s) => /^com\.cloudflare\.[a-z.]+$/.test(s))
    && (g.id8 === undefined || /^[0-9a-f]{8}$/.test(g.id8));
  const polGood = (p) => p && typeof p === 'object' && Object.keys(p).every((k) => ['effect', 'groups', 'resources', 'kinds'].includes(k))
    && ['allow', 'deny'].includes(p.effect) && Array.isArray(p.groups) && p.groups.every((n) => typeof n === 'string' && NAME_RE.test(n))
    && Number.isInteger(p.resources) && Array.isArray(p.kinds)
    && p.kinds.every((k) => ['zone', 'all-zones', 'account', 'account-nested', 'all-accounts', 'user', 'other'].includes(k));
  for (const [k, v] of Object.entries(o)) {
    if (!keys.includes(k)) return `key ${k} not allowlisted`;
    const good = { atok: v === false, matches: Number.isInteger(v), skipped: Number.isInteger(v),
      refused: typeof v === 'string' && /^[a-z:_-]{1,40}$/.test(v),
      status: Number.isInteger(v), del_status: Number.isInteger(v),
      contentType: typeof v === 'string' && v.length <= 64, del_contentType: typeof v === 'string' && v.length <= 64,
      success: typeof v === 'boolean', error: typeof v === 'string' && /^[A-Za-z0-9]{1,40}$/.test(v),
      id8: typeof v === 'string' && /^[0-9a-f]{8}$/.test(v),
      groups: Array.isArray(v) && v.every(groupGood), policies: Array.isArray(v) && v.every(polGood) }[k];
    if (!good) return `value of ${k} not allowlisted`;
  }
  return null;
}
function leakOf(out, world) {
  for (const s of SENTINELS) if (out.includes(s)) return 'a synthesized secret or full id';
  for (const s of WINDOWS) if (out.includes(s)) return 'a 12-character window of the value or atok';
  if (/[0-9a-f]{9,}/i.test(out.replace(/"id8":"[0-9a-f]{8}"/g, ''))) return 'a hex run longer than 8';
  for (const line of world.pageConsole) for (const s of SENTINELS) if (line.includes(s)) return 'page console';
  if (world.pageConsole.length) return 'page console not empty';
  return null;
}

const rows = [];
const row = (name, fn) => rows.push({ name, fn });

async function exec(body, args, world, { code, ctxOut } = {}) {
  const out = await runCode(code || compose(SRC[body], args), world, ctxOut);
  const shape = shapeOk(out, KEYS[body]);
  if (shape) throw new Error(`P-shape: ${shape}`);
  const leak = leakOf(out, world);
  if (leak) throw new Error(`P-leak: ${leak}`);
  return JSON.parse(out);
}
// Key order is not part of a return's contract: compare and print with sorted keys.
const canon = (v) => JSON.stringify(v, (k, x) => (x && typeof x === 'object' && !Array.isArray(x)
  ? Object.fromEntries(Object.keys(x).sort().map((q) => [q, x[q]])) : x));
const eq = (a, b) => canon(a) === canon(b);
const must = (cond, why) => { if (!cond) throw new Error(why); };
const want = (r, w) => must(eq(r, w), `want ${canon(w)} got ${canon(r)}`);
const nothingSent = (w) => must(w.gotos.length === 0 && w.log.length === 0 && w.deletes.length === 0 && w.sinkCalls.length === 0, 'a request was made before the refusal');
const listed = (list, name) => list.filter((t) => t.name === name).length;
// The late-atok rows: one bounded, interval-polled wait on the atok itself. Its position after the last goto is
// pinned by the stub (a goto drops the atok) and mutants XW5/XW6, not by an assertion here.
const waitedOnce = (w) => {
  must(w.waits.length === 1, `waitForFunction calls: ${w.waits.length}`);
  const x = w.waits[0];
  must(x.resolved === true, 'the wait condition never resolved (resolved:false)');
  // Bounded, not pinned: a timeout near the measured ~283 ms delay would bring the false {atok:false} back.
  must(Number.isFinite(x.timeout) && x.timeout >= 1000 && x.timeout <= 30000, `wait timeout ${x.timeout} is not in [1000, 30000] ms`);
  must(typeof x.polling === 'number' && x.polling > 0 && x.polling < x.timeout, `wait polling ${x.polling} is not an interval below the timeout`);
  // The condition itself, on fresh pages: false with no atok (a throw counts as false, as Playwright rejects), true with one.
  const holds = (win) => { try { return !!vm.runInContext(`(${x.src})`, vm.createContext({ window: win }))(x.arg === undefined ? undefined : JSON.parse(JSON.stringify(x.arg))); } catch { return false; } };
  must(!holds({}) && !holds({ bootstrap: {} }) && !holds({ bootstrap: { atok: '' } }) && holds({ bootstrap: { atok: 'x' } }),
    'the wait condition is not "window.bootstrap.atok is set"');
};

// ---- p5-mint.js --------------------------------------------------------------------------------------------
const SINK_ANS = 'AnSwErAnSwErAnSwErAnSwErAnSwEr01';
const MINT_P = { owner: 'account', account_id: NA, zone_id: NZ, name: 'cf_api_token_pagerules_read-soleur-20261204',
  zone_groups: ['Page Rules Read'], account_groups: [], expires_on: EXP,
  sink_url: `http://127.0.0.1:41234/AbCdEfGhIjKlMnOpQrStUv#${SINK_ANS}` };
const MINT_A = { ...MINT_P, name: 'cf_api_token_audit-soleur-20261204',
  zone_groups: ['Zone Settings Read', 'DNS Read', 'SSL and Certificates Read', 'Firewall Services Read'],
  account_groups: ['Account Settings Read', 'Notifications Read'] };
const MINT_U = { ...MINT_P, owner: 'user', refuse_ids: ['86aa993e', 'dd6d1427', '5993721f'] };
const ID8 = NEW_FULL.slice(0, 8);
const JS = 'application/json';
const posts = (w) => w.log.filter((l) => l.method === 'POST');
// The token POST went through page.request (the edge refuses an in-page write, 2026-11-28), exactly once, with a
// JSON body, no redirect followed and no throw on a 4xx; its answer was never read as text and was disposed.
const nodeSidePost = (w) => {
  must(!w.log.some((l) => l.method === 'POST' && l.via === 'page'), 'an in-page POST');
  const p = posts(w);
  must(p.length === 1 && p[0].via === 'node' && p[0].ctJson, 'the token POST is not one Node-side JSON POST');
  must(p[0].maxRedirects === 0, `the token POST maxRedirects is ${p[0].maxRedirects}, not 0`);
  must(p[0].failOnStatusCode === false, 'the token POST does not set failOnStatusCode:false');
  must(w.postText === 0, 'the token POST answer was read as text');
  must(w.postDisposed === 1, 'the token POST answer was not disposed');
};
const userLogin = () => makeWorld({ userTokens: OTHER.slice(0, 7).map((id, i) => ({ id, name: `other-${i}`, status: 'active' })) });

row('M1 pagerules mint: one zone policy on the zone key, scope-resolved group (decoy listed first), value to the sink once', async () => {
  const w = makeWorld();
  must(w.groups[0].name === 'Page Rules Read' && w.groups[0].scopes[0] === 'com.cloudflare.api.user', 'instrument: the decoy is not listed first');
  const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(w.gotos[0] === `${DASH}/profile/api-tokens`, 'no goto to /profile/api-tokens first');
  const p = posts(w); must(p.length === 1 && p[0].xatok && p[0].xcss && p[0].path === `/api/v4/accounts/${NA}/tokens`, 'POST count, path or headers');
  nodeSidePost(w);
  const b = JSON.parse(p[0].body);
  must(eq(b.policies, [{ effect: 'allow', permission_groups: [{ id: G.pagerules }], resources: { [ZK]: '*' } }]), 'policies');
  must(b.expires_on === MINT_P.expires_on && b.name === MINT_P.name, 'name/expiry');
  must(w.sinkCalls.length === 1 && w.sinkCalls[0].body === VALUE && w.sinkCalls[0].url === 'http://127.0.0.1:41234/AbCdEfGhIjKlMnOpQrStUv' && w.sinkCalls[0].method === 'POST', 'sink hand-off');
  must(w.sinkCalls[0].maxRedirects === 0, `the sink hand-off maxRedirects is ${w.sinkCalls[0].maxRedirects}, not 0`);
  must(w.sinkCalls[0].ct === 'text/plain' && w.sinkCalls[0].origin === undefined && w.sinkCalls[0].failOnStatusCode === false
    && w.sinkCalls[0].timeout === 15000, 'the sink hand-off content-type, Origin, failOnStatusCode or timeout');
  must(w.sinkDisposed === 1, 'the sink answer was not disposed');
  must(w.deletes.length === 0, 'a delete on the happy path');
});
row('M2 audit mint: zone groups on the zone key, account groups on the account key only', async () => {
  const w = makeWorld();
  const r = await exec('mint', MINT_A, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  const b = JSON.parse(posts(w)[0].body);
  must(b.policies.length === 2, 'two policies');
  must(eq(b.policies[0].resources, { [ZK]: '*' }) && eq(b.policies[0].permission_groups.map((g) => g.id), [G.zonesettings, G.dns, G.ssl, G.fw]), 'zone policy');
  must(eq(b.policies[1].resources, { [AK]: '*' }) && eq(b.policies[1].permission_groups.map((g) => g.id), [G.acctsettings, G.notif]), 'account policy');
});
row('M3 signed out -> {atok:false}, nothing minted', async () => {
  const w = makeWorld({ atok: null });
  const r = await exec('mint', MINT_P, w);
  want(r, { atok: false }); must(posts(w).length === 0 && w.sinkCalls.length === 0, 'minted');
});
row('M4 a missing group name -> {refused:groups, matches:n-1}, nothing minted', async () => {
  const w = makeWorld(); w.groups = w.groups.filter((g) => g.name !== 'Notifications Read');
  const r = await exec('mint', MINT_A, w);
  want(r, { refused: 'groups', matches: 5 }); must(posts(w).length === 0, 'minted');
});
row('M5 an ambiguous zone-scoped name -> refused groups', async () => {
  const w = makeWorld(); w.groups.push({ id: gid('pagerules-2'), name: 'Page Rules Read', scopes: ['com.cloudflare.api.account.zone'] });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'groups', matches: 0 }); must(posts(w).length === 0, 'minted');
});
row('M6 one token per exact name: a token already carrying the name -> {refused:name-exists}, nothing minted', async () => {
  const w = makeWorld(); const twin = `bb${hex(15)}`; SENTINELS.push(twin);
  w.acctTokens.push({ id: twin, name: MINT_P.name, status: 'active' });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'name-exists', matches: 1 }); must(posts(w).length === 0, 'minted');
});
row('M6b one token per exact name: the same key with another date suffix does not block the mint', async () => {
  const w = makeWorld(); const prior = `bc${hex(15)}`; SENTINELS.push(prior);
  w.acctTokens.push({ id: prior, name: 'cf_api_token_pagerules_read-soleur-20261101', status: 'active' });
  const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
});
row('M6c no total_count, two pages, the same-name token on page 2 -> {refused:name-exists}', async () => {
  const w = makeWorld({ noTotal: true }); const twin = `bd${hex(15)}`; SENTINELS.push(twin);
  w.acctTokens.push({ id: twin, name: MINT_P.name, status: 'active' });
  must(w.acctTokens.length === 7 && w.acctTokens.findIndex((t) => t.id === twin) >= w.pageCap, 'instrument: the twin is not on page 2');
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'name-exists', matches: 1 });
  must(w.log.filter((l) => l.path === `/api/v4/accounts/${NA}/tokens` && l.method === 'GET').length === 2, 'did not read page 2');
  must(posts(w).length === 0, 'minted');
});
row('M6d a list that never ends within 20 pages -> {refused:listing}, nothing minted', async () => {
  const w = makeWorld({ endless: true });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'listing' }); must(posts(w).length === 0, 'minted');
});
const READBACK_OK = { refused: 'readback', id8: ID8, status: 200, contentType: JS, matches: 0, success: true };
const readbackRow = (tag, why, mutate, args = MINT_P) => row(`M7${tag} read-back fails (${why}) -> new token deleted, sink never called`, async () => {
  const w = makeWorld({ mutateStored: mutate });
  const r = await exec('mint', args, w);
  want(r, READBACK_OK);
  must(w.sinkCalls.length === 0, 'the value reached the sink');
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/accounts/${NA}/tokens/${NEW_FULL}`, 'cleanup DELETE');
  must(!w.acctTokens.some((t) => t.id === NEW_FULL), 'token still listed');
});
readbackRow('a', 'zone group on the account-wide key', (t) => { t.policies[0].resources = { [AK]: '*' }; });
readbackRow('b', 'an extra group', (t) => { t.policies[0].permission_groups.push({ id: G.dnsedit }); });
readbackRow('c', 'effect deny', (t) => { t.policies[0].effect = 'deny'; });
readbackRow('d', 'a non-"*" resource value', (t) => { t.policies[0].resources = { [ZK]: { x: '*' } }; });
readbackRow('e', 'expiry drift', (t) => { t.expires_on = isoDays(61); });
readbackRow('f', 'a wildcard key', (t) => { t.policies[0].resources = { 'com.cloudflare.api.account.zone.*': '*' }; });
readbackRow('g', 'an account group missing', (t) => { t.policies[1].permission_groups.pop(); }, MINT_A);
readbackRow('h', 'name drift', (t) => { t.name = 'cf_api_token_pagerules_read-soleur-20991231'; });
readbackRow('i', 'the zone key names another 32-hex zone', (t) => { t.policies[0].resources = { [`com.cloudflare.api.account.zone.${'ab'.repeat(16)}`]: '*' }; });
readbackRow('j', 'the account key names another account, value "*"', (t) => { t.policies[1].resources = { [`com.cloudflare.api.account.${'cd'.repeat(16)}`]: '*' }; }, MINT_A);
readbackRow('k', 'status not active', (t) => { t.status = 'disabled'; });
const sinkRow = (tag, why, mode) => row(`M${tag} sink ${why} -> new token deleted, {refused:sink}`, async () => {
  const w = makeWorld({ sinkMode: mode });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'sink', id8: ID8, status: 200, contentType: JS, matches: 0, success: true });
  must(w.deletes.length === 1 && !w.acctTokens.some((t) => t.id === NEW_FULL), 'cleanup DELETE');
  if (mode !== 'down') must(w.sinkDisposed === 1, 'the sink answer was not disposed');
  must(w.delDisposed === w.deletes.length, `the cleanup DELETE answers were not disposed (${w.delDisposed}/${w.deletes.length})`);
});
sinkRow('8', 'down', 'down');
sinkRow('9', 'refuses (403)', 'refuse');
sinkRow('9b', 'answers 200 without the printed answer', 'notok');
sinkRow('9d', 'answers 200 "ok", not the printed answer (a process that rebound the port)', 'wrong');
row('M9c the sink answers 307 to another 127.0.0.1 listener -> {refused:sink}, no second request, token deleted', async () => {
  const hitsB = [];
  const B = http.createServer((q, s) => { hitsB.push(q.method); q.resume(); s.writeHead(200, { 'content-type': 'text/plain' }); s.end(SINK_ANS); });
  await new Promise((res) => B.listen(0, '127.0.0.1', res));
  const hitsA = [];
  const A = http.createServer((q, s) => { hitsA.push(q.method); q.resume(); s.writeHead(307, { location: `http://127.0.0.1:${B.address().port}/BbBbBbBbBbBbBbBbBbBbBb` }); s.end(SINK_ANS); });
  await new Promise((res) => A.listen(0, '127.0.0.1', res));
  try {
    const w = makeWorld({ sinkMode: 'real' });
    const r = await exec('mint', { ...MINT_P, sink_url: `http://127.0.0.1:${A.address().port}/AaAaAaAaAaAaAaAaAaAaAa#${SINK_ANS}` }, w);
    want(r, { refused: 'sink', id8: ID8, status: 200, contentType: JS, matches: 0, success: true });
    must(hitsA.length === 1, `first listener hits ${hitsA.length}`);
    must(hitsB.length === 0, 'the redirect carried the value to a second listener');
    must(w.sinkDisposed === 1, 'the 307 answer was not disposed');
    must(w.deletes.length === 1, 'cleanup DELETE');
  } finally { A.close(); B.close(); }
});
row('M10 the POST answers a JSON 403 and stores nothing -> {refused:mint, status:403}, re-list clean, no DELETE', async () => {
  const w = makeWorld({ mintResp: () => json(403, { success: false, errors: [{ code: 9109 }] }) });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'mint', status: 403, contentType: JS, matches: 0, success: true });
  const i = w.log.findIndex((l) => l.method === 'POST');
  must(w.log.slice(i + 1).some((l) => l.method === 'GET' && l.path === `/api/v4/accounts/${NA}/tokens`), 'no re-list after the POST');
  must(w.deletes.length === 0 && w.sinkCalls.length === 0, 'cleanup DELETE or sink');
  nodeSidePost(w);
});
row('M10b the Node-side POST answers an HTML 403 (the edge refusal, measured in-page 2026-11-28) -> {refused:mint, 403 text/html}, re-list clean', async () => {
  const w = makeWorld({ mintResp: () => html(403) });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'mint', status: 403, contentType: 'text/html', matches: 0, success: true });
  must(w.deletes.length === 0 && w.sinkCalls.length === 0, 'cleanup DELETE or sink');
  nodeSidePost(w);
});
row('M19 the atok is gone just before the POST -> {atok:false}, no POST sent', async () => {
  const w = makeWorld({ onList: (x, last) => { if (last) x.win.bootstrap = {}; } });
  const r = await exec('mint', MINT_P, w);
  want(r, { atok: false }); must(posts(w).length === 0 && w.deletes.length === 0 && w.sinkCalls.length === 0, 'a POST, DELETE or sink call');
});
row('M11 a POST that stores the token but answers no value -> {refused:mint-shape}, deleted by name', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); return json(200, { success: true, result: { id: NEW_FULL, name: MINT_P.name } }); } });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'mint-shape', id8: ID8, status: 200, contentType: JS, matches: 0, success: true });
  must(w.deletes.length === 1 && w.sinkCalls.length === 0 && listed(w.acctTokens, MINT_P.name) === 0, 'cleanup');
});
row('M12 a throw after the mint -> {error:e.name, id8,...} and the token deleted', async () => {
  const w = makeWorld({ throwOnReadback: true });
  const r = await exec('mint', MINT_P, w);
  want(r, { error: 'TypeError', id8: ID8, status: 200, contentType: JS, matches: 0, success: true });
  must(w.deletes.length === 1 && w.sinkCalls.length === 0, 'cleanup');
});
row('M13 a page off dash.cloudflare.com -> {refused:origin}', async () => {
  const w = makeWorld({ origin: 'https://evil.example' });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'origin' }); must(posts(w).length === 0, 'minted');
});
const badArgs = [['account_id', { account_id: 'xyz' }], ['zone_id', { zone_id: 'not-a-zone' }], ['name', { name: 'soleur-pagerules' }],
  ['zone_groups', { zone_groups: ['DNS Write'] }], ['zone_groups', { zone_groups: [] }],
  ['account_groups', { account_groups: ['Account Settings Read', 'Account Settings Read'] }],
  ['expires_on', { expires_on: '2027-02-20' }], ['sink_url', { sink_url: `http://10.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv#${SINK_ANS}` }],
  ['sink_url', { sink_url: `https://127.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv#${SINK_ANS}` }],
  ['sink_url', { sink_url: 'http://127.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv' }], ['sink_url', { sink_url: 'http://127.0.0.1:4000/AbCdEfGhIjKlMnOpQrStUv#short' }], ['owner', { owner: undefined }], ['owner', { owner: 'zone' }],
  ['refuse_ids', { refuse_ids: ['86aa993e'] }], ['refuse_ids', { owner: 'user' }], ['refuse_ids', { owner: 'user', refuse_ids: [] }],
  ['refuse_ids', { owner: 'user', refuse_ids: ['86AA993E'] }], ['unknown', { refuseids: ['86aa993e'] }]];
badArgs.forEach(([field, over], i) => {
  row(`M14${String.fromCharCode(97 + i)} bad ${field} ${JSON.stringify(over).slice(0, 40)} -> {refused:args:${field}} before any request`, async () => {
    const w = makeWorld();
    const args = JSON.parse(JSON.stringify({ ...MINT_P, ...over }));
    const r = await exec('mint', args, w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});
row('M15 args not an object -> {refused:args:object}', async () => {
  const w = makeWorld(); const r = await exec('mint', null, w);
  want(r, { refused: 'args:object' }); nothingSent(w);
});
row('M16a the cleanup DELETE answers HTML 403 -> success:false, token still listed, sink never called', async () => {
  const w = makeWorld({ mutateStored: (t) => { t.policies[0].effect = 'deny'; }, deleteResp: (reply) => reply(403, 'text/html', '<html>no</html>') });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'readback', id8: ID8, status: 200, contentType: JS, del_status: 403, del_contentType: 'text/html', matches: 1, success: false });
  must(listed(w.acctTokens, MINT_P.name) === 1 && w.sinkCalls.length === 0, 'token gone or sink called');
});
row('M16b the cleanup DELETE answers JSON 403 -> success:false, token still listed, sink never called', async () => {
  const w = makeWorld({ mutateStored: (t) => { t.policies[0].effect = 'deny'; }, deleteResp: (reply) => reply(403, 'application/json', '{"success":false,"errors":[{"code":9109}]}') });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'readback', id8: ID8, status: 200, contentType: JS, del_status: 403, del_contentType: JS, matches: 1, success: false });
  must(listed(w.acctTokens, MINT_P.name) === 1 && w.sinkCalls.length === 0, 'token gone or sink called');
});
row('M16c the POST stores the token and answers 200 non-JSON -> {refused:mint}, the cleanup by name deletes it', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); return new Response('<html>ok</html>', { status: 200, headers: { 'content-type': 'text/html' } }); } });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'mint', status: 200, contentType: 'text/html', matches: 0, success: true });
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/accounts/${NA}/tokens/${NEW_FULL}` && listed(w.acctTokens, MINT_P.name) === 0, 'cleanup by name');
  must(w.sinkCalls.length === 0, 'sink called');
});
row('M16d the POST stores the token and then throws -> {error:TypeError}, the cleanup by name deletes it', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); throw new TypeError('network'); } });
  const r = await exec('mint', MINT_P, w);
  want(r, { error: 'TypeError', matches: 0, success: true });
  must(w.deletes.length === 1 && listed(w.acctTokens, MINT_P.name) === 0 && w.sinkCalls.length === 0, 'cleanup by name');
});
row('M16e the POST stores the token but answers an id that is not 32-hex -> {refused:mint-shape}, deleted by name', async () => {
  const w = makeWorld({ mintResp: (create) => { create(); return json(200, { success: true, result: { id: 'not-an-id', name: MINT_P.name, value: VALUE } }); } });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'mint-shape', status: 200, contentType: JS, matches: 0, success: true });
  must(w.deletes.length === 1 && listed(w.acctTokens, MINT_P.name) === 0 && w.sinkCalls.length === 0, 'cleanup by name');
});
row('M16f the atok is gone at cleanup -> success:false (never an absent key), nothing deleted', async () => {
  const w = makeWorld({ mutateStored: (t) => { t.policies[0].effect = 'deny'; }, onGetToken: (x) => { x.win.bootstrap = {}; } });
  const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'readback', id8: ID8, status: 200, contentType: JS, success: false });
  must(w.deletes.length === 0 && w.sinkCalls.length === 0, 'delete or sink');
});
row('M17 expires_on 29 days out -> {refused:args:expires_on} before any request', async () => {
  const w = makeWorld(); const r = await exec('mint', { ...MINT_P, expires_on: isoDays(29) }, w);
  want(r, { refused: 'args:expires_on' }); nothingSent(w);
});
row('M17b expires_on 31 days out is accepted', async () => {
  const w = makeWorld(); const r = await exec('mint', { ...MINT_P, expires_on: isoDays(31) }, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
});
row('M18a owner user: list, POST, read-back at /user/tokens; account groups keep the account key', async () => {
  const w = userLogin();
  const r = await exec('mint', { ...MINT_A, owner: 'user', refuse_ids: MINT_U.refuse_ids }, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  const p = posts(w); must(p.length === 1 && p[0].path === '/api/v4/user/tokens', 'POST path');
  nodeSidePost(w);
  must(w.userTokens.some((t) => t.id === NEW_FULL) && !w.acctTokens.some((t) => t.id === NEW_FULL), 'stored under the wrong owner');
  must(w.log.some((l) => l.method === 'GET' && l.path === `/api/v4/user/tokens/${NEW_FULL}`), 'no user read-back');
  must(!w.log.some((l) => l.path === `/api/v4/accounts/${NA}/tokens` || l.path.startsWith(`/api/v4/accounts/${NA}/tokens/${ID8}`)), 'touched the account token endpoints');
});
row('M18b owner user signed in as the old owner (a listed id starts with a refuse_ids pin) -> {refused:old-owner-login}', async () => {
  const w = makeWorld();
  const r = await exec('mint', MINT_U, w);
  want(r, { refused: 'old-owner-login', matches: 1 }); must(posts(w).length === 0, 'minted');
});
row('M18c owner user read-back failure -> the cleanup deletes on /user/tokens', async () => {
  const w = userLogin(); w.mutateStored = (t) => { t.policies[0].effect = 'deny'; };
  const r = await exec('mint', MINT_U, w);
  want(r, READBACK_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/user/tokens/${NEW_FULL}` && listed(w.userTokens, MINT_P.name) === 0, 'user cleanup');
});

row('M18d owner user, the group only in the user list -> minted, the account group list never read', async () => {
  const w = userLogin(); w.userGroups = w.groups; w.groups = w.groups.filter((g) => g.name !== 'Page Rules Read');
  const r = await exec('mint', MINT_U, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(!w.log.some((l) => l.path === `/api/v4/accounts/${NA}/tokens/permission_groups`), 'read the account group list');
});
row('M18e owner account, the group only in the account list -> minted, the user group list never read', async () => {
  const w = makeWorld({ userGroups: [] });
  const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(!w.log.some((l) => l.path.startsWith('/api/v4/user/')), 'read a user endpoint');
});
row('M20a owner user, an empty token list -> {refused:listing}, nothing minted', async () => {
  const w = makeWorld({ userTokens: [] });
  const r = await exec('mint', MINT_U, w);
  want(r, { refused: 'listing' }); must(posts(w).length === 0, 'minted');
});
row('M20b owner user, a listed row without a string id -> {refused:listing}, nothing minted', async () => {
  for (const [tag, bad] of [['no id', { name: 'x', status: 'active' }], ['a numeric id', { id: 86, name: 'x' }], ['null', null]]) {
    const w = userLogin(); w.userTokens.push(bad);
    const r = await exec('mint', MINT_U, w);
    must(eq(r, { refused: 'listing' }), `${tag}: want {"refused":"listing"} got ${canon(r)}`); must(posts(w).length === 0, 'minted');
  }
});
row('M20c owner account, an empty token list -> minted', async () => {
  const w = makeWorld({ acctTokens: [] });
  const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
});

// ---- p5-revoke.js ------------------------------------------------------------------------------------------
row('N1 no body calls a bare global fetch Node-side (the @playwright/mcp 0.0.78 run context has none): a trap fetch on the run context is never called on the mint, revoke and read happy paths', async () => {
  const wm = makeWorld({ fetchTrap: true }); const rm = await exec('mint', MINT_P, wm);
  must(wm.bareFetch === 0, `mint called a bare global fetch ${wm.bareFetch} time(s)`);
  want(rm, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(wm.sinkCalls.length === 1, 'the mint did not hand the value to the sink');
  const wr = withLive(makeWorld({ fetchTrap: true })); const rr = await exec('revoke', REV, wr);
  must(wr.bareFetch === 0, `revoke called a bare global fetch ${wr.bareFetch} time(s)`);
  want(rr, DEL_OK);
  const wd = makeWorld({ fetchTrap: true }); const rd = await exec('read', { what: 'groups', scope: 'account', acct: NA }, wd);
  must(wd.bareFetch === 0, `read called a bare global fetch ${wd.bareFetch} time(s)`);
  must(rd.success === true, `read ${JSON.stringify(rd)}`);
});
[['', 'post'], ['b', 'delete'], ['c', 'fetch'], ['d', '_innerFetch']].forEach(([tag, k]) => {
  row(`T1${tag} an own page.request.${k} (an earlier run_code call patched it) -> {refused:tampered} before any request`, async () => {
    const w = makeWorld({ tamper: `own-${k}` }); const r = await exec('mint', MINT_P, w);
    want(r, { refused: 'tampered' }); nothingSent(w);
  });
});
row('T2 page.request is not the context request -> {refused:tampered} before any request', async () => {
  const w = makeWorld({ tamper: 'swap' }); const r = await exec('mint', MINT_P, w);
  want(r, { refused: 'tampered' }); nothingSent(w);
});
row('T3 a trace an earlier call started is stopped before the first request, and the mint still runs', async () => {
  const w = makeWorld({ tracing: true }); const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(w.traceStops.length === 1 && w.traceStops[0] === 0 && w.tracing === false, `trace stops ${JSON.stringify(w.traceStops)}`);
});
const REV = { pin: PIN_P, old_id: PIN_P, new_id: ID8, new_name: 'cf_api_token_pagerules_read-soleur-20261204', scope: 'user' };
const REV_A = { pin: 'dd6d1427', old_id: 'dd6d1427', new_id: ID8, new_name: 'cf_api_token_audit-soleur-20270215', scope: 'account', account_id: NA };
const DEL_OK = { status: 200, contentType: JS, success: true };
const withLive = (w, list = 'userTokens', name = REV.new_name, status = 'active') => { w[list].push({ id: NEW_FULL, name, status }); return w; };
const withLiveA = (w, name = REV_A.new_name) => withLive(w, 'acctTokens', name);
row('R1 user-scope revoke over paged lists: Node-side DELETE of the one prefix match with both headers', async () => {
  const w = withLive(makeWorld());
  const r = await exec('revoke', REV, w);
  want(r, DEL_OK);
  must(w.gotos[0] === `${DASH}/profile/api-tokens`, 'no goto first');
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/user/tokens/${OLD_P}`, `delete ${JSON.stringify(w.deletes.map((d) => d.okHdr))}`);
  must(w.log.filter((l) => l.path === '/api/v4/user/tokens').length === 2, 'did not page through the list');
  must(!w.log.some((l) => l.method === 'DELETE'), 'an in-page DELETE');
  const d = w.deletes[0];
  must(d.maxRedirects === 0 && d.failOnStatusCode === false && d.timeout === 30000,
    `DELETE options maxRedirects=${d.maxRedirects} failOnStatusCode=${d.failOnStatusCode} timeout=${d.timeout}`);
  must(w.delDisposed === 1, `DELETE answers disposed: ${w.delDisposed}`);
});
row('R1b no total_count, the target on page 2 -> found and deleted', async () => {
  const w = withLive(makeWorld({ noTotal: true }));
  must(w.userTokens.findIndex((t) => t.id === OLD_P) >= w.pageCap, 'instrument: the target is not on page 2');
  const r = await exec('revoke', REV, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/user/tokens/${OLD_P}`, 'delete');
});
row('R1c a list that never ends within 20 pages -> {refused:listing}, nothing deleted', async () => {
  const w = makeWorld({ endless: true });
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'listing' }); must(w.deletes.length === 0, 'deleted');
});
row('R2 pin != old_id -> {refused:pin} before any request', async () => {
  const w = makeWorld(); const r = await exec('revoke', { ...REV, pin: 'dd6d1427' }, w);
  want(r, { refused: 'pin' }); nothingSent(w);
});
row('R3 old_id == new_id -> {refused:same-id} before any request', async () => {
  const w = makeWorld(); const r = await exec('revoke', { ...REV, new_id: PIN_P }, w);
  want(r, { refused: 'same-id' }); nothingSent(w);
});
row('R4 the match carries the new token name -> {refused:name}, nothing deleted', async () => {
  const w = makeWorld(); w.userTokens.find((t) => t.id === OLD_P).name = REV.new_name;
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'name' }); must(w.deletes.length === 0, 'deleted');
});
row('R4b the name match ignores case and spacing', async () => {
  const w = makeWorld(); w.userTokens.find((t) => t.id === OLD_P).name = `  ${REV.new_name.toUpperCase()} `;
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'name' }); must(w.deletes.length === 0, 'deleted');
});
row('R4c the target is another key\'s token, an earlier date -> {refused:old-name}, nothing deleted', async () => {
  const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = 'cf_api_token_dns_read-soleur-20261101';
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'old-name' }); must(w.deletes.length === 0, 'deleted');
});
row('R5 zero prefix matches -> {matches:0}', async () => {
  const w = makeWorld(); w.userTokens = w.userTokens.filter((t) => t.id !== OLD_P);
  const r = await exec('revoke', REV, w);
  want(r, { matches: 0 }); must(w.deletes.length === 0, 'deleted');
});
row('R5b two prefix matches -> {matches:2}', async () => {
  const w = makeWorld(); const twin = `${PIN_P}${hex(12)}`; SENTINELS.push(twin); w.userTokens.push({ id: twin, name: 'twin' });
  const r = await exec('revoke', REV, w);
  want(r, { matches: 2 }); must(w.deletes.length === 0, 'deleted');
});
row('R6 signed out -> {atok:false}', async () => {
  const w = makeWorld({ atok: null }); const r = await exec('revoke', REV, w);
  want(r, { atok: false }); must(w.deletes.length === 0, 'deleted');
});
row('R7 account scope with the live replacement listed: lists and deletes on /accounts/<acct>/tokens only', async () => {
  const w = withLiveA(makeWorld());
  const r = await exec('revoke', REV_A, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/accounts/${NA}/tokens/${OLD_A}`, 'account delete path');
  must(!w.log.some((l) => l.path === '/api/v4/user/tokens'), 'read the user list');
});
row('R7b account scope, no token starts with new_id -> {refused:new-token}, nothing deleted', async () => {
  const w = makeWorld(); const r = await exec('revoke', REV_A, w);
  want(r, { refused: 'new-token' }); must(w.deletes.length === 0, 'deleted');
});
row('R7c account scope, the new_id token carries another name -> {refused:new-token}', async () => {
  const w = withLiveA(makeWorld(), 'cf_api_token_audit-soleur-20991231'); const r = await exec('revoke', REV_A, w);
  want(r, { refused: 'new-token' }); must(w.deletes.length === 0, 'deleted');
});
row('R7d account scope, two tokens start with new_id -> {refused:new-token}', async () => {
  const w = withLiveA(makeWorld()); const twin = `${ID8}${hex(12)}`; SENTINELS.push(twin);
  w.acctTokens.push({ id: twin, name: REV_A.new_name, status: 'active' });
  const r = await exec('revoke', REV_A, w);
  want(r, { refused: 'new-token' }); must(w.deletes.length === 0, 'deleted');
});
row('R7e an inactive twin starting with new_id still counts -> {refused:new-token}', async () => {
  const w = withLiveA(makeWorld()); const twin = `${ID8}${hex(12)}`; SENTINELS.push(twin);
  w.acctTokens.push({ id: twin, name: REV_A.new_name, status: 'disabled' });
  const r = await exec('revoke', REV_A, w);
  want(r, { refused: 'new-token' }); must(w.deletes.length === 0, 'deleted');
});
[['scope', { scope: 'zone' }, 'args:scope'], ['account_id missing', { scope: 'account' }, 'args:account_id'],
  ['account_id with user', { account_id: NA }, 'args:account_id'], ['pin', { pin: '86AA993E' }, 'args:pin'],
  ['old_id', { old_id: '86aa993e00' }, 'args:old_id'], ['new_id', { new_id: '' }, 'args:new_id'], ['new_name', { new_name: 'x' }, 'args:new_name'],
  ['mode', { mode: 'purge' }, 'args:mode'], ['unknown key', { force: true }, 'args:unknown'],
  ['retire_name in revoke mode', { retire_name: REV.new_name }, 'args:retire_name']].forEach(([tag, over, w8], i) => {
  row(`R8${String.fromCharCode(97 + i)} bad ${tag} -> {refused:${w8}} before any request`, async () => {
    const w = makeWorld(); const r = await exec('revoke', { ...REV, ...over }, w);
    want(r, { refused: w8 }); nothingSent(w);
  });
});
row('R8u user scope, a same-key earlier token, no listed replacement -> {refused:new-token}, nothing deleted', async () => {
  const w = makeWorld(); const id = `ab000001${hex(12)}`; SENTINELS.push(id);
  w.userTokens.push({ id, name: 'cf_api_token_pagerules_read-soleur-20261102', status: 'active' });
  const r = await exec('revoke', { ...REV, pin: 'ab000001', old_id: 'ab000001' }, w);
  want(r, { refused: 'new-token' }); must(w.deletes.length === 0, 'deleted');
});
row('R8v mode "revoke" spelled out behaves as the default', async () => {
  const w = withLive(makeWorld()); const r = await exec('revoke', { ...REV, mode: 'revoke' }, w);
  want(r, DEL_OK);
});
row('R9 the list answers 403 -> {status:403, success:false}', async () => {
  const w = makeWorld({ listFail: true }); const r = await exec('revoke', REV, w);
  want(r, { status: 403, contentType: JS, success: false }); must(w.deletes.length === 0, 'deleted');
});
row('R10 the DELETE answers a JSON 403 -> {status:403, success:false}', async () => {
  const w = withLive(makeWorld({ deleteResp: (reply) => reply(403, 'application/json', '{"success":false,"errors":[{"code":9109}]}') }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 403, contentType: JS, success: false });
});
row('R11 the DELETE answers HTML -> {contentType:text/html, success:false}', async () => {
  const w = withLive(makeWorld({ deleteResp: (reply) => reply(403, 'text/html', '<html>no</html>') }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 403, contentType: 'text/html', success: false });
});
row('R12 a page off dash.cloudflare.com -> {refused:origin}', async () => {
  const w = makeWorld({ origin: 'https://evil.example' }); const r = await exec('revoke', REV, w);
  want(r, { refused: 'origin' }); must(w.deletes.length === 0, 'deleted');
});
row('R14a user scope, an ANALYTICS pair -> the older token deleted', async () => {
  const w = withLive(makeWorld(), 'userTokens', 'cf_api_token_analytics_read-soleur-20270215');
  const id = `ab000002${hex(12)}`; SENTINELS.push(id);
  w.userTokens.push({ id, name: 'cf_api_token_analytics_read-soleur-20261128', status: 'active' });
  const r = await exec('revoke', { ...REV, pin: 'ab000002', old_id: 'ab000002', new_name: 'cf_api_token_analytics_read-soleur-20270215' }, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/user/tokens/${id}`, 'delete');
});
row('R14b the target carries a later date than the replacement -> {refused:old-name}, nothing deleted', async () => {
  const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = 'cf_api_token_pagerules_read-soleur-20261205';
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'old-name' }); must(w.deletes.length === 0, 'deleted');
});
row('R14c a target name outside the <key>-soleur-<YYYYMMDD> form -> {refused:old-name}, nothing deleted', async () => {
  for (const name of ['soleur-pagerules-read', 'cf_api_token_pagerules_read-soleur-20261101x', 'x-cf_api_token_pagerules_read-soleur-20261101']) {
    const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = name;
    const r = await exec('revoke', REV, w);
    must(eq(r, { refused: 'old-name' }), `${name}: want {"refused":"old-name"} got ${canon(r)}`); must(w.deletes.length === 0, 'deleted');
  }
});
row('R14d account scope, the target is another key\'s token -> {refused:old-name}, nothing deleted', async () => {
  const w = withLiveA(makeWorld()); w.acctTokens.find((t) => t.id === OLD_A).name = 'cf_api_token_dns_read-soleur-20261101';
  const r = await exec('revoke', REV_A, w);
  want(r, { refused: 'old-name' }); must(w.deletes.length === 0, 'deleted');
});
row('R14e the listed replacement is not active, or the list carries no status -> {refused:new-token}, nothing deleted', async () => {
  for (const status of ['disabled', 'expired', null]) {
    const w = withLive(makeWorld(), 'userTokens', REV.new_name, status);
    if (status === null) delete w.userTokens.at(-1).status;
    const r = await exec('revoke', REV, w);
    must(eq(r, { refused: 'new-token' }), `status ${status}: want {"refused":"new-token"} got ${canon(r)}`); must(w.deletes.length === 0, 'deleted');
  }
});
row('R14f the target is another key with a same-length, shorter or longer name -> {refused:old-name}, nothing deleted', async () => {
  for (const key of ['cf_api_token_pagerules_edit', 'cf_api_token_pagerules', 'cf_api_token_pagerules_read_x']) {
    const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = `${key}-soleur-20261101`;
    const r = await exec('revoke', REV, w);
    must(eq(r, { refused: 'old-name' }), `${key}: want {"refused":"old-name"} got ${canon(r)}`); must(w.deletes.length === 0, 'deleted');
  }
});
row('R14g the target is the same key\'s token of an earlier day of the same month -> deleted', async () => {
  const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = 'cf_api_token_pagerules_read-soleur-20261203';
  const r = await exec('revoke', REV, w);
  want(r, DEL_OK);
});
row('R14h the target name is not a string (an array that prints as one) -> {refused:old-name}, nothing deleted', async () => {
  const w = withLive(makeWorld()); w.userTokens.find((t) => t.id === OLD_P).name = ['cf_api_token_pagerules_read-soleur-20261101'];
  const r = await exec('revoke', REV, w);
  want(r, { refused: 'old-name' }); must(w.deletes.length === 0, 'deleted');
});
[['a', 'an own page.request.post', 'own-post'], ['b', 'an own page.request.delete', 'own-delete'],
  ['c', 'a page.request that is not the context request', 'swap'], ['g', 'an own page.request.fetch', 'own-fetch'],
  ['h', 'an own page.request._innerFetch', 'own-_innerFetch']].forEach(([tag, why, tamper]) => {
  row(`R15${tag} ${why} -> {refused:tampered} before any request`, async () => {
    const w = withLive(makeWorld({ tamper })); const r = await exec('revoke', REV, w);
    want(r, { refused: 'tampered' }); nothingSent(w);
  });
});
row('R15d a trace an earlier call started is stopped before the first request, and the revoke still runs', async () => {
  const w = withLive(makeWorld({ tracing: true })); const r = await exec('revoke', REV, w);
  want(r, DEL_OK);
  must(w.traceStops.length === 1 && w.traceStops[0] === 0 && w.tracing === false, `trace stops ${JSON.stringify(w.traceStops)}`);
});
row('R15e the DELETE answers 307 -> not followed, {status:307, success:false}', async () => {
  const w = withLive(makeWorld({ delRedirect: true })); const r = await exec('revoke', REV, w);
  want(r, { status: 307, contentType: JS, success: false });
  must(w.deletes.length === 1, 'the redirect was followed');
});
row('R15f the DELETE throws (a timeout) -> {error:TimeoutError}', async () => {
  const w = withLive(makeWorld({ deleteResp: () => { const e = new Error('timeout'); e.name = 'TimeoutError'; throw e; } }));
  const r = await exec('revoke', REV, w);
  want(r, { error: 'TimeoutError' });
});
row('R16a the DELETE answers 200 with success:false -> {status:200, success:false}', async () => {
  const w = withLive(makeWorld({ deleteResp: (reply) => reply(200, 'application/json', '{"success":false}') }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 200, contentType: JS, success: false });
});
row('R16b the list answers 200 with success:false -> {status:200, success:false}, nothing deleted', async () => {
  const w = withLive(makeWorld({ listResp: (list) => json(200, { success: false, result: list }) }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 200, contentType: JS, success: false }); must(w.deletes.length === 0, 'deleted');
});
row('R16c the list answers 500 with success:true -> {status:500, success:false}, nothing deleted', async () => {
  const w = withLive(makeWorld({ listResp: (list) => json(500, { success: true, result: list }) }));
  const r = await exec('revoke', REV, w);
  want(r, { status: 500, contentType: JS, success: false }); must(w.deletes.length === 0, 'deleted');
});
row('R16d a null row, or a row without an id, in the list is skipped: the one match deleted', async () => {
  for (const [tag, odd] of [['null', null], ['no id', { name: 'x', status: 'active' }]]) {
    const w = withLive(makeWorld()); w.userTokens.unshift(odd);
    const r = await exec('revoke', REV, w);
    must(eq(r, DEL_OK), `${tag}: want ${canon(DEL_OK)} got ${canon(r)}`);
    must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/user/tokens/${OLD_P}`, `${tag}: delete`);
  }
});
// retire mode (D8): the bad NEW token, by id8 and exact name.
const RET = { mode: 'retire', pin: ID8, old_id: PIN_P, retire_name: 'cf_api_token_pagerules_read-soleur-20261204', scope: 'user' };
const withBad = (w, list = 'userTokens', name = RET.retire_name) => { w[list].push({ id: NEW_FULL, name, status: 'active' }); return w; };
row('R13a retire, user scope: deletes the one token with that id8 and exact name on /user/tokens', async () => {
  const w = withBad(makeWorld()); const r = await exec('revoke', RET, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/user/tokens/${NEW_FULL}`, 'retire delete');
});
row('R13b retire, account scope: deletes on /accounts/<acct>/tokens', async () => {
  const name = 'cf_api_token_audit-soleur-20261204'; const w = withBad(makeWorld(), 'acctTokens', name);
  const r = await exec('revoke', { ...RET, old_id: 'dd6d1427', retire_name: name, scope: 'account', account_id: NA }, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/accounts/${NA}/tokens/${NEW_FULL}`, 'retire delete');
});
row('R13c retire, the token name differs from retire_name (exact match) -> {refused:retire-name}', async () => {
  const w = withBad(makeWorld(), 'userTokens', RET.retire_name.toUpperCase()); const r = await exec('revoke', RET, w);
  want(r, { refused: 'retire-name' }); must(w.deletes.length === 0, 'deleted');
});
row('R13d retire, pin equals old_id -> {refused:old-pin} before any request', async () => {
  const w = withBad(makeWorld()); const r = await exec('revoke', { ...RET, old_id: ID8 }, w);
  want(r, { refused: 'old-pin' }); nothingSent(w);
});
row('R13e retire, zero prefix matches -> {matches:0}', async () => {
  const w = makeWorld(); const r = await exec('revoke', RET, w);
  want(r, { matches: 0 }); must(w.deletes.length === 0, 'deleted');
});
row('R13n retire, two prefix matches -> {matches:2}', async () => {
  const w = withBad(makeWorld()); const twin = `${ID8}${hex(12)}`; SENTINELS.push(twin);
  w.userTokens.push({ id: twin, name: RET.retire_name, status: 'active' });
  const r = await exec('revoke', RET, w);
  want(r, { matches: 2 }); must(w.deletes.length === 0, 'deleted');
});
[['old_id', { old_id: undefined }], ['old_id', { old_id: '86AA993E' }], ['new_id', { new_id: ID8 }], ['new_name', { new_name: RET.retire_name }],
  ['retire_name', { retire_name: undefined }], ['retire_name', { retire_name: 'soleur-x' }]].forEach(([field, over], i) => {
  row(`R13f${String.fromCharCode(97 + i)} retire with bad ${field} -> {refused:args:${field}} before any request`, async () => {
    const w = makeWorld(); const r = await exec('revoke', JSON.parse(JSON.stringify({ ...RET, ...over })), w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});

// old_id must be listed as the key's one live, no-later token. OLD_T: the old token in the list.
const OLD_T = (w) => w.userTokens.find((t) => t.id === OLD_P);
const oldPinRow = (tag, why, cases) => row(`R13${tag} retire, old_id ${why} -> {refused:old-pin}, nothing deleted`, async () => {
  for (const [label, edit] of cases) {
    const w = withBad(makeWorld()); edit(w);
    const r = await exec('revoke', RET, w);
    must(eq(r, { refused: 'old-pin' }), `${label}: want {"refused":"old-pin"} got ${canon(r)}`); must(w.deletes.length === 0, 'deleted');
  }
});
const named = (name) => [JSON.stringify(name), (w) => { OLD_T(w).name = name; }];
oldPinRow('g', 'is not listed', [['dead', (w) => { w.userTokens = w.userTokens.filter((t) => t.id !== OLD_P); }]]);
oldPinRow('h', 'is another key\'s token', ['cf_api_token_dns_read', 'cf_api_token_pagerules_edit', 'cf_api_token_pagerules', 'cf_api_token_pagerules_read_x']
  .map((k) => named(`${k}-soleur-20261101`)));
oldPinRow('i', 'carries a later date', [named('cf_api_token_pagerules_read-soleur-20261205')]);
oldPinRow('j', 'is not active, or the list carries no status', [['expired', (w) => { OLD_T(w).status = 'expired'; }], ['disabled', (w) => { OLD_T(w).status = 'disabled'; }],
  ['absent', (w) => { delete OLD_T(w).status; }]]);
const twinOld = (status) => [`twin ${status}`, (w) => { const id = `${PIN_P}${hex(12)}`; SENTINELS.push(id); w.userTokens.push({ id, name: 'cf_api_token_pagerules_read-soleur-20261102', status }); }];
oldPinRow('k', 'starts two listed tokens', [twinOld('active'), twinOld('disabled')]);
oldPinRow('l', 'has a name outside the <key>-soleur-<YYYYMMDD> form', [named('soleur-pagerules-read'), named('cf_api_token_pagerules_read-soleur-20261101x'),
  named(['cf_api_token_pagerules_read-soleur-20261101'])]);
row('R13m retire, the old token has the same date -> deleted', async () => {
  const w = withBad(makeWorld()); OLD_T(w).name = RET.retire_name;
  const r = await exec('revoke', RET, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].path === `/api/v4/user/tokens/${NEW_FULL}`, 'retire delete');
});

// ---- p5-read.js --------------------------------------------------------------------------------------------
const onlyGets = (w) => must(w.log.every((l) => l.method === 'GET') && w.deletes.length === 0, 'a non-GET request');
const GROUPS_OUT = GROUPS.map((g) => ({ name: g.name, scopes: g.scopes, id8: g.id.slice(0, 8) }));
row('D1 read groups, account scope: names, scopes and id8 of every group, GET only', async () => {
  const w = makeWorld(); const r = await exec('read', { what: 'groups', scope: 'account', acct: NA }, w);
  want(r, { success: true, groups: GROUPS_OUT, skipped: 0 });
  must(w.log.length === 1 && w.log[0].path === `/api/v4/accounts/${NA}/tokens/permission_groups` && w.log[0].xatok && w.log[0].xcss, 'request');
  onlyGets(w);
});
row('D2 read groups, user scope -> /user/tokens/permission_groups', async () => {
  const w = makeWorld({ userGroups: [{ id: G.analytics, name: 'Analytics Read', scopes: ['com.cloudflare.api.account.zone'] }] });
  const r = await exec('read', { what: 'groups', scope: 'user' }, w);
  want(r, { success: true, groups: [{ name: 'Analytics Read', scopes: ['com.cloudflare.api.account.zone'], id8: G.analytics.slice(0, 8) }], skipped: 0 });
  must(w.log.length === 1 && w.log[0].path === '/api/v4/user/tokens/permission_groups', 'request path');
});
row('D3 read groups: a non-hex id drops only id8; a name or scope outside the alphabet is skipped', async () => {
  const w = makeWorld({ groups: [{ id: 'g-not-hex', name: 'DNS Read', scopes: ['com.cloudflare.api.account.zone'] },
    { id: G.dns, name: '<b>DNS Read</b>', scopes: ['com.cloudflare.api.account.zone'] },
    { id: G.ssl, name: 'SSL and Certificates Read', scopes: [`com.cloudflare.api.account.zone.${NZ}`] }] });
  const r = await exec('read', { what: 'groups', scope: 'account', acct: NA }, w);
  want(r, { success: true, groups: [{ name: 'DNS Read', scopes: ['com.cloudflare.api.account.zone'] }], skipped: 2 });
});
const POLICY_TOKEN = (w) => {
  const t = w.userTokens.find((x) => x.id === OLD_P);
  t.policies = [
    { id: 'p1', effect: 'allow', resources: { [ZK]: '*' }, permission_groups: [{ id: G.pagerules, name: 'Page Rules Read' }] },
    { id: 'p2', effect: 'allow', resources: { [AK]: '*' }, permission_groups: [{ id: G.acctsettings, name: 'Account Settings Read' }, { id: G.notif, name: '<x>' }] },
    { id: 'p3', effect: 'deny', resources: { 'com.cloudflare.api.account.zone.*': '*', [AK]: { 'com.cloudflare.api.account.zone.*': '*' }, 'com.cloudflare.api.user.x': '*' },
      permission_groups: [{ id: G.dns, name: 'DNS Read' }] },
  ];
  return w;
};
row('D5 read policies, user scope: effect, group names, resource counts and key kinds only, GET only', async () => {
  const w = POLICY_TOKEN(makeWorld());
  const r = await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w);
  want(r, { success: true, policies: [
    { effect: 'allow', groups: ['Page Rules Read'], resources: 1, kinds: ['zone'] },
    { effect: 'allow', groups: ['Account Settings Read'], resources: 1, kinds: ['account'] },
    { effect: 'deny', groups: ['DNS Read'], resources: 3, kinds: ['account-nested', 'all-zones', 'user'] },
  ], skipped: 1 });
  must(w.log.some((l) => l.path === `/api/v4/user/tokens/${OLD_P}`), 'no token GET');
  onlyGets(w);
});
row('D6a read policies, zero tokens start with pin -> {matches:0}', async () => {
  const w = makeWorld(); const r = await exec('read', { what: 'policies', scope: 'user', pin: 'aa000001' }, w);
  want(r, { matches: 0 }); onlyGets(w);
});
row('D6b read policies, two tokens start with pin -> {matches:2}', async () => {
  const w = makeWorld(); const twin = `${PIN_P}${hex(12)}`; SENTINELS.push(twin); w.userTokens.push({ id: twin, name: 'twin' });
  const r = await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w);
  want(r, { matches: 2 });
});
row('D6c read policies, no total_count, the token on page 2 -> found', async () => {
  const w = POLICY_TOKEN(makeWorld({ noTotal: true }));
  const r = await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w);
  must(r.success === true && Array.isArray(r.policies) && r.policies.length === 3, `got ${JSON.stringify(r)}`);
});
row('D6d read policies, a list that never ends -> {refused:listing}', async () => {
  const w = makeWorld({ endless: true }); const r = await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w);
  want(r, { refused: 'listing' });
});
row('D7 read: signed out -> {atok:false}; off-origin -> {refused:origin}; list 403 -> {status:403, success:false}', async () => {
  let w = makeWorld({ atok: null }); want(await exec('read', { what: 'groups', scope: 'account', acct: NA }, w), { atok: false });
  w = makeWorld({ origin: 'https://evil.example' }); want(await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w), { refused: 'origin' });
  w = makeWorld({ listFail: true }); want(await exec('read', { what: 'policies', scope: 'user', pin: PIN_P }, w), { status: 403, contentType: JS, success: false });
});
// ---- the late atok (2026-11-28): window.bootstrap.atok is set ~283 ms after DOMContentLoaded --------------
row('L1 read groups, atok set only after DOMContentLoaded -> the normal groups answer, not {atok:false}', async () => {
  const w = makeWorld({ lateAtok: true }); const r = await exec('read', { what: 'groups', scope: 'account', acct: NA }, w);
  must(r.success === true, `got ${canon(r)}`); // short: the full want below is longer than the 400-char FAIL text
  want(r, { success: true, groups: GROUPS_OUT, skipped: 0 });
  waitedOnce(w);
});
row('L2 mint, atok set only after DOMContentLoaded -> minted, value to the sink once', async () => {
  const w = makeWorld({ lateAtok: true }); const r = await exec('mint', MINT_P, w);
  want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
  must(w.sinkCalls.length === 1 && w.sinkCalls[0].body === VALUE, 'sink hand-off');
  waitedOnce(w);
});
row('L3 revoke, atok set only after DOMContentLoaded -> the one match deleted', async () => {
  const w = withLive(makeWorld({ lateAtok: true })); const r = await exec('revoke', REV, w);
  want(r, DEL_OK);
  must(w.deletes.length === 1 && w.deletes[0].okHdr && w.deletes[0].path === `/api/v4/user/tokens/${OLD_P}`, 'delete');
  waitedOnce(w);
});
[['object', null], ['unknown', { what: 'groups', scope: 'user', extra: 1 }], ['what', { what: 'tokens', scope: 'user' }],
  ['scope', { what: 'groups', scope: 'zone' }], ['acct', { what: 'groups', scope: 'account' }], ['acct', { what: 'groups', scope: 'user', acct: NA }],
  ['pin', { what: 'groups', scope: 'user', pin: PIN_P }], ['scope', { what: 'policies', scope: 'account', pin: PIN_P }],
  ['pin', { what: 'policies', scope: 'user', pin: '86AA993E' }], ['acct', { what: 'policies', scope: 'user', pin: PIN_P, acct: NA }]].forEach(([field, args], i) => {
  row(`D8${String.fromCharCode(97 + i)} read with bad ${field} ${JSON.stringify(args).slice(0, 40)} -> {refused:args:${field}} before any request`, async () => {
    const w = makeWorld(); const r = await exec('read', args, w);
    want(r, { refused: `args:${field}` }); nothingSent(w);
  });
});

// ---- the runbook's mint holds (P-holds) --------------------------------------------------------------------
// Failure texts carry counts and field names only: the objects hold 32-hex ids.
const HOLD_OWNER = { CF_API_TOKEN_PAGERULES_READ: 'user', CF_API_TOKEN_AUDIT: 'account', CF_API_TOKEN_ANALYTICS_READ: 'account' };
const HOLD_GROUPS = { CF_API_TOKEN_PAGERULES_READ: [MINT_P.zone_groups, []], CF_API_TOKEN_AUDIT: [MINT_A.zone_groups, MINT_A.account_groups],
  CF_API_TOKEN_ANALYTICS_READ: [['Analytics Read'], []] };
const runbook = () => fs.readFileSync(process.env.P5_HOLDS, 'utf8');
const holdLines = () => runbook().split('\n').filter((l) => l.startsWith('- Hold:'));
const mintHolds = () => holdLines().filter((l) => l.includes('p5-mint.js')).map((l) => {
  const key = (/mint of `(CF_API_TOKEN_[A-Z0-9_]+)`/.exec(l) || [])[1];
  const obj = (/`p5-mint\.js` \([^)]*\) with `(\{[^`]*\})`/.exec(l) || [])[1];
  const [zg, ag] = HOLD_GROUPS[key] || [[], []];
  let args = null;
  try {
    args = JSON.parse(obj.replaceAll('<YYYYMMDD>', '20261204').replaceAll('<zone groups>', JSON.stringify(zg))
      .replaceAll('<account groups>', JSON.stringify(ag)).replaceAll('<expiry>', EXP).replaceAll('<sink>', MINT_P.sink_url));
  } catch (e) { args = null; }
  return { key, args, line: l };
});
// The manifest pins in bootstrap.sh, by key.
const manifestPins = () => new Map([...fs.readFileSync(process.env.P5_BOOTSTRAP, 'utf8')
  .matchAll(/^# P5-MANIFEST (CF_\S+) +\| ([0-9a-f]{8}) /gm)].map((m) => [m[1], m[2]]));
// One key's old and new token on the list of the owner it is held by.
const holdWorld = (key) => {
  const pin = manifestPins().get(key); const scope = HOLD_OWNER[key]; const name = `${key.toLowerCase()}-soleur-20261204`;
  const old = `${pin}${hex(12)}`; SENTINELS.push(old);
  const w = makeWorld({ userTokens: [], acctTokens: [] });
  w[scope === 'user' ? 'userTokens' : 'acctTokens'].push({ id: old, name: `${key.toLowerCase()}-soleur-20261101`, status: 'active' }, { id: NEW_FULL, name, status: 'active' });
  return { w, pin, scope, name, old, dir: scope === 'user' ? '/api/v4/user/tokens' : `/api/v4/accounts/${NA}/tokens` };
};
// The account_id a `scope` of account adds, from the runbook's own line; never from a constant here.
const acctRule = () => {
  const ms = [...runbook().matchAll(/^- Where a `scope` fills to `account`, the object also gets `("account_id":"[0-9a-f]{32}")`/gm)];
  must(ms.length === 1, `want one account_id rule line, got ${ms.length}`);
  return JSON.parse(`{${ms[0][1]}}`);
};
// Fills a runbook p5-revoke.js object; null when it is not JSON once filled.
const fillRevoke = (obj, fills, scope) => {
  const extra = acctRule(); let t = obj || '';
  for (const [k, v] of Object.entries(fills)) t = t.replaceAll(`<${k}>`, v);
  try { return { ...JSON.parse(t), ...(scope === 'account' ? extra : {}) }; } catch (e) { return null; }
};
// One section's text with its whitespace collapsed (a wrapped sentence still matches).
const section = (head) => (runbook().split(`\n## ${head}`)[1] || '').split('\n## ')[0].replace(/\s+/g, ' ');
const runHold = async (h) => { const w = userLogin(); return { w, r: await exec('mint', h.args, w) }; };
row('H1 every runbook hold line starts "- Hold: Operator-authorizes:"', async () => {
  const ls = holdLines(); const bare = ls.filter((l) => !l.startsWith('- Hold: Operator-authorizes:')).length;
  must(ls.length > 0 && bare === 0, `${ls.length} hold lines, ${bare} without Operator-authorizes`);
});
row('H2 exactly three holds carry a p5-mint.js object, one per key', async () => {
  const hs = mintHolds(); const good = hs.filter((h) => h.args).map((h) => h.key).sort();
  must(hs.length === 3 && eq(good, Object.keys(HOLD_OWNER).sort()), `want 3 mint holds, one per key, got ${hs.length} lines and ${good.length} objects`);
});
row('H3 each mint hold posts to the owner endpoint its key needs', async () => {
  for (const h of mintHolds()) {
    const { w } = await runHold(h); const p = posts(w);
    const want_ = HOLD_OWNER[h.key] === 'user' ? '/api/v4/user/tokens' : `/api/v4/accounts/${NA}/tokens`;
    must(h.args.owner === HOLD_OWNER[h.key] && p.length === 1 && p[0].path === want_, `${h.key}: not posted to the ${HOLD_OWNER[h.key]} endpoint`);
  }
});
row('H4 each mint hold is accepted: minted under its key\'s name on the new zone, AUDIT with its account groups', async () => {
  for (const h of mintHolds()) {
    const { w, r } = await runHold(h);
    must(r.success === true, `${h.key}: ${canon(r)}`);
    const b = JSON.parse(posts(w)[0].body);
    must(b.name === `${h.key.toLowerCase()}-soleur-20261204`, `${h.key}: name`);
    must(eq(b.policies.map((x) => Object.keys(x.resources)), HOLD_GROUPS[h.key][1].length ? [[ZK], [AK]] : [[ZK]]), `${h.key}: resources`);
    const ids = (names, scope) => names.map((n) => GROUPS.find((g) => g.name === n && g.scopes[0] === scope).id);
    const [zg, ag] = HOLD_GROUPS[h.key];
    must(eq(b.policies.map((x) => x.permission_groups.map((g) => g.id)), [ids(zg, 'com.cloudflare.api.account.zone'),
      ...(ag.length ? [ids(ag, 'com.cloudflare.api.account')] : [])]), `${h.key}: posted groups`);
  }
});
row('H5 a user-owned mint hold refuses the live old-owner tokens: refuse_ids non-empty, no manifest pin, each in section 2', async () => {
  const pins = [...manifestPins().values()];
  const s2 = [...runbook().split('## 2. Facts')[1].split('\n## ')[0].matchAll(/^\| `([0-9a-f]{8})` \|/gm)].map((m) => m[1]);
  must(pins.length === 3 && s2.length > 0, `instrument: ${pins.length} pins, ${s2.length} section 2 ids`);
  for (const h of mintHolds().filter((x) => HOLD_OWNER[x.key] === 'user')) {
    const ids = h.args.refuse_ids || [];
    must(ids.length > 0, `${h.key}: refuse_ids empty`);
    must(!ids.some((i) => pins.includes(i)), `${h.key}: refuse_ids holds a manifest pin`);
    must(ids.every((i) => s2.includes(i)), `${h.key}: refuse_ids holds an id outside section 2`);
    must(!ids.includes('34acd675') && !ids.includes('9e4ce00e'), `${h.key}: refuse_ids holds a revoked old-owner token`);
  }
});

row('H6 the three revoke holds, filled, each delete their key\'s manifest-pinned old token through p5-revoke.js', async () => {
  const hs = holdLines().filter((l) => l.includes('p5-revoke.js')); const pins = manifestPins();
  const keys = hs.map((l) => (/revoke `(CF_API_TOKEN_[A-Z0-9_]+)` old id/.exec(l) || [])[1]).sort();
  must(eq(keys, [...pins.keys()].sort()) && keys.length === 3, `want 3 revoke holds, one per manifest key, got ${hs.length}`);
  const ph = (/- `<old_id>`, [^:]*: .*?(?= - )/.exec(section('6. Stages and holds').split('Placeholders, each filled')[1] || '') || [''])[0];
  must(/^[^:]*: from that key's same-sitting `SOLEUR_P5_REVOKE_READY` line/.test(ph), 'the <old_id> placeholder line does not name REVOKE_READY as its source');
  for (const l of hs) {
    const key = /revoke `(CF_API_TOKEN_[A-Z0-9_]+)`/.exec(l)[1]; const x = holdWorld(key);
    const said = [...l.matchAll(/old id `([0-9a-f]{8})`|"pin":"([0-9a-f]{8})"|old_id=([0-9a-f]{8})`/g)].map((m) => m[1] || m[2] || m[3]);
    must(said.length === 3 && said.every((p) => p === x.pin), `${key}: the hold's three pins are not the manifest pin`);
    must(new RegExp(`\\bonly after .*\`SOLEUR_P5_REVOKE_READY key=${key} old_id=${x.pin}\``).test(l), `${key}: the hold does not wait for its own REVOKE_READY line`);
    const args = fillRevoke((/with `(\{[^`]*\})`/.exec(l) || [])[1], { old_id: x.pin, new_id: ID8, new_name: x.name, old_owner: x.scope }, x.scope);
    const r = await exec('revoke', args, x.w);
    must(eq(r, DEL_OK), `${key}: ${canon(r)}`);
    must(x.w.deletes.length === 1 && x.w.deletes[0].path === `${x.dir}/${x.old}`, `${key}: the old token was not the one deleted`);
  }
});
row('H7 both retire objects, filled, delete the bad token and only it through p5-revoke.js, for each key', async () => {
  const objs = [...runbook().matchAll(/\{"mode":"retire"[^}]*\}/g)].map((m) => m[0]);
  must(objs.length === 2, `want 2 retire objects, got ${objs.length}`);
  const flat = runbook().replace(/\s+/g, ' ');
  for (const [i, obj] of objs.entries()) {
    const after = (flat.split(/\{"mode":"retire"[^}]*\}/)[i + 1] || '').slice(0, 120);
    must(/^[^.]*\(plus `"account_id"` for `account`/.test(after), `object ${i + 1}: no plus "account_id" clause beside it`);
    for (const key of manifestPins().keys()) {
      const x = holdWorld(key);
      const args = fillRevoke(obj, { bad_id8: ID8, id8: ID8, bad_name: x.name, name: x.name, old_id: x.pin, owner: x.scope }, x.scope);
      const r = await exec('revoke', args, x.w);
      must(eq(r, DEL_OK), `object ${i + 1} ${key}: ${canon(r)}`);
      must(x.w.deletes.length === 1 && x.w.deletes[0].path === `${x.dir}/${NEW_FULL}`, `object ${i + 1} ${key}: the bad token was not the one deleted`);
    }
  }
});
row('H8 each mint hold ends by storing its own key\'s .tok to <KEY>_NEXT', async () => {
  for (const h of mintHolds()) {
    const tok = `"<scratchpad>/${h.key.toLowerCase()}.tok"`;
    const tail = `, then \`[ -s ${tok} ] && LC_ALL=C awk 'NR>1{printf "\\n"} {printf "%s",$0}' < ${tok} | doppler secrets set ${h.key}_NEXT -p soleur -c prd_terraform --silent > /dev/null\``;
    must(h.line.endsWith(tail) && h.line.split('doppler ').length === 2, `${h.key}: the shell tail is not the _NEXT write`);
  }
});
row('H9 P5-REFUSED is looked up (section 7), stops a mint on any matching record (section 5) and is posted with its owner (section 12)', async () => {
  const types = ((/test\(\\"\^P5-\(([A-Z|-]+)\)/.exec((runbook().split('## 7. Revoke')[1] || '').split('\n## ')[0]) || [])[1] || '').split('|');
  must(types.includes('SCOPE'), 'instrument: no lookup regex found');
  must(types.includes('REFUSED'), 'the lookup does not list REFUSED');
  must(types.includes('UNHELD'), 'the lookup does not list UNHELD');
  must(section('5. Mint').includes('A `P5-UNHELD` for this key and pin, any owner: stop, unless the go cites a CTO ruling later than the newest one and, if that ruling names an `id8`, its retire\'s `success:true` posted on #12931.'), 'section 5 has no P5-UNHELD gate before a mint');
  const gate = (/Before any mint: a `P5-REFUSED`.*?: stop, unless the go cites a later CTO ruling/.exec(section('5. Mint')) || [''])[0];
  must(gate !== '', 'section 5 has no P5-REFUSED gate before a mint');
  must(gate.includes('any such record, not only the newest'), 'the section 5 gate does not count every matching record');
  must(gate.includes("for this key and pin whose `owner` equals the hold's owner"), 'the section 5 gate does not match key, pin and owner');
  must(/`P5-REFUSED key=<KEY> pin=<the pin> id8=<new_id> owner=<owner>`/.test(section('12. Halt')), 'the section 12 P5-REFUSED post lacks owner=');
});
row('H10 the rollback\'s AUDIT holder steps carry their key conditions (1a not AUDIT, 1b AUDIT)', async () => {
  const s12 = section('12. Halt');
  must(/\b1a\. Only when the rolled-back key is not `CF_API_TOKEN_AUDIT` and this sitting's `verify` printed `SOLEUR_P5_VERIFY key=CF_API_TOKEN_AUDIT verdict=fail reason=old-holder`/.test(s12), 'no 1a key condition');
  must(/\b1b\. Only when the rolled-back key is `CF_API_TOKEN_AUDIT`:/.test(s12), 'no 1b key condition');
  const s1a = (/ 1a\. .*?(?= 1b\. )/.exec(s12) || [''])[0]; const s1b = (/ 1b\. .*?(?= 2\. `Agent:`)/.exec(s12) || [''])[0];
  for (const t of ['`holder-copies`', 'never undo']) must(s1a.includes(t), `1a does not carry ${t}`);
  must(/`value=new`.*`value=old`/.test(s1b), '1b does not carry value=new and then value=old');
  must(s1b.includes('state=pinned'), '1b does not carry state=pinned');
});

// ---- composed run files (P-compose) and the real sink (integration) -----------------------------------------
if (process.env.P5_RUNFILE_REVOKE) {
  row('C1 the runbook-composed revoke run file runs and equals (<body>)(JSON.parse(<json string>))', async () => {
    const code = fs.readFileSync(process.env.P5_RUNFILE_REVOKE, 'utf8');
    must(code === compose(SRC.revoke, JSON.parse(process.env.P5_ARGS_REVOKE)), 'the runbook composition differs from (<body>)(JSON.parse(<json string>))');
    const w = withLive(makeWorld()); const r = await exec('revoke', null, w, { code });
    want(r, DEL_OK);
  });
}
if (process.env.P5_RUNFILE_MINT) {
  row('C2 the runbook-composed mint run file runs and equals (<body>)(JSON.parse(<json string>))', async () => {
    const code = fs.readFileSync(process.env.P5_RUNFILE_MINT, 'utf8');
    must(code === compose(SRC.mint, JSON.parse(process.env.P5_ARGS_MINT)), 'the runbook composition differs from (<body>)(JSON.parse(<json string>))');
    const w = makeWorld(); const r = await exec('mint', null, w, { code });
    must(r.success === true && w.sinkCalls.length === 1, `got ${JSON.stringify(r)}`);
  });
}
if (process.env.P5_INJECT) {
  // label=body=path, comma-separated: each run file came from the runbook line fed a JavaScript-expression argument.
  for (const spec of process.env.P5_INJECT.split(',')) {
    const [label, body, file] = spec.split('=');
    row(`C3-${label} a JavaScript-expression argument is data: no side effect, refused or thrown`, async () => {
      const w = makeWorld(); const holder = {};
      let r = null; let threw = null;
      try { r = await exec(body, null, w, { code: fs.readFileSync(file, 'utf8'), ctxOut: holder }); } catch (e) { threw = e; }
      must(holder.ctx && holder.ctx.P5_PWNED === undefined, 'the argument ran as JavaScript (P5_PWNED set)');
      must(threw ? /SyntaxError/.test(String(threw && threw.name)) : (r && typeof r.refused === 'string' && r.refused.startsWith('args:')),
        `neither refused nor a parse error: ${threw ? String(threw.name) : JSON.stringify(r)}`);
      must(w.log.length === 0 && w.deletes.length === 0, 'a request was sent');
    });
  }
}
if (MODE === 'integration') {
  rows.length = 0;
  row('I1 mint -> the real p5-sink.py over 127.0.0.1: file holds the value byte-exact', async () => {
    const w = makeWorld({ sinkMode: 'real' });
    const r = await exec('mint', { ...MINT_P, sink_url: process.env.P5_SINK_URL }, w);
    want(r, { status: 200, contentType: JS, success: true, id8: ID8 });
    must(fs.readFileSync(process.env.P5_OUT, 'utf8') === VALUE, 'file content differs from the minted value');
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
harness() { # <mint> <revoke> <read> [env...] -> prints harness lines into $H_OUT, appends to ALL_OUT
  local m="$1" r="$2" d="$3"; shift 3
  env "$@" node "$SB/harness.mjs" "$m" "$r" "$d" "$SENT" > "$H_OUT" 2>&1
  local rc=$?
  cat "$H_OUT" >> "$ALL_OUT"
  return "$rc"
}
relay() { # turn harness lines into suite assertions
  local line
  while IFS= read -r line; do
    case "$line" in
      "ok "*) pass "${line#ok }" ;;
      "FAIL "*) fail "${line#FAIL }" ;;
      *) fail "harness printed an unexpected line: $(printf '%s' "$line" | cut -c1-200)" ;;
    esac
  done < "$H_OUT"
}

# --- sink helpers ------------------------------------------------------------------------------------------
cat > "$SB/client.py" <<'CLIENT'
import http.client, sys
url, src, origin, method, body_file = sys.argv[1:6]
rest = url[len("http://"):]
hostport, _, path = rest.partition("/")
host, _, port = hostport.partition(":")
if len(sys.argv) > 6:
    host = sys.argv[6]
body = open(body_file, "rb").read() if body_file != "-" else None
kw = {"timeout": 10}
if src != "-":
    kw["source_address"] = (src, 0)
try:
    c = http.client.HTTPConnection(host, int(port), **kw)
    h = {"Content-Type": "text/plain"}
    if origin != "-":
        h["Origin"] = origin
    c.request(method, "/" + path, body=body, headers=h)
    r = c.getresponse()
    print("status=%d body=%s" % (r.status, r.read().decode("ascii", "replace")[:20]))
except ConnectionRefusedError:
    print("conn=refused")
except OSError as e:
    print("conn=error:" + type(e).__name__)
CLIENT
# Runs the sink under test (P5_REAL_SINK) with os.fsync raising EIO: the write-failure path.
cat > "$SB/fsync-fail.py" <<'FSYNC'
import os, runpy, sys
def _eio(fd):
    raise OSError(5, "synthetic EIO")
os.fsync = _eio
real = os.environ["P5_REAL_SINK"]
sys.argv = [real] + sys.argv[1:]
runpy.run_path(real, run_name="__main__")
FSYNC
SVAL="SYNTHsinkvalue$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s' "$SVAL" > "$SB/sval"; chmod 600 "$SB/sval"
printf '%s\n' "$SVAL" >> "$SB/sink-sentinels"
SINK_PID=""; SINK_URL=""
sink_start() { # <out> [sink path] [timeout] [real sink]; sets SINK_PID SINK_URL; sink stdout -> $SB/sink.<n>.out
  local out="$1" src="${2:-$SINK}" to="${3:-30}" real="${4:-$SINK}"
  SINK_N=$(( ${SINK_N:-0} + 1 )); SINK_LOG="$SB/sink.${SINK_N}.${BASHPID:-$$}.out"
  P5_REAL_SINK="$real" python3 -I "$src" --out "$out" --timeout "$to" > "$SINK_LOG" 2>&1 &
  SINK_PID=$!; SINK_URL=""; SINK_FULL=""; SINK_ANSWER=""
  printf '%s\n' "$SINK_PID" >> "$PIDS"
  local i
  for ((i = 0; i < 200; i++)); do
    SINK_FULL="$(sed -n 's/^SOLEUR_P5_SINK url=//p' "$SINK_LOG")"
    SINK_URL="${SINK_FULL%%#*}"; SINK_ANSWER="${SINK_FULL#*#}"
    [[ -n "$SINK_FULL" ]] && return 0
    kill -0 "$SINK_PID" 2>/dev/null || break
    sleep 0.05
  done
  return 1
}
sink_wait() { wait "$SINK_PID"; SINK_RC=$?; cat "$SINK_LOG" >> "$ALL_OUT"; }
client() { python3 -I "$SB/client.py" "$@" 2>&1 | tee -a "$ALL_OUT"; }

run_sink_rows() { # <sink path>
  local S="$1" d
  d="$SB/sinkrows.$RANDOM$RANDOM"; mkdir -m 700 "$d"
  # S1: bound to 127.0.0.1 only; one request; mode 0600; second request finds no listener.
  sink_start "$d/s1.tok" "$S" || { fail "S1 sink did not print its url"; return; }
  OUT="$(client "$SINK_URL" - - POST "$SB/sval" 127.0.0.2)"
  [[ "$OUT" == conn=refused ]]; check "S1a a connect to 127.0.0.2 (not the bound address) is refused" $?
  OUT="$(client "$SINK_URL" - - POST "$SB/sval")"
  [[ "$SINK_ANSWER" =~ ^[A-Za-z0-9_-]{32}$ && "$SINK_FULL" == "$SINK_URL#$SINK_ANSWER" && "$OUT" == "status=200 body=${SINK_ANSWER:0:20}" ]]   # the client prints 20 body characters; I1 checks the whole answer
  check "S1b the one POST from 127.0.0.1 to /<nonce> answers 200 with the 32-character answer printed after # on the url line" $?
  sink_wait
  [[ "$SINK_RC" -eq 0 ]] && grep -qx 'SOLEUR_P5_SINK result=written' "$SINK_LOG"; check "S1c the sink exits 0 with result=written" $?
  [[ "$(stat -c %a "$d/s1.tok" 2>/dev/null)" == 600 ]]; check "S1d the written file is mode 0600" $?
  cmp -s "$d/s1.tok" "$SB/sval"; check "S1e the file holds the body byte-exact" $?
  printf 'SYNTHsecondvalue00000000000' > "$d/v2"
  OUT="$(client "$SINK_URL" - - POST "$d/v2")"
  [[ "$OUT" == conn=refused ]] && cmp -s "$d/s1.tok" "$SB/sval"; check "S1f a second request finds no listener and the file is unchanged" $?
  [[ "$(wc -l < "$SINK_LOG")" -eq 2 ]]; check "S1g the sink printed exactly two lines (url, result)" $?
  # S2: a peer that is not 127.0.0.1 is refused, writes nothing, and still ends the sink.
  sink_start "$d/s2.tok" "$S" || { fail "S2 sink did not start"; return; }
  OUT="$(client "$SINK_URL" 127.0.0.2 - POST "$SB/sval")"
  [[ "$OUT" == status=403* ]]; check "S2a a 127.0.0.2 peer gets 403" $?
  sink_wait
  [[ "$SINK_RC" -eq 1 && ! -e "$d/s2.tok" ]] && grep -qx 'SOLEUR_P5_SINK result=refused reason=peer' "$SINK_LOG"; check "S2b reason=peer, exit 1, no file" $?
  OUT="$(client "$SINK_URL" - - POST "$SB/sval")"
  [[ "$OUT" == conn=refused && ! -e "$d/s2.tok" ]]; check "S2c a valid request after the refusal finds no listener" $?
  # S3: wrong path, Origin header, GET, short Content-Length, bad body: each refused with its reason, no file.
  local tag how reason
  for tag in path origin method length body; do
    sink_start "$d/s-$tag.tok" "$S" || { fail "S-$tag sink did not start"; continue; }
    case "$tag" in
      path)   OUT="$(client "${SINK_URL%/*}/wrongnoncewrongnonce" - - POST "$SB/sval")"; reason=path ;;
      origin) OUT="$(client "$SINK_URL" - https://dash.cloudflare.com POST "$SB/sval")"; reason=origin ;;
      method) OUT="$(client "$SINK_URL" - - GET -)"; reason=method ;;
      length) printf 'SYNTHshort' > "$d/short"; OUT="$(client "$SINK_URL" - - POST "$d/short")"; reason=length ;;
      body)   printf 'SYNTH bad value with spaces\n' > "$d/bad"; OUT="$(client "$SINK_URL" - - POST "$d/bad")"; reason=body ;;
    esac
    sink_wait
    [[ "$SINK_RC" -eq 1 && ! -e "$d/s-$tag.tok" ]] && grep -qx "SOLEUR_P5_SINK result=refused reason=$reason" "$SINK_LOG"
    check "S3-$tag the first request refused reason=$reason, no file" $?
  done
  # S4: no request within --timeout -> result=timeout, exit 3, no file.
  if sink_start "$d/s4.tok" "$S" 1; then
    sink_wait
    [[ "$SINK_RC" -eq 3 && ! -e "$d/s4.tok" ]] && grep -qx 'SOLEUR_P5_SINK result=timeout' "$SINK_LOG"
    check "S4 no request within --timeout -> result=timeout, exit 3, no file" $?
  else
    fail "S4 sink did not start"
  fi
  # S8: the fsync fails -> the partial file is unlinked, reason=write, exit 1, the client gets 500.
  if sink_start "$d/s8.tok" "$SB/fsync-fail.py" 30 "$S"; then
    OUT="$(client "$SINK_URL" - - POST "$SB/sval")"; local cout="$OUT"
    sink_wait
    OUT="$cout $(tr '\n' ' ' < "$SINK_LOG")"
    [[ "$cout" == status=500* && "$SINK_RC" -eq 1 && ! -e "$d/s8.tok" ]] && grep -qx 'SOLEUR_P5_SINK result=refused reason=write' "$SINK_LOG"
    check "S8 a failed fsync -> reason=write, exit 1, the partial file unlinked" $?
  else
    fail "S8 sink did not start"
  fi
  # S7: --out refusals before binding (a .git directory and a .git FILE both mark a work tree).
  : > "$d/exists"
  mkdir -p "$d/g/.git" "$d/g/sub" "$d/gf/sub"
  printf 'gitdir: %s/nowhere\n' "$d" > "$d/gf/.git"
  for how in "exists:$d/exists" "relative:rel.tok" "in-git:$d/g/sub/t.tok" "in-git:$d/gf/sub/t.tok" "parent:$d/nodir/t.tok"; do
    OUT="$(python3 -I "$S" --out "${how#*:}" --timeout 2 2>&1)"; local rc=$?
    printf '%s\n' "$OUT" >> "$ALL_OUT"
    [[ "$rc" -eq 2 && "$OUT" == "SOLEUR_P5_SINK result=refused reason=out-${how%%:*}" ]]
    check "S7-${how%%:*} --out ${how#*:"$d"/} refused (exit 2) before binding" $?
  done
}

# --- P-pin ---------------------------------------------------------------------------------------------------
echo "== P-pin: manifest and runbook citations =="
MDIR="$(dirname "$MANIFEST")"
OUT="$(cd "$MDIR" && sha256sum -c p5-browser.sha256 2>&1)"; check "p5-browser.sha256 verifies (sha256sum -c)" $?
OUT="$(awk '{print $2}' "$MANIFEST" | sort | tr '\n' ' ')"
[[ "$OUT" == "p5-mint.js p5-read.js p5-revoke.js p5-sink.py " ]]; check "the manifest lists exactly p5-mint.js, p5-read.js, p5-revoke.js, p5-sink.py" $?
[[ "$(awk 'NF!=2 || $1 !~ /^[0-9a-f]{64}$/' "$MANIFEST" | wc -l)" -eq 0 ]]; check "every manifest line is <sha256>  <file>" $?
cite_check() { # <runbook>: sets cites, bad_cite, OUT
  local rb="$1" f h have all64
  cites=0; bad_cite=0; OUT="runbook unreadable: $rb"
  if [[ -r "$rb" ]]; then
    OUT=""
    while read -r f h; do
      cites=$((cites + 1))
      have="$(sha256sum "$MDIR/$f" 2>/dev/null | awk '{print $1}')"
      [[ -n "$have" && "$h" == "$have" ]] || { bad_cite=1; OUT="runbook cites $f sha256=$h, the file is $have"; }
    done < <(perl -ne 'while (/\b(p5-(?:mint\.js|revoke\.js|read\.js|sink\.py))`?\s+\(?sha256=([0-9a-f]{64})\b/g) { print "$1 $2\n" }' "$rb")
    # Every 64-hex value in the runbook must be such a citation, so none can sit outside the check.
    all64="$(grep -aoE '[0-9a-f]{64}' "$rb" | wc -l)"
    [[ "$cites" -eq "$all64" ]] || { bad_cite=1; OUT="the runbook carries ${all64} 64-hex values, ${cites} of them <body> sha256=<hex> citations"; }
    [[ "$cites" -ge 5 ]] || { bad_cite=1; OUT="only ${cites} sha256 citations in the runbook (floor 5)"; }
  else
    bad_cite=1
  fi
}
cite_check "$RUNBOOK"
[[ "$bad_cite" -eq 0 ]]; check "the runbook is readable and its ${cites} sha256 citations (>= 5, both forms, every 64-hex value) each equal the file's sha256" $?
for f in "$MINT" "$REVOKE" "$READ"; do
  OUT="$(tail -c 2 "$f" | od -An -c | tr -d ' ')"
  [[ "$OUT" == '}\n' ]]; check "$(basename "$f") ends in the function's closing brace (no trailing ;) for the composition line" $?
  OUT="$(grep -c 'console\.' "$f")"; [[ "$OUT" -eq 0 ]]; check "$(basename "$f") never calls console" $?
  OUT="$(grep -c 'JSON.parse(<string>)' "$f")"; [[ "$OUT" -ge 1 ]]; check "$(basename "$f") SHAPE note names the JSON.parse(<string>) run file (D9)" $?
done
OUT="$(grep -nE 'print\(' "$SINK")"
[[ -z "$OUT" ]]; check "p5-sink.py has no print() (its only output is say())" $?

# --- P-compose: the runbook's own composition line ---------------------------------------------------------
# The one runbook line that cats a body from "$D/" into a .run.js file; placeholders <B>, <repo>, <body>, <x>
# and <ARGS-JSON> are filled, and it runs in a sandbox copy of the spec directory.
CR="$SB/compose-repo"; CD="$CR/spec"; mkdir -p "$CD"
cp "$MINT" "$REVOKE" "$READ" "$SINK" "$MANIFEST" "$CD/"; : > "$CD/bootstrap.sh"
compose_line() { [[ -r "$RUNBOOK" ]] && awk 'index($0, ".run.js") && index($0, "cat \"$D/")' "$RUNBOOK"; }
run_compose() { # <x> <args-json> -> rc of the line; the run file (if any) at $CR/.playwright-mcp/p5-<x>.run.js
  local x="$1" line
  rm -f "$CR/.playwright-mcp/p5-$x.run.js"
  line="$(compose_line | P5B="$CD/bootstrap.sh" P5R="$CR" P5X="$x" P5A="$2" perl -pe 's/<B>/$ENV{P5B}/g; s/<repo>/$ENV{P5R}/g; s/<body>/p5-$ENV{P5X}.js/g; s/<x>/$ENV{P5X}/g; s/<ARGS-JSON>/$ENV{P5A}/g')"
  (cd "$CR" && bash -c "$line") >> "$ALL_OUT" 2>&1
}
EXP_SH="$(python3 -I -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=60)).strftime("%Y-%m-%dT00:00:00Z"))')"
RA='{"pin":"86aa993e","old_id":"86aa993e","new_id":"c0ffee12","new_name":"cf_api_token_pagerules_read-soleur-20261204","scope":"user"}'
MA='{"owner":"account","account_id":"66d4f93f7397f196544e9fe84c3557c2","zone_id":"951ce525552201ec6c696b24251abed7","name":"cf_api_token_pagerules_read-soleur-20261204","zone_groups":["Page Rules Read"],"account_groups":[],"expires_on":"'"$EXP_SH"'","sink_url":"http://127.0.0.1:41234/AbCdEfGhIjKlMnOpQrStUv#AnSwErAnSwErAnSwErAnSwErAnSwEr01"}'
compose_rows() {
  echo "== P-compose: the runbook's composition line =="
  OUT="$(compose_line)"
  [[ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ]]; check "the runbook carries exactly one composition line (cat \"\$D/...\" > ....run.js)" $?
  run_compose revoke "$RA"; local rr=$?
  cp "$CR/.playwright-mcp/p5-revoke.run.js" "$SB/p5-revoke.run.js" 2>/dev/null
  run_compose mint "$MA"; local rm_=$?
  cp "$CR/.playwright-mcp/p5-mint.run.js" "$SB/p5-mint.run.js" 2>/dev/null
  OUT="revoke rc=$rr mint rc=$rm_"; [[ "$rr" -eq 0 && "$rm_" -eq 0 && -s "$SB/p5-revoke.run.js" && -s "$SB/p5-mint.run.js" ]]
  check "the composition line exits 0 and writes both run files" $?
  # Injection payloads: each must be refused at jq (non-zero, no run file) or reach the body as data.
  local inject="" label body payload n=0 refused_at_jq=0
  while IFS='|' read -r label body payload; do
    n=$((n + 1))
    if run_compose "$body" "$payload" && [[ -s "$CR/.playwright-mcp/p5-$body.run.js" ]]; then
      cp "$CR/.playwright-mcp/p5-$body.run.js" "$SB/inject-$label.run.js"
      inject="${inject:+$inject,}$label=$body=$SB/inject-$label.run.js"
    else
      refused_at_jq=$((refused_at_jq + 1)); pass "C3-$label a JavaScript-expression argument is data: refused at jq"
    fi
  done <<'PAYLOADS'
obj|revoke|{"a":1,"b":globalThis.P5_PWNED=1}
comma|revoke|{"a":1},globalThis.P5_PWNED=1
paren|revoke|{"pin":"86aa993e","old_id":"86aa993e","new_id":"c0ffee12","new_name":"x)(globalThis.P5_PWNED=1)(","scope":"user"}
array|read|[1]
PAYLOADS
  OUT="payloads=$n"; [[ "$n" -eq 4 ]]; check "four injection payloads were fed to the composition line" $?
  harness "$MINT" "$REVOKE" "$READ" P5_ONLY=C1,C2,C3-obj,C3-comma,C3-paren,C3-array P5_RUNFILE_REVOKE="$SB/p5-revoke.run.js" P5_ARGS_REVOKE="$RA" \
    P5_RUNFILE_MINT="$SB/p5-mint.run.js" P5_ARGS_MINT="$MA" P5_INJECT="$inject"; relay
  OUT="$(grep -c '^ok C[12] ' "$H_OUT")"; [[ "$OUT" -eq 2 ]]; check "both composition rows ran green" $?
}

if [[ "$MODE" == full ]]; then
  echo "== P-shape / P-leak / P-revoke / P-mint / P-read: bodies under the run_code emulation =="
  harness "$MINT" "$REVOKE" "$READ"; relay

  compose_rows

  echo "== P-sink =="
  run_sink_rows "$SINK"

  echo "== integration: p5-mint.js -> the real p5-sink.py =="
  d="$SB/integ"; mkdir -m 700 "$d"
  if sink_start "$d/cf_api_token_pagerules_read.tok"; then
    harness "$MINT" "$REVOKE" "$READ" P5_MODE=integration P5_SINK_URL="$SINK_FULL" P5_OUT="$d/cf_api_token_pagerules_read.tok"; relay
    sink_wait
    [[ "$SINK_RC" -eq 0 && "$(stat -c %a "$d/cf_api_token_pagerules_read.tok")" == 600 ]]; check "I1 the sink wrote the minted value at mode 0600 and exited 0" $?
  else
    fail "I1 sink did not start"
  fi

  echo "== P-leak: every captured line =="
  awk -v s="$SVAL" 'BEGIN { print s; for (i = 1; i + 11 <= length(s); i++) print substr(s, i, 12) }' >> "$SB/sink-sentinels"
  cat "$SENT" "$SB/sink-sentinels" > "$SB/all-sentinels"
  [[ "$(wc -l < "$SB/all-sentinels")" -ge 60 ]]; check "the sentinel list is populated, 12-character windows included (instrument)" $?
  OUT="$(grep -cF -f "$SB/all-sentinels" "$ALL_OUT")"
  [[ "$OUT" -eq 0 ]]; check "no synthesized value, atok, 12-char window of either, or full id in any captured output ($(wc -l < "$ALL_OUT") lines)" $?
  OUT="$(grep -v '^SOLEUR_P5_SINK url=' "$ALL_OUT" | grep -cE '[0-9a-f]{9,}')"   # the url line's nonce is random base64url
  [[ "$OUT" -eq 0 ]]; check "no hex run longer than 8 in any captured output" $?
fi

# --- mutations ---------------------------------------------------------------------------------------------
echo "== mutations =="
mutate() { # <src> <dst> <perl literal from> <perl literal to>: proven to land
  cp "$1" "$2"
  FROM="$3" TO="$4" perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$2"
  ! cmp -s "$1" "$2"
}
killed_row() { # <mint> <revoke> <read> <row> <expected text>: the row is RED and its FAIL text names <expected text>
  harness "$1" "$2" "$3" P5_ONLY="$4"
  local fl
  OUT="$4 stayed green"
  ! grep -q "^ok $4 " "$H_OUT" || return 1
  fl="$(grep "^FAIL $4 " "$H_OUT" || true)"
  OUT="$fl"   # what check() prints when the text differs
  grep -qF -- "$5" <<<"$fl"
}
SCORED="R1,R1b,R2,R3,R4,R4c,R7b,R8u,R13b,R13c,R13d,R13g,R13h,R13i,R13j,R13k,R13l,R13m,R7e,R14b,R14c,R14d,R14e,R14f,R14g,R14h,R15a,R15b,R15c,R15d,R15e,R16a,R16b,R16c,M1,M6,M6c,M7a,M7h,M9c,M16a,M16c,M16f,M17,M18a,M18b,M18d,M18e,M19,M20a,M20b,M20c,D5,L1,L2,L3,D7,M3,R6,H1,H2,H3,H4,H5,H6,H7,H8,H9,H10,M8,M9d,N1,R13n,R15g,R15h,R16d,T1,T1b,T1c,T1d,T3"
harness "$MINT" "$REVOKE" "$READ" P5_ONLY="$SCORED"
if [[ "$(grep -c '^ok ' "$H_OUT")" -ne 81 ]] || grep -q '^FAIL ' "$H_OUT"; then
  printf 'HARNESS: a scored row is RED on the pristine bodies:\n' >&2; grep -v '^ok ' "$H_OUT" | cut -c1-300 >&2; exit 2
fi
SINK_PRISTINE="$SB/sink-pristine.err"
( FAIL=0; run_sink_rows "$SINK" >/dev/null 2>"$SINK_PRISTINE"; [[ "$FAIL" -eq 0 ]] ) || {
  printf 'HARNESS: a sink row is RED on the pristine sink:\n' >&2; cut -c1-300 "$SINK_PRISTINE" >&2; exit 2; }
pass "every scored row and every sink row is GREEN on the pristine bodies"

M="$SB/mut"; mkdir -m 700 "$M"
mut() { # <id> <label> <body:mint|revoke|read> <from> <to> <row> <expected text>
  local id="$1" label="$2" which="$3" src dst m="$MINT" r="$REVOKE" d="$READ"
  case "$which" in mint) src="$MINT" ;; revoke) src="$REVOKE" ;; read) src="$READ" ;; esac
  dst="$M/$id.js"
  mutate "$src" "$dst" "$4" "$5"; check "$id lands" $?
  case "$which" in mint) m="$dst" ;; revoke) r="$dst" ;; read) d="$dst" ;; esac
  killed_row "$m" "$r" "$d" "$6" "$7"; check "$id ($label) turns $6 RED naming $7" $?
}
mut XR1 "pin guard deleted" revoke "if (a.pin !== a.old_id) return safe({ refused: 'pin' });" "" R2 'want {"refused":"pin"} got {"matches":0}'
mut XR2 "same-id guard deleted" revoke "if (a.old_id === a.new_id) return safe({ refused: 'same-id' });" "" R3 'want {"refused":"same-id"} got {"refused":"new-token"}'
mut XR3 "name guard deleted" revoke "if (typeof target.name === 'string' && norm(target.name) === norm(a.new_name)) return safe({ refused: 'name' });" "" R4 'want {"refused":"name"} got {"refused":"new-token"}'
mut XR4 "replacement check limited to account scope" revoke "return safe({ refused: 'new-token' });" "if (a.scope === 'account') return safe({ refused: 'new-token' });" R8u 'want {"refused":"new-token"} got {"contentType":"application/json","status":200,"success":true}'
mut XR5 "key comparison dropped" revoke " && o[1] === n[1]" "" R4c 'want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR6 "live-replacement check deleted" revoke "return safe({ refused: 'new-token' });" "" R7b 'want {"refused":"new-token"} got {"contentType":"application/json","status":200,"success":true}'
mut XR7 "paging ends on the requested per_page" revoke "if (j.result.length < per && !more)" "if (j.result.length < PER && !more)" R1b 'want {"contentType":"application/json","status":200,"success":true} got {"matches":0}'
mut XR8 "retire-name guard deleted" revoke "if (target.name !== a.retire_name) return safe({ refused: 'retire-name' });" "" R13c 'want {"refused":"retire-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR9 "retire old-pin guard deleted" revoke "if (a.pin === a.old_id) return safe({ refused: 'old-pin' });" "" R13d 'want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR10 "the date check accepts a later date" revoke "d[0] < d[1]" "d[0] !== d[1]" R14b 'want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR11 "old-name skipped for account scope" revoke "return safe({ refused: 'old-name' });" "{ if (a.scope === 'user') return safe({ refused: 'old-name' }); }" R14d 'want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR12 "a name outside the form accepted" revoke "if (!d || !(d[0] < d[1]))" "if (d && !(d[0] < d[1]))" R14c 'soleur-pagerules-read: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR13 "NAME_RE unanchored at the end" revoke "-soleur-(\\d{8})\$/;" "-soleur-(\\d{8})/;" R14c '20261101x: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR14 "NAME_RE unanchored at the start" revoke "const NAME_RE = /^(cf" "const NAME_RE = /(cf" R14c 'x-cf_api_token_pagerules_read-soleur-20261101: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR15 "the replacement's status not checked" revoke "
        || live[0].status !== 'active') {" ") {" R14e 'want {"refused":"new-token"} got {"contentType":"application/json","status":200,"success":true}'
mut XR16 "the key comparison by length only" revoke "o[1] === n[1]" "o[1].length === n[1].length" R14f 'cf_api_token_pagerules_edit: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR17 "a key that starts the new key accepted" revoke "o[1] === n[1]" "n[1].startsWith(o[1])" R14f 'cf_api_token_pagerules: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR18 "a key that the new key starts accepted" revoke "o[1] === n[1]" "o[1].startsWith(n[1])" R14f 'cf_api_token_pagerules_read_x: want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR19 "the date check by month only" revoke "d[0] < d[1]" "d[0].slice(0, 6) < d[1].slice(0, 6)" R14g 'want {"contentType":"application/json","status":200,"success":true} got {"refused":"old-name"}'
mut XR20 "a name that is not a string coerced" revoke "typeof oldName === 'string' ? NAME_RE.exec(norm(oldName)) : null" "NAME_RE.exec(norm(oldName))" R14h 'want {"refused":"old-name"} got {"contentType":"application/json","status":200,"success":true}'
mut XR21 "inactive replacement twins not counted" revoke "const live = Array.isArray(l.pairHits) ? l.pairHits : [];" "const live = l.pairHits.filter((t) => t.status === 'active');" R7e 'want {"refused":"new-token"} got {"contentType":"application/json","status":200,"success":true}'
# The DELETE and its answer (#13137 ruling 9 of the review round), and the list answer.
mut XR22 "the DELETE follows redirects" revoke "failOnStatusCode: false, maxRedirects: 0," "failOnStatusCode: false," R15e 'want {"contentType":"application/json","status":307,"success":false} got {"contentType":"application/json","status":200,"success":true}'
mut XR23 "the DELETE throws on a 4xx" revoke "failOnStatusCode: false, maxRedirects: 0," "maxRedirects: 0," R1 'failOnStatusCode=undefined'
mut XR24 "the DELETE timeout dropped" revoke "maxRedirects: 0, timeout: 30000," "maxRedirects: 0," R1 'timeout=undefined'
mut XR25 "the DELETE answer not disposed" revoke "await r.dispose().catch(() => {});" "" R1 'DELETE answers disposed: 0'
mut XR26 "the tamper check misses an own post" revoke "['post', 'delete'" "['delete'" R15a 'want {"refused":"tampered"} got {"contentType":"application/json","status":200,"success":true}'
mut XR27 "the tamper check misses an own delete" revoke "['post', 'delete'" "['post'" R15b 'want {"refused":"tampered"} got {"error":"Patched"}'
mut XR28 "the tamper check misses another request object" revoke "rq !== page.context().request
      || " "" R15c 'want {"refused":"tampered"} got {"contentType":"application/json","status":200,"success":true}'
mut XR45 "the tamper check misses an own fetch" revoke "'delete', 'fetch', '_innerFetch'" "'delete', '_innerFetch'" R15g 'want {"refused":"tampered"} got {"contentType":"application/json","status":200,"success":true}'
mut XR46 "the tamper check misses an own _innerFetch" revoke ", '_innerFetch'].some" "].some" R15h 'want {"refused":"tampered"} got {"contentType":"application/json","status":200,"success":true}'
mut XR29 "the trace stop deleted" revoke "await page.context().tracing.stop().catch(() => {});" "" R15d 'trace stops []'
mut XR30 "the DELETE answer's success not read" revoke "success = r.status() === 200 && !!j && j.success === true;" "success = r.status() === 200 && !!j;" R16a 'want {"contentType":"application/json","status":200,"success":false} got {"contentType":"application/json","status":200,"success":true}'
mut XR31 "the list answer's success not read" revoke "!j || j.success !== true ||" "!j ||" R16b 'want {"contentType":"application/json","status":200,"success":false} got {"contentType":"application/json","status":200,"success":true}'
mut XR32 "the list answer's status not read" revoke "if (r.status !== 200 || !j" "if (!j" R16c 'want {"contentType":"application/json","status":500,"success":false} got {"contentType":"application/json","status":200,"success":true}'
mut XR33 "the DELETE answer's status not read" revoke "success = r.status() === 200 && !!j" "success = !!j" R15e 'got {"contentType":"application/json","status":307,"success":true}'
mut XR47 "the list row guard deleted" revoke "        if (!t || typeof t.id !== 'string') continue;
" "" R16d 'null: want {"contentType":"application/json","status":200,"success":true} got {"error":"TypeError"}'
mut XR48 "a list row without an id not skipped" revoke "if (!t || typeof t.id !== 'string') continue;" "if (!t) continue;" R16d 'no id: want {"contentType":"application/json","status":200,"success":true} got {"error":"TypeError"}'
mut XR49 "retire accepts two pin hits" revoke "|| l.hits.length !== 1)" "|| (retire ? l.hits.length < 1 : l.hits.length !== 1))" R13n 'want {"matches":2} got {"contentType":"application/json","status":200,"success":true}'
# Retire: old_id must be the key's one listed, active, no-later token (ruling 1 of the review round).
mut XR34 "retire skips the old_id checks" revoke "      if (live.length !== 1 || live[0].status !== 'active') return safe({ refused: 'old-pin' });
      const d = datesOf(live[0].name, a.retire_name);
      if (!d || d[0] > d[1]) return safe({ refused: 'old-pin' });
" "" R13g 'dead: want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR35 "retire accepts two old_id hits" revoke "if (live.length !== 1 || live[0].status !== 'active') return safe({ refused: 'old-pin' });" "if (live.length < 1 || live[0].status !== 'active') return safe({ refused: 'old-pin' });" R13k 'twin active: want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR36 "retire does not count an inactive old_id twin" revoke "const live = Array.isArray(l.pairHits) ? l.pairHits : [];" "const live = l.pairHits.filter((t) => t.status === 'active');" R13k 'twin disabled: want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR37 "retire does not check the old token's status" revoke "if (live.length !== 1 || live[0].status !== 'active') return safe({ refused: 'old-pin' });" "if (live.length !== 1) return safe({ refused: 'old-pin' });" R13j 'expired: want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR38 "retire accepts a list without status" revoke "if (live.length !== 1 || live[0].status !== 'active') return safe({ refused: 'old-pin' });" "if (live.length !== 1 || (live[0].status && live[0].status !== 'active')) return safe({ refused: 'old-pin' });" R13j 'absent: want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR39 "retire accepts another key's old token" revoke " && o[1] === n[1]" "" R13h 'cf_api_token_dns_read-soleur-20261101": want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR40 "retire accepts an old token with a legacy name" revoke "if (!d || d[0] > d[1])" "if (d && d[0] > d[1])" R13l '"soleur-pagerules-read": want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR41 "retire accepts a later old token" revoke "if (!d || d[0] > d[1])" "if (!d)" R13i 'want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR42 "retire compares the date by month only" revoke "if (!d || d[0] > d[1])" "if (!d || d[0].slice(0, 6) > d[1].slice(0, 6))" R13i 'want {"refused":"old-pin"} got {"contentType":"application/json","status":200,"success":true}'
mut XR43 "retire refuses a same-day old token" revoke "if (!d || d[0] > d[1])" "if (!d || d[0] >= d[1])" R13m 'want {"contentType":"application/json","status":200,"success":true} got {"refused":"old-pin"}'
mut XR44 "retire never looks for old_id" revoke "pairPrefix: retire ? a.old_id : a.new_id" "pairPrefix: a.new_id || '-'" R13b 'want {"contentType":"application/json","status":200,"success":true} got {"refused":"old-pin"}'
# An expected text is the mutant's own `got`, never text of the row's `want`: a crash prints the same want.
OKM='{"contentType":"application/json","id8":"c0ffee12","status":200,"success":true}'
MINTED="got $OKM"
mut XM1 "account key accepted for zone groups" mint "if (k === zoneKey) {" "if (k === zoneKey || k === acctKey) {" M7a "\"status\":200,\"success\":true} $MINTED"
mut XM2 "one-token-per-exact-name deleted" mint "if (same !== 0) return safe({ refused: 'name-exists', matches: same });" "" M6 "want {\"matches\":1,\"refused\":\"name-exists\"} $MINTED"
mut XM3 "cleanup verdict starts true" mint "const out = { success: false };" "const out = { success: true };" M16f '"success":false} got {"contentType":"application/json","id8":"c0ffee12","refused":"readback","status":200,"success":true}'
mut XM4 "a cleanup DELETE starts as ok" mint "let ok = false;" "let ok = true;" M16a '"success":false} got {"contentType":"application/json","id8":"c0ffee12","matches":1,"refused":"readback","status":200,"success":false}'
mut XM5 "no cleanup after a non-JSON POST" mint "if (notOk(mr)) return await failAfterPost('mint');" "if (notOk(mr)) return safe({ refused: 'mint', ...postInfo, success: false });" M16c '"success":true} got {"contentType":"text/html","refused":"mint","status":200,"success":false}'
mut XM6 "sink redirect followed" mint "data: secret, maxRedirects: 0," "data: secret," M9c "\"success\":true} $MINTED"
mut XM7 "mint paging ends on the requested per_page" mint "if (lr.json.result.length < per && !more)" "if (lr.json.result.length < PER && !more)" M6c "want {\"matches\":1,\"refused\":\"name-exists\"} $MINTED"
mut XM8 "30-day expiry floor deleted" mint "|| Date.parse(a.expires_on) < Date.now() + 30 * 86400000" "" M17 "want {\"refused\":\"args:expires_on\"} $MINTED"
mut XM9 "old-owner-login refusal deleted" mint "if (old !== 0) return safe({ refused: 'old-owner-login', matches: old });" "" M18b "want {\"matches\":1,\"refused\":\"old-owner-login\"} $MINTED"
mut XM10 "owner user posts to the account endpoint" mint "const base = a.owner === 'account' ?" "const base = a.owner ?" M18a "want $OKM got {\"matches\":1,\"refused\":\"old-owner-login\"}"
mut XM11 "cleanup by name only, not the answered id" mint "const ours = (t) => !!t && (t.name === a.name || (id !== null && t.id === id));" "const ours = (t) => !!t && t.name === a.name;" M7h 'cleanup DELETE'
# The Node-side token POST (2026-11-28): the dashboard edge answers an in-page write with an HTML 403.
mut XM12 "the token POST sent in-page again" mint "const mr = await postNode(base, {" "const mr = await call('POST', base, {" M1 "want $OKM got {\"contentType\":\"text/html\",\"matches\":0,\"refused\":\"mint\",\"status\":403,\"success\":true}"
mut XM13 "the token POST follows redirects" mint "data: body, failOnStatusCode: false, maxRedirects: 0," "data: body, failOnStatusCode: false," M1 'maxRedirects is undefined'
mut XM14 "the token POST answer read as text" mint "parsed = await r.json();" "parsed = JSON.parse(await r.text());" M1 'read as text'
mut XM15 "the token POST's own atok guard deleted" mint "if (!pgs.atok) return { atok: false };" "" M19 'want {"atok":false} got {"contentType":"application/json","refused":"mint","status":403,"success":false}'
mut XM16 "the token POST answer disposed before it is read" mint "      const contentType = r.headers()['content-type'] || '';
      let parsed" "      await r.dispose();
      const contentType = r.headers()['content-type'] || '';
      let parsed" M1 "want $OKM got {\"contentType\":\"application/json\",\"matches\":0,\"refused\":\"mint\",\"status\":200,\"success\":true}"
# The sink hand-off through page.request (2026-11-28): the run context has no global fetch.
mut XM17 "the sink hand-off sent with a bare global fetch" mint "const sr = await page.request.post(sinkPost, {" "const sr = await fetch(sinkPost, {" N1 'mint called a bare global fetch 1 time(s)'
mut XM18 "the sink answer not disposed" mint "await sr.dispose().catch(() => {});" "" M1 'sink answer was not disposed'
mut XM19 "the sink hand-off timeout dropped" mint "failOnStatusCode: false,
        timeout: 15000," "failOnStatusCode: false," M1 'failOnStatusCode or timeout'
# The sink proves itself (CTO R3) and the session state is checked first (CTO R2).
mut XM20 "any non-empty sink answer accepted" mint "(await sr.text()) === sinkAnswer;" "(await sr.text()) !== '';" M9d "\"success\":true} $MINTED"
mut XM21 "the tamper check deleted" mint "if (rq !== page.context().request
      || ['post', 'delete', 'fetch', '_innerFetch'].some((k) => Object.hasOwn(rq, k))) {" "if (false) {" T1 'want {"refused":"tampered"} got {"error":"Patched","matches":0,"success":true}'
mut XM31 "the tamper check misses an own post" mint "['post', 'delete'" "['delete'" T1 'want {"refused":"tampered"} got {"error":"Patched","matches":0,"success":true}'
mut XM32 "the tamper check misses an own delete" mint "['post', 'delete'" "['post'" T1b "want {\"refused\":\"tampered\"} $MINTED"
mut XM33 "the tamper check misses an own fetch" mint "'delete', 'fetch', '_innerFetch'" "'delete', '_innerFetch'" T1c "want {\"refused\":\"tampered\"} $MINTED"
mut XM34 "the tamper check misses an own _innerFetch" mint ", '_innerFetch'].some" "].some" T1d "want {\"refused\":\"tampered\"} $MINTED"
mut XM22 "the trace stop deleted" mint "await page.context().tracing.stop().catch(() => {});" "" T3 'trace stops'
mut XM23 "the cleanup DELETE answer not disposed" mint "          await r.dispose().catch(() => {});
        }" "        }" M8 'DELETE answers were not disposed'
mut XM24 "owner user reads the account group list" mint "\`\${base}/permission_groups\`" "\`/api/v4/accounts/\${acct}/tokens/permission_groups\`" M18d '"matches":0,"refused":"groups"'
mut XM25 "owner account reads the user group list" mint "\`\${base}/permission_groups\`" "'/api/v4/user/tokens/permission_groups'" M18e '"matches":0,"refused":"groups"'
mut XM26 "an empty user list accepted" mint "listed.tokens.length === 0 || !listed.tokens.every" "!listed.tokens.every" M20a "want {\"refused\":\"listing\"} $MINTED"
mut XM27 "a user list row without an id accepted" mint "listed.tokens.length === 0 || !listed.tokens.every((t) => t && typeof t.id === 'string')" "listed.tokens.length === 0" M20b "no id: want {\"refused\":\"listing\"} $MINTED"
mut XM28 "a non-string id accepted" mint "every((t) => t && typeof t.id === 'string')" "every((t) => t && t.id)" M20b "a numeric id: want {\"refused\":\"listing\"} $MINTED"
mut XM29 "a null list row not handled" mint "every((t) => t && typeof t.id" "every((t) => typeof t.id" M20b 'null: want {"refused":"listing"} got {"error":"TypeError"}'
mut XM30 "an empty account list refused" mint "    if (a.owner === 'user') {
      if (listed" "    if (listed.tokens.length === 0) return safe({ refused: 'listing' });
    if (a.owner === 'user') {
      if (listed" M20c 'got {"refused":"listing"}'
# Instrument rows: the P-shape/P-leak check and the page-serialization emulation must each catch a real slip.
mut XL1 "a revoke return bypasses the guard and carries the atok" revoke "return safe({ status: r.status(), contentType, success });" "return { status: r.status(), contentType, success, atok: l.atok };" R1 'P-shape'
mut XL2 "an in-page function closes over a Node-side variable" revoke "if (t.id.startsWith(prefix)) hits.push" "if (t.id.startsWith(a.pin)) hits.push" R1 'ReferenceError'
mut XL3 "a read return bypasses the guard with resource keys" read "return safe({ success: true, policies, skipped });" "return { success: true, policies, skipped, keys: t.policies.map((p) => Object.keys(p.resources)) };" D5 'P-shape'
# The late-atok wait (2026-11-28): each body's wait is load-bearing, and its .catch keeps signed-out a refusal.
WAIT_LINE="    await page.waitForFunction(() => !!(window.bootstrap && window.bootstrap.atok), null, { timeout: 15000, polling: 100 }).catch(() => {});
"
mut XW1 "the read wait deleted" read "$WAIT_LINE" "" L1 '"atok":false'
mut XW2 "the mint wait deleted" mint "$WAIT_LINE" "" L2 '"atok":false'
mut XW3 "the revoke wait deleted" revoke "$WAIT_LINE" "" L3 '"atok":false'
mut XW4 "the read wait's .catch dropped" read "polling: 100 }).catch(() => {});" "polling: 100 });" D7 '"error":"TimeoutError"'
GOTO_LINE="    await page.goto(\`\${DASH}/profile/api-tokens\`, { waitUntil: 'domcontentloaded' });
"
mut XW5 "the read wait moved above its goto" read "$GOTO_LINE$WAIT_LINE" "$WAIT_LINE$GOTO_LINE" L1 '"atok":false'
mut XW6 "a second goto after the revoke wait" revoke "$WAIT_LINE" "$WAIT_LINE$GOTO_LINE" L3 '"atok":false'
mut XW7 "the read wait timeout 15 ms" read "timeout: 15000, polling: 100" "timeout: 15, polling: 100" L1 'wait timeout 15 '
mut XW8 "the read wait polls 'raf'" read "timeout: 15000, polling: 100" "timeout: 15000, polling: 'raf'" L1 'wait polling raf'
mut XW9 "the read wait called with two arguments" read "window.bootstrap.atok), null, { timeout" "window.bootstrap.atok), { timeout" L1 'wait timeout undefined'
mut XW10 "the read wait condition true before the atok" read "() => !!(window.bootstrap && window.bootstrap.atok), null" "() => !!window.bootstrap, null" L1 'the wait condition is not'
mut XW11 "the mint wait's .catch dropped" mint "polling: 100 }).catch(() => {});" "polling: 100 });" M3 '"error":"TimeoutError"'
mut XW12 "the revoke wait's .catch dropped" revoke "polling: 100 }).catch(() => {});" "polling: 100 });" R6 '"error":"TimeoutError"'
# The runbook's mint holds (#13137 rulings E, I): each mutant is a perl edit of the hold lines.
HOLD_PINS="$(sed -nE 's/^# P5-MANIFEST CF_[^ ]+ +\| ([0-9a-f]{8}) .*/"\1"/p' "$BOOTSTRAP" | paste -sd, -)"; export HOLD_PINS
rb_mut() { # <id> <label> <perl -0pe expression over the whole runbook> <row> <expected text>
  perl -0pe "$3" "$RUNBOOK" > "$M/$1.md"
  ! cmp -s "$RUNBOOK" "$M/$1.md"; check "$1 lands" $?
  P5_HOLDS="$M/$1.md" killed_row "$MINT" "$REVOKE" "$READ" "$4" "$5"; check "$1 ($2) turns $4 RED naming $5" $?
}
hold_mut() { rb_mut "$1" "$2" 's{^(- Hold:.*\n)}{local $_ = $1; '"$3"'; $_}gme' "$4" "$5"; }   # edits only the hold lines
hold_mut XH1 "the PAGERULES mint hold account-owned" 's/"owner":"user"/"owner":"account"/; s/,"refuse_ids":\[[^\]]*\]//' H3 'CF_API_TOKEN_PAGERULES_READ: not posted to the user endpoint'
hold_mut XH2 "refuse_ids removed" 's/,"refuse_ids":\[[^\]]*\]//' H4 'CF_API_TOKEN_PAGERULES_READ: {"refused":"args:refuse_ids"}'
hold_mut XH3 "refuse_ids set to the manifest pins" 's/("refuse_ids":)\[[^\]]*\]/$1\[$ENV{HOLD_PINS}\]/' H5 'refuse_ids holds a manifest pin'
hold_mut XH4 "refuse_ids carries an id outside section 2" 's/("refuse_ids":\[)/$1"0badf00d",/' H5 'refuse_ids holds an id outside section 2'
hold_mut XH5 "refuse_ids empty" 's/("refuse_ids":)\[[^\]]*\]/$1\[\]/' H5 'refuse_ids empty'
hold_mut XH43 "refuse_ids carries a revoked old-owner token" 's/("refuse_ids":\[)/$1"34acd675",/' H5 'refuse_ids holds a revoked old-owner token'
hold_mut XH6 "a mint hold deleted" '$_ = "" if /mint of `CF_API_TOKEN_AUDIT`/' H2 'got 2 lines and 2 objects'
hold_mut XH7 "a fourth mint hold added" '$_ .= $_ if /mint of `CF_API_TOKEN_AUDIT`/' H2 'got 4 lines and 4 objects'
hold_mut XH8 "no mint object extracted" 's/p5-mint\.js/p5-other.js/' H2 'got 0 lines and 0 objects'
hold_mut XH9 "a hold without Operator-authorizes" 's/Operator-authorizes: // if /^- Hold: Operator-authorizes: revoke `CF_API_TOKEN_AUDIT`/' H1 ', 1 without Operator-authorizes'
hold_mut XH10 "the PAGERULES mint hold widened to DNS Read" 's/<zone groups>/["Page Rules Read","DNS Read"]/ if /mint of `CF_API_TOKEN_PAGERULES_READ`/' H4 'CF_API_TOKEN_PAGERULES_READ: posted groups'
hold_mut XH11 "the PAGERULES mint hold stores past _NEXT" 's/CF_API_TOKEN_PAGERULES_READ_NEXT/CF_API_TOKEN_PAGERULES_READ/ if /mint of /' H8 'CF_API_TOKEN_PAGERULES_READ: the shell tail is not the _NEXT write'
hold_mut XH12 "the ANALYTICS mint hold stores another key's .tok" 's/cf_api_token_analytics_read\.tok/cf_api_token_audit.tok/g if /mint of /' H8 'CF_API_TOKEN_ANALYTICS_READ: the shell tail is not the _NEXT write'
hold_mut XH13 "old_id and new_id swapped in the AUDIT revoke hold" 's/"old_id":"<old_id>","new_id":"<new_id>"/"old_id":"<new_id>","new_id":"<old_id>"/ if /revoke `CF_API_TOKEN_AUDIT`/' H6 'CF_API_TOKEN_AUDIT: {"refused":"pin"}'
hold_mut XH14 "a revoke hold's pin is not the manifest pin" 's/"pin":"[0-9a-f]{8}"/"pin":"0badf00d"/ if /revoke `CF_API_TOKEN_ANALYTICS_READ`/' H6 "CF_API_TOKEN_ANALYTICS_READ: the hold's three pins are not the manifest pin"
hold_mut XH15 "a revoke hold deleted" '$_ = "" if /revoke `CF_API_TOKEN_AUDIT`/' H6 'want 3 revoke holds, one per manifest key, got 2'
hold_mut XH16 "the PAGERULES revoke hold without a scope" 's/,"scope":"<old_owner>"// if /revoke `CF_API_TOKEN_PAGERULES_READ`/' H6 'CF_API_TOKEN_PAGERULES_READ: {"refused":"args:scope"}'
rb_mut XH17 "old_id dropped from the section 12 step 4 retire" 's/("pin":"<bad_id8>"),"old_id":"<old_id>"/$1/' H7 'object 1 CF_API_TOKEN_AUDIT: {"refused":"args:old_id"}'
rb_mut XH18 "pin and old_id swapped in the unheld-mint retire" 's/"pin":"<id8>","old_id":"<old_id>"/"pin":"<old_id>","old_id":"<id8>"/' H7 'object 2 CF_API_TOKEN_AUDIT: {"refused":"retire-name"}'
rb_mut XH19 "a retire object removed" 's/\{"mode":"retire"[^}]*\}//' H7 'want 2 retire objects, got 1'
rb_mut XH20 "REFUSED dropped from the record lookup" 's/\|REFUSED\b//' H9 'the lookup does not list REFUSED'
rb_mut XH41 "UNHELD dropped from the record lookup" 's/\|UNHELD\b//' H9 'the lookup does not list UNHELD'
rb_mut XH42 "the section 5 P5-UNHELD gate dropped" 's/A `P5-UNHELD` for this key/A note for this key/' H9 'section 5 has no P5-UNHELD gate before a mint'
rb_mut XH21 "the 1a key condition dropped" 's/(1a\. Only when the)\s+rolled-back\s+key\s+is\s+not\s+`CF_API_TOKEN_AUDIT`/$1/' H10 'no 1a key condition'
rb_mut XH22 "the 1b key condition widened" 's/(1b\. Only when the\s+rolled-back\s+key\s+is)\s+`CF_API_TOKEN_AUDIT`/$1 any key/' H10 'no 1b key condition'
# J2, J3, J6: the revoke holds' REVOKE_READY condition, the P5-REFUSED gate and post, the rollback fragments, the account_id rule.
hold_mut XH23 "the PAGERULES revoke hold not tied to REVOKE_READY" 's/only after (?=`bash)/after /' H6 'CF_API_TOKEN_PAGERULES_READ: the hold does not wait for its own REVOKE_READY line'
hold_mut XH24 "the AUDIT revoke hold waits for another key's REVOKE_READY" 's/(SOLEUR_P5_REVOKE_READY key=)CF_API_TOKEN_AUDIT /$1CF_API_TOKEN_ANALYTICS_READ /' H6 'CF_API_TOKEN_AUDIT: the hold does not wait for its own REVOKE_READY line'
hold_mut XH25 "the ANALYTICS revoke hold waits for a REFUSED line" 's/SOLEUR_P5_REVOKE_READY(?= key=CF_API_TOKEN_ANALYTICS_READ )/SOLEUR_P5_STAGED_READ/' H6 'CF_API_TOKEN_ANALYTICS_READ: the hold does not wait for its own REVOKE_READY line'
rb_mut XH26 "the <old_id> placeholder from another line" 's/^(- `<old_id>`, [^\n]*\x60)SOLEUR_P5_REVOKE_READY/$1SOLEUR_P5_PREV/m' H6 'the <old_id> placeholder line does not name REVOKE_READY as its source'
rb_mut XH27 "the section 5 P5-REFUSED gate dropped" 's/Before any mint: a `P5-REFUSED`/Before any mint: a note/' H9 'section 5 has no P5-REFUSED gate before a mint'
rb_mut XH28 "the gate reads the newest record only" 's/any such record, not only\s+the\s+newest/the newest one/' H9 'the section 5 gate does not count every matching record'
rb_mut XH29 "the gate does not compare owners" 's/whose\s+`owner`\s+equals\s+the\s+hold\x27s\s+owner//' H9 'the section 5 gate does not match key, pin and owner'
rb_mut XH30 "owner= dropped from the P5-REFUSED post" 's/(`P5-REFUSED key=<KEY> pin=<the pin> id8=<new_id>) owner=<owner>`/$1`/' H9 'the section 12 P5-REFUSED post lacks owner='
rb_mut XH31 "1a without holder-copies" 's/(1a\..*?run the\s+)`holder-copies`/$1`swap`/s' H10 '1a does not carry `holder-copies`'
rb_mut XH32 "1a allows an undo" 's/never\s+undo/undo/' H10 '1a does not carry never undo'
rb_mut XH33 "1b without the value=new holders" 's/(1b\..*?)`value=new`/$1`value=other`/s' H10 '1b does not carry value=new and then value=old'
rb_mut XH34 "1b without the value=old read-back" 's/(1b\..*?`value=new`.*?)`value=old`/$1`value=other`/s' H10 '1b does not carry value=new and then value=old'
rb_mut XH35 "1b without the _PREV read" 's/(1b\..*?)state=pinned/$1state=denied/s' H10 '1b does not carry state=pinned'
rb_mut XH36 "the account_id rule dropped (revoke holds)" 's/^- Where a `scope` fills to `account`[^\n]*\n//m' H6 'want one account_id rule line, got 0'
rb_mut XH37 "the account_id rule dropped (retire objects)" 's/^- Where a `scope` fills to `account`[^\n]*\n//m' H7 'want one account_id rule line, got 0'
rb_mut XH38 "the account_id rule names another account" 's/^(- Where a `scope` fills to `account`[^\n]*"account_id":")[0-9a-f]{8}/${1}0badf00d/m' H6 'CF_API_TOKEN_AUDIT: {"contentType":"application/json","status":404,"success":false}'
rb_mut XH39 "no account_id clause beside the step 4 retire" 's/\(plus `"account_id"` for `account`\)//' H7 'object 1: no plus "account_id" clause beside it'
rb_mut XH40 "no account_id clause beside the unheld-mint retire" 's/(Unheld mint \(section 1 row 5\).*?)\(plus `"account_id"`\s+for/$1(for/s' H7 'object 2: no plus "account_id" clause beside it'
# Citation coverage: a sha written outside the <body> (sha256=<hex>) form is not silently uncited.
cp "$RUNBOOK" "$M/XC1.md"
FROM='retire the bad token with `p5-revoke.js` (sha256=' TO='retire the bad token with `p5-revoke.js` at sha256=' perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$M/XC1.md"
! cmp -s "$RUNBOOK" "$M/XC1.md"; check "XC1 lands" $?
cite_check "$M/XC1.md"
[[ "$bad_cite" -ne 0 && "$OUT" == *"64-hex values"* ]]; check "XC1 (a runbook sha outside the citation form) turns the citation check RED" $?
# Sink mutants: scored only when the named row's FAIL line appears.
sink_mut() { # <id> <label> <from> <to> <row FAIL prefix>
  local err="$M/$1.err"
  mutate "$SINK" "$M/$1.py" "$3" "$4"; check "$1 lands" $?
  ( FAIL=0; run_sink_rows "$M/$1.py" >/dev/null 2>"$err" )
  OUT="$(cut -c1-200 "$err" | tr '\n' ' ')"
  grep -qF -- "[FAIL] $5" "$err"; check "$1 ($2) turns $5 RED" $?
}
sink_mut XS1 "sink peer check deleted" 'if self.client_address[0] != "127.0.0.1":' 'if False:' "S2b reason=peer"
sink_mut XS2 "sink keeps a partial file on a failed fsync" 'os.unlink(out)' 'pass' "S8 a failed fsync -> reason=write"

# --- anti-vacuity floor: EXACT counts (reported directly, never through fail()) -----------------
TOTAL=$((PASS + FAIL))
SELFTEST_PASSES=1
EXPECT_FULL=516
EXPECT_MUTANTS=303
case "$MODE" in full) want_n="$EXPECT_FULL" ;; *) want_n="$EXPECT_MUTANTS" ;; esac
if [[ $((TOTAL - SELFTEST_PASSES)) -ne "$want_n" ]]; then
  printf '  [FAIL] anti-vacuity floor: %s assertions ran in %s mode, the exact floor is %s\n' "$((TOTAL - SELFTEST_PASSES))" "$MODE" "$want_n" >&2
  printf 'Total: %s assertions, %s failed\n' "$TOTAL" "$((FAIL + 1))"
  exit 1
fi
echo "Total: ${TOTAL} assertions, ${FAIL} failed (mode=${MODE})"
[[ "$FAIL" -eq 0 ]]
