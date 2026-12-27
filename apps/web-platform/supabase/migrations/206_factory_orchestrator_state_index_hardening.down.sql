-- 206_factory_orchestrator_state_index_hardening.down.sql
-- Reverts migration 206 index addition (factory_approvals_active_expires_at_idx).
--
-- Order: remove supabase/verify/206_factory_orchestrator_state_index_hardening.sql first,
-- then run:
--   psql -v ON_ERROR_STOP=1 -f 206_factory_orchestrator_state_index_hardening.down.sql
-- If reverting migrations 205 and 204 as well, run 205.down.sql then 204.down.sql next.
-- After a hand-run down, reload PostgREST schema cache: NOTIFY pgrst, 'reload schema';

BEGIN;

SET LOCAL lock_timeout = '5s';

DROP INDEX IF EXISTS public.factory_approvals_active_expires_at_idx;

COMMIT;
