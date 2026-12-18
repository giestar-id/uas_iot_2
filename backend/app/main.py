from __future__ import annotations

import asyncio
import logging
import secrets
from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.config import get_settings
from app.database import init_db
from app.ml.classifier import face_classifier
from app.ml.embedder import face_embedder
from app.ml.runtime import run_ml_task
from app.routers import attendance, health, ml, students
from app.services.esp_live_cache import esp_live_cache

logger = logging.getLogger("smart_attendance")


def verify_optional_api_key(
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    api_key_query: str | None = Query(default=None, alias="api_key"),
) -> None:
    expected = get_settings().api_key.strip()
    if not expected:
        return

    provided = (x_api_key or "").strip()
    if not provided and authorization:
        auth = authorization.strip()
        if auth.lower().startswith("bearer "):
            provided = auth[7:].strip()
    if not provided and api_key_query:
        provided = api_key_query.strip()

    if not provided or not secrets.compare_digest(provided, expected):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="API key tidak valid atau tidak disertakan (gunakan X-API-Key, Authorization: Bearer, atau ?api_key=)",
        )


async def _background_warmup() -> None:
    try:
        await run_ml_task(face_embedder.warmup)
        logger.info("Background ML warmup complete (MTCNN + FaceNet ready)")
    except asyncio.CancelledError:
        raise
    except Exception as exc:
        logger.warning("Background ML warmup skipped: %s", exc)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    cfg = get_settings()
    init_db()
    face_classifier.load()

    warmup_task: asyncio.Task[None] | None = None
    if cfg.preload_ml_on_startup:
        warmup_task = asyncio.create_task(_background_warmup())

    if cfg.esp_stream_url.strip():
        esp_live_cache.configure_pull_source(
            cfg.esp_stream_url, device_id="esp32s3-cam-1"
        )

    try:
        yield
    finally:
        await esp_live_cache.stop_pull_worker()
        if warmup_task is not None and not warmup_task.done():
            warmup_task.cancel()
            try:
                await warmup_task
            except asyncio.CancelledError:
                pass


def create_app() -> FastAPI:
    cfg = get_settings()
    app = FastAPI(
        title=cfg.app_name,
        version="1.0.0",
        description=(
            "Hardware-agnostic async REST API untuk Smart School Attendance System "
            "(Face Recognition OpenCV+FaceNet+SVM & RFID RC522)."
        ),
        lifespan=lifespan,
    )

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    _hardware_feedback_paths = {
        "/api/v1/attendance/face",
        "/api/v1/attendance/rfid",
        "/api/v1/camera/esp/capture",
    }

    @app.exception_handler(RequestValidationError)
    async def validation_exception_handler(
        request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        if request.url.path.rstrip("/") in _hardware_feedback_paths:
            return JSONResponse(
                status_code=status.HTTP_200_OK,
                content={
                    "ok": False,
                    "code": "INVALID_REQUEST",
                    "message": "Format data absensi tidak valid",
                    "attendance": None,
                    "hardware_feedback": {"led": "red", "buzzer": "error"},
                    "detail": str(exc.errors()),
                },
            )
        return JSONResponse(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            content={"detail": exc.errors()},
        )

    @app.exception_handler(Exception)
    async def unhandled_exception_handler(
        request: Request, exc: Exception
    ) -> JSONResponse:
        logger.exception("Unhandled error on %s: %s", request.url.path, exc)
        if request.url.path.rstrip("/") in _hardware_feedback_paths:
            return JSONResponse(
                status_code=status.HTTP_200_OK,
                content={
                    "ok": False,
                    "code": "SERVER_ERROR",
                    "message": "Terjadi kesalahan pada server saat memproses absensi",
                    "attendance": None,
                    "hardware_feedback": {"led": "red", "buzzer": "error"},
                    "detail": str(exc),
                },
            )
        return JSONResponse(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            content={"detail": "Internal server error"},
        )

    api_deps = [Depends(verify_optional_api_key)]
    app.include_router(health.router, prefix="/api/v1")
    app.include_router(attendance.router, prefix="/api/v1", dependencies=api_deps)
    app.include_router(students.router, prefix="/api/v1", dependencies=api_deps)
    app.include_router(ml.router, prefix="/api/v1", dependencies=api_deps)

    @app.get("/", tags=["Root"])
    def root() -> dict:
        return {
            "app": cfg.app_name,
            "docs": "/docs",
            "health": "/api/v1/health",
        }

    return app


app = create_app()
