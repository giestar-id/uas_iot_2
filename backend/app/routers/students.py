from __future__ import annotations

import asyncio
import shutil
import uuid
from collections import Counter
from pathlib import Path

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, Request, status
from sqlalchemy import func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload
from starlette.datastructures import UploadFile as StarletteUploadFile

from app.config import get_settings
from app.database import get_db
from app.ml.embedder import (
    EMBEDDING_DIM,
    MODEL_VERSION,
    embedding_to_bytes,
    face_embedder,
)
from app.ml.runtime import run_ml_task
from app.models import FaceSample, Student
from app.schemas import (
    VALID_FACE_SOURCES,
    DeleteFaceSamplesResponse,
    FaceSampleOut,
    FaceUploadItemResult,
    FaceUploadResponse,
    StudentCreate,
    StudentDetailOut,
    StudentOut,
    StudentUpdate,
)
from app.services.rfid_cache import rfid_cache

router = APIRouter(prefix="/students", tags=["Students"])


def _serialize_student(student: Student) -> StudentOut:
    sources = Counter(sample.source for sample in student.face_samples)
    return StudentOut(
        id=student.id,
        nis=student.nis,
        name=student.name,
        class_name=student.class_name,
        rfid_uid=student.rfid_uid,
        is_active=student.is_active,
        has_rfid=bool(student.rfid_uid),
        face_sample_count=len(student.face_samples),
        face_sources=dict(sources),
        created_at=student.created_at,
        updated_at=student.updated_at,
    )


def _serialize_student_detail(student: Student) -> StudentDetailOut:
    base = _serialize_student(student)
    samples = [
        FaceSampleOut(
            id=s.id,
            student_id=s.student_id,
            embedding_dim=s.embedding_dim,
            model_version=s.model_version,
            image_path=s.image_path,
            source=s.source,
            created_at=s.created_at,
        )
        for s in student.face_samples
    ]
    return StudentDetailOut(**base.model_dump(), face_samples=samples)


@router.get("", response_model=list[StudentOut])
def list_students(
    search: str | None = Query(default=None),
    class_name: str | None = Query(default=None),
    include_inactive: bool = Query(default=False),
    db: Session = Depends(get_db),
) -> list[StudentOut]:
    stmt = select(Student).options(selectinload(Student.face_samples))
    if not include_inactive:
        stmt = stmt.where(Student.is_active.is_(True))
    if class_name and class_name.strip():
        stmt = stmt.where(Student.class_name == class_name.strip())
    if search and search.strip():
        pattern = f"%{search.strip()}%"
        stmt = stmt.where(
            or_(
                Student.name.ilike(pattern),
                Student.nis.ilike(pattern),
                Student.rfid_uid.ilike(pattern),
            )
        )

    stmt = stmt.order_by(Student.class_name, Student.name)
    students = db.execute(stmt).scalars().all()
    return [_serialize_student(s) for s in students]


@router.get("/{student_id}", response_model=StudentDetailOut)
def get_student(student_id: int, db: Session = Depends(get_db)) -> StudentDetailOut:
    student = db.execute(
        select(Student)
        .options(selectinload(Student.face_samples))
        .where(Student.id == student_id)
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=404, detail="Siswa tidak ditemukan")
    return _serialize_student_detail(student)


@router.post("", response_model=StudentOut, status_code=status.HTTP_201_CREATED)
def create_student(
    payload: StudentCreate,
    db: Session = Depends(get_db),
) -> StudentOut:
    now_iso = get_settings().iso_now()
    student = Student(
        nis=payload.nis,
        name=payload.name,
        class_name=payload.class_name,
        rfid_uid=payload.rfid_uid,
        is_active=True,
        created_at=now_iso,
        updated_at=now_iso,
    )
    db.add(student)
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        err_msg = str(exc.orig).lower()
        if "rfid_uid" in err_msg:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Kartu RFID {payload.rfid_uid} sudah terdaftar pada siswa lain",
            ) from exc
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"NIS {payload.nis} sudah terdaftar",
        ) from exc

    db.refresh(student)
    if student.rfid_uid:
        rfid_cache.clear_if_matches(student.rfid_uid)

    loaded = db.execute(
        select(Student)
        .options(selectinload(Student.face_samples))
        .where(Student.id == student.id)
    ).scalar_one()
    return _serialize_student(loaded)


@router.put("/{student_id}", response_model=StudentOut)
def update_student(
    student_id: int,
    payload: StudentUpdate,
    db: Session = Depends(get_db),
) -> StudentOut:
    student = db.execute(
        select(Student)
        .options(selectinload(Student.face_samples))
        .where(Student.id == student_id)
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=404, detail="Siswa tidak ditemukan")

    if payload.nis is not None:
        student.nis = payload.nis
    if payload.name is not None:
        student.name = payload.name
    if payload.class_name is not None:
        student.class_name = payload.class_name
    if payload.clear_rfid:
        student.rfid_uid = None
    elif payload.rfid_uid is not None:
        student.rfid_uid = payload.rfid_uid
    if payload.is_active is not None:
        student.is_active = payload.is_active

    student.updated_at = get_settings().iso_now()

    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        err_msg = str(exc.orig).lower()
        if "rfid_uid" in err_msg:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Kartu RFID {payload.rfid_uid} sudah dipakai siswa lain",
            ) from exc
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"NIS {payload.nis} sudah dipakai siswa lain",
        ) from exc

    db.refresh(student)
    if student.rfid_uid:
        rfid_cache.clear_if_matches(student.rfid_uid)

    loaded = db.execute(
        select(Student)
        .options(selectinload(Student.face_samples))
        .where(Student.id == student.id)
    ).scalar_one()
    return _serialize_student(loaded)


@router.delete("/{student_id}")
def delete_student(
    student_id: int,
    soft: bool = Query(default=False, description="true untuk nonaktifkan saja, false untuk hapus permanen"),
    db: Session = Depends(get_db),
) -> dict:
    student = db.execute(
        select(Student).where(Student.id == student_id)
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=404, detail="Siswa tidak ditemukan")

    if soft:
        student.is_active = False
        student.updated_at = get_settings().iso_now()
        db.commit()
        return {
            "ok": True,
            "student_id": student_id,
            "mode": "soft",
            "message": "Siswa berhasil dinonaktifkan",
        }

    dataset_subdir = get_settings().resolved_dataset_dir / str(student_id)
    db.delete(student)
    db.commit()

    if dataset_subdir.exists():
        shutil.rmtree(dataset_subdir, ignore_errors=True)

    return {
        "ok": True,
        "student_id": student_id,
        "mode": "hard",
        "message": "Siswa beserta vektor wajahnya berhasil dihapus",
    }


def _write_archive_files(items: list[tuple[Path, bytes]]) -> None:
    for path, content in items:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)


@router.post(
    "/{student_id}/faces",
    response_model=FaceUploadResponse,
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "properties": {
                            "images": {
                                "type": "array",
                                "items": {"type": "string", "format": "binary"},
                                "description": "1 atau lebih foto sampel wajah (JPEG/PNG)",
                            },
                            "source": {
                                "type": "string",
                                "enum": ["WEBCAM", "ESP32_CAM", "FLUTTER"],
                                "default": "FLUTTER",
                            },
                        },
                        "required": ["images"],
                    }
                }
            },
        }
    },
)
async def upload_student_faces(
    student_id: int,
    request: Request,
    background_tasks: BackgroundTasks,
    source_query: str | None = Query(default=None, alias="source"),
    db: Session = Depends(get_db),
) -> FaceUploadResponse:
    """
    Unggah 1 atau beberapa foto wajah secara non-blocking + batched FaceNet inference,
    ekstrak vektor embedding 512-dimensi, lalu simpan ke SQLite (`face_samples`).
    """
    student_exists = await asyncio.to_thread(
        lambda: db.execute(
            select(Student.id).where(Student.id == student_id)
        ).scalar_one_or_none()
    )
    if student_exists is None:
        raise HTTPException(status_code=404, detail="Siswa tidak ditemukan")

    form = await request.form()
    raw_source = source_query or form.get("source") or "FLUTTER"
    source = str(raw_source).strip().upper()
    if source not in VALID_FACE_SOURCES:
        raise HTTPException(
            status_code=422,
            detail=f"source harus salah satu dari {sorted(VALID_FACE_SOURCES)}",
        )

    uploads: list[StarletteUploadFile] = []
    for key, value in form.multi_items():
        if key in {"images", "image", "files", "file"} and isinstance(
            value, StarletteUploadFile
        ):
            uploads.append(value)

    if not uploads:
        raise HTTPException(
            status_code=422,
            detail="Minimal 1 file foto harus diunggah pada field 'images' atau 'image'",
        )

    filenames = [u.filename or "upload.jpg" for u in uploads]
    raw_images = await asyncio.gather(*(u.read() for u in uploads))

    # Jalankan deteksi + batched FaceNet di ML worker pool agar event loop tidak terblokir.
    extracted = await run_ml_task(face_embedder.extract_embeddings_batch, list(raw_images))

    cfg = get_settings()
    student_dataset_dir = cfg.resolved_dataset_dir / str(student_id)
    files_to_archive: list[tuple[Path, bytes]] = []

    def _persist_batch() -> tuple[list[FaceUploadItemResult], int, int, int]:
        results: list[FaceUploadItemResult] = []
        saved_count = 0
        failed_count = 0
        created_samples: list[tuple[int, FaceSample]] = []

        for idx, (embedding, _prob, err_code) in enumerate(extracted):
            filename = filenames[idx]
            image_bytes = raw_images[idx]

            if err_code == "INVALID_IMAGE":
                failed_count += 1
                results.append(
                    FaceUploadItemResult(
                        filename=filename,
                        ok=False,
                        code="INVALID_IMAGE",
                        message="Data gambar tidak valid atau gagal didekode",
                    )
                )
                continue

            if embedding is None or err_code == "NO_FACE_DETECTED":
                failed_count += 1
                results.append(
                    FaceUploadItemResult(
                        filename=filename,
                        ok=False,
                        code="NO_FACE_DETECTED",
                        message="Tidak ada wajah terdeteksi pada foto ini",
                    )
                )
                continue

            saved_rel_path: str | None = None
            if cfg.save_face_images:
                ext = Path(filename).suffix.lower()
                if ext not in {".jpg", ".jpeg", ".png"}:
                    ext = ".jpg"
                img_name = f"{source.lower()}_{uuid.uuid4().hex[:10]}{ext}"
                full_img_path = student_dataset_dir / img_name
                files_to_archive.append((full_img_path, image_bytes))
                saved_rel_path = f"data/dataset/{student_id}/{img_name}"

            sample = FaceSample(
                student_id=student_id,
                embedding=embedding_to_bytes(embedding),
                embedding_dim=EMBEDDING_DIM,
                model_version=MODEL_VERSION,
                image_path=saved_rel_path,
                source=source,
                created_at=cfg.iso_now(),
            )
            db.add(sample)
            created_samples.append((len(results), sample))
            saved_count += 1
            results.append(
                FaceUploadItemResult(
                    filename=filename,
                    ok=True,
                    code="SAVED",
                    message="Vektor embedding 512-d berhasil diekstrak dan disimpan",
                    sample_id=None,
                    embedding_dim=EMBEDDING_DIM,
                )
            )

        if created_samples:
            db.commit()
            for res_idx, sample in created_samples:
                db.refresh(sample)
                results[res_idx].sample_id = sample.id

        total_samples = (
            db.execute(
                select(func.count(FaceSample.id)).where(
                    FaceSample.student_id == student_id
                )
            ).scalar()
            or 0
        )
        return results, saved_count, failed_count, int(total_samples)

    results, saved_count, failed_count, total_samples = await asyncio.to_thread(
        _persist_batch
    )

    if files_to_archive:
        background_tasks.add_task(_write_archive_files, files_to_archive)

    return FaceUploadResponse(
        ok=saved_count > 0,
        student_id=student_id,
        source=source,
        saved_count=saved_count,
        failed_count=failed_count,
        total_samples=total_samples,
        results=results,
    )


@router.delete("/{student_id}/faces", response_model=DeleteFaceSamplesResponse)
def delete_student_faces(
    student_id: int,
    source: str | None = Query(
        default=None,
        description="Opsional filter source: WEBCAM, ESP32_CAM, atau FLUTTER",
    ),
    db: Session = Depends(get_db),
) -> DeleteFaceSamplesResponse:
    student = db.execute(
        select(Student).where(Student.id == student_id)
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=404, detail="Siswa tidak ditemukan")

    stmt = select(FaceSample).where(FaceSample.student_id == student_id)
    normalized_source: str | None = None
    if source and source.strip():
        normalized_source = source.strip().upper()
        if normalized_source not in VALID_FACE_SOURCES:
            raise HTTPException(
                status_code=422,
                detail=f"source harus salah satu dari {sorted(VALID_FACE_SOURCES)}",
            )
        stmt = stmt.where(FaceSample.source == normalized_source)

    samples = db.execute(stmt).scalars().all()
    backend_root = Path(__file__).resolve().parent.parent.parent
    for sample in samples:
        if sample.image_path:
            file_path = backend_root / sample.image_path
            if file_path.exists():
                file_path.unlink(missing_ok=True)
        db.delete(sample)

    db.commit()

    return DeleteFaceSamplesResponse(
        ok=True,
        student_id=student_id,
        deleted_count=len(samples),
        source=normalized_source,
    )
