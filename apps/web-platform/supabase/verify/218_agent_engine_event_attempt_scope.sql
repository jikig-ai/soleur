-- Effective state after 218 and the lifecycle schema (219 or its legacy
-- equivalent). A column name alone cannot distinguish the two layouts.
SELECT 'engine_projection_key' AS check_name, CASE WHEN EXISTS (
  SELECT FROM pg_catalog.pg_index i
   WHERE i.indexrelid = to_regclass('public.agent_engine_events_projection_idempotency_uniq')
     AND i.indrelid = to_regclass('public.agent_engine_events')
     AND i.indisvalid AND i.indisunique AND i.indnullsnotdistinct
     AND pg_catalog.pg_get_expr(i.indpred, i.indrelid) = '(projection_schema_version IS NOT NULL)'
     AND ARRAY(
       SELECT a.attname::text
         FROM unnest(i.indkey) WITH ORDINALITY AS k(num, pos)
         JOIN pg_catalog.pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = k.num
        ORDER BY k.pos
     ) = ARRAY['run_id','opencode_attempt_id','reservation_id','usage_event_id','projection_schema_version']
     AND EXISTS (
       SELECT FROM pg_catalog.pg_attribute a WHERE a.attrelid = i.indrelid
         AND a.attname = 'opencode_attempt_id' AND a.atttypid = 'text'::regtype AND NOT a.attisdropped
     )
) THEN 0 ELSE 1 END AS bad
UNION ALL
SELECT 'engine_lifecycle_key', CASE WHEN EXISTS (
  SELECT FROM pg_catalog.pg_constraint c
    JOIN pg_catalog.pg_attribute a ON a.attrelid = c.conrelid AND c.conkey = ARRAY[a.attnum]
    JOIN pg_catalog.pg_attribute b ON b.attrelid = c.confrelid AND c.confkey = ARRAY[b.attnum]
   WHERE c.conrelid = to_regclass('public.agent_engine_events')
     AND c.confrelid = to_regclass('public.agent_engine_attempts')
     AND c.contype = 'f' AND c.confdeltype = 'c' AND c.convalidated
     AND a.attname = 'attempt_id' AND a.atttypid = 'uuid'::regtype AND b.attname = 'id'
) THEN 0 ELSE 1 END;
