---
title: Hold holder-evidence collection until backend authority is bounded
status: active
date: 2026-11-19
---

# ADR-331: Hold holder-evidence collection until backend authority is bounded

## Context

The holder-evidence prototype cannot establish that an operation has stopped:
an adapter can retain a database connection, and an event-loop timer cannot
interrupt synchronous callbacks. The independent review and remaining gaps
are recorded in the [recovery session state](../../../project/specs/feat-one-shot-codex-web-live-paths/session-state.md#recovery-continuation--2026-10-27-holder-evidence-preparation).
Stopping a worker process alone does not prove that its database sessions,
transactions, locks, or authority to reconnect have ended.

## Decision

**No-go for collection.** The operation deadline is unset, the maximum
backend-stop time is not proven, and the scheduler's maximum lag is not proven.
Do not prepare an exact collection command or treat the prototype as a
bounded worker. An isolated process and cgroup kill are necessary safeguards,
but neither is sufficient evidence of revoked database authority.

The candidate database-side deadline and termination mechanism in the
[implementation plan](../../../project/plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md#0-bounded-holder-evidence-worker-precondition-for-any-collection-command)
is not selected or qualified. Qualification requires demonstrating the exact
hosted database's managed-role permissions, deadline scheduling and maximum
lag, restart and outage behavior, operation-scoped credential expiry and
revocation, prepared-transaction handling, and independently observed absence
of operation sessions, transactions and locks. If an acceptable maximum stop
time cannot be established, reject the candidate and evaluate another
substrate; unknown results keep the fence held.

PostgreSQL documents that a [prepared transaction](https://www.postgresql.org/docs/17/sql-prepare-transaction.html)
is detached from its session and retains its locks. If the exact project does
not prove prepared transactions disabled, any proposed cleanup must account for
the [rollback restrictions](https://www.postgresql.org/docs/17/sql-rollback-prepared.html):
the command cannot run in a transaction block and requires the original user
or a superuser. These documentation facts do not establish that a permitted
managed-service identity exists or that cleanup meets a deadline.

The plan defines the separate supervisor, authority, observer and vault
boundaries and the offline fault cases. Their implementation and independent
review remain prerequisites, as do the separate privacy and service review
and the exact-command reviews and authorizations. This decision grants none of
those approvals.

## Consequences

The system cannot claim holder coverage or open a writer window from this
prototype. The no-go avoids treating process exit as proof of database stop,
but delays reconciliation and shipping until the required evidence exists.
No infrastructure is provisioned by this decision. Revisit it only with
measured, source-bound evidence and independent technical and legal review;
the separate collection and writer-window authorization gates still apply.
