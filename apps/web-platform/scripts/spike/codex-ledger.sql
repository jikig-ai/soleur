-- Render with codex_ledger.py. No credentials, persistent helpers or RPC grants.
-- Inspection and reconciliation touch only catalog and migration metadata.
@begin@
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL row_security = off;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';
SET LOCAL idle_in_transaction_session_timeout = '10s';
SET LOCAL timezone = 'UTC';
SET LOCAL datestyle = 'ISO, YMD';

DO $recovery$
DECLARE
  expected constant text := '@receipt@';
  verifying constant boolean := @verify@;
  ledger_before jsonb;
  ledger_after jsonb;
  moves jsonb;
  catalog_hash text;
  receipt jsonb;
  digest text;
  changed integer;
  ack regprocedure := to_regprocedure('public.record_codex_history_transfer_acknowledgment(uuid,bigint)');
BEGIN
  -- ADR-360 has no qualified way to clear a detached writer. An empty
  -- pg_prepared_xacts sample cannot rule out a new one after inspection.
  IF current_setting('max_prepared_transactions') IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'prepared transactions must be disabled';
  END IF;

  IF expected <> '' AND NOT verifying THEN
    IF NOT pg_try_advisory_xact_lock(hashtextextended('tenant_integration_dev_suite', 0)) THEN
      RAISE EXCEPTION 'dev suite mutex refused';
    END IF;
    -- Refuse SELECT FOR UPDATE holders before they upgrade to writes.
    -- Plain reads remain possible. External exclusion must outlast COMMIT.
    LOCK TABLE public._schema_migrations,
      public.agent_engine_runs, public.agent_engine_attempts, public.agent_engine_events,
      public.agent_engine_recovery_checkpoints, public.workspace_engine_settings,
      public.codex_history_transfer_acknowledgments, public.workspace_members,
      public.conversations IN EXCLUSIVE MODE NOWAIT;
  END IF;

  -- Never run an UPDATE with hidden side effects or through a filtered view.
  IF NOT EXISTS (SELECT FROM pg_class WHERE oid='public._schema_migrations'::regclass
      AND relkind='r' AND NOT relispartition AND NOT relhasrules AND NOT relhastriggers
      AND NOT relhassubclass AND relrowsecurity AND NOT relforcerowsecurity)
    OR EXISTS (SELECT FROM pg_policy WHERE polrelid='public._schema_migrations'::regclass)
    OR (SELECT count(*) FROM pg_index WHERE indrelid='public._schema_migrations'::regclass) <> 1
    OR EXISTS (SELECT FROM pg_constraint WHERE conrelid='public._schema_migrations'::regclass
               AND contype NOT IN ('p','n'))
    OR (SELECT count(*) FROM pg_attribute WHERE attrelid='public._schema_migrations'::regclass
          AND attnum>0 AND NOT attisdropped) <> 3
    OR (SELECT count(*) FROM pg_attribute WHERE attrelid='public._schema_migrations'::regclass
          AND NOT attisdropped AND attgenerated='' AND attidentity='' AND (
            (attname='filename' AND atttypid='text'::regtype AND attnotnull)
            OR (attname='content_sha' AND atttypid='text'::regtype)
            OR (attname='applied_at' AND atttypid='timestamptz'::regtype AND attnotnull))) <> 3
    OR NOT EXISTS (SELECT FROM pg_index i JOIN pg_attribute a ON a.attrelid=i.indrelid
          JOIN pg_opclass op ON op.oid=i.indclass[0]
          JOIN pg_am am ON am.oid=op.opcmethod
          JOIN pg_collation col ON col.oid=i.indcollation[0]
          WHERE i.indrelid='public._schema_migrations'::regclass AND i.indisprimary
            AND i.indisready AND i.indislive AND i.indimmediate AND i.indisunique
            AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts=1
            AND op.opcnamespace='pg_catalog'::regnamespace AND op.opcname='text_ops'
            AND am.amname='btree' AND col.collisdeterministic AND a.attcollation=col.oid
            AND i.indisvalid AND i.indnatts=1 AND i.indkey[0]=a.attnum AND a.attname='filename')
  THEN RAISE EXCEPTION 'ledger shape refused'; END IF;

  -- Enforce migration 178 before accepting a preimage or checking its digest.
  -- A replay of 174 can restore grants without changing the ledger rows.
  IF EXISTS (
    SELECT FROM (VALUES ('anon'), ('authenticated'), ('service_role')) AS api(role_name)
    WHERE has_table_privilege(api.role_name, 'public._schema_migrations'::regclass,
              'DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE')
       OR has_any_column_privilege(api.role_name, 'public._schema_migrations'::regclass,
              'INSERT,REFERENCES,SELECT,UPDATE')
  ) THEN RAISE EXCEPTION 'ledger API grants refused'; END IF;

  -- No unknown rows. The historical 051 down marker is inert and may be absent.
  -- Earlier NULL hashes stay NULL. Never infer one for the recovery chain.
  IF EXISTS (
    WITH required(filename, blob) AS (VALUES @main@),
         originals(filename, destination, blob) AS (VALUES @map@),
         inventory AS (SELECT * FROM required UNION ALL
                       SELECT CASE WHEN verifying THEN destination ELSE filename END,blob FROM originals)
    SELECT FROM inventory i FULL JOIN public._schema_migrations l USING (filename)
    WHERE l.filename IS NULL OR NOT isfinite(l.applied_at) OR l.applied_at IS NULL
       OR (i.filename IS NULL AND (l.filename <> '051_action_class_widening_and_action_sends.down.sql'
                                   OR l.content_sha IS NOT NULL))
       OR (l.content_sha IS NOT NULL AND l.content_sha IS DISTINCT FROM i.blob)
       OR (l.content_sha IS NULL AND (left(l.filename,3) >= '138' OR
           l.filename IN (SELECT filename FROM originals)))
  ) THEN RAISE EXCEPTION 'ledger inventory refused'; END IF;

  IF ack IS NULL OR has_function_privilege('authenticated',ack,'EXECUTE')
    OR has_function_privilege('anon',ack,'EXECUTE') OR has_function_privilege('service_role',ack,'EXECUTE')
    OR to_regclass('public.codex_history_transfer_notice_issuances') IS NOT NULL
    OR (SELECT count(*) FROM pg_class WHERE relrowsecurity AND oid IN (
      'public.agent_engine_attempts'::regclass,'public.agent_engine_recovery_checkpoints'::regclass,
      'public.codex_history_transfer_acknowledgments'::regclass)) <> 3
    OR EXISTS (
      WITH required(name, hash) AS (VALUES @rpc@)
      SELECT FROM required r LEFT JOIN pg_proc p ON p.pronamespace='public'::regnamespace
          AND p.proname=r.name
      GROUP BY r.name,r.hash
      HAVING count(p.oid) <> 1 OR bool_and(encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')=r.hash
          AND p.prosecdef AND p.proconfig @> ARRAY['search_path=public, pg_temp']) IS NOT TRUE
    )
    OR EXISTS (
      SELECT FROM (VALUES
        ('agent_engine_attempts','accepted_at','timestamptz'),
        ('agent_engine_attempts','auth_mode_generation','bigint'),
        ('agent_engine_runs','auth_mode_generation','bigint'),
        ('workspace_engine_settings','codex_auth_mode','text'),
        ('agent_engine_events','attempt_id','uuid')
      ) AS required(rel,col,typ)
      WHERE NOT EXISTS (SELECT FROM pg_attribute WHERE attrelid=to_regclass('public.'||rel)
                        AND attname=col AND atttypid=typ::regtype AND NOT attisdropped)
    )
    OR EXISTS (SELECT FROM pg_attribute WHERE attrelid='public.agent_engine_events'::regclass
               AND attname='opencode_attempt_id' AND NOT attisdropped)
    OR NOT EXISTS (
      SELECT FROM pg_constraint c
      JOIN pg_attribute a ON a.attrelid=c.conrelid AND c.conkey=ARRAY[a.attnum]
      JOIN pg_attribute b ON b.attrelid=c.confrelid AND c.confkey=ARRAY[b.attnum]
      WHERE c.conrelid='public.agent_engine_events'::regclass
        AND c.confrelid='public.agent_engine_attempts'::regclass AND c.contype='f'
        AND c.confdeltype='c' AND c.convalidated AND a.attname='attempt_id' AND b.attname='id'
    )
    -- Exact historical PostgreSQL 17 definitions. A deparser change requires
    -- review. Name and column counts alone admit changed predicates or actions.
    OR EXISTS (
      SELECT FROM (VALUES
        ($def$CREATE INDEX agent_engine_attempts_run_created_idx ON public.agent_engine_attempts USING btree (run_id, created_at DESC)$def$),
        ($def$CREATE INDEX agent_engine_runs_codex_rebind_idx ON public.agent_engine_runs USING btree (workspace_id, auth_mode) WHERE ((execution_kind = 'conversation'::text) AND (engine_id = 'codex'::text))$def$),
        ($def$CREATE INDEX codex_history_transfer_acknowledgments_member_idx ON public.codex_history_transfer_acknowledgments USING btree (member_user_id)$def$),
        ($def$CREATE INDEX agent_engine_events_attempt_id_idx ON public.agent_engine_events USING btree (attempt_id)$def$),
        ($def$CREATE UNIQUE INDEX agent_engine_events_projection_idempotency_uniq ON public.agent_engine_events USING btree (run_id, attempt_id, reservation_id, usage_event_id, projection_schema_version) NULLS NOT DISTINCT WHERE (projection_schema_version IS NOT NULL)$def$)
      ) required(definition)
      WHERE NOT EXISTS (SELECT FROM pg_index i WHERE i.indisvalid AND i.indisready AND i.indislive
        AND i.indrelid IN ('public.agent_engine_attempts'::regclass,'public.agent_engine_runs'::regclass,
          'public.codex_history_transfer_acknowledgments'::regclass,'public.agent_engine_events'::regclass)
        AND pg_get_indexdef(i.indexrelid)=required.definition)
    )
    OR EXISTS (
      SELECT FROM (VALUES
        ($def$CREATE TRIGGER agent_engine_runs_purge_stale_codex_history_ack AFTER UPDATE OF auth_mode_generation ON public.agent_engine_runs FOR EACH ROW WHEN ((old.auth_mode_generation IS DISTINCT FROM new.auth_mode_generation)) EXECUTE FUNCTION public.purge_stale_codex_history_transfer_acknowledgments()$def$),
        ($def$CREATE TRIGGER workspace_members_purge_codex_history_ack_on_delete AFTER DELETE ON public.workspace_members FOR EACH ROW EXECUTE FUNCTION public.purge_codex_history_transfer_acknowledgments_on_member_change()$def$),
        ($def$CREATE TRIGGER workspace_members_purge_codex_history_ack_on_update AFTER UPDATE OF workspace_id, user_id, created_at ON public.workspace_members FOR EACH ROW WHEN (((old.workspace_id IS DISTINCT FROM new.workspace_id) OR (old.user_id IS DISTINCT FROM new.user_id) OR (old.created_at IS DISTINCT FROM new.created_at))) EXECUTE FUNCTION public.purge_codex_history_transfer_acknowledgments_on_member_change()$def$)
      ) required(definition)
      WHERE NOT EXISTS (SELECT FROM pg_trigger t WHERE t.tgenabled='O' AND NOT t.tgisinternal
        AND t.tgrelid IN ('public.workspace_members'::regclass,'public.agent_engine_runs'::regclass)
        AND pg_get_triggerdef(t.oid)=required.definition)
    )
  THEN RAISE EXCEPTION 'schema or acknowledgment containment refused'; END IF;

  -- Stable catalog attributes only. A matching digest freezes an independently
  -- reviewed state. It cannot itself establish the safety of that state.
  WITH rel AS (SELECT oid,relname,relowner,relacl,relkind,relrowsecurity,relforcerowsecurity
                 FROM pg_class WHERE relnamespace='public'::regnamespace),
       objects AS (
         SELECT 'relation' AS k,to_jsonb(r) AS v FROM rel r
         UNION ALL SELECT 'column',to_jsonb(a) FROM pg_attribute a JOIN rel ON rel.oid=a.attrelid
         UNION ALL SELECT 'default',to_jsonb(d) FROM pg_attrdef d JOIN rel ON rel.oid=d.adrelid
         UNION ALL SELECT 'constraint',to_jsonb(c) FROM pg_constraint c JOIN rel ON rel.oid=c.conrelid
         UNION ALL SELECT 'index',to_jsonb(i) FROM pg_index i JOIN rel ON rel.oid=i.indrelid
         UNION ALL SELECT 'trigger',to_jsonb(t) FROM pg_trigger t JOIN rel ON rel.oid=t.tgrelid
         UNION ALL SELECT 'policy',to_jsonb(p) FROM pg_policy p JOIN rel ON rel.oid=p.polrelid
         UNION ALL SELECT 'function',to_jsonb(f) FROM pg_proc f WHERE pronamespace='public'::regnamespace
         UNION ALL SELECT 'schema',to_jsonb(n) FROM pg_namespace n WHERE nspname='public'
         -- SET ROLE can leave distinct sessions with the same current_user.
         -- Bind session_user without adding a login name to the receipt.
         UNION ALL SELECT 'session',to_jsonb(session_user)
         UNION ALL SELECT 'database',jsonb_build_array(oid,datdba,datacl,datallowconn,datconnlimit)
             FROM pg_database WHERE datname=current_database()
         UNION ALL SELECT 'grants',to_jsonb(d) FROM pg_default_acl d
         UNION ALL SELECT 'role',jsonb_build_array(oid,rolname,rolsuper,rolinherit,rolbypassrls,rolcanlogin,
             rolcreaterole,rolcreatedb,rolreplication,rolconnlimit,rolvaliduntil)
             FROM pg_roles
         UNION ALL SELECT 'membership',to_jsonb(m) FROM pg_auth_members m
       )
  SELECT encode(sha256(convert_to(jsonb_agg(jsonb_build_array(k,v) ORDER BY k COLLATE "C",v)::text,
                                 'UTF8')),'hex') INTO STRICT catalog_hash FROM objects;

  WITH mapping(old,new,blob) AS (VALUES @map@)
  SELECT jsonb_agg(jsonb_build_array(coalesce(old,filename),content_sha,applied_at)
                   ORDER BY coalesce(old,filename) COLLATE "C"),
         jsonb_agg(jsonb_build_array(coalesce(new,filename),content_sha,applied_at)
                   ORDER BY coalesce(new,filename) COLLATE "C"),
         jsonb_agg(jsonb_build_array(old,new,blob,applied_at) ORDER BY old) FILTER (WHERE old IS NOT NULL)
    INTO STRICT ledger_before,ledger_after,moves
    FROM public._schema_migrations LEFT JOIN mapping
      ON filename=CASE WHEN verifying THEN new ELSE old END AND blob=content_sha;
  IF jsonb_array_length(moves) IS DISTINCT FROM 10 THEN RAISE EXCEPTION 'ledger map refused'; END IF;

  receipt := jsonb_build_object('source','@head@','base','@base@','original','@original@',
    'database',current_database(),'cluster',(pg_control_system()).system_identifier::text,
    'server_started',pg_postmaster_start_time(),
    'role',current_user,'catalog',catalog_hash,'moves',moves,
    'before',encode(sha256(convert_to(ledger_before::text,'UTF8')),'hex'),
    'after',encode(sha256(convert_to(ledger_after::text,'UTF8')),'hex'));
  digest := encode(sha256(convert_to(receipt::text,'UTF8')),'hex');
  IF expected <> '' AND digest IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'stale receipt refused';
  END IF;
  IF expected <> '' AND NOT verifying THEN
    UPDATE public._schema_migrations AS l SET filename=m.new
      FROM (VALUES @map@) AS m(old,new,blob)
      WHERE l.filename=m.old AND l.content_sha=m.blob;
    GET DIAGNOSTICS changed = ROW_COUNT;
    IF changed <> 10 OR ledger_after IS DISTINCT FROM (
      SELECT jsonb_agg(jsonb_build_array(filename,content_sha,applied_at) ORDER BY filename COLLATE "C")
        FROM public._schema_migrations
    ) THEN RAISE EXCEPTION 'ledger postcondition refused'; END IF;
  END IF;
  PERFORM set_config('recovery.receipt',(receipt || jsonb_build_object('digest',digest))::text,true);
END
$recovery$;
SELECT current_setting('recovery.receipt');
@finish@
