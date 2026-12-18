from __future__ import annotations

from typing import Literal

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import AttendanceLog, DeviceEvent, Student
from app.schemas import AttendanceRecordOut, AttendanceResponse, HardwareFeedback
from app.services.rfid_cache import rfid_cache


def log_device_event(
    db: Session,
    *,
    method: Literal["FACE", "RFID"],
    device_id: str,
    result_code: str,
    detail: str | None = None,
) -> DeviceEvent:
    event = DeviceEvent(
        event_time=get_settings().iso_now(),
        method=method,
        device_id=device_id,
        result_code=result_code,
        detail=detail,
    )
    db.add(event)
    db.commit()
    db.refresh(event)
    return event


def _build_record_out(log: AttendanceLog, student: Student) -> AttendanceRecordOut:
    return AttendanceRecordOut(
        id=log.id,
        student_id=student.id,
        nis=student.nis,
        name=student.name,
        class_name=student.class_name,
        method=log.method,  # type: ignore[arg-type]
        confidence=round(log.confidence, 4) if log.confidence is not None else None,
        attendance_date=log.attendance_date,
        checked_in_at=log.checked_in_at,
        device_id=log.device_id,
        status=log.status,
    )


def record_student_attendance(
    db: Session,
    *,
    student: Student,
    method: Literal["FACE", "RFID"],
    device_id: str,
    confidence: float | None = None,
    cosine_similarity: float | None = None,
    distance: float | None = None,
    detail: str | None = None,
) -> AttendanceResponse:
    """Shared validation and cross-method anti-duplication service for FACE and RFID."""
    cfg = get_settings()
    today = cfg.today_str()
    now_iso = cfg.iso_now()
    conf_rounded = round(confidence, 4) if confidence is not None else None
    acc_percent = round(confidence * 100.0, 2) if confidence is not None else None
    cos_rounded = round(cosine_similarity, 4) if cosine_similarity is not None else None
    dist_rounded = round(distance, 4) if distance is not None else None

    existing = db.execute(
        select(AttendanceLog).where(
            AttendanceLog.student_id == student.id,
            AttendanceLog.attendance_date == today,
        )
    ).scalar_one_or_none()

    if existing is not None:
        extra = f" | {detail}" if detail else ""
        log_device_event(
            db,
            method=method,
            device_id=device_id,
            result_code="DUPLICATE_ATTENDANCE",
            detail=(
                f"student_id={student.id} ({student.name}) sudah absen via {existing.method} "
                f"pada {existing.checked_in_at}{extra}"
            ),
        )
        return AttendanceResponse(
            ok=False,
            code="DUPLICATE_ATTENDANCE",
            message=f"{student.name} sudah absen hari ini via {existing.method}",
            confidence=conf_rounded,
            accuracy_percent=acc_percent,
            cosine_similarity=cos_rounded,
            distance=dist_rounded,
            attendance=_build_record_out(existing, student),
            hardware_feedback=HardwareFeedback(led="red", buzzer="duplicate"),
            detail=detail,
        )

    new_log = AttendanceLog(
        student_id=student.id,
        attendance_date=today,
        checked_in_at=now_iso,
        method=method,
        confidence=conf_rounded,
        device_id=device_id,
        status="PRESENT",
    )
    db.add(new_log)
    try:
        db.commit()
        db.refresh(new_log)
    except IntegrityError:
        db.rollback()
        existing = db.execute(
            select(AttendanceLog).where(
                AttendanceLog.student_id == student.id,
                AttendanceLog.attendance_date == today,
            )
        ).scalar_one()
        log_device_event(
            db,
            method=method,
            device_id=device_id,
            result_code="DUPLICATE_ATTENDANCE",
            detail=f"race-condition duplicate student_id={student.id}",
        )
        return AttendanceResponse(
            ok=False,
            code="DUPLICATE_ATTENDANCE",
            message=f"{student.name} sudah absen hari ini via {existing.method}",
            confidence=conf_rounded,
            accuracy_percent=acc_percent,
            cosine_similarity=cos_rounded,
            distance=dist_rounded,
            attendance=_build_record_out(existing, student),
            hardware_feedback=HardwareFeedback(led="red", buzzer="duplicate"),
            detail=detail,
        )

    return AttendanceResponse(
        ok=True,
        code="SUCCESS",
        message="Absensi berhasil dicatat",
        confidence=conf_rounded,
        accuracy_percent=acc_percent,
        cosine_similarity=cos_rounded,
        distance=dist_rounded,
        attendance=_build_record_out(new_log, student),
        hardware_feedback=HardwareFeedback(led="green", buzzer="success"),
        detail=detail,
    )


def process_rfid_attendance(
    db: Session,
    *,
    rfid_uid: str,
    device_id: str,
) -> AttendanceResponse:
    student = db.execute(
        select(Student).where(
            Student.rfid_uid == rfid_uid,
            Student.is_active.is_(True),
        )
    ).scalar_one_or_none()

    if student is None:
        rfid_cache.set_last(rfid_uid=rfid_uid, device_id=device_id)
        log_device_event(
            db,
            method="RFID",
            device_id=device_id,
            result_code="UNREGISTERED_CARD",
            detail=f"uid={rfid_uid}",
        )
        return AttendanceResponse(
            ok=False,
            code="UNREGISTERED_CARD",
            message="Kartu RFID belum terdaftar",
            attendance=None,
            hardware_feedback=HardwareFeedback(led="red", buzzer="error"),
            detail=f"UID {rfid_uid} disimpan ke cache last-unregistered",
        )

    return record_student_attendance(
        db,
        student=student,
        method="RFID",
        device_id=device_id,
        confidence=None,
    )
