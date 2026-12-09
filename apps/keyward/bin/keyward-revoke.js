// keyward-revoke.js — #13799 Phase 3: ONE keyward Cloudflare API token delete on the dedicated keyward account
// (ef4cdddb9aae42cb52055c99a4e8b912), run in the operator's signed-in dashboard session. Modeled on the #12931
// Phase 5 body p5-revoke.js (archived in
// knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/). Nothing is
// edited into this file: its sha256 is pinned in keyward-mint.sha256, and every per-run value arrives in the
// single JSON argument object below.
//
// SHAPE. As keyward-mint.js: ONE function expression `(args) => async (page) => {...}`, composed into
// `(<this file>)(JSON.parse(<json string>))` and run through Playwright MCP `browser_run_code_unsafe` (the
// composition line in keyward-mint.js, with this file in place of keyward-mint.js). The tool echoes the code it
// ran, so ARGS carries only the public account id, an 8-hex prefix and a name.
//
// ARGS (any missing, malformed or unknown field refuses before any request):
//   account_id  required: exactly the committed constant ef4cdddb9aae42cb52055c99a4e8b912; the request paths are
//               built from the constant, never from this field
//   id8         required: the 8-hex `id8` keyward-mint.js returned for the token
//   name        required: that token's exact name, /^keyward-(rehearsal|deploy|minter)-\d{8}$/
// The token deleted is the ONE listed token whose id starts with id8; its name must equal `name` exactly. It is
// deleted by its full id (read from the list, never returned).
//
// FLOW. Stop any trace an earlier run_code call started and refuse `tampered` a page.request that is not the
// context's own or carries an own post, delete, fetch or _innerFetch; goto
// https://dash.cloudflare.com/profile/api-tokens and wait up to 15 s for window.bootstrap.atok; in-page list of
// every page of the account's tokens (20 pages without an end refuses `listing`); exactly one token whose id
// starts with id8, else {matches:<n>}; its name equal to `name`, else {refused:"name"}; Node-side
// page.request.delete, no redirect followed, 30 s timeout (an in-page DELETE got an HTML 403 from the dashboard
// edge, measured 2026-11-26); then an in-page re-list. Only 200 with JSON success:true is a delete, and success
// is true only when the re-list also no longer shows that id.
//
// ENDPOINTS:
//   GET    /accounts/{account_id}/tokens?page=&per_page= developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/list/
//   DELETE /accounts/{account_id}/tokens/{token_id}     developers.cloudflare.com/api/resources/accounts/subresources/tokens/methods/delete/
//
// RETURN. Only these keys ever appear: atok, matches, refused, status, contentType, success, error, remaining.
//   {atok:false}                       the page is signed out; nothing deleted
//   {refused:<reason>}                 nothing deleted. Before any request: args:<field> (object, unknown, or the
//                                      field's name), tampered. After the list: origin, listing, name.
//   {matches:<n>}                      n != 1 tokens carry the id8 prefix; nothing deleted
//   {status, contentType, success:false}  the list failed; nothing deleted
//   {status, contentType, success, [remaining]}
//                                      the DELETE answered (status/contentType are the DELETE's). remaining: every
//                                      keyward-* token the re-list shows, as [{name, id8}] (absent when the
//                                      re-list failed, and then success is false). success:false: the token MAY
//                                      still exist.
//   {error:<e.name>}                   a thrown error; a DELETE may have been sent if it came after the list
// Never returned or logged: the atok, a full token id, a token value, e.message. A final guard drops any return
// that breaks this allowlist to {error:"ShapeError"}.
(args) => async (page) => {
  const DASH = 'https://dash.cloudflare.com';
  const ACCT = 'ef4cdddb9aae42cb52055c99a4e8b912';
  const HEX8 = /^[0-9a-f]{8}$/;
  const HEX32 = /^[0-9a-f]{32}$/;
  const NAME_RE = /^keyward-(rehearsal|deploy|minter)-\d{8}$/;
  const SHOWN_RE = /^keyward-[a-z0-9-]{1,60}$/;
  const KEYS = ['atok', 'matches', 'refused', 'status', 'contentType', 'success', 'error', 'remaining'];
  const ARG_KEYS = ['account_id', 'id8', 'name'];
  const REFUSALS = ['args:object', 'args:unknown', ...ARG_KEYS.map((k) => `args:${k}`), 'origin', 'listing', 'name',
    'tampered'];

  const safe = (r) => {
    if (!r || typeof r !== 'object') return { error: 'ShapeError' };
    for (const k of Object.keys(r)) {
      const v = r[k];
      const ok = (k === 'atok' && v === false)
        || (k === 'matches' && Number.isInteger(v) && v >= 0 && v < 100000)
        || (k === 'refused' && REFUSALS.includes(v))
        || (k === 'status' && Number.isInteger(v) && v >= 0 && v < 1000)
        || (k === 'contentType' && typeof v === 'string' && /^[a-z0-9.+\/-]{0,64}$/.test(v))
        || (k === 'success' && typeof v === 'boolean')
        || (k === 'error' && typeof v === 'string' && /^[A-Za-z][A-Za-z0-9]{0,39}$/.test(v))
        || (k === 'remaining' && Array.isArray(v) && v.length <= 1000 && v.every((x) => x && typeof x === 'object'
          && Object.keys(x).length === 2 && (SHOWN_RE.test(x.name) || x.name === 'keyward-?')
          && typeof x.id8 === 'string' && (HEX8.test(x.id8) || x.id8 === '?')));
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

  const a = args;
  if (!a || typeof a !== 'object' || Array.isArray(a)) return safe({ refused: 'args:object' });
  if (Object.keys(a).some((k) => !ARG_KEYS.includes(k))) return safe({ refused: 'args:unknown' });
  if (a.account_id !== ACCT) return safe({ refused: 'args:account_id' });
  if (typeof a.id8 !== 'string' || !HEX8.test(a.id8)) return safe({ refused: 'args:id8' });
  if (typeof a.name !== 'string' || !NAME_RE.test(a.name)) return safe({ refused: 'args:name' });
  const base = `/api/v4/accounts/${ACCT}/tokens`;

  // Runs IN THE PAGE (serialized by page.evaluate: it may use no Node-side variable). Lists every page of `b` and
  // returns {origin:false}, {atok:false}, {fail:{status, contentType}}, {capped:true} or
  // {atok, hits:[{id,name}], keyward:[{name,id8}]}: hits are the tokens whose id starts with `prefix`; keyward
  // is every token whose name starts with "keyward-", shown by name and 8-character prefix only.
  const listInPage = async ({ base: b, prefix, per: PER, pages }) => {
    if (location.origin !== 'https://dash.cloudflare.com') return { origin: false };
    const atok = window.bootstrap && window.bootstrap.atok;
    if (!atok) return { atok: false };
    const hits = [];
    const keyward = [];
    let seen = 0;
    for (let n = 1; n <= pages; n += 1) {
      const r = await fetch(`${b}?page=${n}&per_page=${PER}`, {
        method: 'GET', credentials: 'same-origin', headers: { 'x-atok': atok, 'x-cross-site-security': 'dash' },
      });
      const contentType = r.headers.get('content-type') || '';
      let j = null;
      if (/json/i.test(contentType)) { try { j = await r.json(); } catch (e) { j = null; } }
      if (r.status !== 200 || !j || j.success !== true || !Array.isArray(j.result)) {
        return { fail: { status: r.status, contentType } };
      }
      for (const t of j.result) {
        if (!t || typeof t.id !== 'string') continue;
        if (t.id.startsWith(prefix)) hits.push({ id: t.id, name: t.name });
        if (typeof t.name === 'string' && t.name.startsWith('keyward-')) {
          keyward.push({ name: t.name, id8: /^[0-9a-f]{8}/.test(t.id) ? t.id.slice(0, 8) : '?' });
        }
      }
      seen += j.result.length;
      const ri = j.result_info || {};
      const per = Number.isInteger(ri.per_page) && ri.per_page > 0 && ri.per_page <= PER ? ri.per_page : PER;
      const more = Number.isInteger(ri.total_count) && seen < ri.total_count;
      if (j.result.length < per && !more) return { atok, hits, keyward };
    }
    return { capped: true };
  };
  const list = () => page.evaluate(listInPage, { base, prefix: a.id8, per: 50, pages: 20 });

  try {
    await page.context().tracing.stop().catch(() => {});
    const rq = page.request;
    if (rq !== page.context().request
      || ['post', 'delete', 'fetch', '_innerFetch'].some((k) => Object.hasOwn(rq, k))) {
      return safe({ refused: 'tampered' });
    }
    await page.goto(`${DASH}/profile/api-tokens`, { waitUntil: 'domcontentloaded' });
    await page.waitForFunction(() => !!(window.bootstrap && window.bootstrap.atok), null, { timeout: 15000, polling: 100 }).catch(() => {});
    const l = await list();
    if (l.origin === false) return safe({ refused: 'origin' });
    if (l.atok === false) return safe({ atok: false });
    if (l.fail) return safe({ status: l.fail.status, contentType: ctOf(l.fail.contentType), success: false });
    if (l.capped) return safe({ refused: 'listing' });
    if (!Array.isArray(l.hits) || l.hits.length !== 1) return safe({ matches: Array.isArray(l.hits) ? l.hits.length : 0 });
    const target = l.hits[0];
    if (typeof target.id !== 'string' || !HEX32.test(target.id) || !target.id.startsWith(a.id8)) {
      return safe({ matches: 0 });
    }
    if (target.name !== a.name) return safe({ refused: 'name' });

    const r = await page.request.delete(`${DASH}${base}/${target.id}`, {
      headers: { 'x-atok': l.atok, 'x-cross-site-security': 'dash' },
      failOnStatusCode: false, maxRedirects: 0, timeout: 30000,
    });
    let out;
    try {
      const contentType = ctOf(r.headers()['content-type']);
      let deleted = false;
      if (/json/.test(contentType)) {
        try { const j = await r.json(); deleted = r.status() === 200 && !!j && j.success === true; } catch (e) { deleted = false; }
      }
      out = { status: r.status(), contentType, success: deleted };
    } finally {
      await r.dispose().catch(() => {});
    }
    // The re-list: what is left on the account, and whether the target is gone.
    const after = await list();
    if (!after || !Array.isArray(after.hits) || !Array.isArray(after.keyward)) return safe({ ...out, success: false });
    const gone = !after.hits.some((t) => t && t.id === target.id);
    const remaining = after.keyward.map((t) => ({
      name: SHOWN_RE.test(t.name) ? t.name : 'keyward-?', id8: HEX8.test(t.id8) ? t.id8 : '?',
    }));
    return safe({ ...out, success: out.success && gone, remaining });
  } catch (e) {
    return safe({ error: errName(e) });
  }
}
