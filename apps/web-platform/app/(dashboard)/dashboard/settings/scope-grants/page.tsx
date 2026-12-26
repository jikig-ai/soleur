// PR-G (#3947) — Scope-grant settings page. Founder-facing UI to grant
// or revoke per-action-class authorization. Server component; fetches
// active grants via cookie-scoped RLS Supabase client.
//
// Per code-simplicity review: list iteration + empty state inlined here
// (one action class in PR-G; no separate list-wrapper module).

import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import {
  type ActionClass,
  type ActionClassTier,
} from "@/server/scope-grants/action-class-map";
import {
  ACTION_CLASSES_BY_CATEGORY,
  isKnownActionClass,
  isRetiredActionClass,
} from "@/lib/messages/action-class-copy";
import { ScopeGrantRow } from "@/components/scope-grants/scope-grant-row";
import { TemplateAuthorizationRow } from "@/components/scope-grants/template-authorization-row";
import { BashAutonomousToggle } from "@/components/settings/bash-autonomous-toggle";
import { DebugModeToggle } from "@/components/settings/debug-mode-toggle";
import { WebEgressToggle } from "@/components/settings/web-egress-toggle";
import { loadEgressCardState } from "@/server/egress-audit-read";
import { reportSilentFallback } from "@/server/observability";
import { resolveBashAutonomous } from "@/server/resolve-bash-autonomous";
import { resolveDebugMode } from "@/server/resolve-debug-mode";
import { resolveWebEgress } from "@/server/resolve-web-egress";
import { isDebugModeAvailable, type Role } from "@/lib/feature-flags/server";
import { resolveCurrentWorkspaceId } from "@/server/workspace-resolver";
import { GH_DISCLOSURE, PUSH_DISCLOSURE } from "@/lib/web-egress-disclosure";

export const dynamic = "force-dynamic";

interface RawGrantRow {
  action_class: string;
  tier: ActionClassTier;
  granted_at: string;
}

interface ActiveGrant {
  action_class: ActionClass;
  tier: ActionClassTier;
  granted_at: string;
}

interface ActiveTemplateAuth {
  id: string;
  template_hash: string;
  action_class: string;
  authorized_at: string;
  expires_at: string;
  soft_reconfirm_at: string;
  max_sends: number;
  // sends_used is computed via a parallel COUNT against action_sends —
  // see scope-grants/page.tsx below. NOT a column on the row.
}

export default async function ScopeGrantsPage() {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/login");

  // feat-bash-autonomous-default-on — Concierge command-execution toggle
  // (relocated here from Settings → Privacy). Owner-only: read the current
  // value (member-checked, fail-closed false) and resolve owner status of the
  // active workspace so non-owners don't see a control they can't use. The
  // scope-grants page does NOT otherwise resolve workspace ownership, so add
  // the same membership query the Privacy page used (cookie/RLS-scoped client,
  // workspace_members members_select_peers policy — caller reads its own row).
  const autonomous = await resolveBashAutonomous(user.id);
  const activeWorkspaceId = await resolveCurrentWorkspaceId(user.id, supabase);
  const { data: membership } = await supabase
    .from("workspace_members")
    .select("role")
    .eq("workspace_id", activeWorkspaceId)
    .eq("user_id", user.id)
    .maybeSingle();
  const isWorkspaceOwner = membership?.role === "owner";

  // feat-debug-mode-stream — workspace harness-stream toggle. Open to all
  // roles during beta (server-resolved availability via the `debug-mode`
  // flag). Owner-WRITE: a non-owner sees the current state read-only. The
  // role read still feeds the Flagsmith identity so the flag can be
  // re-segmented for a partial beta rollback.
  const { data: debugRoleRow } = await supabase
    .from("users")
    .select("role")
    .eq("id", user.id)
    .single<{ role: unknown }>();
  const debugRole: Role = debugRoleRow?.role === "dev" ? "dev" : "prd";
  const debugAvailable = await isDebugModeAvailable({
    userId: user.id,
    role: debugRole,
    orgId: null,
    email: null,
    subscriptionStatus: null,
  });
  const debugMode = debugAvailable ? await resolveDebugMode(user.id) : false;

  // feat-open-web-egress (#9534) — workspace "Agent web access" grant.
  // Member-checked read (fail-closed false); the write path is owner-only
  // inside the SECURITY DEFINER RPC. Rendered for all members — a member
  // sees a locked read-only switch so the workspace's egress posture is
  // visible to everyone it affects.
  const webEgress = await resolveWebEgress(user.id);

  // #9545 PR2 — the card's "Last recorded request" hint and the collection state for the enable dialog
  // and the non-owner line. Never throws: any failure hides the hint (a single bounded, decorative read).
  // The loader reads its own workspace pointer; this page resolved `activeWorkspaceId` separately for the
  // owner flag. If the two disagree (a switch between the reads, or the solo fallback) the hint and the
  // dialog copy must not describe a different workspace than the toggle's owner state, so both are dropped.
  const loadedEgressCard = await loadEgressCardState(supabase, user.id);
  const egressCard =
    loadedEgressCard.workspaceId === activeWorkspaceId
      ? loadedEgressCard
      : { lastRequestAt: null, collection: "unknown" as const };

  // Belt-and-suspenders .eq("founder_id", user.id) defends against any
  // future RLS loosening on scope_grants. Comment per today/route.ts
  // precedent (the RLS policy is the primary gate; this is defense in
  // depth at single-user-incident threshold).
  const { data: rows } = await supabase
    .from("scope_grants")
    .select("action_class, tier, granted_at")
    .eq("founder_id", user.id)
    .is("revoked_at", null)
    .order("granted_at", { ascending: false });

  // Build a "currently active grant per action class" map. The WORM RPC
  // pattern (re-grant revokes previous) means at most one active row per
  // (founder_id, action_class), but defend against the invariant being
  // violated by future migrations: take the most recent if multiple.
  // Narrow unknown DB action_class strings at ingestion and mirror to Sentry
  // (cq-silent-fallback-must-mirror-to-sentry) so an un-revocable active row
  // during partial deploy / schema drift surfaces loudly instead of hiding.
  const activeByClass = new Map<ActionClass, ActiveGrant>();
  for (const r of (rows ?? []) as RawGrantRow[]) {
    if (!isKnownActionClass(r.action_class)) {
      reportSilentFallback(null, {
        feature: "scope-grants",
        op: "partition-active-grants",
        message:
          "Unknown action_class in active scope_grants row — partial deploy or schema drift",
        extra: { actionClass: r.action_class },
      });
      continue;
    }
    if (!activeByClass.has(r.action_class)) {
      activeByClass.set(r.action_class, {
        action_class: r.action_class,
        tier: r.tier,
        granted_at: r.granted_at,
      });
    }
  }

  let activeGrantableCount = 0;
  const retiredActiveGrants: ActiveGrant[] = [];
  for (const grant of activeByClass.values()) {
    if (isRetiredActionClass(grant.action_class)) {
      retiredActiveGrants.push(grant);
    } else {
      activeGrantableCount += 1;
    }
  }

  // PR-I (#4078) — Active template authorizations. Plan §Phase 7 query:
  // JOIN scope_grants and filter sg.revoked_at IS NULL so template_auths
  // under revoked grants do not appear (architecture-strategist P1).
  // supabase-js !inner join produces an INNER JOIN; the .is filter on
  // the joined relation enforces the scope_grants.revoked_at IS NULL leg.
  const { data: templateAuthRows } = await supabase
    .from("template_authorizations")
    .select(
      "id, template_hash, action_class, authorized_at, expires_at, soft_reconfirm_at, max_sends, grant_id, scope_grants!inner(revoked_at, founder_id)",
    )
    .eq("founder_id", user.id)
    // Belt-and-suspenders on the joined scope_grants row: independent of
    // scope_grants RLS, the JOIN's `founder_id` MUST match the calling
    // founder. If a future migration loosens scope_grants RLS, this
    // filter still prevents cross-tenant leakage of the joined
    // revoked_at flag. Surfaced by PR-I multi-agent review
    // (architecture-strategist P2-2).
    .eq("scope_grants.founder_id", user.id)
    .is("revoked_at", null)
    .is("scope_grants.revoked_at", null)
    .order("authorized_at", { ascending: false });

  const templateAuths = (templateAuthRows ?? []) as Array<
    ActiveTemplateAuth & { grant_id: string }
  >;

  // Per-row sends_used count. Parallel COUNT against action_sends with
  // matching (user_id, template_hash). Sequenced after the rows fetch so
  // we know which template_hashes to count for.
  const sendsByHash = new Map<string, number>();
  if (templateAuths.length > 0) {
    const uniqueHashes = Array.from(
      new Set(templateAuths.map((r) => r.template_hash)),
    );
    const counts = await Promise.all(
      uniqueHashes.map(async (h) => {
        const { count } = await supabase
          .from("action_sends")
          .select("id", { count: "exact", head: true })
          .eq("user_id", user.id)
          .eq("template_hash", h);
        return [h, count ?? 0] as const;
      }),
    );
    for (const [h, c] of counts) sendsByHash.set(h, c);
  }

  return (
    <div className="mx-auto max-w-3xl px-6 py-8">
      <header className="mb-6">
        <h1 className="text-2xl font-medium text-soleur-text-primary">
          Scope Grants
        </h1>
        <p className="mt-2 text-sm text-soleur-text-secondary">
          Authorize Soleur to act on your behalf for specific action classes.
          You decide. Agents execute. Revoke at any time. Revoking won&apos;t
          stop runs already in progress.
        </p>
      </header>

      {isWorkspaceOwner && (
        <section
          id="concierge-command-execution"
          aria-labelledby="concierge-command-execution-heading"
          className="mb-8 rounded-none border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
        >
          <h2
            id="concierge-command-execution-heading"
            className="mb-2 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
          >
            Concierge command execution
          </h2>
          <p className="mb-4 text-sm text-soleur-text-secondary">
            The Concierge runs commands to get work done. With autonomous mode
            on it runs non-blocked commands without asking you to approve each
            one, except that it pauses to ask before common forms of a
            default-branch force-push or delete, terraform destroy, or gh ref
            or repository delete (it does not recognise every spelling); with
            it off, it asks before every command outside a short read-only
            allowlist (unless you choose Approve all for a simple command
            prefix), and a request you leave unanswered is denied. The blocklist (curl, wget,
            sudo, …) applies, but no blocklist is perfect.
          </p>
          <BashAutonomousToggle
            initialAutonomous={autonomous}
            isOwner={isWorkspaceOwner}
          />
        </section>
      )}

      {debugAvailable && (
        <section
          id="debug-mode"
          aria-labelledby="debug-mode-heading"
          className="mb-8 rounded-none border border-dashed border-soleur-border-default bg-soleur-bg-surface-1 p-4"
        >
          <h2
            id="debug-mode-heading"
            className="mb-2 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
          >
            Debug mode
          </h2>
          <DebugModeToggle initialDebugMode={debugMode} isOwner={isWorkspaceOwner} />
        </section>
      )}

      {/* feat-open-web-egress (#9534) — agent-web-access.pen; the "View
          egress audit log" link and "Last recorded request" hint (#9545 PR2,
          egress-audit-log.pen) render inside WebEgressToggle. */}
      <section
        id="agent-web-access"
        aria-labelledby="agent-web-access-heading"
        className="mb-8 rounded-none border border-soleur-border-default bg-soleur-bg-surface-1 p-4"
      >
        <h2
          id="agent-web-access-heading"
          className="mb-2 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
        >
          Agent web access
        </h2>
        <p className="mb-4 text-sm text-soleur-text-secondary">
          Hosted agent sessions run with no network access by default. When
          enabled, agents in this workspace can fetch documentation, install
          packages, and call external APIs over HTTPS.
        </p>
        <WebEgressToggle
          initialWebEgress={webEgress}
          isOwner={isWorkspaceOwner}
          lastRequestAt={egressCard.lastRequestAt}
          collection={egressCard.collection}
        />
        <div className="mt-4 rounded-none border border-soleur-accent-gold-fg bg-soleur-bg-surface-2 p-3 text-xs text-soleur-text-secondary">
          <p>
            <strong className="text-soleur-text-primary">
              Widens the security boundary.
            </strong>{" "}
            A compromised or prompt-injected agent could send workspace data
            to external hosts.
          </p>
          <p className="mt-2">{PUSH_DISCLOSURE}</p>
          <p className="mt-2">{GH_DISCLOSURE}</p>
        </div>
      </section>

      {Array.from(ACTION_CLASSES_BY_CATEGORY.entries()).map(
        ([category, classes]) => {
          if (classes.length === 0) return null;
          const headingId = `scope-grants-category-${category
            .toLowerCase()
            .replace(/\s+/g, "-")}`;
          return (
            <section
              key={category}
              aria-labelledby={headingId}
              className="mb-8 last:mb-0"
            >
              <h2
                id={headingId}
                className="mb-3 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
              >
                {category}
              </h2>
              <ul className="space-y-4">
                {classes.map((ac) => {
                  const active = activeByClass.get(ac);
                  return (
                    <li key={ac}>
                      <ScopeGrantRow
                        actionClass={ac}
                        currentTier={active?.tier ?? null}
                        grantedAt={active?.granted_at ?? null}
                      />
                    </li>
                  );
                })}
              </ul>
            </section>
          );
        },
      )}
      {activeGrantableCount === 0 ? (
        <p className="mt-6 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2 p-4 text-sm text-soleur-text-secondary">
          No grants yet — Soleur will not act on your behalf for any action
          class until you authorize one above.
        </p>
      ) : null}

      {retiredActiveGrants.length > 0 ? (
        <section
          aria-labelledby="retired-action-classes-heading"
          className="mt-10"
        >
          <h2
            id="retired-action-classes-heading"
            className="mb-3 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
          >
            Retired action classes
          </h2>
          <p className="mb-4 text-sm text-soleur-text-secondary">
            These action classes no longer run. You can revoke any historical
            authorization below.
          </p>
          <ul className="space-y-4">
            {retiredActiveGrants.map((grant) => (
              <li key={grant.action_class}>
                <ScopeGrantRow
                  actionClass={grant.action_class}
                  currentTier={grant.tier}
                  grantedAt={grant.granted_at}
                />
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      {/* PR-I (#4078) — Template authorizations section. */}
      <section
        aria-labelledby="template-authorizations-heading"
        className="mt-10"
      >
        <h2
          id="template-authorizations-heading"
          className="mb-3 text-sm font-medium uppercase tracking-wide text-soleur-text-muted"
        >
          Template authorizations
        </h2>
        {templateAuths.length > 0 ? (
          <ul className="space-y-4">
            {templateAuths.map((row) => (
              <li key={row.id}>
                <TemplateAuthorizationRow
                  id={row.id}
                  templateHash={row.template_hash}
                  actionClass={row.action_class}
                  authorizedAt={row.authorized_at}
                  expiresAt={row.expires_at}
                  softReconfirmAt={row.soft_reconfirm_at}
                  maxSends={row.max_sends}
                  sendsUsed={sendsByHash.get(row.template_hash) ?? 0}
                />
              </li>
            ))}
          </ul>
        ) : (
          <p className="rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2 p-4 text-sm text-soleur-text-secondary">
            No template authorizations yet. When you 1-click send a draft,
            the template will be authorized for up to 100 sends over 90 days.
          </p>
        )}
      </section>
    </div>
  );
}
