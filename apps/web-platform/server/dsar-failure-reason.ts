// The `dsar_export_jobs.failure_reason` vocabulary (free-text column, mig 041). Its own module for two reasons:
//   - notifications.ts types the failure email's copy against it, and dsar-export.ts imports notifications.ts (the
//     ready and failed emails), so declaring it in dsar-export.ts would make notifications.ts import back into the
//     module that imports it: a cycle.
//   - account-delete.ts writes the last value (the Art. 17 cascade). Declaring it there would put account deletion in
//     the export worker's import graph, which today does not reach account-delete.ts at runtime.

/**
 * Every value `dsar_export_jobs.failure_reason` can hold, as data: the type below is derived from it, and the runbook
 * vocabulary test reads it. The worker writes the first four (`dsarFailureReasonFor`); the account-deletion cascade
 * writes `DSAR_ACCOUNT_DELETED_FAILURE_REASON`.
 */
export const DSAR_EXPORT_FAILURE_REASONS = [
  "job_timeout",
  "bundle_too_large",
  "workspace_source_unavailable",
  "archive_error",
  "account_deleted_during_export",
] as const;

export type DsarExportFailureReason = (typeof DSAR_EXPORT_FAILURE_REASONS)[number];

/**
 * The `failure_reason` the Art. 17 cascade writes when it fails an in-flight job (account-delete.ts step 1.5).
 * The worker never writes it; R5-5: its catch path sends no failure email for it.
 */
export const DSAR_ACCOUNT_DELETED_FAILURE_REASON = "account_deleted_during_export" satisfies DsarExportFailureReason;
