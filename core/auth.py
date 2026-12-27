"""Admin authentication - PBKDF2-SHA256 password hashing + token sessions.

Stores credentials in ``auth.json`` next to ``config.yaml``. The file
contains a JSON object with ``username``, ``salt`` (hex), ``hash`` (hex),
and ``iterations``.

First-run state: no ``auth.json`` exists AND no install seed marker
exists, so ``has_password()`` returns False and the UI lets the admin
go through ``setup_initial``. The seed marker is written next to
``auth.json``'s creation in ``%ProgramData%\\Nishro TFTP\\install.json``
(NTFS-protected against non-admin write). If ``auth.json`` is later
deleted but the seed marker survives, ``setup_initial`` refuses --
the system enters **lockout** and recovery requires running
``nishro_tftp.exe --reset-auth`` on the host. This stops the
"delete auth.json and walk in" attack against an install where the
attacker cannot write to ``ProgramData``.
"""
from __future__ import annotations

import hashlib
import json
import logging
import os
import secrets
import threading
from datetime import datetime, timezone
from pathlib import Path

log = logging.getLogger("nishro.auth")

ITERATIONS = 260_000
HASH_ALGO = "sha256"
SALT_BYTES = 32
TOKEN_BYTES = 32
# Token validity in seconds (10 minutes idle timeout).
TOKEN_TTL = 10 * 60

# Persistent "auth has ever been seeded on this host" marker. Lives
# OUTSIDE the install directory so deleting auth.json from there does
# not let an attacker re-run first-run setup. ProgramData is the
# Windows-canonical machine-wide app data root: Authenticated Users
# get read+execute; only Administrators / SYSTEM can write or delete.
SEED_DIR_NAME = "Nishro TFTP"
SEED_FILE_NAME = "install.json"


def _seed_dir() -> Path:
    base = os.environ.get("PROGRAMDATA") or r"C:\ProgramData"
    return Path(base) / SEED_DIR_NAME


def _seed_path() -> Path:
    return _seed_dir() / SEED_FILE_NAME


def _read_seed() -> dict | None:
    p = _seed_path()
    if not p.exists():
        return None
    try:
        with open(p, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else None
    except Exception:  # noqa: BLE001
        log.exception("could not read seed marker at %s", p)
        return None


def _write_seed(data: dict) -> bool:
    p = _seed_path()
    try:
        p.parent.mkdir(parents=True, exist_ok=True)
        tmp = p.with_suffix(".tmp")
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
        os.replace(tmp, p)
        log.info("wrote auth seed marker at %s", p)
        return True
    except Exception:  # noqa: BLE001
        log.exception("could not write seed marker at %s", p)
        return False


def _clear_seed() -> bool:
    p = _seed_path()
    try:
        if p.exists():
            p.unlink()
            log.info("cleared auth seed marker at %s", p)
        return True
    except Exception:  # noqa: BLE001
        log.exception("could not clear seed marker at %s", p)
        return False


def _hash_password(password: str, salt: bytes) -> bytes:
    return hashlib.pbkdf2_hmac(HASH_ALGO, password.encode("utf-8"), salt, ITERATIONS)


class AuthStore:
    """On-disk credential store + in-memory token set."""

    def __init__(self, base_dir: str):
        self.path = Path(base_dir) / "auth.json"
        self._lock = threading.Lock()
        self._tokens: dict[str, float] = {}  # token -> expiry (epoch)
        # Count of live WebSockets per token. When a browser closes its
        # tab the WS disconnects; when the count drops to zero we revoke
        # the token so another admin can log in immediately, rather than
        # waiting out the TTL.
        self._ws_refs: dict[str, int] = {}
        self._ensure_file()

    # -- bootstrap --------------------------------------------------------
    def _ensure_file(self) -> None:
        if self.path.exists():
            log.info("auth store loaded from %s", self.path)
            # Upgrade path: an auth.json from before the seed marker was
            # added has credentials but no marker. Plant one now so the
            # lockout invariant ("delete auth.json -> system locks out")
            # takes effect immediately on this install.
            if not self.is_seeded():
                try:
                    creds = self._load()
                    user = creds.get("username", "") or ""
                except Exception:  # noqa: BLE001
                    user = ""
                _write_seed({
                    "seeded_at": datetime.now(timezone.utc).isoformat(),
                    "username": user,
                    "upgraded_from_unseeded": True,
                })
            return
        if self.is_seeded():
            log.warning(
                "no auth.json found but install seed marker is present at %s "
                "- LOCKOUT mode (run nishro_tftp.exe --reset-auth on the host to recover)",
                _seed_path(),
            )
            return
        log.info("no auth.json found - first-run (admin must set credentials via setup prompt)")

    def is_seeded(self) -> bool:
        """True when this host has previously completed first-run setup,
        as recorded by the marker in ``%ProgramData%\\Nishro TFTP\\``."""
        seed = _read_seed()
        return bool(seed and seed.get("seeded_at"))

    def is_locked_out(self) -> bool:
        """Marker says auth was set up but ``auth.json`` is missing.

        Either the file was deleted manually or the install dir is on a
        replaced volume. Recovery requires the local ``--reset-auth``
        CLI flag; the web setup endpoint refuses while in this state."""
        return self.is_seeded() and not self.path.exists()

    def has_password(self) -> bool:
        """True when a credential record exists on disk."""
        if not self.path.exists():
            return False
        try:
            creds = self._load()
        except Exception:  # noqa: BLE001
            return False
        return bool(creds.get("username")) and bool(creds.get("hash")) and bool(creds.get("salt"))

    def setup_initial(self, username: str, password: str) -> bool:
        """Create the first credential record. Refuses if one already
        exists or if the host is in lockout mode (seed marker present
        but ``auth.json`` missing)."""
        if self.is_locked_out():
            log.warning(
                "setup_initial refused: lockout mode (seed marker present, auth.json missing). "
                "Run --reset-auth on the host to clear."
            )
            return False
        if self.has_password():
            return False
        if not username or not password:
            return False
        self._save_creds(username, password)
        # Plant the seed marker AFTER credentials are on disk so a
        # crash between the two leaves us reseedable rather than
        # locked out with no credentials.
        if not _write_seed({
            "seeded_at": datetime.now(timezone.utc).isoformat(),
            "username": username,
        }):
            # Roll back so the system stays consistent (no creds + no
            # marker = first-run, which is what the operator expects).
            try:
                self.path.unlink()
            except OSError:
                log.exception("rollback delete of %s failed after seed write error", self.path)
            log.error("setup_initial failed: could not write seed marker; rolled back auth.json")
            return False
        log.info("initial admin credentials created (user=%s)", username)
        return True

    @staticmethod
    def reset_seed_marker() -> bool:
        """Clear the install seed marker. Used by the ``--reset-auth``
        CLI to recover from lockout. Returns True on success (or if the
        marker did not exist)."""
        return _clear_seed()

    def _save_creds(self, username: str, password: str) -> None:
        salt = secrets.token_bytes(SALT_BYTES)
        hashed = _hash_password(password, salt)
        data = {
            "username": username,
            "salt": salt.hex(),
            "hash": hashed.hex(),
            "iterations": ITERATIONS,
        }
        tmp = self.path.with_suffix(".tmp")
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
        os.replace(tmp, self.path)

    def _load(self) -> dict:
        with open(self.path, "r", encoding="utf-8") as fh:
            return json.load(fh)

    # -- verify -----------------------------------------------------------
    def verify(self, username: str, password: str) -> bool:
        """Return True if username + password match the stored credentials."""
        if not self.has_password():
            return False
        try:
            creds = self._load()
        except Exception:
            log.exception("failed to read auth.json")
            return False
        if username != creds.get("username", ""):
            return False
        salt = bytes.fromhex(creds.get("salt", ""))
        expected = bytes.fromhex(creds.get("hash", ""))
        actual = _hash_password(password, salt)
        return secrets.compare_digest(actual, expected)

    # -- tokens -----------------------------------------------------------
    def create_token(self) -> str:
        """Issue a new session token."""
        import time
        token = secrets.token_hex(TOKEN_BYTES)
        with self._lock:
            self._tokens[token] = time.time() + TOKEN_TTL
        return token

    def check_token(self, token: str | None) -> bool:
        """Return True if the token is valid and not expired.
        Each valid check refreshes the expiry (sliding window)."""
        if not token:
            return False
        import time
        with self._lock:
            expiry = self._tokens.get(token)
            if expiry is None:
                return False
            if time.time() > expiry:
                del self._tokens[token]
                return False
            # Slide the expiry forward on each successful check.
            self._tokens[token] = time.time() + TOKEN_TTL
            return True

    def revoke_token(self, token: str) -> None:
        with self._lock:
            self._tokens.pop(token, None)
            self._ws_refs.pop(token, None)

    def ws_attach(self, token: str | None) -> bool:
        """Bind a WebSocket to ``token``. Returns True if the token is
        known + valid (and the refcount was incremented)."""
        if not token:
            return False
        import time
        with self._lock:
            expiry = self._tokens.get(token)
            if expiry is None or time.time() > expiry:
                self._tokens.pop(token, None)
                self._ws_refs.pop(token, None)
                return False
            self._ws_refs[token] = self._ws_refs.get(token, 0) + 1
            return True

    def ws_detach(self, token: str | None) -> None:
        """Release a WebSocket's hold on ``token``. When the last hold
        drops, revoke the token immediately so a new admin can log in."""
        if not token:
            return
        with self._lock:
            n = self._ws_refs.get(token, 0) - 1
            if n <= 0:
                self._ws_refs.pop(token, None)
                # Only revoke if we were actually tracking it; a
                # detach for an unknown token is a no-op.
                self._tokens.pop(token, None)
            else:
                self._ws_refs[token] = n

    def cleanup_expired(self) -> None:
        """Remove all expired tokens."""
        import time
        now = time.time()
        with self._lock:
            expired = [t for t, exp in self._tokens.items() if now > exp]
            for t in expired:
                del self._tokens[t]

    def has_active_session(self) -> bool:
        """True iff at least one non-expired admin token is outstanding.

        Purges expired tokens as a side effect, so a stale session that's
        past its TTL doesn't block a new login.
        """
        import time
        now = time.time()
        with self._lock:
            expired = [t for t, exp in self._tokens.items() if now > exp]
            for t in expired:
                del self._tokens[t]
            return bool(self._tokens)

    # -- change password --------------------------------------------------
    def change_password(self, old_password: str, new_username: str,
                        new_password: str) -> bool:
        """Change credentials. Requires the current password for verification."""
        creds = self._load()
        current_user = creds.get("username", "")
        if not self.verify(current_user, old_password):
            return False
        self._save_creds(new_username or current_user, new_password)
        # Invalidate all existing tokens.
        with self._lock:
            self._tokens.clear()
        log.info("admin credentials changed (user=%s)", new_username or current_user)
        return True
