-- Contract: check_name TEXT + bad INT (run-verify.sh). Current effective
-- privileges include PUBLIC and inherited-role effects. Unrelated role grants
-- are never revoked here: any resulting excess remains a failed verification.
-- Default ACLs and function/RPC EXECUTE privileges are separate gates.
SELECT format('codex_dsar_%s', checks.kind) AS check_name, checks.bad AS bad
FROM (
WITH
expected(relation_name, select_columns) AS (
  VALUES
    ('agent_engine_attempts', ARRAY['id','run_id','status','created_at','updated_at','terminal_at','accepted_at']::text[]),
    ('agent_engine_recovery_checkpoints', ARRAY['run_id','updated_at']::text[]),
    ('codex_history_transfer_notice_issuances', ARRAY[]::text[])
),
roles(role_name) AS (VALUES ('anon'),('authenticated'),('service_role')),
table_verbs(verb) AS (VALUES ('DELETE'),('INSERT'),('MAINTAIN'),('REFERENCES'),('SELECT'),('TRIGGER'),('TRUNCATE'),('UPDATE')),
column_verbs(verb) AS (VALUES ('INSERT'),('REFERENCES'),('SELECT'),('UPDATE')),
relations AS (
  SELECT e.*, to_regclass(format('public.%I', e.relation_name)) AS oid
    FROM expected AS e
),
columns AS (
  SELECT r.*, a.attname, a.attnum
    FROM relations AS r
    JOIN pg_attribute AS a ON a.attrelid = r.oid
    WHERE a.attnum > 0 AND NOT a.attisdropped
)
SELECT 'relation_shape' AS kind, count(*)::int AS bad
  FROM relations AS r
  LEFT JOIN pg_class AS c ON c.oid = r.oid
  WHERE c.oid IS NULL OR c.relkind NOT IN ('r','p')
     OR c.relowner IN (SELECT oid FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role'))
UNION ALL
SELECT 'no_api_table_privileges', count(*)::int
  FROM relations AS r CROSS JOIN roles AS a CROSS JOIN table_verbs AS v
  WHERE has_table_privilege(a.role_name, r.oid, v.verb)
UNION ALL
SELECT 'exact_effective_column_privileges', count(*)::int
  FROM columns AS c CROSS JOIN roles AS a CROSS JOIN column_verbs AS v
  WHERE has_column_privilege(a.role_name, c.oid, c.attnum, v.verb)
    IS DISTINCT FROM (a.role_name = 'service_role' AND v.verb = 'SELECT' AND c.attname = ANY(c.select_columns))
UNION ALL
SELECT 'required_projection_columns', count(*)::int
  FROM relations AS r CROSS JOIN LATERAL unnest(r.select_columns) AS wanted(column_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM columns AS c
      WHERE c.oid = r.oid AND c.attname = wanted.column_name
  )
) AS checks;
