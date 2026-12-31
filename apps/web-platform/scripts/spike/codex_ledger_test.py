"""Run explicitly with Python. All database traffic stays on a disposable container's socket."""
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

import codex_ledger as ledger

HERE = Path(__file__).resolve().parent
MIG = HERE.parents[1] / "supabase/migrations"


def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE,
                          timeout=60, **kw).stdout.strip()


class Source(unittest.TestCase):
    def test_template_is_bound_to_commit(self):
        baseline = ledger.render("inspect")
        with patch.object(Path, "read_text", return_value="SELECT 'substituted';"):
            self.assertEqual(ledger.render("inspect"), baseline)


class Recovery(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.container = run("docker", "run", "--pull=never", "--rm", "--network", "none",
                            "--user", "postgres", "--entrypoint", "sleep", "-d",
                            "public.ecr.aws/supabase/postgres:17.6.1.167", "600")
        cls.addClassCleanup(run, "docker", "stop", "-t", "1", cls.container)
        cls.cmd = ["docker", "exec", "-i", cls.container]
        run(*cls.cmd, "bash", "-euc", """
            initdb -D /tmp/ledger -A trust >/dev/null
            pg_ctl -D /tmp/ledger -o '-k /tmp -c listen_addresses=' -l /tmp/server.log -w start
        """)
        cls.psql = cls.cmd + ["psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-h", "/tmp"]
        fixture = run("bash", HERE / "agent-engine-attempt-scope.sh", "emit_legacy_fixture")
        base = ledger.tree("origin/main")
        original = ledger.tree(ledger.ORIGINAL)
        rows = {**base, **{name: original[name] for name, _, _ in ledger.MAP}}
        values = ",".join(f"('{name}','{blob}')" for name, blob in rows.items())
        run(*cls.psql, "postgres", input=fixture + """
            CREATE TABLE public._schema_migrations(filename text PRIMARY KEY, content_sha text,
                applied_at timestamptz NOT NULL DEFAULT '2026-10-10 01:02:03.456789+00');
            ALTER TABLE public._schema_migrations ENABLE ROW LEVEL SECURITY;
            INSERT INTO public._schema_migrations(filename,content_sha) VALUES """ + values + """;
            INSERT INTO public._schema_migrations(filename)
                VALUES ('051_action_class_widening_and_action_sends.down.sql');
            REVOKE EXECUTE ON FUNCTION public.record_codex_history_transfer_acknowledgment(uuid,bigint)
                FROM authenticated;
        """)
        cls.inspect = ledger.render("inspect")

    def setUp(self):
        run(*self.psql, "postgres", input="CREATE DATABASE trial TEMPLATE codex_first;")
        self.addCleanup(run, *self.psql, "postgres", input="DROP DATABASE trial WITH (FORCE);")
        self.db = self.psql + ["trial"]
        self.receipt = json.loads(self.sql(self.inspect))
        self.apply = ledger.render("apply", self.receipt["digest"])
        self.dry = ledger.render("rehearse", self.receipt["digest"])

    def sql(self, stmt):
        return run(*self.db, input=stmt)

    def state(self):
        return self.sql("TABLE public._schema_migrations ORDER BY filename;")

    def refused(self, sql, reason):
        before = self.state()
        result = subprocess.run(self.db, text=True, input=sql, capture_output=True, timeout=15)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(reason, result.stderr)
        self.assertEqual(self.state(), before)

    def test_history(self):
        before = self.state()
        verify = ledger.render("verify", self.receipt["digest"])
        self.refused(verify, "ledger")
        self.assertEqual(len(self.receipt["moves"]), 10)
        self.sql(self.dry)
        self.assertEqual(self.state(), before)
        self.sql(self.apply)
        self.assertEqual(json.loads(self.sql(verify)), self.receipt)
        self.refused(verify.replace("BEGIN READ ONLY;", "BEGIN; UPDATE public._schema_migrations "
                                    "SET applied_at=now() WHERE filename LIKE '219_agent%';"), "receipt")
        for old, new, blob in ledger.MAP:
            self.assertIn(old + "|" + blob, before)
            before = before.replace(old, new)
        self.assertEqual(self.state().splitlines(), sorted(before.splitlines()))
        self.refused(self.apply, "ledger")
        verification = (MIG.parent / "verify/218_agent_engine_event_attempt_scope.sql").read_text()
        result = self.sql("BEGIN;\n" + (MIG / "218_agent_engine_event_attempt_scope.sql").read_text()
                          + "\nCOMMIT;\n" + verification)
        self.assertEqual([line.split("|")[-1] for line in result.splitlines()], ["0", "0"])
        self.assertEqual(self.sql("SELECT count(*) FROM public.agent_engine_events e JOIN "
                                  "public.agent_engine_attempts a ON e.attempt_id=a.id "
                                  "WHERE e.event_id='existing'"), "1")

    def test_bad_states(self):
        for mutation in [
            "ALTER TABLE public._schema_migrations DISABLE ROW LEVEL SECURITY",
            "CREATE POLICY expose ON public._schema_migrations USING (true)",
            "CREATE INDEX unexpected ON public._schema_migrations ((lower(filename)))",
            "CREATE INDEX unexpected ON public._schema_migrations (filename) WHERE content_sha IS NULL",
            "DROP INDEX public.agent_engine_runs_codex_rebind_idx; "
            "CREATE INDEX agent_engine_runs_codex_rebind_idx ON public.agent_engine_runs(workspace_id, auth_mode) "
            "WHERE engine_id='codex'",
            "DROP TRIGGER workspace_members_purge_codex_history_ack_on_update ON public.workspace_members; "
            "CREATE TRIGGER workspace_members_purge_codex_history_ack_on_update AFTER UPDATE OF user_id "
            "ON public.workspace_members FOR EACH ROW EXECUTE FUNCTION "
            "public.purge_codex_history_transfer_acknowledgments_on_member_change()",
            "DROP TRIGGER workspace_members_purge_codex_history_ack_on_delete ON public.workspace_members; "
            "CREATE TRIGGER workspace_members_purge_codex_history_ack_on_delete AFTER DELETE "
            "ON public.workspace_members FOR EACH ROW EXECUTE FUNCTION "
            "public.purge_stale_codex_history_transfer_acknowledgments()",
            "DELETE FROM public._schema_migrations WHERE filename LIKE '143_agent%'",
            "DELETE FROM public._schema_migrations WHERE filename LIKE '210_open%'",
            "UPDATE public._schema_migrations SET content_sha=NULL WHERE filename LIKE '145_codex%'",
            "UPDATE public._schema_migrations SET content_sha=repeat('a',40) WHERE filename LIKE '144_codex%'",
            "INSERT INTO public._schema_migrations(filename) VALUES ('219_agent_engine_attempts.sql')",
            "INSERT INTO public._schema_migrations(filename) VALUES ('167_codex_auth_mode_rebind.sql')",
            "INSERT INTO public._schema_migrations(filename) VALUES ('229_codex_history_notice_issuance.sql')",
            "DROP INDEX public.agent_engine_events_attempt_id_idx",
            "DROP INDEX public.agent_engine_events_attempt_id_idx; "
            "CREATE INDEX agent_engine_events_attempt_id_idx ON public.agent_engine_events(run_id)",
            "DROP INDEX public.agent_engine_events_projection_idempotency_uniq; "
            "CREATE INDEX agent_engine_events_projection_idempotency_uniq ON public.agent_engine_events(run_id)",
            "ALTER TABLE public._schema_migrations ALTER COLUMN applied_at TYPE timestamp",
            "DROP FUNCTION public.anonymise_agent_engine_data(uuid)",
            "ALTER TABLE public.agent_engine_attempts DISABLE ROW LEVEL SECURITY",
            "GRANT EXECUTE ON FUNCTION public.record_codex_history_transfer_acknowledgment(uuid,bigint) TO authenticated",
        ]:
            with self.subTest(mutation=mutation):
                self.refused(self.inspect.replace("BEGIN READ ONLY;", "BEGIN;\n" + mutation + ";"), "refused")

    def test_stale_evidence(self):
        for mutation in [
            "UPDATE public._schema_migrations SET applied_at=now() WHERE filename LIKE '051_%'",
            "GRANT SELECT (attempt_key) ON public.agent_engine_attempts TO authenticated",
            "GRANT authenticated TO anon",
            "ALTER FUNCTION public.anonymise_agent_engine_data(uuid) COST 17",
        ]:
            with self.subTest(mutation=mutation):
                self.refused(self.apply.replace("BEGIN;", "BEGIN;\n" + mutation + ";", 1), "receipt")

    def test_fault_after_update(self):
        self.refused(self.apply.replace("COMMIT;", "SELECT 1/0;\nCOMMIT;"), "division by zero")
        self.refused(self.apply.replace("GET DIAGNOSTICS changed = ROW_COUNT;",
                                        "GET DIAGNOSTICS changed = ROW_COUNT; "
                                        "UPDATE public._schema_migrations SET applied_at=now();"), "postcondition")

    def test_contention(self):
        for lock, reason in [
            ("SELECT pg_advisory_xact_lock(hashtextextended('tenant_integration_dev_suite',0))", "mutex"),
            ("LOCK public._schema_migrations IN ROW EXCLUSIVE MODE", "could not obtain lock"),
        ]:
            with self.subTest(lock=lock), subprocess.Popen(
                self.db, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE
            ) as holder:
                try:
                    holder.stdin.write(f"BEGIN; {lock}; SELECT 'held';\n")
                    holder.stdin.flush()
                    self.assertIn("held", [holder.stdout.readline().strip() for _ in range(1 + lock.startswith("SELECT"))])
                    self.refused(self.apply, reason)
                finally:
                    holder.communicate("ROLLBACK;\n", timeout=10)


if __name__ == "__main__":
    unittest.main(verbosity=2)
