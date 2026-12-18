from __future__ import annotations

import asyncio
import ipaddress
import logging
import threading
import time
from dataclasses import dataclass
from urllib.parse import urlparse

import httpx

from app.config import get_settings

logger = logging.getLogger("smart_attendance.esp_live")


def normalize_esp_stream_url(raw: str | None) -> str | None:
    """Normalizes an ESP32 IP or URL into a full MJPEG stream URL (default :81/stream)."""
    if raw is None:
        return None
    cleaned = raw.strip()
    if not cleaned or cleaned.lower() in {"off", "none", "false", "disable", "disabled"}:
        return None

    if "://" not in cleaned:
        cleaned = f"http://{cleaned}"

    parsed = urlparse(cleaned)
    if not parsed.hostname:
        return None

    scheme = parsed.scheme or "http"
    host = parsed.hostname
    # Default Arduino ESP32 CameraWebServer / FACE_INDEX_H stream runs on :81/stream
    port = parsed.port if parsed.port is not None else 81
    path = parsed.path if (parsed.path and parsed.path != "/") else "/stream"
    query = f"?{parsed.query}" if parsed.query else ""
    return f"{scheme}://{host}:{port}{path}{query}"


def is_private_lan_ipv4(host: str | None) -> bool:
    """Returns True only for non-loopback RFC1918 LAN IPv4 addresses (safe auto-discovery)."""
    if not host:
        return False
    try:
        ip = ipaddress.ip_address(host.strip())
    except ValueError:
        return False
    return (
        isinstance(ip, ipaddress.IPv4Address)
        and ip.is_private
        and not ip.is_loopback
        and not ip.is_link_local
    )


@dataclass
class EspLiveSnapshot:
    frame_bytes: bytes | None
    frame_id: int
    device_id: str | None
    updated_at: str | None
    age_seconds: float | None
    online: bool
    fps: float
    stream_url: str | None = None
    pull_connected: bool = False
    pull_error: str | None = None


class EspLiveCache:
    """Thread-safe, event-driven live frame cache + automatic :81/stream MJPEG pull-relay."""

    ONLINE_TTL_SECONDS = 10.0

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._frame_bytes: bytes | None = None
        self._frame_id: int = 0
        self._device_id: str | None = None
        self._updated_at: str | None = None
        self._updated_mono: float | None = None
        self._fps_ema: float = 0.0
        self._stream_url: str | None = None
        self._pull_connected: bool = False
        self._pull_error: str | None = None
        self._pull_task: asyncio.Task[None] | None = None
        self._pull_loop_ref: asyncio.AbstractEventLoop | None = None
        # Subscribers: set of (loop, asyncio.Event) woken immediately on every new frame
        self._waiters: set[tuple[asyncio.AbstractEventLoop, asyncio.Event]] = set()

    @property
    def stream_url(self) -> str | None:
        with self._lock:
            return self._stream_url

    def set_frame(self, frame_bytes: bytes, *, device_id: str) -> EspLiveSnapshot:
        now_mono = time.monotonic()
        with self._lock:
            if self._updated_mono is not None:
                dt = now_mono - self._updated_mono
                if 0.001 < dt < 5.0:
                    inst_fps = 1.0 / dt
                    self._fps_ema = (
                        inst_fps
                        if self._fps_ema <= 0.0
                        else (0.75 * self._fps_ema + 0.25 * inst_fps)
                    )
                elif dt >= 5.0:
                    self._fps_ema = 0.0

            self._frame_bytes = frame_bytes
            self._frame_id += 1
            self._device_id = device_id
            self._updated_at = get_settings().iso_now()
            self._updated_mono = now_mono
            waiters = list(self._waiters)
            snap = self._snapshot_locked()

        # Wake all active MJPEG stream subscribers immediately (0 ms polling delay)
        for loop, ev in waiters:
            if not loop.is_closed():
                loop.call_soon_threadsafe(ev.set)

        return snap

    def configure_pull_source(
        self,
        raw_url: str | None,
        *,
        device_id: str = "esp32s3-cam-1",
    ) -> EspLiveSnapshot:
        """Starts, switches, or stops the background MJPEG pull-relay from ESP32 :81/stream."""
        normalized = normalize_esp_stream_url(raw_url)
        with self._lock:
            old_task = self._pull_task
            old_url = self._stream_url
            if normalized == old_url and old_task is not None and not old_task.done():
                return self._snapshot_locked()

            if old_task is not None and not old_task.done():
                old_task.cancel()

            self._stream_url = normalized
            self._pull_connected = False
            self._pull_error = None
            self._pull_task = None

            if normalized is not None:
                try:
                    loop = asyncio.get_running_loop()
                    self._pull_loop_ref = loop
                    self._pull_task = loop.create_task(
                        self._pull_mjpeg_loop(normalized, device_id=device_id)
                    )
                except RuntimeError:
                    self._pull_error = "Event loop belum aktif"

            return self._snapshot_locked()

    def maybe_auto_discover(
        self,
        client_host: str | None,
        *,
        device_id: str = "esp32s3-cam-1",
    ) -> None:
        """Auto-configures http://<esp_ip>:81/stream when a real LAN ESP32 contacts the server."""
        if not get_settings().esp_auto_pull_port81:
            return
        if "esp" not in device_id.lower():
            return
        if not is_private_lan_ipv4(client_host):
            return
        with self._lock:
            if self._stream_url is not None and self._pull_task is not None and not self._pull_task.done():
                return
        candidate = f"http://{client_host}:81/stream"
        logger.info("Auto-discovered ESP32 stream source: %s (%s)", candidate, device_id)
        self.configure_pull_source(candidate, device_id=device_id)

    async def stop_pull_worker(self) -> None:
        with self._lock:
            task = self._pull_task
            self._pull_task = None
            self._pull_connected = False
        if task is not None and not task.done():
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass

    async def _pull_mjpeg_loop(self, stream_url: str, *, device_id: str) -> None:
        """Continuously pulls 25-30 FPS MJPEG frames from ESP32 :81/stream and broadcasts to viewers."""
        timeout = httpx.Timeout(connect=3.0, read=4.0, write=5.0, pool=5.0)
        while True:
            try:
                async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
                    async with client.stream("GET", stream_url) as resp:
                        if resp.status_code != 200:
                            with self._lock:
                                if self._stream_url == stream_url:
                                    self._pull_connected = False
                                    self._pull_error = f"HTTP {resp.status_code} dari {stream_url}"
                            await asyncio.sleep(2.0)
                            continue

                        with self._lock:
                            if self._stream_url == stream_url:
                                self._pull_connected = True
                                self._pull_error = None

                        buf = bytearray()
                        async for chunk in resp.aiter_bytes(chunk_size=16384):
                            if not chunk:
                                continue
                            buf.extend(chunk)

                            while True:
                                soi = buf.find(b"\xff\xd8")
                                if soi < 0:
                                    if len(buf) > 2:
                                        del buf[:-1]
                                    break
                                if soi > 0:
                                    del buf[:soi]

                                eoi = buf.find(b"\xff\xd9", 2)
                                if eoi < 0:
                                    if len(buf) > 2 * 1024 * 1024:
                                        buf.clear()
                                    break

                                frame = bytes(buf[: eoi + 2])
                                del buf[: eoi + 2]
                                with self._lock:
                                    if self._stream_url == stream_url:
                                        self._pull_connected = True
                                        self._pull_error = None
                                self.set_frame(frame, device_id=device_id)
            except asyncio.CancelledError:
                raise
            except httpx.ReadTimeout:
                with self._lock:
                    if self._stream_url == stream_url:
                        self._pull_connected = False
                        self._pull_error = (
                            "Stream :81 sedang dipakai tab browser lain "
                            "(klik 'Stop Stream' atau tutup tab web ESP32 agar live pindah ke aplikasi)"
                        )
                await asyncio.sleep(1.0)
            except Exception as exc:
                with self._lock:
                    if self._stream_url == stream_url:
                        self._pull_connected = False
                        self._pull_error = f"Menunggu koneksi {stream_url} ({type(exc).__name__})"
                await asyncio.sleep(1.5)

    def register_waiter(
        self, loop: asyncio.AbstractEventLoop
    ) -> asyncio.Event:
        ev = asyncio.Event()
        with self._lock:
            self._waiters.add((loop, ev))
        return ev

    def unregister_waiter(
        self, loop: asyncio.AbstractEventLoop, ev: asyncio.Event
    ) -> None:
        with self._lock:
            self._waiters.discard((loop, ev))

    async def wait_for_next_frame(
        self,
        last_frame_id: int,
        *,
        ev: asyncio.Event,
        timeout: float = 1.0,
    ) -> tuple[bytes | None, int]:
        frame_bytes, frame_id = self.get_latest_frame()
        if frame_bytes is not None and frame_id != last_frame_id:
            return frame_bytes, frame_id

        ev.clear()
        # Re-check after clearing to avoid lost wakeups
        frame_bytes, frame_id = self.get_latest_frame()
        if frame_bytes is not None and frame_id != last_frame_id:
            return frame_bytes, frame_id

        try:
            await asyncio.wait_for(ev.wait(), timeout=timeout)
        except TimeoutError:
            pass
        return self.get_latest_frame()

    def get_snapshot(self) -> EspLiveSnapshot:
        with self._lock:
            return self._snapshot_locked()

    def get_latest_frame(self) -> tuple[bytes | None, int]:
        with self._lock:
            return self._frame_bytes, self._frame_id

    def clear(self) -> None:
        with self._lock:
            task = self._pull_task
            loop = self._pull_loop_ref
            self._pull_task = None
            self._stream_url = None
            self._pull_connected = False
            self._pull_error = None
            self._frame_bytes = None
            self._frame_id = 0
            self._device_id = None
            self._updated_at = None
            self._updated_mono = None
            self._fps_ema = 0.0
        if task is not None and not task.done():
            if loop is not None and not loop.is_closed():
                loop.call_soon_threadsafe(task.cancel)

    def _snapshot_locked(self) -> EspLiveSnapshot:
        age: float | None = None
        online = False
        if self._updated_mono is not None:
            age = round(max(0.0, time.monotonic() - self._updated_mono), 2)
            online = age <= self.ONLINE_TTL_SECONDS
        fps = round(self._fps_ema, 1) if online else 0.0
        return EspLiveSnapshot(
            frame_bytes=self._frame_bytes,
            frame_id=self._frame_id,
            device_id=self._device_id,
            updated_at=self._updated_at,
            age_seconds=age,
            online=online,
            fps=fps,
            stream_url=self._stream_url,
            pull_connected=self._pull_connected,
            pull_error=self._pull_error,
        )


esp_live_cache = EspLiveCache()
