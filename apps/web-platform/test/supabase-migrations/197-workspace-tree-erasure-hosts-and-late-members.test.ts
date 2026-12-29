import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { blobId } from "../helpers/git-blob-id";

// Migration-shape test for 197_workspace_tree_erasure_hosts_and_late_members.sql (PR #13387 review fix rounds 2-4).
// 195 and 196 are applied to the shared dev DB (R4-1), so every later schema change rides 197: a signature or
// return-type change DROPs the old function first (a leftover overload makes a PostgREST call ambiguous, PGRST203),
// and every (re)created function is re-REVOKEd / re-GRANTed / re-COMMENTed. Offline text lint in the 195/196 idiom.

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "197_workspace_tree_erasure_hosts_and_late_members.sql");
const DOWN = path.join(DIR, "197_workspace_tree_erasure_hosts_and_late_members.down.sql");
const UP_196 = path.join(DIR, "196_workspace_tree_erasure_retained_and_paging.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/197_workspace_tree_erasure_hosts_and_late_members.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const exec = (s: string): string => s.replace(/--[^\n]*/g, "");
const raw = read(UP);
const up = exec(raw);
const down = exec(read(DOWN));
const up196 = exec(read(UP_196));
const verify = exec(read(VERIFY));
const squash = (s: string): string => s.replace(/\s+/g, " ").trim();
// The body shared dev applied (CI run 47097347601 at 1d7414dd8e). An applied migration is immutable, comments
// included: a later change ships as a new file (dev-ledger-parity.sh).
const APPLIED_BLOB = "86d0e9b57a3ec00c4633f5665072011e1506c85c";

// Every function 197 (re)creates, with its signature.
const FUNCS = [
  ["workspace_tree_erasure_user_rows_gone", "uuid"],
  ["list_workspace_tree_erasure_open", "text, int, timestamptz, uuid"],
  ["touch_workspace_tree_erasure_host", "text"],
  ["revoke_invitations_and_read_members", "uuid"],
  ["finalize_workspace_tree_erasure", "text\\[\\]"],
  ["workspace_tree_erasure_owner_gone", "uuid"],
  ["workspace_tree_erasure_open_ages", "text\\[\\], int"],
] as const;

const fnBlock = (name: string, src = up): string =>
  src.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";
const HELPER = "public.workspace_tree_erasure_user_rows_gone(r.workspace_id)";

describe("migration 197_workspace_tree_erasure_hosts_and_late_members", () => {
  it("the forward file is exactly the body shared dev applied", () => {
    expect(blobId(UP)).toBe(APPLIED_BLOB);
  });

  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("carries a LAWFUL_BASIS line and exactly one RETENTION line naming the retained row and the hosts table", () => {
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*Art\. 6\(1\)\(c\).*$/m);
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*co-member.*$/m);
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*workspace_tree_erasure_hosts.*$/m);
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*revoke_invitations_and_read_members.*$/m);
    const retention = raw.match(/^-- RETENTION: .*$/gm) ?? [];
    expect(retention).toHaveLength(1);
    expect(retention[0]).toMatch(/retained_reason/);
    expect(retention[0]).toMatch(/never (removed|purged) on a timer/);
    expect(retention[0]).toMatch(/workspace_tree_erasure_hosts/);
  });

  it("checks its preconditions: the 195 tables, 196's retained_reason and 085's revoked_at exist", () => {
    const s = squash(up);
    expect(s).toMatch(/IF to_regclass\('public\.workspace_tree_erasure_requests'\) IS NULL/i);
    expect(s).toMatch(/OR to_regclass\('public\.workspace_invitations'\) IS NULL/i);
    expect(s).toMatch(/table_name = 'workspace_tree_erasure_requests' AND column_name = 'retained_reason'\) THEN RAISE EXCEPTION/i);
    expect(s).toMatch(/table_name = 'workspace_invitations' AND column_name = 'revoked_at'\) THEN RAISE EXCEPTION/i);
  });

  it("the comments say the revoke closes the invitation-accept path only (a direct owner add is caught by finalize)", () => {
    expect(raw).toMatch(/closes the\s+(--\s+)?invitation-accept path only/i);
    expect(raw).toMatch(/directly by an owner/i);
    expect(raw).not.toMatch(/closes the join window/i);
  });

  describe("schema", () => {
    it("re-creates the (requested_at, workspace_id) keyset index PARTIAL on non-retained rows (drop first: same name)", () => {
      const s = squash(up);
      const drop = s.indexOf("DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_ws_idx;");
      const create = s.search(
        /CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx ON public\.workspace_tree_erasure_requests \(requested_at, workspace_id\) WHERE retained_reason IS NULL;/i,
      );
      expect(drop).toBeGreaterThan(-1);
      expect(create).toBeGreaterThan(drop);
      expect(raw).not.toMatch(/ORDER BY of open_ages/i);
    });
    it("R4-6: a partial index on workspace_invitations (workspace_id) over pending rows (the revoke's predicate)", () => {
      expect(squash(up)).toMatch(
        /CREATE INDEX IF NOT EXISTS workspace_invitations_pending_workspace_idx ON public\.workspace_invitations \(workspace_id\) WHERE accepted_at IS NULL AND declined_at IS NULL AND revoked_at IS NULL;/i,
      );
    });
    it("adds no foreign key, no policy and no table grant", () => {
      expect(up).not.toMatch(/\bREFERENCES\b|FOREIGN\s+KEY|ON\s+DELETE\s+CASCADE/i);
      expect(up).not.toMatch(/CREATE\s+POLICY/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(TABLE\s+)?public\.workspace_tree_erasure_(requests|done|counts|hosts)\b/i);
      expect(up).not.toMatch(/ALTER\s+TABLE\s+public\.workspace_tree_erasure_requests\b/i); // 196 owns the column
    });
    it("R2-2: workspace_tree_erasure_hosts (host_key PK, last_seen_at) with RLS on, no policy, every privilege revoked, seeded", () => {
      const s = squash(up);
      expect(s).toMatch(
        /CREATE TABLE IF NOT EXISTS public\.workspace_tree_erasure_hosts \( host_key text PRIMARY KEY CHECK \(host_key ~ '\^web-\[0-9\]\+\$'\), last_seen_at timestamptz NOT NULL DEFAULT now\(\) \);/i,
      );
      expect(s).toMatch(/ALTER TABLE public\.workspace_tree_erasure_hosts ENABLE ROW LEVEL SECURITY;/i);
      expect(s).toMatch(/REVOKE ALL ON public\.workspace_tree_erasure_hosts FROM PUBLIC, anon, authenticated, service_role;/i);
      expect(raw).toMatch(/^-- soleur:no-data-api: public\.workspace_tree_erasure_hosts — .+$/m);
      expect(s).toMatch(/COMMENT ON TABLE public\.workspace_tree_erasure_hosts IS/i);
      expect(s).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_hosts \(host_key, last_seen_at\) SELECT d\.host_key, max\(d\.done_at\) FROM public\.workspace_tree_erasure_done d GROUP BY d\.host_key ON CONFLICT \(host_key\) DO UPDATE SET last_seen_at = GREATEST\(/i,
      );
      expect(s.indexOf("CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_hosts")).toBeLessThan(s.indexOf("INSERT INTO public.workspace_tree_erasure_hosts"));
    });
  });

  describe("functions", () => {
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

    it("leaves record and mark_done to 195/196 (R4-6: mark_done keeps its 195 body, no hosts write)", () => {
      expect(fnBlock("record_workspace_tree_erasure_request")).toBe("");
      expect(fnBlock("mark_workspace_tree_erasure_done")).toBe("");
      expect(up).not.toMatch(/DROP FUNCTION IF EXISTS public\.(record_workspace_tree_erasure_request|mark_workspace_tree_erasure_done)/i);
      // the heartbeat is the ONLY function that writes the hosts table
      for (const [name] of FUNCS) {
        if (name === "touch_workspace_tree_erasure_host") continue;
        expect(fnBlock(name), name).not.toMatch(/(INSERT INTO|UPDATE|DELETE FROM) public\.workspace_tree_erasure_hosts/i);
      }
    });

    it("R4-6: one STABLE STRICT SQL helper is the only copy of the user-rows check", () => {
      const b = squash(fnBlock("workspace_tree_erasure_user_rows_gone"));
      expect(b).toMatch(/\(p_workspace_id uuid\) RETURNS boolean LANGUAGE sql STABLE STRICT SECURITY DEFINER/i);
      expect(b).toMatch(
        /SELECT NOT EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = p_workspace_id\) AND NOT EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = p_workspace_id\);/i,
      );
      // created before its four callers
      const at = squash(up).search(/FUNCTION public\.workspace_tree_erasure_user_rows_gone\(p_workspace_id uuid\)/i);
      for (const caller of ["list_workspace_tree_erasure_open", "finalize_workspace_tree_erasure", "workspace_tree_erasure_owner_gone", "workspace_tree_erasure_open_ages"]) {
        expect(squash(fnBlock(caller)), caller).toMatch(/public\.workspace_tree_erasure_user_rows_gone\(/i);
        expect(squash(fnBlock(caller)), caller).not.toMatch(/FROM (auth\.users|public\.users)\b/i);
        expect(at).toBeLessThan(squash(up).search(new RegExp(`FUNCTION public\\.${caller}\\(`, "i")));
      }
      // nowhere else in the executable SQL but the helper and the precondition
      expect(up.match(/FROM auth\.users\b/gi)).toHaveLength(1);
    });

    describe("list_open (CTO D3, R2-1)", () => {
      const b = squash(fnBlock("list_workspace_tree_erasure_open"));
      it("same signature as 196 (no DROP): cursor params default to NULL and must come as a pair", () => {
        expect(up).not.toMatch(/DROP FUNCTION IF EXISTS public\.list_workspace_tree_erasure_open/i);
        expect(b).toMatch(/p_host_key text, p_limit int, p_after_requested_at timestamptz DEFAULT NULL, p_after_workspace_id uuid DEFAULT NULL/i);
        expect(b).toMatch(/IF \(p_after_requested_at IS NULL\) <> \(p_after_workspace_id IS NULL\) THEN RAISE EXCEPTION/i);
      });
      it("excludes retained rows, needs the user rows gone AND no member row, keyset-paged without an OR", () => {
        expect(b).toMatch(/WHERE r\.retained_reason IS NULL/i);
        expect(b).toContain(`AND ${HELPER}`);
        expect(b).toMatch(/AND NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id\)/i);
        expect(b).toMatch(
          /AND \(r\.requested_at, r\.workspace_id\) > \(COALESCE\(p_after_requested_at, '-infinity'::timestamptz\), COALESCE\(p_after_workspace_id, '00000000-0000-0000-0000-000000000000'::uuid\)\)/i,
        );
        expect(b).not.toMatch(/p_after_requested_at IS NULL OR/i);
        expect(b).toMatch(/AND NOT EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_done d WHERE d\.workspace_id = r\.workspace_id AND d\.host_key = p_host_key\)/i);
        expect(b).toMatch(/ORDER BY r\.requested_at, r\.workspace_id LIMIT p_limit;/i);
        expect(b).not.toMatch(/workspace_tree_erasure_owner_gone\(/i);
        expect(b).toMatch(/IF p_host_key IS NULL OR p_host_key !~ '\^web-\[0-9\]\+\$' THEN RAISE EXCEPTION/i);
      });
    });

    describe("finalize (CTO D4, R2-2, R3-5 b, R4-4, R4-5)", () => {
      const b = squash(fnBlock("finalize_workspace_tree_erasure"));
      it("DROPs the 196 function first (the return type gains `retained`) and returns the retained count", () => {
        const s = squash(up);
        const drop = s.indexOf("DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);");
        expect(drop).toBeGreaterThan(-1);
        expect(drop).toBeLessThan(s.search(/CREATE FUNCTION public\.finalize_workspace_tree_erasure\(/i));
        expect(b).toMatch(/RETURNS TABLE \(finalized int, mismatch_host_keys text\[\], retained int\)/i);
        expect(b).toMatch(/IF p_roster IS NULL OR cardinality\(p_roster\) = 0 THEN RETURN QUERY SELECT 0, ARRAY\[\]::text\[\], 0; RETURN; END IF;/i);
        expect(b).toMatch(/RETURN QUERY SELECT 0, v_mismatch, v_retained; RETURN;/i);
        expect(b).toMatch(/RETURN QUERY SELECT v_finalized, v_mismatch, v_retained; END;/i);
      });
      it("R3-5 (b): marks RETAINED a non-retained request whose owner rows are gone while a member row exists, counted, before the guard", () => {
        expect(b).toMatch(
          new RegExp(
            "UPDATE public\\.workspace_tree_erasure_requests r SET retained_reason = 'workspace_has_members' WHERE r\\.retained_reason IS NULL AND public\\.workspace_tree_erasure_user_rows_gone\\(r\\.workspace_id\\) AND EXISTS \\(SELECT 1 FROM public\\.workspace_members m WHERE m\\.workspace_id = r\\.workspace_id\\); GET DIAGNOSTICS v_retained = ROW_COUNT;",
            "i",
          ),
        );
        const retain = b.search(/SET retained_reason = 'workspace_has_members'/i);
        expect(retain).toBeGreaterThan(b.search(/every roster key must match/i));
        expect(retain).toBeLessThan(b.search(/interval '24 hours'\) THEN RETURN QUERY/i));
        expect(retain).toBeLessThan(b.search(/WITH fin AS/i));
      });
      it("R2-2: refuses while a host outside the roster was seen < 24 h ago; the guard reads the hosts table, never done rows", () => {
        expect(b).toMatch(
          /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_hosts h WHERE NOT \(h\.host_key = ANY \(p_roster\)\) AND h\.last_seen_at > now\(\) - interval '24 hours'\) THEN RETURN QUERY SELECT 0, v_mismatch, v_retained; RETURN; END IF;/i,
        );
        expect(b.search(/interval '24 hours'\) THEN RETURN QUERY/i)).toBeLessThan(b.search(/\bDELETE\b/i));
        expect(b).not.toMatch(/d\.done_at > now\(\)/i);
        expect(b).not.toMatch(/DELETE FROM public\.workspace_tree_erasure_hosts/i);
      });
      it("R4-4: the done-row mismatch arm ignores the done rows of RETAINED requests; recent outside hosts are named too", () => {
        expect(b).toMatch(
          /SELECT d\.host_key FROM public\.workspace_tree_erasure_done d WHERE NOT \(d\.host_key = ANY \(p_roster\)\) AND NOT EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests rr WHERE rr\.workspace_id = d\.workspace_id AND rr\.retained_reason IS NOT NULL\) UNION SELECT h\.host_key FROM public\.workspace_tree_erasure_hosts h WHERE NOT \(h\.host_key = ANY \(p_roster\)\) AND h\.last_seen_at > now\(\) - interval '24 hours'/i,
        );
      });
      it("never finalizes (or counts) a retained row; one-statement delete + count", () => {
        expect(b).toMatch(
          /WITH fin AS \( SELECT r\.workspace_id FROM public\.workspace_tree_erasure_requests r WHERE r\.retained_reason IS NULL AND NOT EXISTS \( SELECT 1 FROM unnest\(p_roster\) k WHERE NOT EXISTS \(/i,
        );
        expect(b.match(/\bDELETE\b/gi)).toHaveLength(2);
        expect(b).toMatch(/ON CONFLICT \(month, bucket\) DO UPDATE SET count = k\.count \+ EXCLUDED\.count/i);
      });
    });

    it("R2-1: owner_gone needs the user rows gone AND no workspace_members row, whatever the request row says", () => {
      const b = squash(fnBlock("workspace_tree_erasure_owner_gone"));
      expect(b).toMatch(/IF NOT public\.workspace_tree_erasure_user_rows_gone\(p_workspace_id\) THEN RETURN false; END IF;/i);
      expect(b).not.toMatch(/RETURN true/i);
      expect(b).not.toMatch(/workspace_tree_erasure_requests/i);
      expect(b).toMatch(/RETURN NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = p_workspace_id\); END;/i);
    });

    // R5-9: 197 is frozen, so owner-gone's member half lives in three copies (list_open, owner_gone, open_ages) and
    // finalize's retain step holds its complement. Pin them textually identical up to the workspace-id expression
    // (`r.workspace_id` in the row-scoped functions, `p_workspace_id` in owner_gone), one copy each.
    it("R5-9: the member half of owner-gone is textually identical in list_open, owner_gone and open_ages (and finalize's complement)", () => {
      const MEMBER = /(NOT )?EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE [^)]*\)/gi;
      const norm = (x: string) => x.replace(/\b(?:r\.workspace_id|p_workspace_id)\b/g, "<ws>");
      const copies = (fn: string) => [...squash(fnBlock(fn)).matchAll(MEMBER)].map((m) => norm(m[0]));
      const want = "NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = <ws>)";
      for (const fn of ["list_workspace_tree_erasure_open", "workspace_tree_erasure_owner_gone", "workspace_tree_erasure_open_ages"]) {
        expect(copies(fn), fn).toEqual([want]);
      }
      expect(copies("finalize_workspace_tree_erasure")).toEqual([want.replace(/^NOT /, "")]);
      // negative control: a drifted copy (an extra condition, another alias) does not normalise to the same text
      for (const drift of [
        "NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.role = 'member')",
        "NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.user_id = r.workspace_id)",
      ]) {
        expect([...drift.matchAll(MEMBER)].map((m) => norm(m[0]))).not.toEqual([want]);
      }
    });

    it("open_ages: non-retained only, owner_gone = the list_open filter, each class in its OWN bounded window", () => {
      const b = squash(fnBlock("workspace_tree_erasure_open_ages"));
      expect(b).toMatch(/RETURNS TABLE \(age_seconds bigint, owner_gone boolean, missing_host_keys text\[\]\)/i);
      expect(b).toMatch(/WHERE r\.retained_reason IS NULL/i);
      expect(b).toContain(
        `(${HELPER} AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id)) AS x_gone`,
      );
      expect(b).toMatch(
        /\(SELECT \* FROM base WHERE base\.x_gone ORDER BY base\.x_requested_at, base\.x_workspace_id LIMIT p_limit\) UNION ALL \(SELECT \* FROM base WHERE NOT base\.x_gone ORDER BY base\.x_requested_at, base\.x_workspace_id LIMIT p_limit\)/i,
      );
      expect(b).toMatch(/ORDER BY w\.x_gone DESC, w\.x_requested_at, w\.x_workspace_id;/i);
      expect(b).not.toMatch(/RETURNS TABLE \([^)]*workspace_id/i);
    });

    it("R3-1: the heartbeat refreshes a host row at most hourly (plain UPDATE, then INSERT ... DO NOTHING)", () => {
      const b = squash(fnBlock("touch_workspace_tree_erasure_host"));
      expect(b).toMatch(/\(p_host_key text\) RETURNS void/i);
      expect(b).toMatch(/IF p_host_key IS NULL OR p_host_key !~ '\^web-\[0-9\]\+\$' THEN RAISE EXCEPTION/i);
      expect(b).toMatch(
        /UPDATE public\.workspace_tree_erasure_hosts SET last_seen_at = now\(\) WHERE host_key = p_host_key AND last_seen_at < now\(\) - interval '1 hour'; INSERT INTO public\.workspace_tree_erasure_hosts \(host_key, last_seen_at\) VALUES \(p_host_key, now\(\)\) ON CONFLICT \(host_key\) DO NOTHING;/i,
      );
      expect(b).not.toMatch(/DO UPDATE/i);
    });

    it("R4-2: ONE call revokes the PENDING invitations then reads the members (a read failure rolls the revoke back)", () => {
      const b = squash(fnBlock("revoke_invitations_and_read_members"));
      expect(b).toMatch(/\(p_workspace_id uuid\) RETURNS TABLE \(revoked integer, member_user_ids uuid\[\]\) LANGUAGE plpgsql SECURITY DEFINER/i);
      expect(b).not.toMatch(/\bSTABLE\b|\bIMMUTABLE\b/i); // VOLATILE: the read must take a newer snapshot than the UPDATE
      expect(b).toMatch(/IF p_workspace_id IS NULL THEN RAISE EXCEPTION/i);
      expect(b).toMatch(
        /UPDATE public\.workspace_invitations i SET revoked_at = now\(\) WHERE i\.workspace_id = p_workspace_id AND i\.accepted_at IS NULL AND i\.declined_at IS NULL AND i\.revoked_at IS NULL; GET DIAGNOSTICS v_revoked = ROW_COUNT;/i,
      );
      expect(b).toMatch(
        /RETURN QUERY SELECT v_revoked, COALESCE\(array_agg\(m\.user_id ORDER BY m\.user_id\), ARRAY\[\]::uuid\[\]\) FROM public\.workspace_members m WHERE m\.workspace_id = p_workspace_id;/i,
      );
      expect(b.indexOf("UPDATE public.workspace_invitations")).toBeLessThan(b.indexOf("FROM public.workspace_members"));
      // only the one column the WORM trigger allows to go NULL -> NOT NULL here; no PII column is written
      expect(b).not.toMatch(/revoked_by\s*=|invitee_|inviter_|accepted_at\s*=|DELETE/i);
      // the 196-HEAD-only single-purpose revoke never ships
      expect(up).not.toMatch(/revoke_workspace_invitations_for_erasure/i);
    });

    it("no function purges the ledger on a timer", () => {
      expect(up).not.toMatch(/cron\./i);
      const deletes = [...up.matchAll(/DELETE\s+FROM\s+public\.workspace_tree_erasure_\w+[\s\S]*?(RETURNING|;)/gi)].map((m) => m[0]);
      expect(deletes.length).toBeGreaterThan(0);
      for (const d of deletes) expect(d).not.toMatch(/now\(\)|interval/i);
    });
  });

  describe("down migration (E11, R3-5 c)", () => {
    const guard = squash(down.match(/DO\s+\$\$[\s\S]*?END\s+\$\$;/i)?.[0] ?? "");
    const s = squash(down);

    it("runs in one transaction, LOCKs requests and workspace_members before refusing a non-retained request with a co-member", () => {
      expect(s).toMatch(/^BEGIN;/);
      expect(s).toMatch(/COMMIT;$/);
      expect(guard).toMatch(/LOCK TABLE public\.workspace_tree_erasure_requests IN ACCESS EXCLUSIVE MODE;/i);
      expect(guard).toMatch(/LOCK TABLE public\.workspace_members IN SHARE MODE;/i);
      expect(guard).toMatch(
        /IF EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_requests r WHERE r\.retained_reason IS NULL AND EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = r\.workspace_id AND m\.user_id <> r\.workspace_id\)\) THEN RAISE EXCEPTION '197 down refused/i,
      );
      expect(guard.indexOf("workspace_members IN SHARE MODE")).toBeLessThan(guard.indexOf("RAISE EXCEPTION"));
      expect(s.indexOf("RAISE EXCEPTION")).toBeLessThan(s.search(/DROP FUNCTION/i));
    });

    it("R5-10, R6-12: the refusal says wait for the member to leave or re-land the code (its finalize retains), never run finalize", () => {
      const msg = guard.match(/RAISE EXCEPTION '((?:[^']|'')*)'/i)?.[1] ?? "";
      expect(msg).toMatch(/^197 down refused: /);
      expect(msg).toMatch(/Wait until the member leaves, or re-land the code \(its finalize marks the request retained\), then run this file again\./);
      // no reconciler runs while the code is reverted, so the refusal must not promise one will mark the request
      expect(msg).not.toMatch(/the reconciler marks/i);
      expect(msg).not.toMatch(/run finalize/i);
    });

    it("restores the four 196 function bodies VERBATIM (finalize dropped first: two-column return type)", () => {
      const drop = s.indexOf("DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);");
      expect(drop).toBeGreaterThan(-1);
      expect(drop).toBeLessThan(s.search(/CREATE FUNCTION public\.finalize_workspace_tree_erasure\(/i));
      const norm = (x: string) => squash(x).replace(/^CREATE (OR REPLACE )?FUNCTION/i, "CREATE FUNCTION");
      for (const fn of ["finalize_workspace_tree_erasure", "list_workspace_tree_erasure_open", "workspace_tree_erasure_owner_gone", "workspace_tree_erasure_open_ages"]) {
        const restored = fnBlock(fn, down);
        expect(restored, `${fn} restored`).not.toBe("");
        expect(norm(restored), fn).toBe(norm(fnBlock(fn, up196)));
        expect(down).toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\s*\\([^)]*\\)\\s+TO\\s+service_role\\s*;`, "i"));
        expect(down).toMatch(new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\s*\\([^)]*\\)\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*;`, "i"));
      }
      expect(down).not.toMatch(/workspace_tree_erasure_user_rows_gone\(r\./i);
    });

    it("drops every 197-only object after the functions that use it, and restores 196's full keyset index", () => {
      const lastRestore = s.search(/FUNCTION public\.workspace_tree_erasure_open_ages\(/i);
      for (const sig of [
        "touch_workspace_tree_erasure_host\\(text\\)",
        "revoke_invitations_and_read_members\\(uuid\\)",
        "workspace_tree_erasure_user_rows_gone\\(uuid\\)",
      ]) {
        const at = s.search(new RegExp(`DROP FUNCTION IF EXISTS public\\.${sig};`, "i"));
        expect(at, sig).toBeGreaterThan(lastRestore);
        expect(at).toBeLessThan(s.indexOf("DROP TABLE IF EXISTS public.workspace_tree_erasure_hosts;"));
      }
      expect(s).toMatch(/DROP INDEX IF EXISTS public\.workspace_invitations_pending_workspace_idx;/i);
      const dropIdx = s.indexOf("DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_ws_idx;");
      expect(dropIdx).toBeGreaterThan(-1);
      expect(s.indexOf(
        "CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx ON public.workspace_tree_erasure_requests (requested_at, workspace_id);",
      )).toBeGreaterThan(dropIdx);
      // 196 owns retained_reason: 197's down never drops it
      expect(s).not.toMatch(/DROP COLUMN/i);
    });
  });

  describe("verify sentinel", () => {
    it("asserts exactly one pg_proc per name of every function 197 defines", () => {
      for (const [name] of FUNCS) {
        expect(squash(verify)).toContain(`p.proname = '${name}') = 1`);
      }
    });
    it("covers every signature's grants and definer pin", () => {
      for (const sig of [
        "public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)",
        "public.finalize_workspace_tree_erasure(text[])",
        "public.workspace_tree_erasure_owner_gone(uuid)",
        "public.workspace_tree_erasure_open_ages(text[], int)",
        "public.touch_workspace_tree_erasure_host(text)",
        "public.revoke_invitations_and_read_members(uuid)",
        "public.workspace_tree_erasure_user_rows_gone(uuid)",
      ]) {
        expect(verify).toContain(`('${sig}')`);
      }
      expect(verify).toMatch(/search_path=public, pg_temp/);
      expect(verify).not.toMatch(/\bLIKE\b/i);
    });
    it("pins the return shapes, the helper's volatility, both indexes and the hosts table posture", () => {
      expect(verify).toContain("'TABLE(finalized integer, mismatch_host_keys text[], retained integer)'");
      expect(verify).toContain("'TABLE(revoked integer, member_user_ids uuid[])'");
      expect(verify).toMatch(/p\.provolatile = 's' AND p\.proisstrict/);
      expect(verify).toContain("btree (requested_at, workspace_id) WHERE (retained_reason IS NULL)'");
      expect(verify).toContain(
        "'CREATE INDEX workspace_invitations_pending_workspace_idx ON public.workspace_invitations USING btree (workspace_id) WHERE ((accepted_at IS NULL) AND (declined_at IS NULL) AND (revoked_at IS NULL))'",
      );
      expect(verify).toContain("PRIMARY KEY (host_key)");
      expect(verify).toContain("host_key:text:NO,last_seen_at:timestamp with time zone:NO");
      expect(verify).toContain("'workspace_tree_erasure_hosts_rls_enabled_no_policy'");
      expect(verify).toContain("'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'");
    });
  });
});
