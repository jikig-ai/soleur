import type { OpencodeUiCopyProjection } from "@/lib/opencode-ui-types";
import { OPENCODE_PRODUCTION_ROUTES } from "./opencode-route-config";
import { OPENCODE_OUTBOX_DEFAULT_MAX_BYTES } from "./opencode-telemetry-outbox";

const DEFAULT_OPENROUTER_ROUTE_ID = "opencode-openrouter-byok";

/**
 * Single server-owned policy & copy projection for the hosted OpenRouter BYOK
 * settings and chat surfaces. Reads live route and outbox constants from server
 * modules so UI JSX never hardcodes model IDs, outbox limits, or vendor strings.
 */
export function buildOpencodeUiCopyProjection(): OpencodeUiCopyProjection {
  const openrouterRoute = OPENCODE_PRODUCTION_ROUTES.find(
    (r) => r.routeId === DEFAULT_OPENROUTER_ROUTE_ID,
  );
  const modelId = openrouterRoute?.modelId ?? "unavailable";
  const registerCellState = openrouterRoute?.registerCellState ?? "UNVERIFIED";
  const egressHosts = openrouterRoute?.egressHosts ?? [];
  const outboxLimitMiB = Math.round(
    OPENCODE_OUTBOX_DEFAULT_MAX_BYTES / (1024 * 1024),
  );

  return Object.freeze({
    offeringNames: Object.freeze({
      byok: "Soleur BYOK Execution (OpenRouter)",
      managed: "Soleur-Managed Execution",
    }),
    modelId,
    registerCellState,
    egressHosts,
    verifiedProviderPin: "google-vertex/global",
    outboxLimitMiB,
    providerRevocationWindowSeconds: 300,
    backupRetention: Object.freeze({
      supabaseDays: 7,
      hetznerBackups: 0,
      summary:
        "Database backups roll off automatically after 7 days. Sandbox compute volumes do not retain backup snapshots (0 backups).",
    }),
    auditRetention: Object.freeze({
      byokPseudonymizedYears: 7,
      managedBillingYears: 10,
      layer4Summary:
        `Database backups roll off after 7 days, sandbox compute has 0 backup snapshots, the local telemetry queue is capped at ${outboxLimitMiB} MiB before flushing, and pseudonymized compliance audit records are kept for 7 years without raw API keys or personal identifiers.`,
    }),
    routeBindingSummary:
      `Requests are restricted to ${modelId} pinned to google-vertex/global. If the active route binding or workspace residency rule does not match, Soleur blocks dispatch before sending prompts.`,
    capStopPhrase:
      "Monthly USD caps stop new requests once your workspace reaches the configured limit or an unsettled spend hold is open. Because requests already in flight can finish after a reservation check, Soleur does not guarantee an exact zero-overage ceiling.",
    capAccountingLabels: Object.freeze({
      actual: "Settled spend",
      aboveReservation: "Usage above reservation",
      headroomDelta: "Reservation headroom delta",
      overageRule:
        "If settled spend exceeds a reservation, new requests remain paused until all four clearance steps pass: the request settles, any unknown-spend hold clears, monthly exposure returns within your cap (or your cap is raised), and your workspace status is re-checked.",
      unavailableLabel: "Spend unavailable",
    }),
    managedComingLaterNotice:
      "Soleur-Managed Execution is not available yet and is offered separately from Soleur BYOK Execution (OpenRouter). No subscription, credit pack, or managed billing commitment is active today. When launched later, commercial billing records for Soleur-Managed Execution will follow a 10-year statutory retention period under French Code de commerce Art. L123-22, distinct from the 7-year pseudonymized audit retention for BYOK execution.",
    supportNotice: Object.freeze({
      hoursLabel: "Monday to Friday, 09:00-18:00 CET/CEST",
      cohortWindowDays: 30,
      email: "hello@soleur.ai",
      incidentStatusUrl: null,
      nonSlaDisclaimer:
        "Operational support operates during business hours (Monday to Friday, 09:00-18:00 CET/CEST) on a best-effort basis without a contractual uptime or response SLA. Statutory data-protection timelines apply independently.",
    }),
    legalHoldContact: Object.freeze({
      email: "legal@jikigai.com",
      attribution: "Jikigai operates Soleur",
      pauseExplanation:
        "Account deletion and offboarding erasure are temporarily paused because a legal preservation hold applies to records in this workspace. Contact legal@jikigai.com (Jikigai operates Soleur) for details or to inquire about your rights.",
    }),
    connectDisclosures: Object.freeze({
      layer1Notices: Object.freeze([
        "You contract directly with OpenRouter and provide your own OpenRouter API key. Soleur does not resell OpenRouter tokens.",
        `When enabled, requests use ${modelId} pinned to google-vertex/global and are subject to your workspace data-residency policy.`,
        "You remain responsible for revoking your OpenRouter API key directly in your OpenRouter dashboard if you offboard or suspect exposure.",
        "Monthly caps stop new requests before dispatch but cannot stop requests already running at OpenRouter.",
      ]),
      layer2Details: Object.freeze([
        "Validation grants expire after 15 minutes if unused; stored unpromoted credentials expire after 24 hours.",
        "Deleting a key in Soleur removes encrypted local storage immediately, while OpenRouter provider revocation remains your action (allow up to 300 seconds after revoking at OpenRouter).",
        `Operational telemetry queues are bounded to ${outboxLimitMiB} MiB; database backups roll off after 7 days with 0 sandbox disk backups.`,
        "Soleur-Managed Execution is separate and not active; enabling BYOK does not enroll you in managed billing.",
      ]),
      step2Checkboxes: Object.freeze([
        {
          id: "direct_openrouter_contract",
          label:
            "I understand my organization contracts directly with OpenRouter and pays OpenRouter directly for API usage.",
        },
        {
          id: "single_route_pin",
          label: `I acknowledge requests are restricted to ${modelId} pinned to google-vertex/global.`,
        },
        {
          id: "non_eu_or_residency_policy",
          label:
            "I have reviewed our workspace data-residency setting and confirm this workspace is authorized for this provider route.",
        },
        {
          id: "cap_stop_new_requests",
          label:
            "I understand monthly caps stop new requests and cannot retroactively cancel requests already in flight.",
        },
        {
          id: "manual_provider_revocation",
          label:
            "I understand deleting or revoking a key in Soleur does not revoke it at OpenRouter; I must also revoke the key in OpenRouter.",
        },
        {
          id: "key_owner_permissions",
          label:
            "I understand only the credential owner can rotate or delete a key, while workspace owners can disable local use immediately.",
        },
        {
          id: "support_non_sla",
          label:
            "I acknowledge operational support runs Monday to Friday 09:00-18:00 CET/CEST without a contractual SLA.",
        },
      ]),
    }),
  });
}

const API_ERROR_MESSAGES: Readonly<Record<string, string>> = Object.freeze({
  broker_validation_not_armed:
    "Credential validation is not enabled for this workspace yet.",
  provider_rollout_hidden:
    "OpenRouter BYOK execution is not enabled for this workspace.",
  opencode_status_unavailable:
    "Status could not be confirmed. Please try again.",
  credential_owner_required:
    "Only the credential owner can delete or rotate this key. Workspace owners can disable it locally.",
  not_found: "The requested credential version was not found in this workspace.",
  candidate_expired:
    "This validation session expired. Start a new connection to continue.",
  competing_rotation:
    "Another credential update is already in progress. Check saved status before trying again.",
  invalid_state:
    "This credential cannot be updated from its current state. Check saved status.",
  read_back_unknown:
    "The final saved state could not be confirmed. Use Check saved status before retrying.",
  offboarding_write_failed:
    "Offboarding status could not be saved. Use Check saved status before retrying.",
  forbidden: "You do not have permission to perform this action in this workspace.",
});

/**
 * Map structured server error codes to plain-language customer messages.
 * Never echoes raw unknown error codes or internal identifiers.
 */
export function mapOpencodeApiErrorCode(code: string | undefined): string {
  if (code && Object.prototype.hasOwnProperty.call(API_ERROR_MESSAGES, code)) {
    return API_ERROR_MESSAGES[code];
  }
  return "This request could not be completed right now. Check saved status or contact support.";
}
