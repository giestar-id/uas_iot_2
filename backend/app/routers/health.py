from __future__ import annotations

import asyncio

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.database import check_db_health, get_db
from app.ml.classifier import face_classifier
from app.models import FaceSample, Student
from app.schemas import HealthResponse

router = APIRouter(tags=["Health"])


def _query_health(db: Session) -> HealthResponse:
    cfg = get_settings()
    db_ok = check_db_health(db)
    total_active_students = 0
    total_face_samples = 0

    if db_ok:
        total_active_students = (
            db.execute(
                select(func.count(Student.id)).where(Student.is_active.is_(True))
            ).scalar()
            or 0
        )
        total_face_samples = db.execute(select(func.count(FaceSample.id))).scalar() or 0

    ml_ready = face_classifier.ensure_loaded()

    return HealthResponse(
        status="ok" if db_ok else "degraded",
        app_name=cfg.app_name,
        database_ok=db_ok,
        ml_ready=ml_ready,
        total_active_students=int(total_active_students),
        total_face_samples=int(total_face_samples),
        timezone=cfg.timezone,
        server_time=cfg.iso_now(),
    )


@router.get("/health", response_model=HealthResponse)
async def health_check(db: Session = Depends(get_db)) -> HealthResponse:
    return await asyncio.to_thread(_query_health, db)
