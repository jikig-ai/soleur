// The `dsar_export_jobs.failure_reason` vocabulary (free-text column, mig 041). Its own module so that
// account-delete.ts (the Art. 17 cascade) and notifications.ts can type against it without importing
// dsar-export.ts: dsar-export.ts already reaches account-delete.ts through notifications -> session-registry ->
// ws-handler -> agent-runner -> account-tools, so a direct import would close an import cycle.

/**
 * Every value `dsar_export_jobs.failure_reason` can hold. The worker writes the first four
 * (`dsarFailureReasonFor`); the account-deletion cascade writes `DSAR_ACCOUNT_DELETED_FAILURE_REASON`.
 */
export type DsarExportFailureReason =
  | "job_timeout"
  | "bundle_too_large"
  | "workspace_source_unavailable"
  | "archive_error"
  | "account_deleted_during_export";

/**
 * The `failure_reason` the Art. 17 cascade writes when it fails an in-flight job (account-delete.ts step 1.5).
 * The worker never writes it; R5-5: its catch path sends no failure email for it.
 */
export const DSAR_ACCOUNT_DELETED_FAILURE_REASON = "account_deleted_during_export" satisfies DsarExportFailureReason;
