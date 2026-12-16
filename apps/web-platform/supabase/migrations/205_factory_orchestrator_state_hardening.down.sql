-- 205_factory_orchestrator_state_hardening.down.sql
-- Reverts migration 205 additions (factory_can_erase_tenant RPC and the 3 hardening indexes).
--
-- Order: revert Worker callers of factory_can_erase_tenant and remove
-- supabase/verify/205_factory_orchestrator_state_hardening.sql first, then run:
--   psql -v ON_ERROR_STOP=1 -f 205_factory_orchestrator_state_hardening.down.sql
-- If reverting migration 204 as well, run 204_factory_orchestrator_state.down.sql next.
-- After a hand-run down, reload PostgREST schema cache: NOTIFY pgrst, 'reload schema';

BEGIN;

SET LOCAL lock_timeout = '5s';

DROP FUNCTION IF EXISTS public.factory_can_erase_tenant(text);

DROP INDEX IF EXISTS public.factory_approvals_active_expires_at_idx;
DROP INDEX IF EXISTS public.factory_approvals_terminal_updated_at_idx;
DROP INDEX IF EXISTS public.factory_runs_tenant_active_created_idx;
DROP INDEX IF EXISTS public.factory_action_intents_approval_id_idx;

COMMIT;
