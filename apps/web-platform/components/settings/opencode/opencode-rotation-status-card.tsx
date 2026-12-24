"use client";

import { Button } from "@/components/ui/button";
import type {
  OpencodeCustomerCredentialVersion,
  OpencodeViewerRole,
} from "@/lib/opencode-ui-types";

interface OpencodeRotationStatusCardProps {
  viewerRole: OpencodeViewerRole;
  credentials: readonly OpencodeCustomerCredentialVersion[];
  checkingStatus: boolean;
  statusConfirmed: boolean;
  onCheckSavedStatus: () => void;
  onRequestRevokeLocal: (version: OpencodeCustomerCredentialVersion) => void;
  onRequestDeleteLocal: (version: OpencodeCustomerCredentialVersion) => void;
}

function badgeClassForState(state: string): string {
  if (state === "confirmed" || state === "validated") {
    return "text-emerald-800 dark:text-emerald-400";
  }
  if (state === "revoked" || state === "deleted") {
    return "text-red-700 dark:text-red-400";
  }
  return "text-amber-800 dark:text-amber-400";
}

export function OpencodeRotationStatusCard({
  viewerRole,
  credentials,
  checkingStatus,
  statusConfirmed,
  onCheckSavedStatus,
  onRequestRevokeLocal,
  onRequestDeleteLocal,
}: OpencodeRotationStatusCardProps) {
  return (
    <section
      aria-label="Saved credential versions and rotation status"
      className="space-y-4 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1 p-5"
    >
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h3 className="text-base font-semibold text-soleur-text-primary">
            Credential versions &amp; local status
          </h3>
          <p className="text-sm text-soleur-text-secondary">
            Local Soleur state and OpenRouter provider state are tracked independently.
            Automated server-side rollback is disabled; to replace a key, validate a new
            version.
          </p>
        </div>
        <Button
          variant="outlined"
          type="button"
          loading={checkingStatus}
          loadingLabel="Checking saved status"
          onClick={onCheckSavedStatus}
          className="min-h-11 px-3 py-2 text-sm"
        >
          Check saved status
        </Button>
      </div>

      {!statusConfirmed && (
        <div
          role="alert"
          className="rounded-lg border border-amber-800/40 bg-soleur-bg-surface-2 p-3 text-sm text-amber-800 dark:text-amber-400"
        >
          Status could not be confirmed. Previous status badges have been cleared until a
          fresh read-back succeeds.
        </div>
      )}

      {statusConfirmed && credentials.length === 0 && (
        <p className="text-sm text-soleur-text-secondary">
          No OpenRouter credential versions are stored for this workspace.
        </p>
      )}

      {statusConfirmed && credentials.length > 0 && (
        <div className="space-y-3">
          {credentials.map((cred) => {
            const isTerminal =
              cred.status === "DELETED" ||
              cred.status === "REVOKED_LOCAL" ||
              cred.status === "SUPERSEDED" ||
              cred.status === "SUPERSEDED_UNPROMOTED" ||
              cred.status === "EXPIRED_UNVALIDATED" ||
              cred.status === "EXPIRED_INACTIVE";

            return (
              <div
                key={cred.id}
                className="flex flex-col gap-3 rounded-lg border border-soleur-border-default bg-soleur-bg-surface-2/50 p-4 sm:flex-row sm:items-center sm:justify-between"
              >
                <div className="space-y-1 text-sm">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="font-medium text-soleur-text-primary">
                      Version {cred.credentialVersion}
                    </span>
                    <span className="rounded bg-soleur-bg-surface-2 px-2 py-0.5 text-xs text-soleur-text-secondary">
                      {cred.status}
                    </span>
                    {cred.keyFingerprintPrefix && (
                      <span className="font-mono text-xs text-soleur-text-secondary">
                        Fingerprint {cred.keyFingerprintPrefix}
                      </span>
                    )}
                  </div>
                  <div className="flex flex-wrap gap-4 text-xs">
                    <span className={badgeClassForState(cred.localState)}>
                      Local: {cred.localState}
                    </span>
                    <span className={badgeClassForState(cred.providerState)}>
                      Provider: {cred.providerState}
                    </span>
                    <span className="text-soleur-text-secondary">
                      Scope: {cred.contentScopeId}
                    </span>
                  </div>
                </div>

                {!isTerminal && (
                  <div className="flex flex-wrap items-center gap-2">
                    {cred.canRevokeLocal && (
                      <Button
                        variant="outlined"
                        type="button"
                        onClick={() => onRequestRevokeLocal(cred)}
                        className="min-h-11 px-3 py-2 text-sm"
                      >
                        Disable locally
                      </Button>
                    )}
                    {cred.canDeleteLocal && (
                      <Button
                        variant="danger"
                        type="button"
                        onClick={() => onRequestDeleteLocal(cred)}
                        className="min-h-11 px-3 py-2 text-sm"
                      >
                        Delete local key
                      </Button>
                    )}
                    {!cred.canDeleteLocal && viewerRole === "owner" && (
                      <span className="text-xs text-soleur-text-secondary">
                        Only the credential owner can delete or rotate this version.
                      </span>
                    )}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}
