import { describe, it, expect } from "vitest";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

// Migration-shape test for 196_workspace_tree_erasure_retained_and_paging.sql (PR #13387 review, CTO D3/D4,
// CLO co-member erasure). Offline text lint in the 195 idiom. 195 is applied to the shared dev DB, so every
// schema change rides 196: a signature change DROPs the old overload first (a leftover overload makes a
// PostgREST call ambiguous), and every re-created function is re-REVOKEd / re-GRANTed / re-COMMENTed.
// 196 itself is applied to shared dev at blob a643a659 (R4-1): its forward body is pinned byte-for-byte below and
// every later change lives in migration 197 (test/supabase-migrations/197-*.test.ts).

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
const APPLIED_BLOB = "a643a659d4854bf10402cc03a746424d490922af";
/** git's blob id of a file's bytes (sha1 of "blob <len>\0<bytes>"). */
const blobId = (p: string): string => {
  const bytes = existsSync(p) ? readFileSync(p) : Buffer.alloc(0);
  return createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
};

// Every function 196 (re)creates, with its FINAL signature.
const FUNCS = [
  ["record_workspace_tree_erasure_request", "uuid, text"],
  ["list_workspace_tree_erasure_open", "text, int, timestamptz, uuid"],
  ["finalize_workspace_tree_erasure", "text\\[\\]"],
  ["workspace_tree_erasure_owner_gone", "uuid"],
  ["workspace_tree_erasure_open_ages", "text\\[\\], int"],
] as const;

const fnBlock = (name: string, src = up): string =>
  src.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";

describe("migration 196_workspace_tree_erasure_retained_and_paging", () => {
  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("R4-1: the forward file is exactly the body shared dev applied (an applied migration is immutable)", () => {
    expect(blobId(UP)).toBe(APPLIED_BLOB);
  });

  it("carries a LAWFUL_BASIS line and exactly one RETENTION line naming the retained row", () => {
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*Art\. 6\(1\)\(c\).*$/m);
    expect(raw).toMatch(/^-- LAWFUL_BASIS: .*co-member.*$/m);
    const retention = raw.match(/^-- RETENTION: .*$/gm) ?? [];
    expect(retention).toHaveLength(1);
    expect(retention[0]).toMatch(/retained_reason/);
    expect(retention[0]).toMatch(/never (removed|purged) on a timer/);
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
    it("the composite (requested_at, workspace_id) index replaces the single-column one", () => {
      const s = squash(up);
      expect(s).toMatch(
        /CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx ON public\.workspace_tree_erasure_requests \(requested_at, workspace_id\);/i,
      );
      expect(s).toMatch(/DROP INDEX IF EXISTS public\.workspace_tree_erasure_requests_requested_at_idx;/i);
      expect(s.indexOf("requested_at_ws_idx")).toBeLessThan(s.indexOf("DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx"));
    });
    it("adds no foreign key, no policy and no table grant", () => {
      expect(up).not.toMatch(/\bREFERENCES\b|FOREIGN\s+KEY|ON\s+DELETE\s+CASCADE/i);
      expect(up).not.toMatch(/CREATE\s+POLICY/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(TABLE\s+)?public\.workspace_tree_erasure_(requests|done|counts)\b/i);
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
        expect(b).toMatch(/AND \(p_after_requested_at IS NULL OR \(r\.requested_at, r\.workspace_id\) > \(p_after_requested_at, p_after_workspace_id\)\)/i);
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
      it("refuses (finalizes nothing, still returns the mismatch) while a done row < 24 h names a host outside the roster", () => {
        expect(b).toMatch(
          /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_done d WHERE NOT \(d\.host_key = ANY \(p_roster\)\) AND d\.done_at > now\(\) - interval '24 hours'\) THEN RETURN QUERY SELECT 0, v_mismatch; RETURN; END IF;/i,
        );
        expect(b.search(/interval '24 hours'\) THEN RETURN QUERY/i)).toBeLessThan(b.search(/\bDELETE\b/i));
      });
      it("keeps the empty-roster guard and the one-statement delete + count", () => {
        expect(b).toMatch(/IF p_roster IS NULL OR cardinality\(p_roster\) = 0 THEN RETURN QUERY SELECT 0, ARRAY\[\]::text\[\]; RETURN; END IF;/i);
        expect(b.match(/\bDELETE\b/gi)).toHaveLength(2);
        expect(b).toMatch(/ON CONFLICT \(month, bucket\) DO UPDATE SET count = k\.count \+ EXCLUDED\.count/i);
      });
    });

    it("owner_gone trusts only a NON-retained request row as provenance (a retained row falls to the member check)", () => {
      const b = squash(fnBlock("workspace_tree_erasure_owner_gone"));
      expect(b).toMatch(
        /IF EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = p_workspace_id\) OR EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = p_workspace_id\) THEN RETURN false; END IF;/i,
      );
      expect(b).toMatch(
        /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests r WHERE r\.workspace_id = p_workspace_id AND r\.retained_reason IS NULL\) THEN RETURN true;/i,
      );
      expect(b).toMatch(/RETURN NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = p_workspace_id\); END;/i);
      expect(b.indexOf("FROM auth.users")).toBeLessThan(b.indexOf("FROM public.workspace_tree_erasure_requests"));
    });

    it("open_ages excludes retained rows, computes owner_gone inline and orders owner-gone FIRST", () => {
      const b = squash(fnBlock("workspace_tree_erasure_open_ages"));
      expect(b).toMatch(/RETURNS TABLE \(age_seconds bigint, owner_gone boolean, missing_host_keys text\[\]\)/i);
      expect(b).toMatch(/WHERE r\.retained_reason IS NULL/i);
      expect(b).toMatch(/\(NOT EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = r\.workspace_id\) AND NOT EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = r\.workspace_id\)\) AS x_gone/i);
      expect(b).toMatch(/ORDER BY a\.x_gone DESC, a\.x_requested_at, a\.x_workspace_id LIMIT p_limit;/i);
      expect(b).not.toMatch(/workspace_tree_erasure_owner_gone\(/i);
      expect(b).not.toMatch(/RETURNS TABLE \([^)]*workspace_id/i);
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
      expect(g.indexOf("LOCK TABLE")).toBeLessThan(g.search(/retained_reason IS NOT NULL\) THEN RAISE EXCEPTION/i));
      // R4-1: refuses first while 197 is applied (its functions read retained_reason); 197's down runs first.
      expect(g).toMatch(
        /IF to_regclass\('public\.workspace_tree_erasure_hosts'\) IS NOT NULL OR to_regprocedure\('public\.workspace_tree_erasure_user_rows_gone\(uuid\)'\) IS NOT NULL THEN RAISE EXCEPTION '196 down refused: migration 197 is applied/i,
      );
      expect(g.search(/migration 197 is applied/)).toBeLessThan(g.indexOf("LOCK TABLE"));
      const s = squash(down);
      expect(s).toMatch(/DROP FUNCTION IF EXISTS public\.record_workspace_tree_erasure_request\(uuid, text\);/i);
      expect(s).toMatch(/DROP FUNCTION IF EXISTS public\.list_workspace_tree_erasure_open\(text, int, timestamptz, uuid\);/i);
      expect(s).toMatch(/CREATE OR REPLACE FUNCTION public\.record_workspace_tree_erasure_request\(p_workspace_id uuid\)/i);
      expect(s).toMatch(/CREATE OR REPLACE FUNCTION public\.list_workspace_tree_erasure_open\( p_host_key text, p_limit int \)/i);
      expect(s).toMatch(/ALTER TABLE public\.workspace_tree_erasure_requests DROP COLUMN IF EXISTS retained_reason;/i);
      expect(s).toMatch(/CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx/i);
      expect(s).toMatch(/DROP INDEX IF EXISTS public\.workspace_tree_erasure_requests_requested_at_ws_idx;/i);
      for (const fn of ["record_workspace_tree_erasure_request", "list_workspace_tree_erasure_open", "finalize_workspace_tree_erasure", "workspace_tree_erasure_owner_gone", "workspace_tree_erasure_open_ages"]) {
        const b = fnBlock(fn, down);
        expect(b, `${fn} restored`).not.toBe("");
        expect(b).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        expect(down).toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\s*\\([^)]*\\)\\s+TO\\s+service_role\\s*;`, "i"));
      }
    });

    it("195 down runs in one transaction, LOCKs before refusing, refuses open requests, refuses counts unless overridden, and refuses while 196 is applied", () => {
      expect(squash(down195)).toMatch(/^BEGIN;/);
      expect(squash(down195)).toMatch(/COMMIT;$/);
      // R4-1: the counter override is SET inside the session (a pooler may not forward PGOPTIONS), as the runbook says.
      const header195 = read(DOWN_195);
      expect(header195).not.toMatch(/PGOPTIONS=/);
      expect(header195).toMatch(/-c "SET app\.workspace_tree_erasure_counts_drop_ok = on" -f 195_workspace_tree_erasure_ledger\.down\.sql/);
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
        "public.record_workspace_tree_erasure_request(uuid, text)",
        "public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)",
        "public.finalize_workspace_tree_erasure(text[])",
        "public.workspace_tree_erasure_owner_gone(uuid)",
        "public.workspace_tree_erasure_open_ages(text[], int)",
      ]) {
        expect(verify).toContain(`'${sig}'`);
      }
      expect(verify).toMatch(/search_path=public, pg_temp/);
      expect(verify).not.toMatch(/\bLIKE\b/i);
    });
    it("pins the three PKs, the new column + CHECK, and TRUNCATE/REFERENCES/TRIGGER privileges (the composite index row lives in verify/197)", () => {
      expect(verify).toContain("PRIMARY KEY (workspace_id)");
      expect(verify).toContain("PRIMARY KEY (workspace_id, host_key)");
      expect(verify).toContain("PRIMARY KEY (month, bucket)");
      // 197 re-created the composite index partial: its row moved to verify/197 (every verify file runs on the live
      // state after every migration, so a 196-shape row here would read bad=1 forever).
      expect(verify).not.toContain("workspace_tree_erasure_requests_requested_at_ws_idx");
      expect(verify).toContain("requested_at:timestamp with time zone:NO,retained_reason:text:YES,workspace_id:uuid:NO");
      expect(verify).toContain("CHECK ((retained_reason = ''workspace_has_members''::text))");
      expect(verify).toContain("'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'");
      expect(verify).toContain("'workspace_tree_erasure_requests_requested_at_idx_gone'");
    });
  });
});
