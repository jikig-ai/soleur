-- 189_approval_request_credential_vend.down.sql
-- Reverse 189: restore the eight-name tool_name CHECK of 180.
--
-- NOT the broker's rollback: that is the credential-broker flag off, which leaves this schema in place. This file
-- REFUSES while any approval_request row carries the vend name (the eight-name CHECK would reject it, and the row is
-- an audit record that is never deleted here). It never deletes rows.
--
-- Lock, count, refuse, drop and re-add are ONE DO block, so a hand-run of this file without the runner's transaction
-- still holds the ACCESS EXCLUSIVE lock from before the count until the CHECK is restored: a vend row inserted between
-- the count and the re-add would otherwise make the VALIDATE fail. The 5 s lock_timeout is set inside the block, so a
-- hand-run keeps it too.
--
-- After a production down: keep 189_*.sql and its _schema_migrations row (a migration on main cannot be deleted, and
-- deleting the row re-applies 189 on the next release). In one PR, remove verify/189 and revert the rest of the code;
-- merge that PR first, then run this file (the other order makes the next release fail verify/189).
-- The full order of the approval downs (214, 199, 198, 189, 180) and the run recipe: apps/web-platform/docs/migration-rollback.md,
-- section "Approval-request migrations (180, 189, 198, 199)".

DO $$
DECLARE
  c record;
  v_vend integer;
  v_dropped integer := 0;
BEGIN
  PERFORM set_config('lock_timeout', '5s', true);

  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;

  SELECT count(*) INTO v_vend
    FROM public.approval_request
   WHERE tool_name = 'mcp__soleur_platform__credential_vend';
  IF v_vend > 0 THEN
    RAISE EXCEPTION '189 down refused: % approval_request row(s) carry mcp__soleur_platform__credential_vend; the credential broker rollback is the credential-broker flag off, not this down', v_vend;
  END IF;

  FOR c IN
    SELECT conname
      FROM pg_constraint
     WHERE conrelid = 'public.approval_request'::regclass
       AND contype = 'c'
       -- POSIX word boundaries, so this file holds no backslash byte (CTO F35, PR-1 decision-challenges).
       AND pg_get_constraintdef(oid) ~ '[[:<:]]tool_name[[:>:]]'
  LOOP
    EXECUTE format('ALTER TABLE public.approval_request DROP CONSTRAINT %I', c.conname);
    v_dropped := v_dropped + 1;
  END LOOP;
  IF v_dropped <> 1 THEN
    RAISE EXCEPTION '189 down: expected exactly one CHECK on public.approval_request referencing tool_name, found %', v_dropped;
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
      'mcp__soleur_platform__workspace_set_autonomous'
    ))
    NOT VALID;
  ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;
END $$;
