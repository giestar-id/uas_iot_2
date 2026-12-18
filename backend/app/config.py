from __future__ import annotations

from datetime import datetime, timedelta, timezone
from functools import lru_cache
from pathlib import Path
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic_settings import BaseSettings, SettingsConfigDict

BACKEND_ROOT = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=str(BACKEND_ROOT / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    app_name: str = "Smart School Attendance System (UAS2)"
    host: str = "0.0.0.0"
    port: int = 8000
    timezone: str = "Asia/Jakarta"

    database_path: str = "data/attendance.db"
    dataset_dir: str = "data/dataset"
    models_dir: str = "data/models"
    export_dataset_dir: str = "../dataset"
    save_face_images: bool = True

    test_size: float = 0.20
    svm_c: float = 1.0
    confidence_threshold: float = 0.70
    max_embedding_distance: float = 0.78

    api_key: str = ""
    preload_ml_on_startup: bool = True
    esp_stream_url: str = ""
    esp_auto_pull_port81: bool = False

    @property
    def resolved_database_path(self) -> Path:
        path = Path(self.database_path)
        return path if path.is_absolute() else (BACKEND_ROOT / path)

    @property
    def resolved_dataset_dir(self) -> Path:
        path = Path(self.dataset_dir)
        return path if path.is_absolute() else (BACKEND_ROOT / path)

    @property
    def resolved_models_dir(self) -> Path:
        path = Path(self.models_dir)
        return path if path.is_absolute() else (BACKEND_ROOT / path)

    @property
    def resolved_export_dataset_dir(self) -> Path | None:
        raw = self.export_dataset_dir.strip()
        if not raw:
            return None
        path = Path(raw)
        return path if path.is_absolute() else (BACKEND_ROOT / path).resolve()

    @property
    def tzinfo(self):
        try:
            return ZoneInfo(self.timezone)
        except ZoneInfoNotFoundError:
            return timezone(timedelta(hours=7))

    def now_local(self) -> datetime:
        return datetime.now(self.tzinfo)

    def today_str(self) -> str:
        return self.now_local().strftime("%Y-%m-%d")

    def iso_now(self) -> str:
        return self.now_local().isoformat(timespec="seconds")


@lru_cache
def get_settings() -> Settings:
    return Settings()
