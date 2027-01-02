"""Single-host rehearsal of known ciphertext copies in disposable directories."""

from contextlib import ExitStack, closing, contextmanager
import fcntl
from hashlib import sha256
import importlib.util
import os
from pathlib import Path
import sqlite3
from uuid import uuid4

from cryptography.hazmat.primitives.ciphers.aead import AESGCM


spec = importlib.util.spec_from_file_location(
    "holder_vault_posix_fixture", Path(__file__).resolve().parents[1] / "holder-retention-vault-posix.py",
)
posix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(posix)
Refused = posix.Refused

SLOTS = ("live", "backup", "quarantine")
ENTRY = "receipt"
MAX_CIPHERTEXT = 1024


def identity(fd):
    info = os.fstat(fd)
    return info.st_dev, info.st_ino


class SyntheticCustody:
    fixture_payload = b"synthetic holder vault receipt\n"

    def __init__(self):
        self.cipher = AESGCM(AESGCM.generate_key(bit_length=256))

    def encrypt_fixture(self, operation):
        nonce = os.urandom(12)
        return nonce + self.cipher.encrypt(nonce, self.fixture_payload, operation.encode("ascii"))

    def verify_receipt(self, vault, slot):
        with vault.open_copy(slot) as copy:
            data = copy.read(MAX_CIPHERTEXT + 1)
            clear = self.cipher.decrypt(data[:12], data[12:], vault.operation.encode("ascii"))
            return clear == self.fixture_payload


class VaultRestoreFixture:
    def __init__(self, root, operation):
        self.root = Path(root)
        self.operation = operation
        self.ledger = self.root / "authority" / "journal.sqlite"

    @classmethod
    def initialize(cls, root):
        vault = cls(root, uuid4().hex)
        custody = SyntheticCustody()
        ciphertext = custody.encrypt_fixture(vault.operation)
        root_fd = posix._directory(root)
        try:
            if os.listdir(root_fd):
                raise Refused("fixture root must be empty")
        finally:
            os.close(root_fd)
        for slot in (*SLOTS, "authority"):
            (vault.root / slot).mkdir(mode=0o700)
        vault.ledger.touch(mode=0o600, exist_ok=False)
        gate = vault.root / "authority" / "readers.lock"
        gate.touch(mode=0o600, exist_ok=False)
        with closing(sqlite3.connect(vault.ledger)) as db, db:
            db.executescript("""
                CREATE TABLE operation (
                  id TEXT PRIMARY KEY, digest TEXT NOT NULL, retired INTEGER NOT NULL,
                  lock_dev INTEGER NOT NULL, lock_ino INTEGER NOT NULL
                );
                CREATE TABLE copies (
                  slot TEXT PRIMARY KEY, dir_dev INTEGER NOT NULL, dir_ino INTEGER NOT NULL,
                  obj_dev INTEGER, obj_ino INTEGER
                );
            """)
            with gate.open("rb") as file:
                db.execute("INSERT INTO operation VALUES (?, ?, 0, ?, ?)", (
                    vault.operation, sha256(ciphertext).hexdigest(), *identity(file.fileno()),
                ))
            for slot in SLOTS:
                directory = posix._directory(vault.root / slot)
                try:
                    db.execute("INSERT INTO copies VALUES (?, ?, ?, NULL, NULL)", (slot, *identity(directory)))
                finally:
                    os.close(directory)
        for slot in ("live", "backup"):
            vault.seed(slot, ciphertext)
        return vault, custody

    @contextmanager
    def authority(self, *, write=False):
        try:
            mode = "rw" if write else "ro"
            with closing(sqlite3.connect(f"{self.ledger.as_uri()}?mode={mode}", uri=True, timeout=1)) as db, db:
                if write:
                    db.execute("BEGIN IMMEDIATE")
                state = db.execute(
                    "SELECT digest, retired, lock_dev, lock_ino FROM operation WHERE id = ?", (self.operation,),
                ).fetchone()
                if state is None:
                    raise Refused("authority unavailable")
                yield db, state
        except sqlite3.Error:
            raise Refused("authority unavailable") from None

    @contextmanager
    def readers(self, *, exclusive=False):
        try:
            directory = posix._directory(self.ledger.parent)
            try:
                fd = posix._checked_file(directory, "readers.lock")
            finally:
                os.close(directory)
        except OSError:
            raise Refused("authority unavailable") from None
        try:
            operation = fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH
            try:
                fcntl.flock(fd, operation | fcntl.LOCK_NB)
            except BlockingIOError:
                raise Refused("reader or cleanup active") from None
            with self.authority() as (_, state):
                if identity(fd) != state[2:]:
                    raise Refused("reader lock identity changed")
            yield
        finally:
            os.close(fd)

    @contextmanager
    def directory(self, db, slot):
        ownership = db.execute(
            "SELECT dir_dev, dir_ino, obj_dev, obj_ino FROM copies WHERE slot = ?", (slot,),
        ).fetchone()
        if ownership is None:
            raise Refused("unknown copy slot")
        try:
            fd = posix._directory(self.root / slot)
        except OSError:
            raise Refused("volume unavailable") from None
        try:
            if identity(fd) != ownership[:2]:
                raise Refused("volume identity changed")
            if set(os.listdir(fd)) - {ENTRY}:
                raise Refused("unexpected copy entry")
            yield fd, ownership[2:]
        finally:
            os.close(fd)

    def seed(self, slot, ciphertext):
        with self.authority(write=True) as (db, state), self.directory(db, slot) as (directory, _):
            if state[1] or sha256(ciphertext).hexdigest() != state[0]:
                raise Refused("capture unavailable")
            fd = os.open(ENTRY, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
            try:
                posix._write_all(fd, ciphertext)
                os.fsync(directory)
                db.execute("UPDATE copies SET obj_dev = ?, obj_ino = ? WHERE slot = ?", (*identity(fd), slot))
            finally:
                os.close(fd)

    @staticmethod
    def check_ciphertext(file, digest):
        data = file.read(MAX_CIPHERTEXT + 1)
        if len(data) > MAX_CIPHERTEXT or sha256(data).hexdigest() != digest:
            raise Refused("ciphertext identity changed")
        file.seek(0)

    def register_restore(self):
        # Only the enrolled quarantine directory can receive a reattached
        # copy. An exact ciphertext match binds its new inode for cleanup.
        with self.readers(exclusive=True), self.authority(write=True) as (db, state):
            with self.directory(db, "quarantine") as (directory, _):
                with os.fdopen(posix._checked_file(directory, ENTRY), "rb") as file:
                    self.check_ciphertext(file, state[0])
                    os.fsync(file.fileno())
                    os.fsync(directory)
                    db.execute("UPDATE copies SET obj_dev = ?, obj_ino = ? WHERE slot = 'quarantine'",
                               identity(file.fileno()))

    @contextmanager
    def open_verified(self, directory, expected, digest):
        try:
            fd = posix._checked_file(directory, ENTRY)
        except FileNotFoundError:
            yield None
            return
        with os.fdopen(fd, "rb") as file:
            if expected == (None, None):
                raise Refused("unregistered copy")
            if identity(fd) != expected:
                raise Refused("copy inode changed")
            self.check_ciphertext(file, digest)
            yield file

    @contextmanager
    def open_copy(self, slot):
        with self.readers(), self.authority() as (db, state):
            if state[1]:
                raise Refused("already retired")
            with self.directory(db, slot) as (directory, expected):
                with self.open_verified(directory, expected, state[0]) as file:
                    if file is None:
                        raise Refused("copy unavailable")
                    yield file

    def tombstone(self):
        with self.authority(write=True) as (db, _):
            db.execute("UPDATE operation SET retired = 1 WHERE id = ?", (self.operation,))

    @contextmanager
    def retired_copies(self):
        with self.readers(exclusive=True), self.authority() as (db, state), ExitStack() as stack:
            if not state[1]:
                raise Refused("retirement required")
            copies = []
            for slot in SLOTS:
                directory, expected = stack.enter_context(self.directory(db, slot))
                # Close the verifier's own read handle before unlink.
                with self.open_verified(directory, expected, state[0]) as file:
                    copies.append((directory, expected if file is not None else None))
            yield copies

    def erase(self):
        try:
            with self.retired_copies() as copies:
                for directory, expected in copies:
                    if expected is not None:
                        current = os.stat(ENTRY, dir_fd=directory, follow_symlinks=False)
                        if (current.st_dev, current.st_ino) != expected or current.st_nlink != 1:
                            raise Refused("copy inode changed")
                        os.unlink(ENTRY, dir_fd=directory)
                    os.fsync(directory)
        except OSError:
            raise Refused("deletion unavailable") from None

    def verify_registered_absence(self):
        try:
            with self.retired_copies() as copies:
                if any(expected is not None for _, expected in copies):
                    return False
                for directory, _ in copies:
                    os.fsync(directory)
                return True
        except OSError:
            raise Refused("verification unavailable") from None
