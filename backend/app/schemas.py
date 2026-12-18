from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

VALID_FACE_SOURCES = {"WEBCAM", "ESP32_CAM", "FLUTTER"}


def normalize_rfid_uid(value: str | None) -> str | None:
    if value is None:
        return None
    cleaned = re.sub(r"[\s:\-]+", "", value).upper()
    return cleaned or None


class HardwareFeedback(BaseModel):
    led: Literal["green", "red"]
    buzzer: Literal["success", "duplicate", "error"]


class AttendanceRecordOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int | None = None
    student_id: int
    nis: str | None = None
    name: str
    class_name: str | None = None
    method: Literal["FACE", "RFID"]
    confidence: float | None = None
    attendance_date: str | None = None
    checked_in_at: str
    device_id: str | None = None
    status: str | None = "PRESENT"


class AttendanceResponse(BaseModel):
    ok: bool
    code: str
    message: str
    confidence: float | None = None
    accuracy_percent: float | None = None
    cosine_similarity: float | None = None
    distance: float | None = None
    processing_ms: float | None = None
    attendance: AttendanceRecordOut | None = None
    hardware_feedback: HardwareFeedback
    detail: str | None = None


class RfidAttendanceRequest(BaseModel):
    rfid_uid: str = Field(..., min_length=2, max_length=64)
    device_id: str = Field(default="esp32s3-cam-1", min_length=1, max_length=64)

    @field_validator("rfid_uid")
    @classmethod
    def validate_uid(cls, value: str) -> str:
        normalized = normalize_rfid_uid(value)
        if not normalized:
            raise ValueError("rfid_uid tidak boleh kosong")
        return normalized


class StudentBase(BaseModel):
    nis: str = Field(..., min_length=1, max_length=64)
    name: str = Field(..., min_length=1, max_length=150)
    class_name: str = Field(..., min_length=1, max_length=64)
    rfid_uid: str | None = Field(default=None, max_length=64)

    @field_validator("nis", "name", "class_name")
    @classmethod
    def strip_text(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("Field tidak boleh kosong")
        return cleaned

    @field_validator("rfid_uid")
    @classmethod
    def clean_rfid(cls, value: str | None) -> str | None:
        return normalize_rfid_uid(value)


class StudentCreate(StudentBase):
    pass


class StudentUpdate(BaseModel):
    nis: str | None = Field(default=None, min_length=1, max_length=64)
    name: str | None = Field(default=None, min_length=1, max_length=150)
    class_name: str | None = Field(default=None, min_length=1, max_length=64)
    rfid_uid: str | None = Field(default=None, max_length=64)
    clear_rfid: bool = False
    is_active: bool | None = None

    @field_validator("nis", "name", "class_name")
    @classmethod
    def strip_optional_text(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("Field tidak boleh kosong")
        return cleaned

    @field_validator("rfid_uid")
    @classmethod
    def clean_rfid(cls, value: str | None) -> str | None:
        return normalize_rfid_uid(value)


class FaceSampleOut(BaseModel):
    id: int
    student_id: int
    embedding_dim: int
    model_version: str
    image_path: str | None = None
    source: str
    created_at: str


class StudentOut(BaseModel):
    id: int
    nis: str
    name: str
    class_name: str
    rfid_uid: str | None = None
    is_active: bool
    has_rfid: bool
    face_sample_count: int
    face_sources: dict[str, int] = Field(default_factory=dict)
    created_at: str
    updated_at: str


class StudentDetailOut(StudentOut):
    face_samples: list[FaceSampleOut] = Field(default_factory=list)


class FaceUploadItemResult(BaseModel):
    filename: str
    ok: bool
    code: str
    message: str
    sample_id: int | None = None
    embedding_dim: int | None = None


class FaceUploadResponse(BaseModel):
    ok: bool
    student_id: int
    source: str
    saved_count: int
    failed_count: int
    total_samples: int
    results: list[FaceUploadItemResult]


class DeleteFaceSamplesResponse(BaseModel):
    ok: bool
    student_id: int
    deleted_count: int
    source: str | None = None


class AttendanceSummaryOut(BaseModel):
    date: str
    total_students: int
    present_count: int
    absent_count: int
    face_count: int
    rfid_count: int
    attendance_rate: float
    recent_logs: list[AttendanceRecordOut] = Field(default_factory=list)


class DeviceEventOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    event_time: str
    method: str
    device_id: str
    result_code: str
    detail: str | None = None


class LastUnregisteredRfidOut(BaseModel):
    rfid_uid: str | None = None
    device_id: str | None = None
    seen_at: str | None = None


class LastFacePhotoMetaOut(BaseModel):
    has_photo: bool
    capture_id: int = 0
    device_id: str | None = None
    captured_at: str | None = None
    ok: bool | None = None
    code: str | None = None
    message: str | None = None
    student_name: str | None = None
    confidence: float | None = None
    detail: str | None = None


class EspCameraFrameAck(BaseModel):
    ok: bool
    frame_id: int
    device_id: str
    updated_at: str
    bytes_received: int


class EspCameraStatusOut(BaseModel):
    online: bool
    has_frame: bool
    frame_id: int
    device_id: str | None = None
    updated_at: str | None = None
    age_seconds: float | None = None
    fps: float = 0.0
    stream_url: str | None = None
    pull_connected: bool = False
    pull_error: str | None = None


class EspCameraSourceRequest(BaseModel):
    stream_url: str = Field(
        default="",
        description="IP atau URL stream ESP32 (misal '10.16.24.110' atau 'http://10.16.24.110:81/stream'; kosongkan untuk mematikan pull)",
    )
    device_id: str = Field(default="esp32s3-cam-1", min_length=1, max_length=64)


class MlTrainRequest(BaseModel):
    source: str | None = None
    test_size: float | None = Field(default=None, ge=0.10, le=0.50)
    c_param: float | None = Field(default=None, ge=0.05, le=100.0)


class MlTrainResponse(BaseModel):
    ok: bool
    message: str
    num_classes: int
    total_samples: int
    train_samples: int = 0
    test_samples: int = 0
    train_ratio_percent: float = 80.0
    test_ratio_percent: float = 20.0
    test_accuracy: float | None = None
    cv_accuracy: float | None = None
    macro_precision: float | None = None
    macro_recall: float | None = None
    macro_f1: float | None = None
    c_param: float = 1.0
    label_mode: str = "DIRECT_STUDENT_ID"
    source_filter: str | None = None
    trained_at: str
    student_ids: list[int] = Field(default_factory=list)


class MlStatusOut(BaseModel):
    is_ready: bool
    model_version: str = "facenet-vggface2"
    label_mode: str = "DIRECT_STUDENT_ID"
    num_classes: int = 0
    total_samples: int = 0
    train_samples: int = 0
    test_samples: int = 0
    train_ratio_percent: float = 80.0
    test_ratio_percent: float = 20.0
    trained_at: str | None = None
    test_accuracy: float | None = None
    cv_accuracy: float | None = None
    macro_precision: float | None = None
    macro_recall: float | None = None
    macro_f1: float | None = None
    c_param: float = 1.0
    source_filter: str | None = None
    confidence_threshold: float
    max_embedding_distance: float
    eligible_students_count: int = 0
    total_stored_embeddings: int = 0


class HealthResponse(BaseModel):
    status: Literal["ok", "degraded"]
    app_name: str
    database_ok: bool
    ml_ready: bool
    total_active_students: int
    total_face_samples: int
    timezone: str
    server_time: str
