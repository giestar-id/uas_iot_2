from __future__ import annotations

import threading
from dataclasses import dataclass

from app.config import get_settings


@dataclass
class UnregisteredRfidEntry:
    rfid_uid: str
    device_id: str
    seen_at: str


class RfidCache:
    """Thread-safe in-memory cache storing the most recent unregistered RFID UID."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._last: UnregisteredRfidEntry | None = None

    def set_last(self, rfid_uid: str, device_id: str) -> UnregisteredRfidEntry:
        entry = UnregisteredRfidEntry(
            rfid_uid=rfid_uid,
            device_id=device_id,
            seen_at=get_settings().iso_now(),
        )
        with self._lock:
            self._last = entry
        return entry

    def get_last(self) -> UnregisteredRfidEntry | None:
        with self._lock:
            return self._last

    def clear_if_matches(self, rfid_uid: str | None) -> None:
        if not rfid_uid:
            return
        with self._lock:
            if self._last is not None and self._last.rfid_uid == rfid_uid:
                self._last = None

    def clear(self) -> None:
        with self._lock:
            self._last = None


rfid_cache = RfidCache()
