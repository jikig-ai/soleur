-- 217_erasure_calls_index_support.down.sql
-- Drops the two indexes of 217. The function keeps its body: it is the one 138 defines, so there is nothing to restore.
--
-- Order: remove supabase/verify/217_erasure_calls_index_support.sql first, then run this file. No data is changed.

BEGIN;

SET LOCAL lock_timeout = '5s';

-- organizations first: signup and erasure lock the two tables in this order.
DROP INDEX IF EXISTS public.organizations_owner_user_id_idx;
DROP INDEX IF EXISTS public.workspaces_organization_id_idx;

COMMIT;
