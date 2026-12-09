import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { blobId } from "../helpers/git-blob-id";

// Migration-shape test for 195_workspace_tree_erasure_ledger.sql (#13364). Offline text lint, the
// mig-182 idiom (test/supabase-migrations/182-git-data-erasure-pending.test.ts). Every pattern is
// anchored at BOTH ends where a prefix match could pass a weaker body.

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "195_workspace_tree_erasure_ledger.sql");
const DOWN = path.join(DIR, "195_workspace_tree_erasure_ledger.down.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/195_workspace_tree_erasure_ledger.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const exec = (s: string): string => s.replace(/--[^\n]*/g, "");
const raw = read(UP);
const up = exec(raw);
const down = exec(read(DOWN));
const verify = exec(read(VERIFY));

const FUNCS = [
  ["record_workspace_tree_erasure_request", "uuid"],
  ["list_workspace_tree_erasure_open", "text, int"],
  ["mark_workspace_tree_erasure_done", "uuid, text"],
  ["finalize_workspace_tree_erasure", "text\\[\\]"],
  ["workspace_tree_erasure_owner_gone", "uuid"],
  ["workspace_tree_erasure_open_ages", "text\\[\\], int"],
] as const;
const TABLES = [
  "workspace_tree_erasure_requests",
  "workspace_tree_erasure_done",
  "workspace_tree_erasure_counts",
] as const;

const fnBlock = (name: string): string =>
  up.match(new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";
const tableBlock = (name: string): string =>
  up.match(new RegExp(`CREATE\\s+TABLE\\s+IF\\s+NOT\\s+EXISTS\\s+public\\.${name}\\s*\\([\\s\\S]*?\\n\\);`, "i"))?.[0] ?? "";
const squash = (s: string): string => s.replace(/\s+/g, " ").trim();
// The body shared dev applied. An applied migration is immutable, comments included: a later change ships as a new
// file (dev-ledger-parity.sh). R6-12: 195 is frozen like 196 and 197.
const APPLIED_BLOB = "16f99aaa72ac58476658cb8b01d223dee35ae15e";

describe("migration 195_workspace_tree_erasure_ledger", () => {
  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("R6-12: the forward file is exactly the body shared dev applied (an applied migration is immutable)", () => {
    expect(blobId(UP)).toBe(APPLIED_BLOB);
  });

  it("carries the CLO-drafted LAWFUL_BASIS line and one RETENTION line in the header", () => {
    expect(raw).toMatch(
      /^-- LAWFUL_BASIS: legal obligation, Art\. 6\(1\)\(c\) \(completing on every web host the Art\. 17 erasure the subject requested\); the same basis and posture as migration 182 \(#9066\), ruled by the CLO agent 2026-12-02 \(#13364\)\. The disclosure update \(DPD 10\.3\(k\), Privacy Policy 4\.16, GDPR Policy 3\.18 and register item 14, Art\. 30 PA-39\) lands in the same PR as the write path\. Nothing here edits any legal document\.$/m,
    );
    const retention = raw.match(/^-- RETENTION: .*$/gm) ?? [];
    expect(retention).toHaveLength(1);
    expect(retention[0]).toMatch(/only after a destruction record for its disk is filed/);
    expect(retention[0]).toMatch(/never removed on a timer/);
    expect(retention[0]).toMatch(/the monthly counter holds no identifier/);
  });

  describe("tables", () => {
    it("requests: workspace_id PRIMARY KEY plus the Art. 12(3) clock, nothing else", () => {
      const b = squash(tableBlock("workspace_tree_erasure_requests"));
      expect(b).toMatch(
        /^CREATE TABLE IF NOT EXISTS public\.workspace_tree_erasure_requests \( workspace_id uuid PRIMARY KEY, requested_at timestamptz NOT NULL DEFAULT now\(\) \);$/i,
      );
    });
    it("done: (workspace_id, host_key) key, host_key CHECKed against the roster key shape", () => {
      const b = squash(tableBlock("workspace_tree_erasure_done"));
      expect(b).toMatch(
        /^CREATE TABLE IF NOT EXISTS public\.workspace_tree_erasure_done \( workspace_id uuid NOT NULL, host_key text NOT NULL CHECK \(host_key ~ '\^web-\[0-9\]\+\$'\), done_at timestamptz NOT NULL DEFAULT now\(\), PRIMARY KEY \(workspace_id, host_key\) \);$/i,
      );
    });
    it("counts: month/bucket/count only, no identifier", () => {
      const b = tableBlock("workspace_tree_erasure_counts");
      expect(b).toMatch(/PRIMARY\s+KEY\s*\(\s*month\s*,\s*bucket\s*\)\s*\n\);$/i);
      expect(b).not.toMatch(/workspace_id|user_id|host_key|timestamptz|\bid\b/i);
    });
    it("has NO foreign key anywhere (the row must outlive the cascade it records)", () => {
      expect(up).not.toMatch(/\bREFERENCES\b|FOREIGN\s+KEY|ON\s+DELETE\s+CASCADE/i);
      for (const t of TABLES) expect(tableBlock(t)).not.toMatch(/\b(email|name|user_id)\b/i);
    });
    it("indexes requested_at for the age reader", () => {
      expect(squash(up)).toMatch(
        /CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx ON public\.workspace_tree_erasure_requests \(requested_at\);/i,
      );
    });
  });

  describe("RLS posture", () => {
    for (const t of TABLES) {
      it(`${t}: RLS on, every privilege revoked from all client roles AND service_role`, () => {
        expect(up).toMatch(new RegExp(`ALTER\\s+TABLE\\s+public\\.${t}\\s+ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;`, "i"));
        expect(up).toMatch(
          new RegExp(`REVOKE\\s+ALL\\s+ON\\s+public\\.${t}\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`, "i"),
        );
        expect(raw).toContain(`-- soleur:no-data-api: public.${t} — `);
      });
    }
    it("creates no policy and never GRANTs on a table", () => {
      expect(up).not.toMatch(/CREATE\s+POLICY/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(TABLE\s+)?public\.workspace_tree_erasure_(requests|done|counts)\b/i);
      expect(up).not.toMatch(/GRANT\s+(ALL|SELECT|INSERT|UPDATE|DELETE)\b[^;]*\bON\s+ALL\s+TABLES/i);
    });
  });

  describe("functions", () => {
    for (const [name, args] of FUNCS) {
      it(`${name} is SECURITY DEFINER, pins search_path incl. pg_temp, and is service_role only`, () => {
        const block = fnBlock(name);
        expect(block, `${name} block`).not.toBe("");
        expect(block).toMatch(/SECURITY\s+DEFINER/i);
        expect(block).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        const sig = args.replace(/,\s*/g, "\\s*,\\s*");
        expect(up).toMatch(
          new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*;`, "i"),
        );
        expect(up).toMatch(
          new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+TO\\s+service_role\\s*;`, "i"),
        );
        expect(up).not.toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}[^;]*\\bTO\\s+[^;]*\\b(authenticated|anon|PUBLIC)\\b`, "i"));
      });
    }

    it("record keeps the FIRST requested_at (ON CONFLICT DO NOTHING) and refuses a NULL id", () => {
      const b = squash(fnBlock("record_workspace_tree_erasure_request"));
      expect(b).toMatch(/INSERT INTO public\.workspace_tree_erasure_requests \(workspace_id\) VALUES \(p_workspace_id\) ON CONFLICT \(workspace_id\) DO NOTHING;/i);
      expect(b).toMatch(/IF p_workspace_id IS NULL THEN RAISE EXCEPTION/i);
      expect(b).not.toMatch(/DO UPDATE/i);
    });

    it("list_open returns only requests lacking THIS host's done row, oldest first, bounded", () => {
      const b = squash(fnBlock("list_workspace_tree_erasure_open"));
      expect(b).toMatch(
        /WHERE NOT EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_done d WHERE d\.workspace_id = r\.workspace_id AND d\.host_key = p_host_key\) ORDER BY r\.requested_at, r\.workspace_id LIMIT p_limit;/i,
      );
      expect(b).toMatch(/IF p_host_key IS NULL OR p_host_key !~ '\^web-\[0-9\]\+\$' THEN RAISE EXCEPTION/i);
      expect(b).toMatch(/IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN/i);
    });

    it("mark_done inserts only while the request exists, idempotently", () => {
      const b = squash(fnBlock("mark_workspace_tree_erasure_done"));
      expect(b).toMatch(
        /INSERT INTO public\.workspace_tree_erasure_done \(workspace_id, host_key\) SELECT r\.workspace_id, p_host_key FROM public\.workspace_tree_erasure_requests r WHERE r\.workspace_id = p_workspace_id ON CONFLICT \(workspace_id, host_key\) DO NOTHING;/i,
      );
    });

    describe("finalize semantics", () => {
      const b = squash(fnBlock("finalize_workspace_tree_erasure"));
      it("an empty or NULL roster finalizes NOTHING (returns before any DELETE)", () => {
        expect(b).toMatch(/IF p_roster IS NULL OR cardinality\(p_roster\) = 0 THEN RETURN QUERY SELECT 0, ARRAY\[\]::text\[\]; RETURN; END IF;/i);
        expect(b.indexOf("cardinality(p_roster) = 0")).toBeLessThan(b.search(/\bDELETE\b/i));
      });
      it("finalizes a request only when EVERY roster key has a done row (double NOT EXISTS over the roster)", () => {
        expect(b).toMatch(
          /WITH fin AS \( SELECT r\.workspace_id FROM public\.workspace_tree_erasure_requests r WHERE NOT EXISTS \( SELECT 1 FROM unnest\(p_roster\) k WHERE NOT EXISTS \( SELECT 1 FROM public\.workspace_tree_erasure_done d WHERE d\.workspace_id = r\.workspace_id AND d\.host_key = k\)\) \)/i,
        );
      });
      it("deletes the request + its done rows and bumps the counter in the same statement", () => {
        expect(b).toMatch(/DELETE FROM public\.workspace_tree_erasure_requests r WHERE r\.workspace_id IN \(SELECT fin\.workspace_id FROM fin\) RETURNING r\.requested_at/i);
        expect(b).toMatch(/DELETE FROM public\.workspace_tree_erasure_done d WHERE d\.workspace_id IN \(SELECT fin\.workspace_id FROM fin\)/i);
        expect(b).toMatch(/INSERT INTO public\.workspace_tree_erasure_counts AS k \(month, bucket, count\) SELECT date_trunc\('month', now\(\) AT TIME ZONE 'UTC'\)::date, b\.bucket, count\(\*\) FROM b GROUP BY b\.bucket ON CONFLICT \(month, bucket\) DO UPDATE SET count = k\.count \+ EXCLUDED\.count \)/i);
        expect(b.match(/\bDELETE\b/gi)).toHaveLength(2);
      });
      it("reports done-row host keys outside the roster (roster-mismatch) and refuses a malformed roster key", () => {
        expect(b).toMatch(/WHERE NOT \(d\.host_key = ANY \(p_roster\)\);/i);
        expect(b).toMatch(/IF EXISTS \(SELECT 1 FROM unnest\(p_roster\) k WHERE k IS NULL OR k !~ '\^web-\[0-9\]\+\$'\) THEN RAISE EXCEPTION/i);
      });
    });

    it("owner_gone: FALSE while auth.users / public.users hold the id, decided BEFORE any provenance read", () => {
      const b = squash(fnBlock("workspace_tree_erasure_owner_gone"));
      expect(b).toMatch(
        /IF EXISTS \(SELECT 1 FROM auth\.users u WHERE u\.id = p_workspace_id\) OR EXISTS \(SELECT 1 FROM public\.users pu WHERE pu\.id = p_workspace_id\) THEN RETURN false; END IF;/i,
      );
      expect(b).toMatch(/IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests r WHERE r\.workspace_id = p_workspace_id\) THEN RETURN true;/i);
      expect(b).toMatch(/RETURN NOT EXISTS \(SELECT 1 FROM public\.workspace_members m WHERE m\.workspace_id = p_workspace_id\); END;/i);
      // order is load-bearing (CTO A-P2): the user-row check precedes the provenance read
      expect(b.indexOf("FROM auth.users")).toBeLessThan(b.indexOf("FROM public.workspace_tree_erasure_requests"));
      // never keyed on the git-data ledger, never reads the kept orphans
      expect(b).not.toMatch(/git_data_erasure/i);
      expect(b).not.toMatch(/(FROM|JOIN)\s+public\.(workspaces|organizations)\b/i);
    });

    it("open_ages returns no workspace id and splits by owner_gone with the missing roster keys", () => {
      const b = squash(fnBlock("workspace_tree_erasure_open_ages"));
      expect(b).toMatch(/RETURNS TABLE \(age_seconds bigint, owner_gone boolean, missing_host_keys text\[\]\)/i);
      expect(b).toMatch(/GREATEST\(0, floor\(extract\(epoch FROM \(now\(\) - r\.requested_at\)\)\)\)::bigint, public\.workspace_tree_erasure_owner_gone\(r\.workspace_id\),/i);
      expect(b).not.toMatch(/RETURNS TABLE \([^)]*workspace_id/i);
    });

    it("no function purges the ledger on a timer", () => {
      expect(up).not.toMatch(/cron\./i);
      // each DELETE's own WHERE clause (up to its RETURNING or `;`) never keys on time
      const deletes = [...up.matchAll(/DELETE\s+FROM\s+public\.workspace_tree_erasure_\w+[\s\S]*?(RETURNING|;)/gi)].map((m) => m[0]);
      expect(deletes.length).toBeGreaterThan(0);
      for (const d of deletes) expect(d).not.toMatch(/now\(\)|interval/i);
    });
  });

  it("the down migration refuses while a request row is open, then drops every function and table", () => {
    // E11 (PR #13387): one transaction, the tables LOCKed before the refusal; the counter and the 196 guards are
    // pinned in 196-workspace-tree-erasure-retained-and-paging.test.ts.
    const guard = squash(down.match(/DO\s+\$\$[\s\S]*?END\s+\$\$;/i)?.[0] ?? "");
    expect(guard).toMatch(
      /IF EXISTS \(SELECT 1 FROM public\.workspace_tree_erasure_requests\) THEN RAISE EXCEPTION 'Refusing to drop workspace_tree_erasure_requests: [^']+'; END IF;/,
    );
    expect(guard.indexOf("LOCK TABLE")).toBeGreaterThan(-1);
    expect(guard.indexOf("LOCK TABLE")).toBeLessThan(guard.indexOf("RAISE EXCEPTION"));
    for (const [name] of FUNCS) expect(down).toMatch(new RegExp(`DROP\\s+FUNCTION\\s+IF\\s+EXISTS\\s+public\\.${name}\\s*\\(`, "i"));
    for (const t of TABLES) expect(down).toMatch(new RegExp(`DROP\\s+TABLE\\s+IF\\s+EXISTS\\s+public\\.${t}\\s*;`, "i"));
    expect(down.indexOf("RAISE EXCEPTION")).toBeLessThan(down.search(/DROP\s+FUNCTION/i));
  });

  it("R6-12, R7-14: the open-request refusal names both ways out (re-land, or clear abandoned deletions), never finalize or export", () => {
    const guard = squash(down.match(/DO\s+\$\$[\s\S]*?END\s+\$\$;/i)?.[0] ?? "");
    const msg = guard.match(/RAISE EXCEPTION '(Refusing to drop workspace_tree_erasure_requests: (?:[^']|'')*)'/i)?.[1] ?? "";
    expect(msg).toMatch(/^Refusing to drop workspace_tree_erasure_requests: /);
    // R7-14: an abandoned deletion (the owner never left auth.users / public.users) blocks the revert forever if
    // re-landing is the only way out; the runbook's Blocking requests section clears it under a guarded delete.
    expect(msg).toMatch(/[Rr]e-land the code, or clear abandoned deletions \(runbook: Blocking requests\)/);
    expect(msg).toMatch(/[Nn]othing finalizes while it is reverted\./);
    expect(msg).not.toMatch(/Finalize or export/i);
  });

  describe("verify sentinel", () => {
    it("covers every function's grants and definer pin, every table's RLS/policy/privilege/FK/columns", () => {
      expect(verify).toMatch(/AS\s+bad/i);
      // Migration 196 replaced the record and list_open signatures: their rows moved to verify/196 (a regprocedure
      // cast of a dropped signature would abort the file), and so did the requests column set.
      const SUPERSEDED = new Set(["record_workspace_tree_erasure_request", "list_workspace_tree_erasure_open"]);
      for (const [name] of FUNCS) {
        if (SUPERSEDED.has(name)) expect(verify).not.toContain(`public.${name}(`);
        else expect(verify).toContain(`public.${name}(`);
      }
      for (const t of TABLES) {
        expect(verify).toContain(`'${t}_rls_enabled'`);
        expect(verify).toContain(`'${t}_no_policy'`);
        expect(verify).toContain(`'${t}_no_client_privilege'`);
        expect(verify).toContain(`'${t}_no_foreign_key'`);
        if (t === "workspace_tree_erasure_requests") expect(verify).not.toContain(`'${t}_exact_column_set'`);
        else expect(verify).toContain(`'${t}_exact_column_set'`);
      }
      expect(verify).toMatch(/search_path=public, pg_temp/);
      expect(verify).not.toMatch(/\bLIKE\b/i);
    });
    it("pins the exact column sets and the host_key CHECK text", () => {
      expect(verify).not.toContain("requested_at:timestamp with time zone:NO,workspace_id:uuid:NO");
      expect(verify).toContain("done_at:timestamp with time zone:NO,host_key:text:NO,workspace_id:uuid:NO");
      expect(verify).toContain("bucket:text:NO,count:bigint:NO,month:date:NO");
      expect(verify).toContain("CHECK ((host_key ~ ''^web-[0-9]+$''::text))");
    });
  });
});
