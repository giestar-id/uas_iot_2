from __future__ import annotations

import asyncio
from typing import Any

from fastapi import APIRouter, Body, Depends, HTTPException, Query
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.database import get_db
from app.ml.classifier import face_classifier
from app.ml.embedder import MODEL_VERSION
from app.ml.runtime import run_ml_task
from app.ml.trainer import TrainingError, train_svm_from_db
from app.models import FaceSample, Student
from app.schemas import MlStatusOut, MlTrainRequest, MlTrainResponse

router = APIRouter(prefix="/ml", tags=["Machine Learning"])


@router.post("/train", response_model=MlTrainResponse)
async def train_ml_model(
    source_query: str | None = Query(default=None, alias="source"),
    test_size_query: float | None = Query(default=None, alias="test_size", ge=0.10, le=0.50),
    c_param_query: float | None = Query(default=None, alias="c_param", ge=0.05, le=100.0),
    payload: MlTrainRequest | None = Body(default=None),
    db: Session = Depends(get_db),
) -> MlTrainResponse:
    source_filter = source_query or (payload.source if payload else None)
    test_size = test_size_query if test_size_query is not None else (payload.test_size if payload else None)
    c_param = c_param_query if c_param_query is not None else (payload.c_param if payload else None)

    try:
        summary = await run_ml_task(
            train_svm_from_db,
            db=db,
            source_filter=source_filter,
            test_size=test_size,
            c_param=c_param,
        )
    except TrainingError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    return MlTrainResponse(
        ok=True,
        message=(
            f"Model SVM tunggal (split {summary.train_ratio_percent:.0f}/{summary.test_ratio_percent:.0f}, "
            f"label student_id) berhasil dilatih untuk {summary.num_classes} siswa "
            f"(Akurasi Test: {summary.test_accuracy * 100:.2f}%)"
        ),
        num_classes=summary.num_classes,
        total_samples=summary.total_samples,
        train_samples=summary.train_samples,
        test_samples=summary.test_samples,
        train_ratio_percent=summary.train_ratio_percent,
        test_ratio_percent=summary.test_ratio_percent,
        test_accuracy=summary.test_accuracy,
        cv_accuracy=summary.test_accuracy,
        macro_precision=summary.macro_precision,
        macro_recall=summary.macro_recall,
        macro_f1=summary.macro_f1,
        c_param=summary.c_param,
        label_mode=summary.label_mode,
        source_filter=summary.source_filter,
        trained_at=summary.trained_at,
        student_ids=summary.student_ids,
    )


def _query_ml_status(db: Session) -> MlStatusOut:
    cfg = get_settings()
    is_ready = face_classifier.ensure_loaded()
    meta = face_classifier.metadata if is_ready else {}

    grouped_counts = db.execute(
        select(FaceSample.student_id, func.count(FaceSample.id))
        .join(Student, FaceSample.student_id == Student.id)
        .where(Student.is_active.is_(True))
        .group_by(FaceSample.student_id)
    ).all()

    eligible_students_count = sum(1 for _sid, cnt in grouped_counts if cnt >= 2)
    total_stored_embeddings = sum(int(cnt) for _sid, cnt in grouped_counts)

    test_acc = meta.get("test_accuracy")
    return MlStatusOut(
        is_ready=is_ready,
        model_version=meta.get("model_version", MODEL_VERSION),
        label_mode=meta.get("label_mode", "DIRECT_STUDENT_ID"),
        num_classes=int(meta.get("num_classes", 0)),
        total_samples=int(meta.get("total_samples", 0)),
        train_samples=int(meta.get("train_samples", 0)),
        test_samples=int(meta.get("test_samples", 0)),
        train_ratio_percent=float(meta.get("train_ratio_percent", 80.0)),
        test_ratio_percent=float(meta.get("test_ratio_percent", 20.0)),
        trained_at=meta.get("trained_at"),
        test_accuracy=test_acc,
        cv_accuracy=meta.get("cv_accuracy", test_acc),
        macro_precision=meta.get("macro_precision"),
        macro_recall=meta.get("macro_recall"),
        macro_f1=meta.get("macro_f1"),
        c_param=float(meta.get("c_param", cfg.svm_c)),
        source_filter=meta.get("source_filter"),
        confidence_threshold=cfg.confidence_threshold,
        max_embedding_distance=cfg.max_embedding_distance,
        eligible_students_count=eligible_students_count,
        total_stored_embeddings=total_stored_embeddings,
    )


@router.get("/status", response_model=MlStatusOut)
async def get_ml_status(db: Session = Depends(get_db)) -> MlStatusOut:
    return await asyncio.to_thread(_query_ml_status, db)


@router.get("/evaluation")
async def get_ml_evaluation() -> dict[str, Any]:
    """Mengembalikan hasil evaluasi lengkap (split 80/20, confusion matrix, cleansing, PCA/K-Means)."""
    is_ready = await asyncio.to_thread(face_classifier.ensure_loaded)
    ev = face_classifier.evaluation if is_ready else None
    if not is_ready or ev is None:
        return {
            "is_ready": False,
            "message": "Model SVM belum dilatih. Tekan 'Latih Model (Split 80/20)' terlebih dahulu.",
        }
    return {
        "is_ready": True,
        **ev,
    }
