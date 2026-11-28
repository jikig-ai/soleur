"""Disposable archive store for synthetic ADR-028 lifecycle evidence."""

from contextlib import contextmanager
from hashlib import sha256
from pathlib import Path
import os
import sqlite3
import stat
import subprocess
import sys
import time
from uuid import uuid4


CHUNK_BYTES = 4096
MAX_BYTES = 65536
MAX_LEASE_SECONDS = 10


class Refused(Exception):
    """The current ledger does not authorize the operation."""


class AttemptStore:
    def __init__(self, ledger, volume, *, initialize=False):
        self.ledger = Path(ledger).resolve()
        self.volume = Path(volume).resolve(strict=True)
        if self.ledger.is_relative_to(self.volume):
            raise ValueError("the authority ledger must be outside the archived volume")
        mode = self.volume.stat().st_mode
        if not stat.S_ISDIR(mode) or mode & 0o077:
            raise ValueError("the attempt directory must be private")
        if initialize:
            self.ledger.touch(mode=0o600, exist_ok=False)
            with self.transaction() as db:
                db.execute("CREATE TABLE erased_subjects (subject TEXT PRIMARY KEY)")
                db.execute("""
                    CREATE TABLE jobs (
                        id TEXT PRIMARY KEY, subject TEXT NOT NULL, session TEXT NOT NULL,
                        expires REAL NOT NULL, claim TEXT, winner TEXT, closed INTEGER DEFAULT 0
                    )
                """)
                db.execute("""
                    CREATE TABLE attempts (
                        id TEXT PRIMARY KEY, job TEXT NOT NULL REFERENCES jobs(id),
                        deadline REAL NOT NULL, state TEXT NOT NULL, digest TEXT
                    )
                """)
        elif not self.ledger.is_file():
            raise Refused("authority ledger unavailable")

    @contextmanager
    def transaction(self):
        db = sqlite3.connect(self.ledger.as_uri() + "?mode=rw", uri=True, timeout=0.4)
        db.row_factory = sqlite3.Row
        try:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("PRAGMA foreign_keys=ON")
            db.execute("BEGIN IMMEDIATE")
            with db:
                yield db
        finally:
            db.close()

    @staticmethod
    def row(db, query, key):
        row = db.execute(query, (key,)).fetchone()
        if row is None:
            raise Refused("unknown job or attempt")
        return row

    @staticmethod
    def require_live_job(db, job):
        if job["closed"] or job["expires"] <= time.time() or db.execute(
            "SELECT 1 FROM erased_subjects WHERE subject = ?", (job["subject"],)
        ).fetchone():
            raise Refused("job authority closed")

    def admit(self, job_id, subject, session, *, lifetime):
        with self.transaction() as db:
            if db.execute("SELECT 1 FROM erased_subjects WHERE subject = ?", (subject,)).fetchone():
                raise Refused("subject erased")
            db.execute(
                "INSERT INTO jobs(id, subject, session, expires) VALUES (?, ?, ?, ?) ON CONFLICT(id) DO NOTHING",
                (job_id, subject, session, time.time() + lifetime),
            )
            job = self.row(db, "SELECT * FROM jobs WHERE id = ?", job_id)
            self.require_live_job(db, job)
            if job["subject"] != subject or job["session"] != session:
                raise Refused("job admission identity changed")

    def reserve(self, job_id, *, lease):
        if not 0 < lease <= MAX_LEASE_SECONDS:
            raise Refused("invalid lease")
        with self.transaction() as db:
            job = self.row(db, "SELECT * FROM jobs WHERE id = ?", job_id)
            self.require_live_job(db, job)
            if job["winner"]:
                raise Refused("job already published")
            if job["claim"]:
                previous = self.row(db, "SELECT * FROM attempts WHERE id = ?", job["claim"])
                if previous["state"] in ("reserved", "writing", "sealed"):
                    if previous["deadline"] > time.time():
                        raise Refused("claim remains live")
                    self.retire(db, previous)
            attempt = uuid4().hex
            deadline = min(time.time() + lease, job["expires"])
            db.execute(
                "INSERT INTO attempts(id, job, deadline, state) VALUES (?, ?, ?, 'reserved')",
                (attempt, job_id, deadline),
            )
            db.execute("UPDATE jobs SET claim = ? WHERE id = ?", (attempt, job_id))
            return attempt

    def require_write(self, db, attempt_id, expected):
        attempt = self.row(db, "SELECT * FROM attempts WHERE id = ?", attempt_id)
        job = self.row(db, "SELECT * FROM jobs WHERE id = ?", attempt["job"])
        self.require_live_job(db, job)
        if job["claim"] != attempt_id or attempt["state"] != expected or attempt["deadline"] <= time.time():
            raise Refused("write authority closed")
        return attempt

    def start_writer(self, attempt):
        with self.transaction() as db:
            deadline = self.require_write(db, attempt, "reserved")["deadline"]
        remaining = deadline - time.time()
        if remaining <= 0:
            raise Refused("lease expired before worker launch")
        # The separate watchdog owns the elapsed-time limit even if the
        # single writer process stops handling input or signals.
        return subprocess.Popen(
            [
                "timeout", "--foreground", "--signal=KILL", str(remaining),
                sys.executable, "-B", str(Path(__file__).resolve()),
                str(self.ledger), str(self.volume), attempt,
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        )

    def sync_directory(self):
        fd = os.open(self.volume, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)

    def write(self, attempt):
        with self.transaction() as db:
            self.require_write(db, attempt, "reserved")
            # Commit the single-use writer transition before touching bytes.
            db.execute("UPDATE attempts SET state = 'writing' WHERE id = ?", (attempt,))
        file_path = self.volume / attempt
        digest = sha256()
        total = 0
        while data := os.read(sys.stdin.fileno(), CHUNK_BYTES):
            with self.transaction() as db:
                self.require_write(db, attempt, "writing")
                if total + len(data) > MAX_BYTES:
                    raise Refused("archive exceeds fixture size cap")
                # Only this invocation may create or append. Open handles
                # close before releasing the authority transaction.
                flags = os.O_WRONLY | os.O_NOFOLLOW
                flags |= os.O_APPEND if total else os.O_CREAT | os.O_EXCL
                fd = os.open(file_path, flags, 0o600)
                with os.fdopen(fd, "wb") as file:
                    if file.write(data) != len(data):
                        raise OSError("incomplete append")
                    file.flush()
                    os.fsync(file.fileno())
                if total == 0:
                    self.sync_directory()
                self.require_write(db, attempt, "writing")
            total += len(data)
            digest.update(data)
            print(os.getpid(), len(data), flush=True)
        with self.transaction() as db:
            self.require_write(db, attempt, "writing")
            if total == 0:
                raise Refused("empty archive")
            db.execute("UPDATE attempts SET state = 'sealed', digest = ? WHERE id = ?", (digest.hexdigest(), attempt))

    def state(self, attempt):
        with self.transaction() as db:
            return self.row(db, "SELECT state FROM attempts WHERE id = ?", attempt)["state"]

    def publish(self, job_id, attempt):
        with self.transaction() as db:
            job = self.row(db, "SELECT * FROM jobs WHERE id = ?", job_id)
            self.require_live_job(db, job)
            if job["winner"] == attempt:
                return attempt
            if job["claim"] != attempt or job["winner"]:
                raise Refused("stale claim")
            sealed = self.require_write(db, attempt, "sealed")
            self.read_verified(sealed)
            self.require_write(db, attempt, "sealed")
            db.execute("UPDATE attempts SET state = 'published' WHERE id = ?", (attempt,))
            db.execute("UPDATE jobs SET winner = ? WHERE id = ?", (attempt, job_id))
            return attempt

    def read_verified(self, attempt):
        fd = os.open(self.volume / attempt["id"], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as file:
            if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
                raise Refused("archive is not a regular file")
            content = file.read(MAX_BYTES + 1)
        if len(content) > MAX_BYTES or sha256(content).hexdigest() != attempt["digest"]:
            raise Refused("archive integrity check failed")
        return content

    def download(self, job_id, subject, session, *, expected_attempt=None):
        with self.transaction() as db:
            job = self.row(db, "SELECT * FROM jobs WHERE id = ?", job_id)
            self.require_live_job(db, job)
            if job["subject"] != subject or job["session"] != session or not job["winner"]:
                raise Refused("download binding does not match")
            if expected_attempt is not None and job["winner"] != expected_attempt:
                raise Refused("publication pointer does not match")
            attempt = self.row(db, "SELECT * FROM attempts WHERE id = ?", job["winner"])
            if attempt["state"] != "published":
                raise Refused("published archive unavailable")
            body = self.read_verified(attempt)
            self.require_live_job(db, job)
            self.retire(db, attempt)
            return body

    def reissue(self, job_id, subject, new_session, *, expected_attempt=None):
        with self.transaction() as db:
            job = self.row(db, "SELECT * FROM jobs WHERE id = ?", job_id)
            self.require_live_job(db, job)
            if job["subject"] != subject or not job["winner"]:
                raise Refused("download binding does not match")
            if expected_attempt is not None and job["winner"] != expected_attempt:
                raise Refused("publication pointer does not match")
            db.execute("UPDATE jobs SET session = ? WHERE id = ?", (new_session, job_id))

    @staticmethod
    def retire(db, attempt):
        if attempt["state"] in ("retired", "cleaned"):
            return
        if attempt["state"] == "published":
            db.execute("UPDATE jobs SET closed = 1 WHERE id = ?", (attempt["job"],))
        db.execute("UPDATE attempts SET state = 'retired' WHERE id = ?", (attempt["id"],))

    def revoke(self, attempt):
        with self.transaction() as db:
            self.retire(db, self.row(db, "SELECT * FROM attempts WHERE id = ?", attempt))

    def discard_unpublished(self, job, attempt):
        # Only the PostgreSQL coordinator can establish that this staged
        # winner has no published pointer and can never acquire one.
        with self.transaction() as db:
            row = self.row(db, "SELECT * FROM attempts WHERE id = ?", attempt)
            if row["job"] != job:
                raise Refused("attempt belongs to another job")
            db.execute("UPDATE jobs SET winner = NULL WHERE id = ? AND winner = ?", (job, attempt))
            if row["state"] != "cleaned":
                db.execute("UPDATE attempts SET state = 'retired' WHERE id = ?", (attempt,))

    def cleanup(self, attempt):
        with self.transaction() as db:
            row = self.row(db, "SELECT * FROM attempts WHERE id = ?", attempt)
            if row["state"] not in ("retired", "cleaned"):
                raise Refused("cleanup requires a durable fence")
            file_path = self.volume / row["id"]
            file_path.unlink(missing_ok=True)
            self.sync_directory()
            try:
                file_path.lstat()
            except FileNotFoundError:
                db.execute("UPDATE attempts SET state = 'cleaned' WHERE id = ?", (attempt,))
            else:
                raise OSError("archive still present after unlink")

    def expire(self):
        with self.transaction() as db:
            now = time.time()
            db.execute("UPDATE jobs SET closed = 1 WHERE expires <= ?", (now,))
            rows = db.execute("""
                SELECT a.* FROM attempts a JOIN jobs j ON a.job = j.id
                WHERE j.closed = 1 OR (a.state != 'published' AND a.deadline <= ?)
            """, (now,))
            for attempt in rows:
                self.retire(db, attempt)
        self.drain()

    def is_erased(self, subject):
        with self.transaction() as db:
            return db.execute("SELECT 1 FROM erased_subjects WHERE subject = ?", (subject,)).fetchone() is not None

    def erase(self, subject):
        with self.transaction() as db:
            db.execute("INSERT OR IGNORE INTO erased_subjects(subject) VALUES (?)", (subject,))
            db.execute("UPDATE jobs SET closed = 1 WHERE subject = ?", (subject,))
            rows = db.execute("""
                SELECT a.* FROM attempts a JOIN jobs j ON a.job = j.id WHERE j.subject = ?
            """, (subject,)).fetchall()
            for attempt in rows:
                self.retire(db, attempt)
        for attempt in rows:
            self.cleanup(attempt["id"])

    def drain(self):
        with self.transaction() as db:
            pending = db.execute("SELECT id FROM attempts WHERE state = 'retired'").fetchall()
        for attempt in pending:
            self.cleanup(attempt["id"])

    def reconcile(self):
        # Run with the restored volume isolated before reopening service.
        with self.transaction() as db:
            for file_path in self.volume.iterdir():
                attempt = self.row(db, "SELECT * FROM attempts WHERE id = ?", file_path.name)
                if attempt["state"] == "cleaned":
                    db.execute("UPDATE attempts SET state = 'retired' WHERE id = ?", (attempt["id"],))
        self.expire()


if __name__ == "__main__":
    ledger_path, volume_path, attempt_id = sys.argv[1:]
    try:
        AttemptStore(ledger_path, volume_path).write(attempt_id)
    except Refused:
        sys.exit(1)
