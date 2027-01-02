"""Offline SQL renderer for #14440. Never connects, fetches, or runs psql.

Inspect emits a private preimage receipt. Escrow and review it independently
before binding its digest to a rehearsal or an authorized transaction.
"""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent
DIR = "apps/web-platform/supabase/migrations"
# Complete directory objects at the reviewed merge, including rollback scripts.
# Requalify both inventories before accepting any further migration changes.
BASE_TREE = "c594acf9000c7f26d386b1a2cf9098cdd5403861"
SOURCE_TREE = "c8c91ab8d579ff776bce7ad3ba2ce3f1fbf4114c"
ORIGINAL = "ec74297ba7a13b7e26e944be8e1c9d5e27a356ee"
MAP = (
    ("143_agent_engine_attempts.sql", "219_agent_engine_attempts.sql", "213160dec9a98e69affd245dfacf7e3204d70954"),
    ("144_codex_auth_mode_rebind.sql", "220_codex_auth_mode_rebind.sql", "be38bcb39d313de4e24ba44f02cdb47aebc3f00b"),
    ("145_codex_auth_mode_rebind.sql", "221_codex_auth_mode_rebind.sql", "18282434482be03df053d014aa94ad0f153a631b"),
    ("146_codex_terminal_lifecycle.sql", "222_codex_terminal_lifecycle.sql", "b006fb01c2544addd8035be4314273e14b7526ab"),
    ("147_codex_lifecycle_state_sync.sql", "223_codex_lifecycle_state_sync.sql", "a8cef89ecdc303d3575dae712bd5181af5e0fd67"),
    ("148_codex_lifecycle_lock_order.sql", "224_codex_lifecycle_lock_order.sql", "d5232094e55207676aa6c79cdff09f16509bec7e"),
    ("149_codex_history_transfer_ack.sql", "225_codex_history_transfer_ack.sql", "6171d0949378f84bafdbb0a220cc3b1c80dd208f"),
    ("150_codex_history_ack_owner_scope.sql", "226_codex_history_ack_owner_scope.sql", "253d27033d0c554385dc763092b6fe7430537603"),
    ("151_agent_engine_event_attempt_index.sql", "227_agent_engine_event_attempt_index.sql", "3124f60f8c5b08a70abdc8a9c7d569883bd2cc45"),
    ("152_agent_engine_erasure_lock_order.sql", "228_agent_engine_erasure_lock_order.sql", "bde20d998c1f06165f9bc0651351e5854421d8f7"),
)


def git(*args):
    return subprocess.check_output(["git", "--no-replace-objects", "--no-lazy-fetch", *args],
                                   cwd=HERE, text=True, timeout=15).strip()


def tree(ref):
    files = {}
    for entry in git("ls-tree", "--full-tree", f"{ref}:{DIR}").splitlines():
        if entry.endswith(".down.sql") or not entry.endswith(".sql"):
            continue
        match = re.fullmatch(r"100644 blob ([0-9a-f]{40})\t([0-9]{3}_[A-Za-z0-9_]+\.sql)", entry)
        if not match:
            raise ValueError("unexpected migration entry")
        files[match[2]] = match[1]
    return files


def rpc_hashes(blobs):
    # These pinned migrations use AS $$ ... $$ and replace earlier definitions.
    # Refuse missing or overloaded names in the catalog, including old signatures.
    bodies = {}
    for blob in blobs:
        sql = git("cat-file", "blob", blob)
        for name, body in re.findall(
            r"^CREATE (?:OR REPLACE )?FUNCTION public\.(\w+)\(.*?^AS \$\$(.*?)\$\$;",
            sql, re.M | re.S | re.ASCII
        ):
            bodies[name] = hashlib.sha256(body.encode()).hexdigest()
    if len(bodies) != 16:
        raise ValueError(f"review expected RPC set ({len(bodies)})")
    return bodies


def render(mode, receipt=None):
    if mode == "inspect" and receipt is None:
        begin, finish = "BEGIN READ ONLY;", "ROLLBACK;"
    elif mode in ("rehearse", "apply", "verify") and re.fullmatch("[0-9a-f]{64}", receipt or ""):
        begin = "BEGIN READ ONLY;" if mode == "verify" else "BEGIN;"
        finish = "COMMIT;" if mode == "apply" else "ROLLBACK;"
    else:
        raise ValueError("explicit mode and reviewed digest required")
    base, head = (git("rev-parse", "--verify", ref) for ref in ("origin/main", "HEAD"))
    if not all(re.fullmatch("[0-9a-f]{40}", sha) for sha in (head, base)):
        raise ValueError("invalid Git identities")
    for ref, expected in ((base, BASE_TREE), (head, SOURCE_TREE)):
        if git("rev-parse", "--verify", f"{ref}:{DIR}") != expected:
            raise ValueError("migration tree changed, requalify source and base")
    main, source, legacy = tree(base), tree(head), tree(ORIGINAL)
    if (len(main) != 221 or max(main) != "217_approval_request_merge.sql"
            or not main.items() <= source.items()
            or main["210_opencode_binding_provenance.sql"] != "2129d4d70ead22b877766e538baf5fdc3966cd1a"
            or [int(n[:3]) for n in sorted(source.keys() - main.keys())] != list(range(218, 235))):
        raise ValueError("refresh base and review ordinals")
    for old, new, blob in MAP:
        if legacy.get(old) != blob or source.get(new) != blob or old in source:
            raise ValueError("historical mapping changed")
    bodies = rpc_hashes([main["210_opencode_binding_provenance.sql"], *(row[2] for row in MAP)])
    # Only ASCII allowlisted names and hex from verified Git objects reach SQL.
    # Read the reviewed object even if the working tree changes after status.
    template = "apps/web-platform/scripts/spike/codex-ledger.sql"
    entry = git("ls-tree", "--full-tree", head, "--", template)
    match = re.fullmatch(r"100644 blob ([0-9a-f]{40})\t" + re.escape(template), entry)
    if not match:
        raise ValueError("committed regular SQL template required")
    sql = git("cat-file", "blob", match[1]) + "\n"
    for key, value in {
        "begin": begin, "finish": finish, "head": head, "base": base,
        "receipt": receipt or "", "original": ORIGINAL,
        "verify": "true" if mode == "verify" else "false",
        "map": ",\n".join(f"('{a}','{b}','{c}')" for a, b, c in MAP),
        "main": ",\n".join(f"('{name}','{blob}')" for name, blob in main.items()),
        "rpc": ",\n".join(f"('{name}','{sha}')" for name, sha in bodies.items()),
    }.items():
        sql = sql.replace(f"@{key}@", value)
    return sql


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("inspect", "rehearse", "apply", "verify"))
    parser.add_argument("--receipt")
    args = parser.parse_args()
    if git("status", "--porcelain", "--untracked-files=normal"):
        parser.error("render from a clean, reviewed checkout")
    print(render(args.mode, args.receipt))
