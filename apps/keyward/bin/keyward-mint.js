// keyward-mint.js — #13799 Phase 3: ONE keyward Cloudflare API token mint on the dedicated keyward account
// (ef4cdddb9aae42cb52055c99a4e8b912), run in the operator's signed-in dashboard session. Permission-group read,
// token POST, policy read-back and the hand-off to the 127.0.0.1 sink run in this one body. Modeled on the
// #12931 Phase 5 body p5-mint.js (archived beside p5-sink.py in
// knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/), which cannot be
// reused: it requires zone groups, Read-only groups, a cf_api_token_* name and a 30-day expiry. Guard 5 of
// knowledge-base/project/plans/archive/20261209-133220-2026-12-09-feat-keyward-dedicated-cloudflare-account-plan.md is this file's
// contract. Nothing is edited into this file: its sha256 is pinned in keyward-browser.sha256, and every per-mint
// value arrives in the single JSON argument object below.
//
// SHAPE. This file is ONE function expression `(args) => async (page) => {...}` with no trailing semicolon. The
// run file is `(<this file>)(JSON.parse(<string>))`, where <string> is the argument object re-encoded as ONE JSON
// string literal, so the argument is data and never JavaScript. Pass the run file to Playwright MCP
// `browser_run_code_unsafe`, which evaluates `(<run-file>)` to the inner `async (page) => ...` and calls it with
// the current tab's page. The tool echoes the code it ran, so ARGS carries no secret. Composition (run from the
// repo root, after `cd apps/keyward/bin && sha256sum -c keyward-browser.sha256` passes):
//   A="$(jq -sce 'if length==1 and (.[0]|type)=="object" then .[0] else error("not one object") end' \
//        <<<'<ARGS-JSON>' | jq -Rs .)" && mkdir -p .playwright-mcp \
//     && { printf '('; cat apps/keyward/bin/keyward-mint.js; printf ')(JSON.parse(%s))\n' "$A"; } \
//        > .playwright-mcp/keyward-mint.run.js
//
// THE SINK is the archived p5-sink.py, run IN PLACE (never copied) once its sha256 equals the pin
// 67d960eb4bbfe73165019f89fbdf0c4ca39b89dcca7333821954fa28d9cbe94a:
//   S=knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/p5-sink.py
//   [ "$(sha256sum "$S" | cut -d' ' -f1)" = 67d960eb4bbfe73165019f89fbdf0c4ca39b89dcca7333821954fa28d9cbe94a ] \
//     && (umask 077; mkdir -p "$XDG_RUNTIME_DIR/keyward" && python3 -I "$S" --out "$XDG_RUNTIME_DIR/keyward/<role>-token" --timeout 900)
// It prints `SOLEUR_P5_SINK url=http://127.0.0.1:<port>/<nonce>#<answer>`; pass that url verbatim as `sink_url`.
// --out must be absolute, must not exist and must sit outside every git work tree; the file is written 0600.
// The runtime tmpfs is used because the sink refuses a path inside a git work tree, and an operator's home can be
// one (measured 2026-12-09); deploy reads the deploy token from KEYWARD_DEPLOY_TOKEN_FILE.
//
// ARGS (any missing, malformed or unknown field refuses before any request):
//   owner           required: "account" (the only owner: the token belongs to the dedicated account)
//   account_id      required: exactly the committed constant ef4cdddb9aae42cb52055c99a4e8b912; every request
//                   path is built from the constant, never from this field
//   name            required: /^keyward-(rehearsal|deploy|minter)-\d{8}$/; the role picks the group set
//   account_groups  required: EXACTLY the role's account permission-group set (order free, no duplicates):
//                     rehearsal  Workers Scripts Read
//                     deploy     Workers Scripts Write, Account API Tokens Read, Account Settings Read
//                     minter     Account API Tokens Write
//                   granted only on com.cloudflare.api.account.<the constant>; no zone resource ever
//   expires_on      required: "YYYY-MM-DDTHH:MM:SSZ", no earlier than now + 1 hour, no later than now + 1 day
//   sink_url        required: "http://127.0.0.1:<port>/<nonce>#<answer>" exactly as p5-sink.py printed it. The
//                   fragment is never sent; the hand-off counts only when the sink answers exactly <answer>
//   zone_id, zone_groups  refused (`args:zone`): a keyward token carries no zone resource
//
// FLOW. Stop any trace an earlier run_code call started and refuse `tampered` a page.request that is not the
// context's own or carries an own post, delete, fetch or _innerFetch; goto
// https://dash.cloudflare.com/profile/api-tokens and wait up to 15 s for window.bootstrap.atok; in-page GET of the
// account's permission_groups list, each name resolved to exactly ONE selectable group whose scopes hold
// com.cloudflare.api.account; in-page list of every page of the account's tokens (20 pages without an end
// refuses `listing`); a token already carrying the exact name refuses `name-exists`; the token POST, Node-side
// (page.request.post with the dashboard atok read from the page just before it, maxRedirects 0); in-page GET of
// the new token and the read-back (one resource key per policy, exactly com.cloudflare.api.account.<constant>,
// value "*", effect allow, group set == the resolved set, name, expires_on and status active as asked); only
// then a Node-side page.request.post of the value to sink_url with maxRedirects 0. The browser_run_code context
// has no global fetch or AbortSignal (measured 2026-11-28 for p5-mint.js), so no Node-side step uses a bare global.
// CLEANUP. Once the POST was sent, every path but the handed-off one re-lists the account's tokens, DELETEs every
// token carrying exactly `name` or the id the POST answered (Node-side page.request.delete), and re-lists again.
// `success:true` on a refused/error return means: every DELETE answered JSON success:true AND the re-list shows
// no token with that name or id.
// Every request carries `x-atok` and `x-cross-site-security: dash`. Writes are Node-side: the dashboard edge
// answered an in-page DELETE (2026-11-26) and an in-page account-token POST (2026-11-28) with an HTML 403. The
// token POST's answer (which carries the value) is read with json() only, never text().
//
// ENDPOINTS (dash.cloudflare.com/api/v4 proxies the public v4 API with the session):
//   GET    /accounts/{account_id}/tokens/permission_groups  developers.cloudflare.com/api/resources/accounts/subresources/tokens/subresources/permission_groups/methods/list/
//   GET    /accounts/{account_id}/tokens                    developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/list/
//   POST   /accounts/{account_id}/tokens                    developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/create/
//   GET    /accounts/{account_id}/tokens/{token_id}         developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/get/
//   DELETE /accounts/{account_id}/tokens/{token_id}         developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/delete/
//
// RETURN. Only these keys ever appear: atok, matches, refused, status, contentType, success, error, id8,
// del_status, del_contentType.
//   BEFORE THE POST (no token can exist from this run):
//   {atok:false}                               the page is signed out (no window.bootstrap.atok)
//   {refused:"args:<field>"}                   a bad argument (object, unknown, zone, or the field's name)
//   {refused:"origin"}                         the page is not on https://dash.cloudflare.com
//   {refused:"groups", matches:<n>}            only n of the asked names resolved to exactly one account group
//   {refused:"tampered"}                       page.request is not the context's own, or carries an own method
//   {refused:"listing"}                        the token list did not end within 20 pages
//   {refused:"name-exists", matches:<n>}       n tokens already carry this exact name
//   {status, contentType, success:false}       the group read or the list answered no usable result
//   AFTER THE POST (a token MAY have been stored; the cleanup ran):
//   {status, contentType, success:true, id8}   MINTED and handed off: POST status, read-back passed, sink answered
//   {refused:"mint"|"mint-shape"|"readback"|"sink", [id8], status, contentType, success, [matches],
//    [del_status, del_contentType]}            as p5-mint.js: success is the cleanup verdict; success:false means a
//                                              token with this name or id MAY still exist: stop and revoke
//                                              before any re-mint. keyward-revoke.js with only account_id
//                                              lists every keyward-* token as {name, id8}; then run it
//                                              again with that id8 and name
//   {error:<e.name>}                           a thrown error before the POST was sent
//   {error:<e.name>, [id8, status, contentType], success, [matches, del_status, del_contentType]}
//                                              a thrown error after the POST was sent; the cleanup as above
// Never returned, logged, put in the page or thrown: the token value, the atok, a full id, e.message. A final
// guard drops any return that breaks this allowlist to {error:"ShapeError"}.
(args) => async (page) => {
  const DASH = 'https://dash.cloudflare.com';
  const ACCT = 'ef4cdddb9aae42cb52055c99a4e8b912';
  const HEX8 = /^[0-9a-f]{8}$/;
  const HEX32 = /^[0-9a-f]{32}$/;
  const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}$/;
  const SHAPES = {
    rehearsal: ['Workers Scripts Read'],
    deploy: ['Workers Scripts Write', 'Account API Tokens Read', 'Account Settings Read'],
    minter: ['Account API Tokens Write'],
  };
  const MIN_LIFE_MS = 3600000;
  const MAX_LIFE_MS = 86400000;
  const PER = 50;
  const PAGES = 20;
  const KEYS = ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error', 'id8', 'del_status',
    'del_contentType'];
  const ARG_KEYS = ['owner', 'account_id', 'name', 'account_groups', 'expires_on', 'sink_url'];
  const REFUSALS = ['args:object', 'args:unknown', 'args:zone', ...ARG_KEYS.map((k) => `args:${k}`), 'origin',
    'groups', 'listing', 'name-exists', 'mint', 'mint-shape', 'readback', 'sink', 'tampered'];

  const safe = (r) => {
    if (!r || typeof r !== 'object') return { error: 'ShapeError' };
    for (const k of Object.keys(r)) {
      const v = r[k];
      const ok = (k === 'atok' && v === false)
        || (k === 'matches' && Number.isInteger(v) && v >= 0 && v < 100000)
        || (k === 'refused' && REFUSALS.includes(v))
        || ((k === 'status' || k === 'del_status') && Number.isInteger(v) && v >= 0 && v < 1000)
        || ((k === 'contentType' || k === 'del_contentType') && typeof v === 'string' && /^[a-z0-9.+\/-]{0,64}$/.test(v))
        || (k === 'success' && typeof v === 'boolean')
        || (k === 'error' && typeof v === 'string' && /^[A-Za-z][A-Za-z0-9]{0,39}$/.test(v))
        || (k === 'id8' && typeof v === 'string' && HEX8.test(v));
      if (!KEYS.includes(k) || !ok) return { error: 'ShapeError' };
    }
    return r;
  };
  const ctOf = (raw) => {
    const t = String(raw || '').toLowerCase().split(';')[0].trim();
    if (t === '') return '';
    return /^[a-z0-9.+-]{1,30}\/[a-z0-9.+-]{1,33}$/.test(t) ? t : 'other';
  };
  const errName = (e) => {
    const n = e && typeof e.name === 'string' ? e.name : '';
    return /^[A-Za-z][A-Za-z0-9]{0,39}$/.test(n) ? n : 'Error';
  };

  // ---- arguments: the one validation every POST goes through (Guard 5) ------------------------------------
  const a = args;
  if (!a || typeof a !== 'object' || Array.isArray(a)) return safe({ refused: 'args:object' });
  if (Object.hasOwn(a, 'zone_id') || Object.hasOwn(a, 'zone_groups')) return safe({ refused: 'args:zone' });
  if (Object.keys(a).some((k) => !ARG_KEYS.includes(k))) return safe({ refused: 'args:unknown' });
  if (a.owner !== 'account') return safe({ refused: 'args:owner' });
  if (a.account_id !== ACCT) return safe({ refused: 'args:account_id' });
  const nm = typeof a.name === 'string' ? NAME_RE.exec(a.name) : null;
  if (!nm) return safe({ refused: 'args:name' });
  const want = SHAPES[nm[1]];
  const ag = a.account_groups;
  if (!Array.isArray(ag) || !ag.every((g) => typeof g === 'string') || new Set(ag).size !== ag.length
    || ag.length !== want.length || !want.every((g) => ag.includes(g))) {
    return safe({ refused: 'args:account_groups' });
  }
  const exp = typeof a.expires_on === 'string' && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(a.expires_on)
    ? Date.parse(a.expires_on) : NaN;
  if (Number.isNaN(exp) || exp < Date.now() + MIN_LIFE_MS || exp > Date.now() + MAX_LIFE_MS) {
    return safe({ refused: 'args:expires_on' });
  }
  const sinkM = typeof a.sink_url === 'string'
    && /^(http:\/\/127\.0\.0\.1:[0-9]{1,5}\/[A-Za-z0-9_-]{16,128})#([A-Za-z0-9_-]{32})$/.exec(a.sink_url);
  if (!sinkM) return safe({ refused: 'args:sink_url' });
  const sinkPost = sinkM[1];
  const sinkAnswer = sinkM[2];
  const acct = ACCT;
  const base = `/api/v4/accounts/${acct}/tokens`;
  const ACCT_SCOPE = 'com.cloudflare.api.account';
  const acctKey = `${ACCT_SCOPE}.${acct}`;

  // ---- helpers --------------------------------------------------------------------------------------------
  // Runs IN THE PAGE (serialized by page.evaluate: it may use no Node-side variable). GETs only.
  const inPage = async ({ path }) => {
    if (location.origin !== 'https://dash.cloudflare.com') return { origin: false };
    const atok = window.bootstrap && window.bootstrap.atok;
    if (!atok) return { atok: false };
    const r = await fetch(path, {
      method: 'GET', headers: { 'x-atok': atok, 'x-cross-site-security': 'dash' }, credentials: 'same-origin',
    });
    const contentType = r.headers.get('content-type') || '';
    let json = null;
    if (/json/i.test(contentType)) { try { json = await r.json(); } catch (e) { json = null; } }
    return { status: r.status, contentType, json };
  };
  const get = (path) => page.evaluate(inPage, { path });
  const readAtok = () => page.evaluate(() => ({ origin: location.origin === 'https://dash.cloudflare.com',
    atok: (window.bootstrap && window.bootstrap.atok) || null }));
  // Runs NODE-SIDE: the token POST, through the page's request context (cookies included).
  const postNode = async (path, body) => {
    const pgs = await readAtok();
    if (!pgs.origin) return { origin: false };
    if (!pgs.atok) return { atok: false };
    const r = await page.request.post(`${DASH}${path}`, {
      headers: { 'x-atok': pgs.atok, 'x-cross-site-security': 'dash', 'content-type': 'application/json' },
      data: body, failOnStatusCode: false, maxRedirects: 0, timeout: 30000,
    });
    try {
      const contentType = r.headers()['content-type'] || '';
      let parsed = null;
      if (/json/i.test(contentType)) { try { parsed = await r.json(); } catch (e) { parsed = null; } }
      return { status: r.status(), contentType, json: parsed };
    } finally {
      await r.dispose().catch(() => {});
    }
  };
  const notOk = (r) => r.status !== 200 || !r.json || r.json.success !== true;
  const statusOf = (r) => ({ status: r.status, contentType: ctOf(r.contentType), success: false });

  const listAll = async () => {
    const tokens = [];
    for (let n = 1; n <= PAGES; n += 1) {
      const lr = await get(`${base}?page=${n}&per_page=${PER}`);
      if (lr.atok === false) return { stop: { atok: false } };
      if (lr.origin === false) return { stop: { refused: 'origin' } };
      if (notOk(lr) || !Array.isArray(lr.json.result)) return { stop: statusOf(lr) };
      tokens.push(...lr.json.result);
      const ri = lr.json.result_info || {};
      const per = Number.isInteger(ri.per_page) && ri.per_page > 0 && ri.per_page <= PER ? ri.per_page : PER;
      const more = Number.isInteger(ri.total_count) && tokens.length < ri.total_count;
      if (lr.json.result.length < per && !more) return { tokens };
    }
    return { stop: { refused: 'listing' } };
  };

  let id = null;
  // The cleanup: DELETE (Node-side) every listed token carrying exactly a.name or the id the POST answered, then
  // re-list. Returns {success[, matches, del_status, del_contentType]}; success only on a verified-clean re-list.
  const cleanup = async () => {
    const out = { success: false };
    const ours = (t) => !!t && (t.name === a.name || (id !== null && t.id === id));
    try {
      const pgs = await readAtok();
      if (!pgs.origin || !pgs.atok) return out;
      const before = await listAll();
      if (!before.tokens) return out;
      let allDeleted = true;
      for (const t of before.tokens) {
        if (!ours(t)) continue;
        if (typeof t.id !== 'string' || !HEX32.test(t.id)) { allDeleted = false; continue; }
        const r = await page.request.delete(`${DASH}${base}/${t.id}`, {
          headers: { 'x-atok': pgs.atok, 'x-cross-site-security': 'dash' }, failOnStatusCode: false,
          maxRedirects: 0, timeout: 30000,
        });
        const contentType = ctOf(r.headers()['content-type']);
        let ok = false;
        try {
          if (/json/.test(contentType)) {
            try { const j = await r.json(); ok = r.status() === 200 && !!j && j.success === true; } catch (e) { ok = false; }
          }
        } finally {
          await r.dispose().catch(() => {});
        }
        if (!ok) {
          allDeleted = false;
          if (out.del_status === undefined) { out.del_status = r.status(); out.del_contentType = contentType; }
        }
      }
      const after = await listAll();
      if (!after.tokens) return out;
      out.matches = after.tokens.filter(ours).length;
      out.success = allDeleted && out.matches === 0;
      return out;
    } catch (e) {
      out.success = false;
      return out;
    }
  };

  const eqSet = (x, y) => x.size === y.size && [...x].every((v) => y.has(v));
  const readbackPasses = (t, acctIds) => {
    if (!t || typeof t !== 'object' || !Array.isArray(t.policies) || t.policies.length === 0) return false;
    const got = new Set();
    for (const p of t.policies) {
      if (!p || p.effect !== 'allow') return false;
      const res = p.resources;
      if (!res || typeof res !== 'object' || Array.isArray(res)) return false;
      const keys = Object.keys(res);
      if (keys.length !== 1 || keys[0] !== acctKey || res[acctKey] !== '*') return false;
      if (!Array.isArray(p.permission_groups) || p.permission_groups.length === 0) return false;
      for (const g of p.permission_groups) {
        if (!g || !acctIds.has(g.id)) return false;
        got.add(g.id);
      }
    }
    return eqSet(got, acctIds) && t.name === a.name && Date.parse(t.expires_on) === exp && t.status === 'active';
  };

  let secret = null;
  let posted = false;
  let handed = false;
  let postInfo = {};
  const failAfterPost = async (reason) => {
    secret = null;
    return safe({ refused: reason, ...(id !== null ? { id8: id.slice(0, 8) } : {}), ...postInfo, ...(await cleanup()) });
  };
  try {
    // 0. the session itself (p5-mint.js step 0, CTO R2 of #12931).
    await page.context().tracing.stop().catch(() => {});
    const rq = page.request;
    if (rq !== page.context().request
      || ['post', 'delete', 'fetch', '_innerFetch'].some((k) => Object.hasOwn(rq, k))) {
      return safe({ refused: 'tampered' });
    }
    await page.goto(`${DASH}/profile/api-tokens`, { waitUntil: 'domcontentloaded' });
    await page.waitForFunction(() => !!(window.bootstrap && window.bootstrap.atok), null, { timeout: 15000, polling: 100 }).catch(() => {});

    // 1. permission groups: each asked name -> exactly one selectable account-scoped group.
    const pg = await get(`${base}/permission_groups`);
    if (pg.origin === false) return safe({ refused: 'origin' });
    if (pg.atok === false) return safe({ atok: false });
    if (notOk(pg) || !Array.isArray(pg.json.result)) return safe(statusOf(pg));
    const resolved = want.map((n) => {
      const hits = pg.json.result.filter((g) => g && g.name === n && Array.isArray(g.scopes)
        && g.scopes.includes(ACCT_SCOPE) && g.is_selectable !== false && typeof g.id === 'string' && g.id.length > 0);
      return hits.length === 1 ? hits[0].id : null;
    });
    const nres = resolved.filter((x) => x !== null).length;
    if (nres !== want.length) return safe({ refused: 'groups', matches: nres });
    const acctIds = new Set(resolved);

    // 2. one token per exact name.
    const listed = await listAll();
    if (!listed.tokens) return safe(listed.stop);
    const same = listed.tokens.filter((t) => t && t.name === a.name).length;
    if (same !== 0) return safe({ refused: 'name-exists', matches: same });

    // 3. the mint. From here on every non-handed-off path runs the cleanup.
    const policies = [{
      effect: 'allow', permission_groups: [...acctIds].map((g) => ({ id: g })), resources: { [acctKey]: '*' },
    }];
    posted = true;
    const mr = await postNode(base, { name: a.name, policies, expires_on: a.expires_on });
    if (mr.atok === false) return safe({ atok: false });
    if (mr.origin === false) return safe({ refused: 'origin' });
    postInfo = { status: mr.status, contentType: ctOf(mr.contentType) };
    const res = mr.json && mr.json.result;
    if (res && typeof res.id === 'string' && HEX32.test(res.id)) id = res.id;
    if (res && typeof res.value === 'string') secret = res.value;
    if (res) { delete res.value; }
    if (notOk(mr)) return await failAfterPost('mint');
    if (id === null || secret === null || secret.length < 20) return await failAfterPost('mint-shape');

    // 4. the policy read-back, from a fresh GET of the stored token.
    const rb = await get(`${base}/${id}`);
    if (notOk(rb) || !readbackPasses(rb.json.result, acctIds)) return await failAfterPost('readback');

    // 5. the hand-off: Node-side to the one-shot 127.0.0.1 sink, no redirect followed. The value goes nowhere else.
    let sinkOk = false;
    try {
      const sr = await page.request.post(sinkPost, {
        headers: { 'content-type': 'text/plain' }, data: secret, maxRedirects: 0, failOnStatusCode: false,
        timeout: 15000,
      });
      try {
        sinkOk = sr.status() === 200 && (await sr.text()) === sinkAnswer;
      } finally {
        await sr.dispose().catch(() => {});
      }
    } catch (e) {
      sinkOk = false;
    }
    secret = null;
    if (!sinkOk) return await failAfterPost('sink');
    handed = true;
    return safe({ ...postInfo, success: true, id8: id.slice(0, 8) });
  } catch (e) {
    secret = null;
    if (posted && !handed) {
      return safe({ error: errName(e), ...(id !== null ? { id8: id.slice(0, 8) } : {}), ...postInfo, ...(await cleanup()) });
    }
    return safe({ error: errName(e) });
  } finally {
    secret = null;
  }
}
