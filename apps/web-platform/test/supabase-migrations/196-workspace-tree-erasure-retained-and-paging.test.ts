import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

// Migration-shape test for 196_workspace_tree_erasure_retained_and_paging.sql (PR #13387 review, CTO D3/D4,
// CLO co-member erasure). Offline text lint in the 195 idiom. 195 is applied to the shared dev DB, so every
// schema change rides 196: a signature change DROPs the old overload first (a leftover overload makes a
// PostgREST call ambiguous), and every re-created function is re-REVOKEd / re-GRANTed / re-COMMENTed.

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "196_workspace_tree_erasure_retained_and_paging.sql");
const DOWN = path.join(DIR, "196_workspace_tree_erasure_retained_and_paging.down.sql");
const DOWN_195 = path.join(DIR, "195_workspace_tree_erasure_ledger.down.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/196_workspace_tree_erasure_retained_and_paging.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const exec = (s: string): string => s.replace(/--[^\n]*/g, "");
const raw = read(UP);
const up = exec(raw);
const down = exec(read(DOWN));
const down195 = exec(read(DOWN_195));
const verify = exec(read(VERIFY));
const squash = (s: string): string => s.replace(/\s+/g, " ").trim();

// Every function 196 (re)creates, with its FINAL signature.
const FUNCS = [
  ["record_workspace_tree_erasure_request", "uuid, text"],
  ["list_workspace_tree_erasure_open", "text, int, timestamptz, uuid"],
  ["finalize_workspace_tree_erasure", "text\\[\\]"],
  ["workspace_tree_erasure_owner_gone", "uuid"],
  ["workspace_tree_erasure_open_ages", "text\\[\\], int"],
  ["mark_workspace_tree_erasure_done", "uuid, text"],
  ["touch_workspace_tree_erasure_host", "text"],
  ["revoke_workspace_invitations_for_erasure", "uuid"],
] as const;

const fnBlock = (name: string, src = up): string =>
  src.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";

describe("migration 196_workspace_tree_erasure_retained_and_paging", () => {
  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("carries a LAWFUL_BASIS line and exactly one RETENTION line naming the retained row", () => {
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*Art\. 6\(1\)\(c\).*$/m);
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*co-member.*$/m);
    const retention = raw.match(/^-- RETENTION: .*$/gm) ?? [];
    expect(retention).toHaveLength(1);
    expect(retention[0]).toMatch(/retained_reason/);
    expect(retention[0]).toMatch(/never (removed|purged) on a timer/);
    // R2-2: the host-liveness table is named in the same header lines.
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*workspace_tree_erasure_hosts.*$/m);
    expect(retention[0]).toMatch(/workspace_tree_erasure_hosts/);
  });

  it("checks its precondition: migration 195's tables exist", () => {
    expect(squash(up)).toMatch(/IF to_regclass\('public\.workspace_tree_erasure_requests'\) IS NULL/i);
  });

  describe("schema", () => {
    it("adds retained_reason (nullable) with a closed CHECK of exactly one word", () => {
      expect(squash(up)).toMatch(
        /ALTER TABLE public\.workspace_tree_erasure_requests ADD COLUMN IF NOT EXISTS retained_reason text NULL CONSTRAINT workspace_tree_erasure_requests_retained_reason_check CHECK \(retained_reason IN \('workspace_has_members'\)\);/i,
      );
    });
    it("the composite (requested_at, workspace_id) index, PARTIAL on non-retained rows, replaces the single-column one", () => {
      const s = squash(up);
      expect(s).toMatch(
        /CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx ON public\.workspace_tree_erasure_requests \(requested_at, workspace_id\) WHERE retained_reason IS NULL;/i,
      );
      // open_ages orders by a computed owner-gone flag first, so the index never serves it: the comment must not say so.
      expect(raw).not.toMatch(/ORDER BY of open_ages/i);
      expect(s).toMatch(/DROP INDEX IF EXISTS public\.workspace_tree_erasure_requests_requested_at_idx;/i);
      expect(s.indexOf("requested_at_ws_idx")).toBeLessThan(s.indexOf("DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx"));
    });
    it("adds no foreign key, no policy and no table grant", () => {
      expect(up).not.toMatch(/\bREFERENCES\b|FOREIGN\s+KEY|ON\s+DELETE\s+CASCADE/i);
      expect(up).not.toMatch(/CREATE\s+POLICY/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(TABLE\s+)?public\.workspace_tree_erasure_(requests|done|counts|hosts)\b/i);
    });
    it("R2-2: workspace_tree_erasure_hosts (host_key PK, last_seen_at) with RLS on, no policy, every privilege revoked", () => {
      const s = squash(up);
      expect(s).toMatch(
        /CREATE TABLE IF NOT EXISTS public\.workspace_tree_erasure_hosts \( host_key text PRIMARY KEY CHECK \(host_key ~ '\^web-\[0-9\]\+\$'\), last_seen_at timestamptz NOT NULL DEFAULT now\(\) \);/i,
      );
      expect(s).toMatch(/ALTER TABLE public\.workspace_tree_erasure_hosts ENABLE ROW LEVEL SECURITY;/i);
      expect(s).toMatch(/REVOKE ALL ON public\.workspace_tree_erasure_hosts FROM PUBLIC, anon, authenticated, service_role;/i);
      expect(raw).toMatch(/^-- soleur:no-data-api: public\.workspace_tree_erasure_hosts — .+$/m);
      expect(s).toMatch(/COMMENT ON TABLE public\.workspace_tree_erasure_hosts IS/i);
      // seeded from the done rows already written under 195, so the guard holds from the first finalize after 196
      expect(s).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_hosts \(host_key, last_seen_at\) SELECT d\.host_key, max\(d\.done_at\) FROM public\.workspace_tree_erasure_done d GROUP BY d\.host_key ON CONFLICT \(host_key\) DO UPDATE SET last_seen_at = GREATEST\(/i,
      );
      expect(s.indexOf("CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_hosts")).toBeLessThan(s.indexOf("INSERT INTO public.workspace_tree_erasure_hosts"));
    });
  });

  describe("functions", () => {
    it("DROPs the two old signatures BEFORE creating the new ones (no ambiguous overload left)", () => {
      const s = squash(up);
      for (const [name, oldSig] of [
        ["record_workspace_tree_erasure_request", "uuid"],
        ["list_workspace_tree_erasure_open", "text, int"],
      ] as const) {
        const drop = s.search(new RegExp(`DROP FUNCTION IF EXISTS public\\.${name}\\(${oldSig}\\);`, "i"));
        const create = s.search(new RegExp(`CREATE (OR REPLACE )?FUNCTION public\\.${name}\\(`, "i"));
        expect(drop, `${name} drop`).toBeGreaterThan(-1);
        expect(drop).toBeLessThan(create);
      }
    });

    for (const [name, args] of FUNCS) {
      it(`${name} is SECURITY DEFINER, pins search_path incl. pg_temp, is service_role only and COMMENTed`, () => {
        const block = fnBlock(name);
        expect(block, `${name} block`).not.toBe("");
        expect(block).toMatch(/SECURITY\s+DEFINER/i);
        expect(block).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        const sig = args.replace(/,\s*/g, "\\s*,\\s*");
        expect(up).toMatch(
          new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*;`, "i"),
        );
        expect(up).toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+TO\\s+service_role\\s*;`, "i"));
        expect(up).toMatch(new RegExp(`COMMENT\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+IS`, "i"));
        expect(up).not.toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}[^;]*\\bTO\\s+[^;]*\\b(authenticated|anon|PUBLIC)\\b`, "i"));
      });
    }

    it("record keeps the first requested_at; only the membership verdict of the latest attempt is updated", () => {
      const b = squash(fnBlock("record_workspace_tree_erasure_request"));
      expect(b).toMatch(/p_workspace_id uuid, p_retained_reason text DEFAULT NULL/i);
      expect(b).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_requests AS r \(workspace_id, retained_reason\) VALUES \(p_workspace_id, p_retained_reason\) ON CONFLICT \(workspace_id\) DO UPDATE SET retained_reason = EXCLUDED\.retained_reason WHERE r\.retained_reason IS DISTINCT FROM EXCLUDED\.retained_reason;/i,
      );
      expect(b).not.toMatch(/SET[^;]*requested_at/i);
    });

    describe("list_open (CTO D3)", () => {
      const b = squash(fnBlock("list_workspace_tree_erasure_open"));
      it("the cursor params default to NULL (an old 2-arg caller still resolves) and must come as a pair", () => {
        expect(b).toMatch(/p_host_key text, p_limit int, p_after_requested_at timestamptz DEFAULT NULL, p_after_workspace_id uuid DEFAULT NULL/i);
        expect(b).toMatch(/IF \(p_after_requested_at IS NULL\) <> \(p_after_workspace_id IS NULL\) THEN RAISE EXCEPTION/i);
      });
      it("excludes retained rows, filters owner-gone with inline anti-joins (not the plpgsql fn), keyset-paged", () => {
        expect(b).toMatch(/WHERE r\.retained_reason IS NULL/i);
        expect(b).toMatch(/AND NOT EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = r\.workspace_id\)/i);
        expect(b).toMatch(/AND NOT EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = r\.workspace_id\)/i);
        // index-usable in a generic plan too (no OR): the both-or-neither check above makes the COALESCE exact
        expect(b).toMatch(
          /AND \(r\.requested_at, r\.workspace_id\) > \(COALESCE\(p_after_requested_at, '-infinity'::timestamptz\), COALESCE\(p_after_workspace_id, '00000000-0000-0000-0000-000000000000'::uuid\)\)/i,
        );
        expect(b).not.toMatch(/p_after_requested_at IS NULL OR/i);
        // R2-1: a member present now (joined after account-delete's read) keeps the workspace off every host's list
        expect(b).toMatch(/AND NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id\)/i);
        expect(b).toMatch(/AND NOT EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_done d WHERE d\.workspace_id = r\.workspace_id AND d\.host_key = p_host_key\)/i);
        expect(b).toMatch(/ORDER BY r\.requested_at, r\.workspace_id LIMIT p_limit;/i);
        expect(b).not.toMatch(/workspace_tree_erasure_owner_gone\(/i);
        expect(b).toMatch(/IF p_host_key IS NULL OR p_host_key !~ '\^web-\[0-9\]\+\$' THEN RAISE EXCEPTION/i);
        expect(b).toMatch(/IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN/i);
      });
    });

    describe("finalize (CTO D4)", () => {
      const b = squash(fnBlock("finalize_workspace_tree_erasure"));
      it("never finalizes (or counts) a retained row", () => {
        expect(b).toMatch(
          /WITH fin AS \( SELECT r\.workspace_id FROM public\.workspace_tree_erasure_requests r WHERE r\.retained_reason IS NULL AND NOT EXISTS \( SELECT 1 FROM unnest\(p_roster\) k WHERE NOT EXISTS \(/i,
        );
      });
      it("R2-2: refuses (finalizes nothing, still returns the mismatch) while a host outside the roster was seen < 24 h ago", () => {
        expect(b).toMatch(
          /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_hosts h WHERE NOT \(h\.host_key = ANY \(p_roster\)\) AND h\.last_seen_at > now\(\) - interval '24 hours'\) THEN RETURN QUERY SELECT 0, v_mismatch; RETURN; END IF;/i,
        );
        expect(b.search(/interval '24 hours'\) THEN RETURN QUERY/i)).toBeLessThan(b.search(/\bDELETE\b/i));
        // the guard no longer reads done rows (finalize deletes them, erasing the evidence)
        expect(b).not.toMatch(/d\.done_at > now\(\)/i);
        // the mismatch names the recently seen outside hosts too, so the caller emits roster-mismatch on a refusal
        expect(b).toMatch(/UNION SELECT h\.host_key FROM public\.workspace_tree_erasure_hosts h WHERE NOT \(h\.host_key = ANY \(p_roster\)\) AND h\.last_seen_at > now\(\) - interval '24 hours'/i);
        // finalize never deletes a host row
        expect(b).not.toMatch(/DELETE FROM public\.workspace_tree_erasure_hosts/i);
      });
      it("keeps the empty-roster guard and the one-statement delete + count", () => {
        expect(b).toMatch(/IF p_roster IS NULL OR cardinality\(p_roster\) = 0 THEN RETURN QUERY SELECT 0, ARRAY\[\]::text\[\]; RETURN; END IF;/i);
        expect(b.match(/\bDELETE\b/gi)).toHaveLength(2);
        expect(b).toMatch(/ON CONFLICT \(month, bucket\) DO UPDATE SET count = k\.count \+ EXCLUDED\.count/i);
      });
    });

    it("R2-1: owner_gone needs no user row AND no workspace_members row, whatever the request row says", () => {
      const b = squash(fnBlock("workspace_tree_erasure_owner_gone"));
      expect(b).toMatch(
        /IF EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = p_workspace_id\) OR EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = p_workspace_id\) THEN RETURN false; END IF;/i,
      );
      // no request-row provenance shortcut any more: a non-retained row with a member present is NOT gone
      expect(b).not.toMatch(/RETURN true/i);
      expect(b).not.toMatch(/workspace_tree_erasure_requests/i);
      expect(b).toMatch(/RETURN NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = p_workspace_id\); END;/i);
      expect(b.indexOf("FROM auth.users")).toBeLessThan(b.indexOf("FROM public.workspace_members"));
    });

    it("R2-2: mark_done (same signature as 195) records this host as seen, even when the request is already gone", () => {
      const b = squash(fnBlock("mark_workspace_tree_erasure_done"));
      expect(b).toMatch(/p_workspace_id uuid, p_host_key text \) RETURNS void/i);
      expect(b).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_done \(workspace_id, host_key\) SELECT r\.workspace_id, p_host_key FROM public\.workspace_tree_erasure_requests r WHERE r\.workspace_id = p_workspace_id ON CONFLICT \(workspace_id, host_key\) DO NOTHING;/i,
      );
      expect(b).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_hosts AS h \(host_key, last_seen_at\) VALUES \(p_host_key, now\(\)\) ON CONFLICT \(host_key\) DO UPDATE SET last_seen_at = GREATEST\(h\.last_seen_at, EXCLUDED\.last_seen_at\);/i,
      );
      expect(b.indexOf("p_host_key !~")).toBeLessThan(b.indexOf("INSERT INTO public.workspace_tree_erasure_hosts"));
      expect(up).not.toMatch(/DROP FUNCTION IF EXISTS public\.mark_workspace_tree_erasure_done/i);
    });

    it("open_ages excludes retained rows, computes owner_gone inline (members too) and reads each class in its OWN bounded window", () => {
      const b = squash(fnBlock("workspace_tree_erasure_open_ages"));
      expect(b).toMatch(/RETURNS TABLE \(age_seconds bigint, owner_gone boolean, missing_host_keys text\[\]\)/i);
      expect(b).toMatch(/WHERE r\.retained_reason IS NULL/i);
      expect(b).toMatch(
        /\(NOT EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = r\.workspace_id\) AND NOT EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = r\.workspace_id\) AND NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id\)\) AS x_gone/i,
      );
      // >= p_limit owner-gone rows can no longer push every owner-present row out (request-stale-owner starvation)
      expect(b).toMatch(
        /\(SELECT \* FROM base WHERE base\.x_gone ORDER BY base\.x_requested_at, base\.x_workspace_id LIMIT p_limit\) UNION ALL \(SELECT \* FROM base WHERE NOT base\.x_gone ORDER BY base\.x_requested_at, base\.x_workspace_id LIMIT p_limit\)/i,
      );
      expect(b).toMatch(/ORDER BY w\.x_gone DESC, w\.x_requested_at, w\.x_workspace_id;/i);
      expect(b).not.toMatch(/workspace_tree_erasure_owner_gone\(/i);
      expect(b).not.toMatch(/RETURNS TABLE \([^)]*workspace_id/i);
    });

    it("R3-1: the heartbeat refreshes a host row at most hourly (plain UPDATE, then INSERT ... DO NOTHING; never DO UPDATE ... WHERE)", () => {
      const b = squash(fnBlock("touch_workspace_tree_erasure_host"));
      expect(b).toMatch(/\(p_host_key text\) RETURNS void/i);
      expect(b).toMatch(/IF p_host_key IS NULL OR p_host_key !~ '\^web-\[0-9\]\+\$' THEN RAISE EXCEPTION/i);
      expect(b).toMatch(
        /UPDATE public\.workspace_tree_erasure_hosts SET last_seen_at = now\(\) WHERE host_key = p_host_key AND last_seen_at < now\(\) - interval '1 hour'; INSERT INTO public\.workspace_tree_erasure_hosts \(host_key, last_seen_at\) VALUES \(p_host_key, now\(\)\) ON CONFLICT \(host_key\) DO NOTHING;/i,
      );
      expect(b).not.toMatch(/DO UPDATE/i);
      expect(b.indexOf("p_host_key !~")).toBeLessThan(b.indexOf("UPDATE public.workspace_tree_erasure_hosts"));
      // the guard window stays 24 h
      expect(squash(fnBlock("finalize_workspace_tree_erasure"))).toMatch(/h\.last_seen_at > now\(\) - interval '24 hours'/i);
    });

    it("R3-5 (a): the invitation revoke sets revoked_at on PENDING invitations of the one workspace only", () => {
      const b = squash(fnBlock("revoke_workspace_invitations_for_erasure"));
      expect(b).toMatch(/\(p_workspace_id uuid\) RETURNS integer/i);
      expect(b).toMatch(/IF p_workspace_id IS NULL THEN RAISE EXCEPTION/i);
      expect(b).toMatch(
        /UPDATE public\.workspace_invitations i SET revoked_at = now\(\) WHERE i\.workspace_id = p_workspace_id AND i\.accepted_at IS NULL AND i\.declined_at IS NULL AND i\.revoked_at IS NULL; GET DIAGNOSTICS v_count = ROW_COUNT; RETURN v_count;/i,
      );
      // only the one column the WORM trigger allows to go NULL -> NOT NULL here; no PII column is written
      expect(b).not.toMatch(/revoked_by\s*=|invitee_|inviter_|accepted_at\s*=|DELETE/i);
    });

    it("R3-5 (b): finalize marks RETAINED a non-retained request whose owner rows are gone while a member row exists, before the guard", () => {
      const b = squash(fnBlock("finalize_workspace_tree_erasure"));
      expect(b).toMatch(
        /UPDATE public\.workspace_tree_erasure_requests r SET retained_reason = 'workspace_has_members' WHERE r\.retained_reason IS NULL AND NOT EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = r\.workspace_id\) AND NOT EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = r\.workspace_id\) AND EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id\);/i,
      );
      const retain = b.search(/SET retained_reason = 'workspace_has_members'/i);
      expect(retain).toBeGreaterThan(b.search(/every roster key must match/i)); // after the roster validation
      expect(retain).toBeLessThan(b.search(/interval '24 hours'\) THEN RETURN QUERY/i)); // before the stale-roster refusal
      expect(retain).toBeLessThan(b.search(/WITH fin AS/i));
    });

    it("no function purges the ledger on a timer", () => {
      expect(up).not.toMatch(/cron\./i);
      const deletes = [...up.matchAll(/DELETE\s+FROM\s+public\.workspace_tree_erasure_\w+[\s\S]*?(RETURNING|;)/gi)].map((m) => m[0]);
      expect(deletes.length).toBeGreaterThan(0);
      for (const d of deletes) expect(d).not.toMatch(/now\(\)|interval/i);
    });
  });

  describe("down migrations (E11)", () => {
    const guard = (src: string) => squash(src.match(/DO\s+\$\$[\s\S]*?END\s+\$\$;/i)?.[0] ?? "");

    it("196 down runs in one transaction, LOCKs before refusing while a retained row exists, then restores 195", () => {
      expect(squash(down)).toMatch(/^BEGIN;/);
      expect(squash(down)).toMatch(/COMMIT;$/);
      const g = guard(down);
      expect(g).toMatch(/LOCK TABLE public\.workspace_tree_erasure_requests IN ACCESS EXCLUSIVE MODE;/i);
      expect(g).toMatch(/IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests WHERE retained_reason IS NOT NULL\) THEN RAISE EXCEPTION/i);
      expect(g.indexOf("LOCK TABLE")).toBeLessThan(g.indexOf("RAISE EXCEPTION"));
      // R3-5 (c): also refuses while a non-retained request has a CO-member row; workspace_members is SHARE-locked first
      expect(g).toMatch(/LOCK TABLE public\.workspace_members IN SHARE MODE;/i);
      expect(g).toMatch(
        /IF EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_requests r WHERE r\.retained_reason IS NULL AND EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id AND m\.user_id <> r\.workspace_id\)\) THEN RAISE EXCEPTION/i,
      );
      expect(g.indexOf("workspace_members IN SHARE MODE")).toBeLessThan(g.search(/m\.user_id <> r\.workspace_id/));
      const s = squash(down);
      expect(s).toMatch(/DROP FUNCTION IF EXISTS public\.record_workspace_tree_erasure_request\(uuid, text\);/i);
      expect(s).toMatch(/DROP FUNCTION IF EXISTS public\.list_workspace_tree_erasure_open\(text, int, timestamptz, uuid\);/i);
      expect(s).toMatch(/CREATE OR REPLACE FUNCTION public\.record_workspace_tree_erasure_request\(p_workspace_id uuid\)/i);
      expect(s).toMatch(/CREATE OR REPLACE FUNCTION public\.list_workspace_tree_erasure_open\( p_host_key text, p_limit int \)/i);
      expect(s).toMatch(/ALTER TABLE public\.workspace_tree_erasure_requests DROP COLUMN IF EXISTS retained_reason;/i);
      expect(s).toMatch(/CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx/i);
      expect(s).toMatch(/DROP INDEX IF EXISTS public\.workspace_tree_erasure_requests_requested_at_ws_idx;/i);
      // R2-2: the host-liveness table goes, and mark_done gets its 195 body back (before the table is dropped)
      expect(s).toMatch(/DROP TABLE IF EXISTS public\.workspace_tree_erasure_hosts;/i);
      expect(s.search(/CREATE OR REPLACE FUNCTION public\.mark_workspace_tree_erasure_done\(/i)).toBeGreaterThan(-1);
      expect(s.search(/CREATE OR REPLACE FUNCTION public\.mark_workspace_tree_erasure_done\(/i)).toBeLessThan(s.search(/DROP TABLE IF EXISTS public\.workspace_tree_erasure_hosts;/i));
      expect(squash(fnBlock("mark_workspace_tree_erasure_done", down))).not.toMatch(/workspace_tree_erasure_hosts/i);
      expect(s).toMatch(/CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx ON public\.workspace_tree_erasure_requests \(requested_at\);/i);
      // R3-1 / R3-5 (a): the 196-only RPCs go, before the hosts table
      for (const sig of ["touch_workspace_tree_erasure_host\\(text\\)", "revoke_workspace_invitations_for_erasure\\(uuid\\)"]) {
        const drop = s.search(new RegExp(`DROP FUNCTION IF EXISTS public\\.${sig};`, "i"));
        expect(drop, sig).toBeGreaterThan(-1);
        expect(drop).toBeLessThan(s.search(/DROP TABLE IF EXISTS public\.workspace_tree_erasure_hosts;/i));
      }
      for (const fn of ["record_workspace_tree_erasure_request", "list_workspace_tree_erasure_open", "finalize_workspace_tree_erasure", "workspace_tree_erasure_owner_gone", "workspace_tree_erasure_open_ages", "mark_workspace_tree_erasure_done"]) {
        const b = fnBlock(fn, down);
        expect(b, `${fn} restored`).not.toBe("");
        expect(b).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        expect(down).toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\s*\\([^)]*\\)\\s+TO\\s+service_role\\s*;`, "i"));
      }
    });

    it("195 down runs in one transaction, LOCKs before refusing, refuses open requests, refuses counts unless overridden, and refuses while 196 is applied", () => {
      expect(squash(down195)).toMatch(/^BEGIN;/);
      expect(squash(down195)).toMatch(/COMMIT;$/);
      const g = guard(down195);
      expect(g).toMatch(/LOCK TABLE public\.workspace_tree_erasure_requests, public\.workspace_tree_erasure_done, public\.workspace_tree_erasure_counts IN ACCESS EXCLUSIVE MODE;/i);
      expect(g.indexOf("LOCK TABLE")).toBeLessThan(g.indexOf("RAISE EXCEPTION"));
      expect(g).toMatch(/IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests\) THEN RAISE EXCEPTION/i);
      expect(g).toMatch(
        /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_counts\) AND COALESCE\(current_setting\('app\.workspace_tree_erasure_counts_drop_ok', true\), ''\) <> 'on' THEN RAISE EXCEPTION/i,
      );
      expect(g).toMatch(/column_name = 'retained_reason'/i);
      expect(squash(down195).indexOf("RAISE EXCEPTION")).toBeLessThan(squash(down195).search(/DROP FUNCTION/i));
    });
  });

  describe("verify sentinel", () => {
    it("asserts exactly one pg_proc per RPC name", () => {
      for (const [name] of [...FUNCS, ["mark_workspace_tree_erasure_done", ""]] as const) {
        expect(verify).toContain(`'${name}_exactly_one_overload'`);
      }
      expect(squash(verify)).toMatch(/count\(\*\) FROM pg_proc p JOIN pg_namespace n ON n\.oid = p\.pronamespace WHERE n\.nspname = 'public' AND p\.proname = '[a-z_]+'\) = 1/i);
    });
    it("covers every new signature's grants and definer pin", () => {
      for (const sig of [
        "public.mark_workspace_tree_erasure_done(uuid, text)",
        "public.record_workspace_tree_erasure_request(uuid, text)",
        "public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)",
        "public.finalize_workspace_tree_erasure(text[])",
        "public.workspace_tree_erasure_owner_gone(uuid)",
        "public.workspace_tree_erasure_open_ages(text[], int)",
        "public.touch_workspace_tree_erasure_host(text)",
        "public.revoke_workspace_invitations_for_erasure(uuid)",
      ]) {
        expect(verify).toContain(`'${sig}'`);
      }
      expect(verify).toMatch(/search_path=public, pg_temp/);
      expect(verify).not.toMatch(/\bLIKE\b/i);
    });
    it("pins the three PKs, the composite index, the new column + CHECK, and TRUNCATE/REFERENCES/TRIGGER privileges", () => {
      expect(verify).toContain("PRIMARY KEY (workspace_id)");
      expect(verify).toContain("PRIMARY KEY (workspace_id, host_key)");
      expect(verify).toContain("PRIMARY KEY (month, bucket)");
      expect(verify).toContain("workspace_tree_erasure_requests_requested_at_ws_idx");
      expect(verify).toContain("btree (requested_at, workspace_id) WHERE (retained_reason IS NULL)");
      // R2-2
      expect(verify).toContain("'public.workspace_tree_erasure_hosts'");
      expect(verify).toContain("PRIMARY KEY (host_key)");
      expect(verify).toContain("host_key:text:NO,last_seen_at:timestamp with time zone:NO");
      expect(verify).toContain("'workspace_tree_erasure_hosts_rls_enabled_no_policy'");
      expect(verify).toContain("requested_at:timestamp with time zone:NO,retained_reason:text:YES,workspace_id:uuid:NO");
      expect(verify).toContain("CHECK ((retained_reason = ''workspace_has_members''::text))");
      expect(verify).toContain("'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'");
      expect(verify).toContain("'workspace_tree_erasure_requests_requested_at_idx_gone'");
    });
  });
});
