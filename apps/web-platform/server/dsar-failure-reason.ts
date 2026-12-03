// The `dsar_export_jobs.failure_reason` vocabulary (free-text column, mig 041). Its own module for two reasons:
//   - the runtime one: account-delete.ts writes the last value (the Art. 17 cascade). Declaring the vocabulary there
//     would put account deletion in the export worker's import graph, which today does not reach account-delete.ts.
//   - a type-only cycle: notifications.ts types the failure email's copy against it (`import type`), and dsar-export.ts
//     imports notifications.ts at runtime (the ready and failed emails). Declared in dsar-export.ts, notifications.ts
//     would import back into the module that imports it; the import is erased at build, so this is tidiness, not a
//     load-order hazard.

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
