from __future__ import annotations

import asyncio
import csv
import io
import time

from fastapi import APIRouter, Depends, HTTPException, Query, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import Response, StreamingResponse
from sqlalchemy import desc, func, or_, select
from sqlalchemy.orm import Session, joinedload
from starlette.datastructures import UploadFile as StarletteUploadFile
from starlette.requests import ClientDisconnect

from app.config import get_settings
from app.database import get_db
from app.ml.classifier import face_classifier
from app.ml.detector import InvalidImageError
from app.ml.embedder import face_embedder
from app.ml.runtime import run_ml_task
from app.models import AttendanceLog, DeviceEvent, Student
from app.schemas import (
    AttendanceRecordOut,
    AttendanceResponse,
    AttendanceSummaryOut,
    DeviceEventOut,
    EspCameraFrameAck,
    EspCameraSourceRequest,
    EspCameraStatusOut,
    HardwareFeedback,
    LastFacePhotoMetaOut,
    LastUnregisteredRfidOut,
    RfidAttendanceRequest,
)
from app.services.attendance_service import (
    log_device_event,
    process_rfid_attendance,
    record_student_attendance,
)
from app.services.esp_live_cache import esp_live_cache
from app.services.last_capture import last_face_photo_cache
from app.services.rfid_cache import rfid_cache

router = APIRouter(tags=["Attendance"])


def _to_attendance_record(log: AttendanceLog) -> AttendanceRecordOut:
    student = log.student
    return AttendanceRecordOut(
        id=log.id,
        student_id=log.student_id,
        nis=student.nis if student else None,
        name=student.name if student else "Unknown",
        class_name=student.class_name if student else None,
        method=log.method,  # type: ignore[arg-type]
        confidence=round(log.confidence, 4) if log.confidence is not None else None,
        attendance_date=log.attendance_date,
        checked_in_at=log.checked_in_at,
        device_id=log.device_id,
        status=log.status,
    )


async def _extract_image_from_request(
    request: Request,
    device_id_query: str | None = None,
) -> tuple[bytes, str]:
    content_type = (request.headers.get("content-type") or "").lower()
    device_id = (
        request.headers.get("x-device-id")
        or device_id_query
        or "esp32s3-cam-1"
    ).strip()

    image_bytes = b""
    try:
        if "multipart/form-data" in content_type:
            form = await request.form()
            upload = form.get("image") or form.get("file")
            form_device_id = form.get("device_id")
            if isinstance(form_device_id, str) and form_device_id.strip():
                device_id = form_device_id.strip()
            if isinstance(upload, StarletteUploadFile):
                image_bytes = await upload.read()
            elif isinstance(upload, (bytes, bytearray)):
                image_bytes = bytes(upload)
        else:
            image_bytes = await request.body()
    except ClientDisconnect:
        return b"", device_id

    return image_bytes, device_id


async def _process_face_image_bytes(
    db: Session,
    *,
    image_bytes: bytes,
    device_id: str,
) -> AttendanceResponse:
    t0 = time.perf_counter()

    def _elapsed_ms() -> float:
        return round((time.perf_counter() - t0) * 1000.0, 1)

    if not image_bytes:
        await asyncio.to_thread(
            log_device_event,
            db,
            method="FACE",
            device_id=device_id,
            result_code="INVALID_IMAGE",
            detail="Body gambar kosong",
        )
        return AttendanceResponse(
            ok=False,
            code="INVALID_IMAGE",
            message="Gambar tidak ditemukan pada request",
            processing_ms=_elapsed_ms(),
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
        )

    if not face_classifier.ensure_loaded():
        await asyncio.to_thread(
            log_device_event,
            db,
            method="FACE",
            device_id=device_id,
            result_code="MODEL_NOT_READY",
            detail="Model SVM belum dilatih",
        )
        return AttendanceResponse(
            ok=False,
            code="MODEL_NOT_READY",
            message="Model pengenalan wajah belum dilatih. Latih model SVM terlebih dahulu.",
            processing_ms=_elapsed_ms(),
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
        )

    # Jalankan MTCNN + FaceNet + Linear SVM + Centroid dalam 1 kali offload thread-pool
    # agar hemat overhead perpindahan thread dan tidak memblokir event loop FastAPI.
    def _extract_and_classify():
        embedding, _det_prob = face_embedder.extract_embedding(image_bytes)
        if embedding is None:
            return None
        return face_classifier.predict(embedding)

    try:
        prediction = await run_ml_task(_extract_and_classify)
    except InvalidImageError as exc:
        await asyncio.to_thread(
            log_device_event,
            db,
            method="FACE",
            device_id=device_id,
            result_code="INVALID_IMAGE",
            detail=str(exc),
        )
        return AttendanceResponse(
            ok=False,
            code="INVALID_IMAGE",
            message="Format gambar tidak valid atau korup",
            processing_ms=_elapsed_ms(),
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
            detail=str(exc),
        )

    if prediction is None:
        await asyncio.to_thread(
            log_device_event,
            db,
            method="FACE",
            device_id=device_id,
            result_code="NO_FACE_DETECTED",
            detail="Tidak ada wajah terdeteksi pada frame",
        )
        return AttendanceResponse(
            ok=False,
            code="NO_FACE_DETECTED",
            message="Wajah tidak terdeteksi pada gambar",
            processing_ms=_elapsed_ms(),
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
        )

    conf_rounded = round(prediction.confidence, 4)
    acc_percent = round(prediction.confidence * 100.0, 2)
    cos_rounded = round(prediction.cosine_similarity, 4)
    dist_rounded = round(prediction.distance, 4)

    if not prediction.is_known or prediction.student_id is None:
        await asyncio.to_thread(
            log_device_event,
            db,
            method="FACE",
            device_id=device_id,
            result_code="UNKNOWN_FACE",
            detail=(
                f"best_student_id={prediction.student_id}, "
                f"confidence={prediction.confidence:.4f}, "
                f"distance={prediction.distance:.4f}, reason={prediction.reason}"
            ),
        )
        return AttendanceResponse(
            ok=False,
            code="UNKNOWN_FACE",
            message="Wajah tidak dikenali",
            confidence=conf_rounded,
            accuracy_percent=acc_percent,
            cosine_similarity=cos_rounded,
            distance=dist_rounded,
            processing_ms=_elapsed_ms(),
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
            detail=prediction.reason,
        )

    def _finalize_face_attendance() -> AttendanceResponse:
        student = db.execute(
            select(Student).where(
                Student.id == prediction.student_id,
                Student.is_active.is_(True),
            )
        ).scalar_one_or_none()

        if student is None:
            log_device_event(
                db,
                method="FACE",
                device_id=device_id,
                result_code="UNKNOWN_FACE",
                detail=f"student_id={prediction.student_id} tidak aktif atau sudah dihapus",
            )
            return AttendanceResponse(
                ok=False,
                code="UNKNOWN_FACE",
                message="Siswa tidak aktif atau tidak ditemukan di database",
                confidence=conf_rounded,
                accuracy_percent=acc_percent,
                cosine_similarity=cos_rounded,
                distance=dist_rounded,
                processing_ms=_elapsed_ms(),
                attendance=None,
                hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
            )

        res = record_student_attendance(
            db,
            student=student,
            method="FACE",
            device_id=device_id,
            confidence=prediction.confidence,
            cosine_similarity=prediction.cosine_similarity,
            distance=prediction.distance,
            detail=f"distance={prediction.distance:.4f}, cosine={prediction.cosine_similarity:.4f}",
        )
        res.processing_ms = _elapsed_ms()
        return res

    return await asyncio.to_thread(_finalize_face_attendance)


@router.post(
    "/attendance/face",
    response_model=AttendanceResponse,
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "properties": {
                            "image": {
                                "type": "string",
                                "format": "binary",
                                "description": "Foto wajah format JPEG/PNG",
                            },
                            "device_id": {
                                "type": "string",
                                "default": "laptop-webcam-1",
                            },
                        },
                        "required": ["image"],
                    }
                },
                "image/jpeg": {
                    "schema": {"type": "string", "format": "binary"},
                },
            },
        }
    },
)
async def attendance_by_face(
    request: Request,
    device_id_query: str | None = Query(default=None, alias="device_id"),
    db: Session = Depends(get_db),
) -> AttendanceResponse:
    """
    Menerima 1 frame wajah JPEG via:
    1) multipart/form-data (field `image` + opsional `device_id`)
    2) raw binary `image/jpeg` body + header `X-Device-Id` (ESP32-S3-CAM)
    """
    image_bytes, device_id = await _extract_image_from_request(
        request, device_id_query=device_id_query
    )
    if request.client:
        esp_live_cache.maybe_auto_discover(
            request.client.host, device_id=device_id
        )
    res = await _process_face_image_bytes(
        db,
        image_bytes=image_bytes,
        device_id=device_id,
    )
    if image_bytes:
        if "esp" in device_id.lower():
            esp_live_cache.set_frame(image_bytes, device_id=device_id)
        last_face_photo_cache.record(
            image_bytes=image_bytes,
            device_id=device_id,
            ok=res.ok,
            code=res.code,
            message=res.message,
            student_name=res.attendance.name if res.attendance else None,
            confidence=res.confidence if res.confidence is not None else (res.attendance.confidence if res.attendance else None),
            detail=res.detail,
        )
    return res


@router.post("/attendance/rfid", response_model=AttendanceResponse)
async def attendance_by_rfid(
    request: Request,
    payload: RfidAttendanceRequest,
    db: Session = Depends(get_db),
) -> AttendanceResponse:
    t0 = time.perf_counter()
    if request.client:
        esp_live_cache.maybe_auto_discover(
            request.client.host, device_id=payload.device_id
        )
    res = await asyncio.to_thread(
        process_rfid_attendance,
        db,
        rfid_uid=payload.rfid_uid,
        device_id=payload.device_id,
    )
    res.processing_ms = round((time.perf_counter() - t0) * 1000.0, 1)
    return res


@router.get("/rfid/last-unregistered", response_model=LastUnregisteredRfidOut)
async def get_last_unregistered_rfid() -> LastUnregisteredRfidOut:
    entry = rfid_cache.get_last()
    if entry is None:
        return LastUnregisteredRfidOut()
    return LastUnregisteredRfidOut(
        rfid_uid=entry.rfid_uid,
        device_id=entry.device_id,
        seen_at=entry.seen_at,
    )


@router.get("/attendance", response_model=list[AttendanceRecordOut])
async def list_attendance_logs(
    date: str | None = Query(default=None, description="Tanggal YYYY-MM-DD"),
    date_from: str | None = Query(default=None, description="Tanggal awal YYYY-MM-DD"),
    date_to: str | None = Query(default=None, description="Tanggal akhir YYYY-MM-DD"),
    method: str | None = Query(default=None, description="FACE atau RFID"),
    class_name: str | None = Query(default=None, description="Filter kelas"),
    search: str | None = Query(default=None, description="Cari nama atau NIS"),
    limit: int = Query(default=100, ge=1, le=1000),
    offset: int = Query(default=0, ge=0),
    db: Session = Depends(get_db),
) -> list[AttendanceRecordOut]:
    def _query() -> list[AttendanceRecordOut]:
        stmt = (
            select(AttendanceLog)
            .join(Student, AttendanceLog.student_id == Student.id)
            .options(joinedload(AttendanceLog.student))
        )

        if date:
            stmt = stmt.where(AttendanceLog.attendance_date == date)
        else:
            if date_from:
                stmt = stmt.where(AttendanceLog.attendance_date >= date_from)
            if date_to:
                stmt = stmt.where(AttendanceLog.attendance_date <= date_to)

        if method and method.upper() in {"FACE", "RFID"}:
            stmt = stmt.where(AttendanceLog.method == method.upper())

        if class_name and class_name.strip():
            stmt = stmt.where(Student.class_name == class_name.strip())

        if search and search.strip():
            pattern = f"%{search.strip()}%"
            stmt = stmt.where(
                or_(
                    Student.name.ilike(pattern),
                    Student.nis.ilike(pattern),
                )
            )

        stmt = (
            stmt.order_by(desc(AttendanceLog.checked_in_at), desc(AttendanceLog.id))
            .offset(offset)
            .limit(limit)
        )
        logs = db.execute(stmt).scalars().all()
        return [_to_attendance_record(log) for log in logs]

    return await asyncio.to_thread(_query)


@router.get("/attendance/latest")
async def get_latest_attendance(
    method: str | None = Query(default=None, description="Opsional filter FACE atau RFID"),
    db: Session = Depends(get_db),
) -> dict:
    """Mengembalikan 1 data absensi terbaru (FACE/RFID) untuk ditampilkan di layar ESP32-S3."""
    def _query() -> dict:
        stmt = (
            select(AttendanceLog)
            .join(Student, AttendanceLog.student_id == Student.id)
            .options(joinedload(AttendanceLog.student))
        )
        if method and method.upper() in {"FACE", "RFID"}:
            stmt = stmt.where(AttendanceLog.method == method.upper())
        log = db.execute(
            stmt.order_by(desc(AttendanceLog.id)).limit(1)
        ).scalar_one_or_none()

        if log is None:
            return {
                "has_data": False,
                "ok": False,
                "id": 0,
                "code": "NONE",
                "message": "Belum ada data kehadiran",
                "attendance": None,
                "student_id": None,
                "nis": None,
                "name": None,
                "class_name": None,
                "method": None,
                "confidence": None,
                "accuracy_percent": None,
                "checked_in_at": None,
                "device_id": None,
                "status": None,
            }

        rec = _to_attendance_record(log)
        acc_pct = round(rec.confidence * 100.0, 2) if rec.confidence is not None else None
        return {
            "has_data": True,
            "ok": True,
            "id": rec.id,
            "code": "SUCCESS",
            "message": f"{rec.name} tercatat HADIR via {rec.method}",
            "attendance": rec.model_dump(),
            "student_id": rec.student_id,
            "nis": rec.nis,
            "name": rec.name,
            "class_name": rec.class_name,
            "method": rec.method,
            "confidence": rec.confidence,
            "accuracy_percent": acc_pct,
            "checked_in_at": rec.checked_in_at,
            "device_id": rec.device_id,
            "status": rec.status,
        }

    return await asyncio.to_thread(_query)


@router.get("/attendance/summary", response_model=AttendanceSummaryOut)
async def get_attendance_summary(
    date: str | None = Query(default=None, description="Tanggal YYYY-MM-DD (default hari ini)"),
    recent_limit: int = Query(default=20, ge=1, le=100),
    db: Session = Depends(get_db),
) -> AttendanceSummaryOut:
    def _query() -> AttendanceSummaryOut:
        target_date = date or get_settings().today_str()

        total_students = (
            db.execute(
                select(func.count(Student.id)).where(Student.is_active.is_(True))
            ).scalar()
            or 0
        )

        logs = (
            db.execute(
                select(AttendanceLog)
                .join(Student, AttendanceLog.student_id == Student.id)
                .options(joinedload(AttendanceLog.student))
                .where(AttendanceLog.attendance_date == target_date)
                .order_by(desc(AttendanceLog.checked_in_at), desc(AttendanceLog.id))
            )
            .scalars()
            .all()
        )

        present_count = len(logs)
        face_count = sum(1 for item in logs if item.method == "FACE")
        rfid_count = sum(1 for item in logs if item.method == "RFID")
        absent_count = max(0, int(total_students) - present_count)
        attendance_rate = (
            round((present_count / total_students) * 100.0, 1)
            if total_students > 0
            else 0.0
        )

        return AttendanceSummaryOut(
            date=target_date,
            total_students=int(total_students),
            present_count=present_count,
            absent_count=absent_count,
            face_count=face_count,
            rfid_count=rfid_count,
            attendance_rate=attendance_rate,
            recent_logs=[_to_attendance_record(item) for item in logs[:recent_limit]],
        )

    return await asyncio.to_thread(_query)


@router.get("/attendance/export")
def export_attendance_csv(
    date: str | None = Query(default=None),
    date_from: str | None = Query(default=None),
    date_to: str | None = Query(default=None),
    method: str | None = Query(default=None),
    class_name: str | None = Query(default=None),
    db: Session = Depends(get_db),
) -> StreamingResponse:
    stmt = (
        select(AttendanceLog)
        .join(Student, AttendanceLog.student_id == Student.id)
        .options(joinedload(AttendanceLog.student))
    )

    filename_suffix = date or get_settings().today_str()
    if date:
        stmt = stmt.where(AttendanceLog.attendance_date == date)
    elif date_from or date_to:
        if date_from:
            stmt = stmt.where(AttendanceLog.attendance_date >= date_from)
        if date_to:
            stmt = stmt.where(AttendanceLog.attendance_date <= date_to)
        filename_suffix = f"{date_from or 'start'}_to_{date_to or 'end'}"
    else:
        stmt = stmt.where(AttendanceLog.attendance_date == get_settings().today_str())

    if method and method.upper() in {"FACE", "RFID"}:
        stmt = stmt.where(AttendanceLog.method == method.upper())

    if class_name and class_name.strip():
        stmt = stmt.where(Student.class_name == class_name.strip())

    stmt = stmt.order_by(AttendanceLog.attendance_date, AttendanceLog.checked_in_at)
    logs = db.execute(stmt).scalars().all()

    buffer = io.StringIO()
    writer = csv.writer(buffer)
    writer.writerow(
        [
            "ID",
            "Tanggal",
            "Waktu Absen",
            "NIS",
            "Nama Siswa",
            "Kelas",
            "Metode",
            "Confidence",
            "Device ID",
            "Status",
        ]
    )
    for log in logs:
        writer.writerow(
            [
                log.id,
                log.attendance_date,
                log.checked_in_at,
                log.student.nis if log.student else "",
                log.student.name if log.student else "",
                log.student.class_name if log.student else "",
                log.method,
                f"{log.confidence:.4f}" if log.confidence is not None else "",
                log.device_id,
                log.status,
            ]
        )

    csv_bytes = buffer.getvalue().encode("utf-8-sig")
    headers = {
        "Content-Disposition": f'attachment; filename="attendance_{filename_suffix}.csv"'
    }
    return StreamingResponse(
        io.BytesIO(csv_bytes),
        media_type="text/csv; charset=utf-8",
        headers=headers,
    )


@router.get("/attendance/events", response_model=list[DeviceEventOut])
async def list_device_events(
    limit: int = Query(default=50, ge=1, le=500),
    method: str | None = Query(default=None),
    result_code: str | None = Query(default=None),
    db: Session = Depends(get_db),
) -> list[DeviceEventOut]:
    def _query() -> list[DeviceEventOut]:
        stmt = select(DeviceEvent)
        if method and method.upper() in {"FACE", "RFID"}:
            stmt = stmt.where(DeviceEvent.method == method.upper())
        if result_code and result_code.strip():
            stmt = stmt.where(DeviceEvent.result_code == result_code.strip().upper())

        stmt = stmt.order_by(desc(DeviceEvent.id)).limit(limit)
        events = db.execute(stmt).scalars().all()
        return [DeviceEventOut.model_validate(ev) for ev in events]

    return await asyncio.to_thread(_query)


@router.get("/attendance/last-photo/meta", response_model=LastFacePhotoMetaOut)
async def get_last_face_photo_meta() -> LastFacePhotoMetaOut:
    snap = last_face_photo_cache.get_snapshot()
    return LastFacePhotoMetaOut(
        has_photo=snap.image_bytes is not None,
        capture_id=snap.capture_id,
        device_id=snap.device_id,
        captured_at=snap.captured_at,
        ok=snap.ok,
        code=snap.code,
        message=snap.message,
        student_name=snap.student_name,
        confidence=snap.confidence,
        detail=snap.detail,
    )


@router.get("/attendance/last-photo")
def get_last_face_photo_image() -> Response:
    snap = last_face_photo_cache.get_snapshot()
    if snap.image_bytes is None:
        raise HTTPException(
            status_code=404,
            detail="Belum ada foto absensi wajah yang dikirim",
        )
    return Response(
        content=snap.image_bytes,
        media_type="image/jpeg",
        headers={
            "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
            "X-Capture-Id": str(snap.capture_id),
        },
    )


@router.post(
    "/camera/esp/frame",
    response_model=EspCameraFrameAck,
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "image/jpeg": {"schema": {"type": "string", "format": "binary"}},
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "properties": {
                            "image": {"type": "string", "format": "binary"},
                            "device_id": {"type": "string", "default": "esp32s3-cam-1"},
                        },
                        "required": ["image"],
                    }
                },
            },
        }
    },
)
async def push_esp_camera_frame(
    request: Request,
    device_id_query: str | None = Query(default=None, alias="device_id"),
) -> EspCameraFrameAck:
    """Menerima frame JPEG live dari ESP32-S3-CAM untuk tampilan setengah layar di aplikasi."""
    image_bytes, device_id = await _extract_image_from_request(
        request, device_id_query=device_id_query
    )
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Frame JPEG kosong")

    if request.client:
        esp_live_cache.maybe_auto_discover(
            request.client.host, device_id=device_id
        )
    snap = esp_live_cache.set_frame(image_bytes, device_id=device_id)
    return EspCameraFrameAck(
        ok=True,
        frame_id=snap.frame_id,
        device_id=snap.device_id or device_id,
        updated_at=snap.updated_at or get_settings().iso_now(),
        bytes_received=len(image_bytes),
    )


@router.get("/camera/esp/status", response_model=EspCameraStatusOut)
def get_esp_camera_status() -> EspCameraStatusOut:
    snap = esp_live_cache.get_snapshot()
    return EspCameraStatusOut(
        online=snap.online,
        has_frame=snap.frame_bytes is not None,
        frame_id=snap.frame_id,
        device_id=snap.device_id,
        updated_at=snap.updated_at,
        age_seconds=snap.age_seconds,
        fps=snap.fps,
        stream_url=snap.stream_url,
        pull_connected=snap.pull_connected,
        pull_error=snap.pull_error,
    )


@router.post("/camera/esp/source", response_model=EspCameraStatusOut)
async def configure_esp_camera_source(
    payload: EspCameraSourceRequest,
) -> EspCameraStatusOut:
    """Mengatur atau mematikan pull-relay otomatis dari stream MJPEG bawaan ESP32 (:81/stream)."""
    snap = esp_live_cache.configure_pull_source(
        payload.stream_url, device_id=payload.device_id
    )
    return EspCameraStatusOut(
        online=snap.online,
        has_frame=snap.frame_bytes is not None,
        frame_id=snap.frame_id,
        device_id=snap.device_id,
        updated_at=snap.updated_at,
        age_seconds=snap.age_seconds,
        fps=snap.fps,
        stream_url=snap.stream_url,
        pull_connected=snap.pull_connected,
        pull_error=snap.pull_error,
    )


@router.get("/camera/esp/latest.jpg")
def get_esp_camera_latest_jpeg() -> Response:
    frame_bytes, frame_id = esp_live_cache.get_latest_frame()
    if frame_bytes is None:
        raise HTTPException(
            status_code=404,
            detail="Belum ada frame live dari kamera ESP32-S3-CAM",
        )
    return Response(
        content=frame_bytes,
        media_type="image/jpeg",
        headers={
            "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
            "X-Frame-Id": str(frame_id),
        },
    )


@router.get("/camera/esp/stream")
async def stream_esp_camera_mjpeg(
    request: Request,
    max_fps: int = Query(default=30, ge=1, le=60, description="Batas maksimum FPS stream (default 30)"),
) -> StreamingResponse:
    """Event-driven zero-delay MJPEG live stream (mendukung 30–60 FPS tanpa polling sleep)."""
    min_interval = 1.0 / float(max_fps)

    async def _frame_generator():
        loop = asyncio.get_running_loop()
        ev = esp_live_cache.register_waiter(loop)
        last_sent_id = -1
        last_yield_ts = 0.0
        try:
            while True:
                if await request.is_disconnected():
                    break
                frame_bytes, frame_id = await esp_live_cache.wait_for_next_frame(
                    last_sent_id, ev=ev, timeout=1.0
                )
                if frame_bytes is None or frame_id == last_sent_id:
                    continue

                now = loop.time()
                wait_rem = min_interval - (now - last_yield_ts)
                if wait_rem > 0:
                    await asyncio.sleep(wait_rem)
                    # Ambil frame paling segar setelah throttle singkat agar selalu low-latency
                    frame_bytes, frame_id = esp_live_cache.get_latest_frame()
                    if frame_bytes is None or frame_id == last_sent_id:
                        continue

                last_sent_id = frame_id
                last_yield_ts = loop.time()
                yield (
                    b"--frame\r\n"
                    b"Content-Type: image/jpeg\r\n"
                    + f"Content-Length: {len(frame_bytes)}\r\n\r\n".encode("ascii")
                    + frame_bytes
                    + b"\r\n"
                )
        finally:
            esp_live_cache.unregister_waiter(loop, ev)

    return StreamingResponse(
        _frame_generator(),
        media_type="multipart/x-mixed-replace; boundary=frame",
        headers={
            "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
            "Pragma": "no-cache",
            "X-Accel-Buffering": "no",
        },
    )


@router.websocket("/camera/esp/ws-push")
async def ws_push_esp_camera_frame(
    websocket: WebSocket,
    device_id: str = Query(default="esp32s3-cam-1"),
    api_key: str | None = Query(default=None),
) -> None:
    """Opsional: WebSocket binary JPEG push dari ESP32-S3-CAM untuk 30 FPS tanpa overhead HTTP."""
    expected = get_settings().api_key.strip()
    if expected:
        provided = (
            websocket.headers.get("x-api-key")
            or api_key
            or ""
        ).strip()
        if provided != expected:
            await websocket.close(code=1008, reason="Invalid API key")
            return

    await websocket.accept()
    try:
        while True:
            frame_bytes = await websocket.receive_bytes()
            if frame_bytes:
                esp_live_cache.set_frame(frame_bytes, device_id=device_id)
    except WebSocketDisconnect:
        pass


@router.post("/camera/esp/push-stream")
async def push_esp_camera_continuous_stream(
    request: Request,
    device_id_query: str | None = Query(default=None, alias="device_id"),
) -> dict:
    """
    Menerima aliran JPEG kontinu dalam 1 koneksi HTTP (Transfer-Encoding: chunked)
    dari WiFiClient ESP32 tanpa menunggu round-trip response per frame (25–35 FPS).
    """
    device_id = (
        request.headers.get("x-device-id")
        or device_id_query
        or "esp32s3-cam-1"
    ).strip()

    buf = bytearray()
    frames_received = 0
    async for chunk in request.stream():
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
                if len(buf) > 1024 * 1024:
                    buf.clear()
                break

            frame = bytes(buf[: eoi + 2])
            del buf[: eoi + 2]
            esp_live_cache.set_frame(frame, device_id=device_id)
            frames_received += 1

    return {"ok": True, "frames_received": frames_received, "device_id": device_id}


@router.post("/camera/esp/capture", response_model=AttendanceResponse)
async def capture_and_validate_esp_frame(
    db: Session = Depends(get_db),
) -> AttendanceResponse:
    """Memvalidasi absensi wajah langsung dari frame live terakhir ESP32-S3-CAM."""
    snap = esp_live_cache.get_snapshot()
    if snap.frame_bytes is None:
        return AttendanceResponse(
            ok=False,
            code="NO_ESP_FRAME",
            message="Kamera ESP32-S3-CAM belum mengirim gambar",
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
            detail="Kirim frame JPEG ke POST /api/v1/camera/esp/frame terlebih dahulu",
        )
    device_id = snap.device_id or "esp32s3-cam-1"
    res = await _process_face_image_bytes(
        db,
        image_bytes=snap.frame_bytes,
        device_id=device_id,
    )
    last_face_photo_cache.record(
        image_bytes=snap.frame_bytes,
        device_id=device_id,
        ok=res.ok,
        code=res.code,
        message=res.message,
        student_name=res.attendance.name if res.attendance else None,
        confidence=res.attendance.confidence if res.attendance else None,
        detail=res.detail,
    )
    return res
