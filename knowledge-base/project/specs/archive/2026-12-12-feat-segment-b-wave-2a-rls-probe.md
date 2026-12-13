# Wave 2a Rolled-Back Dev Supabase RLS Probe (`200_beta_applications.sql`)

- **Date (UTC):** 2026-12-12
- **Target project:** Dev Supabase (`mlwiodleouzwniehynfz.supabase.co` via `doppler run --project soleur --config dev`)
- **Transaction mode:** Single `BEGIN; ... ROLLBACK;` transaction (zero tables or rows persisted in dev DB)
- **Migration probed:** `apps/web-platform/supabase/migrations/200_beta_applications.sql`

## Probe Result

```text
Target Supabase host: mlwiodleouzwniehynfz.supabase.co
BEGIN
CREATE TABLE
CREATE INDEX
CREATE INDEX
ALTER TABLE
REVOKE
GRANT
SET
 service_role_insert_ok |       email       
------------------------+-------------------
 t                      | probe@example.com
(1 row)

INSERT 0 1
RESET
NOTICE:  PASS: anon SELECT denied (SQLSTATE=42501)
NOTICE:  PASS: anon INSERT denied (SQLSTATE=42501)
NOTICE:  PASS: anon UPDATE denied (SQLSTATE=42501)
NOTICE:  PASS: anon DELETE denied (SQLSTATE=42501)
NOTICE:  PASS: authenticated SELECT denied (SQLSTATE=42501)
NOTICE:  PASS: authenticated INSERT denied (SQLSTATE=42501)
NOTICE:  PASS: authenticated UPDATE denied (SQLSTATE=42501)
NOTICE:  PASS: authenticated DELETE denied (SQLSTATE=42501)
DO
 rls_enabled | policy_count 
-------------+--------------
 t           |            0
(1 row)

ROLLBACK
```

## Verdict

- `service_role` INSERT: **PASS** (`INSERT 0 1`)
- `anon` SELECT / INSERT / UPDATE / DELETE: **ALL DENIED** (`SQLSTATE=42501`)
- `authenticated` SELECT / INSERT / UPDATE / DELETE: **ALL DENIED** (`SQLSTATE=42501`)
- `relrowsecurity`: **true** (`policy_count = 0`)
- Rollback: **clean** (`ROLLBACK`)
