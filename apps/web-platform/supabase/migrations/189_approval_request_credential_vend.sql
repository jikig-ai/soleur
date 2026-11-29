-- 189_approval_request_credential_vend.sql
-- #11637 PR-1 (credential broker core, dark): admit the credential broker's vend name on approval_request.tool_name.
-- Plan: knowledge-base/project/plans/2026-11-19-feat-credential-broker-core-dark-pr1-plan.md, Phase 3 / Guard 4.
--
-- A NEW migration, not an edit of 180: 180 is merged and applied (scripts/lint-migration-immutability.sh). 180 declared
-- the tool_name CHECK inline, so Postgres auto-named it; this file finds it by DEFINITION, not by name (precedent: 180
-- section 4, the inbox_item.source loop), drops it, and adds one named CHECK with the eight tool-call names (same order
-- as APPROVAL_TOOL_CALL_TOOLS in server/approval/tools.ts) plus 'mcp__soleur_platform__credential_vend'.
--
-- The vend name is inert while the credential-broker flag is off: nothing in production creates or consumes a row
-- with it (PR-1 ships the decision module unwired). This file changes ONLY that CHECK: no table, function, policy,
-- trigger, grant or row is touched.
--
-- The DO block RAISEs unless it dropped exactly one CHECK: zero means the schema is not 180's (the add below would
-- then sit beside an unknown constraint), two or more means a second tool_name CHECK exists that would keep refusing
-- the new name or silently narrow it.
--
-- Locking: lookup, drop, add and validate are ONE DO block, so they are one statement under any runner and the ACCESS
-- EXCLUSIVE lock from the DROP is held through the VALIDATE scan; NOT VALID + VALIDATE gives no lock benefit here
-- (approval_request is small), it keeps the validation an explicit step. The 5 s lock_timeout bounds the wait: readers
-- queue behind it for at most 5 s, then this file fails, the deploy fails with it, and someone re-runs the deploy.
--
-- Rollback: the broker's rollback is the credential-broker flag off. 189_approval_request_credential_vend.down.sql
-- restores the eight-name CHECK and refuses while any vend row exists (it never deletes rows).
--
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + the _schema_migrations INSERT).

DO $$
DECLARE
  c record;
  v_dropped integer := 0;
BEGIN
  PERFORM set_config('lock_timeout', '5s', true);

  FOR c IN
    SELECT conname
      FROM pg_constraint
     WHERE conrelid = 'public.approval_request'::regclass
       AND contype = 'c'
       AND pg_get_constraintdef(oid) ~ '\ytool_name\y'
  LOOP
    EXECUTE format('ALTER TABLE public.approval_request DROP CONSTRAINT %I', c.conname);
    v_dropped := v_dropped + 1;
  END LOOP;
  IF v_dropped <> 1 THEN
    RAISE EXCEPTION '189: expected exactly one CHECK on public.approval_request referencing tool_name, found %', v_dropped;
  END IF;

  ALTER TABLE public.approval_request
    ADD CONSTRAINT approval_request_tool_name_check
    CHECK (tool_name IN (
      'mcp__soleur_platform__email_send',
      'mcp__soleur_platform__email_reply',
      'mcp__soleur_platform__email_suppress',
      'mcp__soleur_platform__github_push_branch',
      'mcp__soleur_platform__create_pull_request',
      'mcp__soleur_platform__github_trigger_workflow',
      'mcp__soleur_platform__kb_share_create',
      'mcp__soleur_platform__workspace_set_autonomous',
      'mcp__soleur_platform__credential_vend'
    ))
    NOT VALID;
  ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;
END $$;
