from __future__ import annotations

import threading
from dataclasses import dataclass

from app.config import get_settings


@dataclass
class LastFacePhotoSnapshot:
    image_bytes: bytes | None
    capture_id: int
    device_id: str | None
    captured_at: str | None
    ok: bool | None
    code: str | None
    message: str | None
    student_name: str | None
    confidence: float | None
    detail: str | None


class LastFacePhotoCache:
    """Thread-safe cache holding the latest image submitted to POST /api/v1/attendance/face."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._image_bytes: bytes | None = None
        self._capture_id: int = 0
        self._device_id: str | None = None
        self._captured_at: str | None = None
        self._ok: bool | None = None
        self._code: str | None = None
        self._message: str | None = None
        self._student_name: str | None = None
        self._confidence: float | None = None
        self._detail: str | None = None

    def record(
        self,
        *,
        image_bytes: bytes,
        device_id: str,
        ok: bool,
        code: str,
        message: str,
        student_name: str | None = None,
        confidence: float | None = None,
        detail: str | None = None,
    ) -> LastFacePhotoSnapshot:
        with self._lock:
            self._image_bytes = image_bytes
            self._capture_id += 1
            self._device_id = device_id
            self._captured_at = get_settings().iso_now()
            self._ok = ok
            self._code = code
            self._message = message
            self._student_name = student_name
            self._confidence = confidence
            self._detail = detail
            return self._snapshot_locked()

    def get_snapshot(self) -> LastFacePhotoSnapshot:
        with self._lock:
            return self._snapshot_locked()

    def clear(self) -> None:
        with self._lock:
            self._image_bytes = None
            self._capture_id = 0
            self._device_id = None
            self._captured_at = None
            self._ok = None
            self._code = None
            self._message = None
            self._student_name = None
            self._confidence = None
            self._detail = None

    def _snapshot_locked(self) -> LastFacePhotoSnapshot:
        return LastFacePhotoSnapshot(
            image_bytes=self._image_bytes,
            capture_id=self._capture_id,
            device_id=self._device_id,
            captured_at=self._captured_at,
            ok=self._ok,
            code=self._code,
            message=self._message,
            student_name=self._student_name,
            confidence=self._confidence,
            detail=self._detail,
        )


last_face_photo_cache = LastFacePhotoCache()
