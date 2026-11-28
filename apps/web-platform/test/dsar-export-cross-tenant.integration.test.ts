/**
 * Cross-tenant isolation — DB integration test for DSAR export.
 *
 * Phase 10 of feat-dsar-art15-export-endpoint (#3637, plan rev-2).
 * AC6 + AC12 + AC15 + FR9. Load-bearing per the plan's User-Brand
 * Impact section: a single A->B leak is Art. 33 (CNIL 72h) + Art. 34
 * (data subject) notifiable.
 *
 * Assertion shape per `2026-05-06-rls-zero-policies-anon-delete-204-
 * semantic.md`: NEVER assert via HTTP status. Always re-check via
 * service-role read after the worker runs, comparing the bundle
 * contents to ground truth.
 *
 * Opt-in via SUPABASE_DEV_INTEGRATION=1. Run from apps/web-platform:
 *   doppler run -p soleur -c dev -- \
 *     env SUPABASE_DEV_INTEGRATION=1 \
 *     ./node_modules/.bin/vitest run \
 *     test/dsar-export-cross-tenant.integration.test.ts
 *
 * hr-destructive-prod-tests-allowlist: only synthetic emails matching
 * the pattern below may be created or deleted by this test.
 */

import { afterAll, beforeAll, describe, expect, test } from "vitest";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { randomBytes } from "crypto";
import { tearDownTenantUsers } from "./helpers/tenant-isolation-teardown";

const INTEGRATION_ENABLED = process.env.SUPABASE_DEV_INTEGRATION === "1";

const SYNTHETIC_EMAIL_PATTERN =
  /^dsar-cross-tenant-[a-f0-9]{16}@soleur\.test$/;

function syntheticEmail(): string {
  return `dsar-cross-tenant-${randomBytes(8).toString("hex")}@soleur.test`;
}

function assertSynthetic(email: string): void {
  if (!SYNTHETIC_EMAIL_PATTERN.test(email)) {
    throw new Error(
      `Refusing to touch non-synthetic email "${email}" — this test only ` +
        "manipulates dsar-cross-tenant-*@soleur.test accounts.",
    );
  }
}

function requireEnv(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`[dsar-cross-tenant.integration] ${name} is required`);
  return v;
}

// Distinctive content for each user — the worker's bundle should
// never contain ANY of the other user's strings.
function distinctivePhrase(userId: string): string {
  return `DSAR_CT_DISTINCT_${userId}_${randomBytes(8).toString("hex")}`;
}

describe.skipIf(!INTEGRATION_ENABLED)(
  "DSAR cross-tenant isolation (AC6 + AC12 + AC15)",
  () => {
    let service: SupabaseClient;

    const userA = {
      id: "",
      email: syntheticEmail(),
      password: randomBytes(16).toString("hex"),
      phrase: "",
      engineRunId: "",
    };
    const userB = {
      id: "",
      email: syntheticEmail(),
      password: randomBytes(16).toString("hex"),
      phrase: "",
      engineRunId: "",
    };

    beforeAll(async () => {
      const url = requireEnv("NEXT_PUBLIC_SUPABASE_URL");
      const key = requireEnv("SUPABASE_SERVICE_ROLE_KEY");
      service = createClient(url, key, {
        auth: { persistSession: false, autoRefreshToken: false },
      });

      for (const u of [userA, userB]) {
        assertSynthetic(u.email);
        const { data, error } = await service.auth.admin.createUser({
          email: u.email,
          password: u.password,
          email_confirm: true,
        });
        if (error || !data.user) {
          throw new Error(`createUser failed for ${u.email}: ${error?.message}`);
        }
        u.id = data.user.id;
        u.phrase = distinctivePhrase(u.id);

        // Ensure public.users row exists (the auth trigger usually
        // creates it; some local stacks lag — upsert defensively).
        // ADR-044 (mig 112) dropped users.workspace_path; workspace_status
        // survives on users.
        await service.from("users").upsert({
          id: u.id,
          email: u.email,
          workspace_status: "ready",
        });

        // Seed a conversation + message that contains the user's
        // distinctive phrase. The bundle assertions look for this
        // phrase fragment by fragment.
        //
        // mig 059 (#4225) made conversations.workspace_id + messages.
        // workspace_id NOT NULL. handle_new_user (mig 053) creates a
        // workspace with id = users.id per ADR-038 N2, so the user's
        // workspace_id is reachable as u.id without an extra lookup.
        const { data: conv } = await service
          .from("conversations")
          .insert({
            user_id: u.id,
            workspace_id: u.id,
            domain_leader: "cto",
            status: "active",
          })
          .select("id")
          .single();
        if (!conv) throw new Error("seed conversation insert failed");

        const { data: engineRun, error: engineRunError } = await service
          .from("agent_engine_runs")
          .insert({
            workspace_id: u.id,
            execution_kind: "conversation",
            conversation_id: conv.id,
            engine_id: "codex",
            auth_mode: "api-key",
            adapter_version: "synthetic-v1",
            status: "running",
            created_by: u.id,
          })
          .select("id")
          .single();
        if (engineRunError || !engineRun) throw new Error("seed engine run insert failed");
        u.engineRunId = engineRun.id;
        const { error: attemptError } = await service.from("agent_engine_attempts").insert({
          run_id: u.engineRunId,
          attempt_key: `dsar-cross-tenant-${u.id}`,
        });
        if (attemptError) throw new Error("seed engine attempt insert failed");
        const { error: checkpointError } = await service.from("agent_engine_recovery_checkpoints").insert({
          run_id: u.engineRunId,
          checkpoint: { threadId: `synthetic-checkpoint-${u.id}` },
        });
        if (checkpointError) throw new Error("seed recovery checkpoint insert failed");

        await service.from("messages").insert({
          conversation_id: conv.id,
          workspace_id: u.id,
          // #4319 fail-closed default `LEGACY_NULL_IS_SUBJECT = false`
          // redacts any `user_id IS NULL` row in the messages predicate.
          // The author MUST be explicit for the per-row content
          // assertions below to find the distinctive phrase.
          user_id: u.id,
          role: "user",
          content: `Hello ${u.phrase}`,
          // PR-I (#4078, migration 053_template_authorizations.sql) added
          // messages.template_id NOT NULL with CHECK ^[a-z][a-z0-9_]*$.
          template_id: "default_legacy",
        });

        // KB share link with the distinctive phrase in the document_path.
        await service.from("kb_share_links").insert({
          user_id: u.id,
          token: randomBytes(16).toString("hex"),
          document_path: `kb/notes/${u.phrase}.md`,
        });
      }
    }, 60_000);

    afterAll(async () => {
      // FK-reverse helper, fail-loud by design (#9994): the previous
      // best-effort swallow returned {error} unchecked and silently
      // leaked the synthetic user — dev carries ~87k NULL-owner org rows
      // of this cruft class. Plural helper per #10249: a first-user
      // teardown failure must not abandon the second user.
      await tearDownTenantUsers(service, [userA, userB]);
    }, 60_000);

    test(
      "A's worker reads contain ZERO rows attributable to B (per-row WHERE + assertReadScope)",
      async () => {
        const { exportSqlTable } = await import("../server/dsar-export");
        const { randomBytes } = await import("node:crypto");
        const controller = new AbortController();
        const tables = await exportSqlTable.call(null, userA.id, randomBytes(32), controller.signal);

        const attempts = tables.find((t) => t.table === "agent_engine_attempts")?.rows ?? [];
        const checkpoints = tables.find((t) => t.table === "agent_engine_recovery_checkpoints")?.rows ?? [];
        expect(attempts.filter((row) => (row as { run_id: string }).run_id === userA.engineRunId)).toHaveLength(1);
        expect(checkpoints.filter((row) => (row as { run_id: string }).run_id === userA.engineRunId)).toHaveLength(1);

        // Per-row invariant: every row's owner field matches userA.id.
        for (const t of tables) {
          for (const row of t.rows) {
            // The owner column varies per table; for joinVia tables
            // the parent owner has already been re-asserted inside
            // exportSqlTable. Here we cross-reference by re-querying
            // ground truth via service-role and confirming every id
            // belongs to userA.
            if (t.table === "users") {
              expect((row as { id: string }).id).toBe(userA.id);
            }
            if (t.table === "conversations" || t.table === "kb_share_links") {
              expect((row as { user_id: string }).user_id).toBe(userA.id);
            }
            if (t.table === "audit_byok_use") {
              expect((row as { founder_id: string }).founder_id).toBe(userA.id);
            }
            if (t.table === "agent_engine_attempts" || t.table === "agent_engine_recovery_checkpoints") {
              expect((row as { run_id: string }).run_id).toBe(userA.engineRunId);
            }
          }
        }

        // Content-level scan per SpecFlow finding: B's distinctive
        // phrase MUST NOT appear in A's bundle anywhere.
        const dumped = JSON.stringify(tables);
        expect(dumped).not.toContain(userB.phrase);
        expect(dumped).toContain(userA.phrase);
        expect(dumped).not.toContain(userB.engineRunId);
      },
      60_000,
    );

    test(
      "assertReadScope raises on a deliberately misowned fixture row",
      async () => {
        const { assertReadScope, CrossTenantViolation } = await import(
          "../server/dsar-export"
        );
        // A row whose owner_id is userB injected into a fixture set
        // labelled as belonging to userA. The invariant fires.
        const fixture = [
          { id: "1", owner_id: userA.id },
          { id: "2", owner_id: userB.id }, // cross-tenant
        ];
        expect(() => assertReadScope(fixture, userA.id, "conversations")).toThrow(
          CrossTenantViolation,
        );
      },
      10_000,
    );

    test(
      "service-role re-check after enqueueExport: in-flight row's user_id and workspace_id match the requester (#4396)",
      async () => {
        const { enqueueExport, issueDsarExportProof } = await import("../server/dsar-export");
        const proofId = await issueDsarExportProof(userA.id, userA.id);
        if (!proofId) throw new Error("Synthetic DSAR proof was not issued");
        const { jobId } = await enqueueExport({
          userId: userA.id,
          workspaceId: userA.id,
          sessionId: userA.id, // dummy session id for the binding test
          reauthEventId: proofId,
          requesterIp: "127.0.0.1",
          userAgent: "vitest",
        });

        // Service-role re-check: the inserted row is owned by userA.
        const { data: rows } = await service
          .from("dsar_export_jobs")
          .select("user_id, workspace_id")
          .eq("id", jobId);
        expect(rows).toHaveLength(1);
        expect((rows![0] as { user_id: string }).user_id).toBe(userA.id);
        expect((rows![0] as { workspace_id: string }).workspace_id).toBe(userA.id);

        // Cleanup the test job so the user can re-run the test. Mirror
        // production's abort step (account-delete.ts): UPDATE status to a
        // terminal state — a raw DELETE is dead code here because the
        // audit_pii.job_id SET NULL cascade fires the WORM trigger (and
        // the {error} return was unchecked, so it silently leaked a
        // 'pending' NULL-user job that claim_next_dsar_export_job would
        // pick up on dev).
        const { error: abortErr } = await service
          .from("dsar_export_jobs")
          .update({
            status: "failed",
            failure_reason: "test_cleanup",
            completed_at: new Date().toISOString(),
          })
          .eq("id", jobId);
        expect(abortErr, "abort test job").toBeNull();
      },
      30_000,
    );
  },
);
