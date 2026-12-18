from __future__ import annotations

import time
from pathlib import Path

import cv2
import numpy as np
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

import app.config as config_mod
import app.database as db_mod
from app.main import create_app
from app.ml.classifier import face_classifier
from app.ml.embedder import EMBEDDING_DIM, face_embedder, l2_normalize
from app.models import DeviceEvent, FaceSample
from app.services.esp_live_cache import esp_live_cache
from app.services.last_capture import last_face_photo_cache
from app.services.rfid_cache import rfid_cache


def _make_jpeg_bytes(color_bgr: tuple[int, int, int]) -> bytes:
    img = np.zeros((240, 320, 3), dtype=np.uint8)
    img[:, :] = color_bgr
    ok, buf = cv2.imencode(".jpg", img)
    assert ok
    return buf.tobytes()


@pytest.fixture()
def isolated_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Creates an isolated SQLite DB, dataset dir, and models dir for each test."""
    db_file = tmp_path / "attendance.db"
    dataset_dir = tmp_path / "dataset"
    models_dir = tmp_path / "models"
    export_dataset_dir = tmp_path / "exported_dataset"

    monkeypatch.setenv("DATABASE_PATH", str(db_file))
    monkeypatch.setenv("DATASET_DIR", str(dataset_dir))
    monkeypatch.setenv("MODELS_DIR", str(models_dir))
    monkeypatch.setenv("EXPORT_DATASET_DIR", str(export_dataset_dir))
    monkeypatch.setenv("SAVE_FACE_IMAGES", "true")
    monkeypatch.setenv("CONFIDENCE_THRESHOLD", "0.70")
    monkeypatch.setenv("MAX_EMBEDDING_DISTANCE", "0.78")
    monkeypatch.setenv("API_KEY", "")
    monkeypatch.setenv("PRELOAD_ML_ON_STARTUP", "false")
    monkeypatch.setenv("ESP_STREAM_URL", "")
    monkeypatch.setenv("ESP_AUTO_PULL_PORT81", "false")

    config_mod.get_settings.cache_clear()
    rfid_cache.clear()
    esp_live_cache.clear()
    last_face_photo_cache.clear()
    face_classifier.reset()

    test_engine = db_mod._build_engine(db_file)
    test_session_local = db_mod.sessionmaker(
        autocommit=False, autoflush=False, bind=test_engine, class_=db_mod.Session
    )
    monkeypatch.setattr(db_mod, "engine", test_engine)
    monkeypatch.setattr(db_mod, "SessionLocal", test_session_local)

    db_mod.init_db(test_engine)

    app = create_app()
    with TestClient(app) as client:
        yield {
            "client": client,
            "session_factory": test_session_local,
            "models_dir": models_dir,
            "dataset_dir": dataset_dir,
            "export_dataset_dir": export_dataset_dir,
        }

    test_engine.dispose()
    config_mod.get_settings.cache_clear()
    face_classifier.reset()
    rfid_cache.clear()
    esp_live_cache.clear()
    last_face_photo_cache.clear()


def _build_deterministic_clusters() -> dict[str, np.ndarray]:
    rng = np.random.default_rng(2026)
    base_vectors = {
        "alice": l2_normalize(rng.normal(size=EMBEDDING_DIM)),
        "budi": l2_normalize(rng.normal(size=EMBEDDING_DIM)),
        "citra": l2_normalize(rng.normal(size=EMBEDDING_DIM)),
        "stranger": l2_normalize(rng.normal(size=EMBEDDING_DIM)),
    }
    return base_vectors


def test_full_phase1_acceptance_flow(isolated_env, monkeypatch: pytest.MonkeyPatch):
    client: TestClient = isolated_env["client"]
    session_factory = isolated_env["session_factory"]
    models_dir: Path = isolated_env["models_dir"]

    # 1. Health check before training
    health = client.get("/api/v1/health")
    assert health.status_code == 200
    h_data = health.json()
    assert h_data["status"] == "ok"
    assert h_data["database_ok"] is True
    assert h_data["ml_ready"] is False

    # 2. Register 3 students with RFID UIDs (including lowercase/colon normalization)
    students_payload = [
        {"nis": "244110601001", "name": "Alice Pratama", "class_name": "TI-A", "rfid_uid": "a1:b2:c3:d4"},
        {"nis": "244110601002", "name": "Budi Santoso", "class_name": "TI-A", "rfid_uid": "11 22 33 44"},
        {"nis": "244110601003", "name": "Citra Lestari", "class_name": "TI-B", "rfid_uid": "99887766"},
    ]
    created_students = []
    for item in students_payload:
        resp = client.post("/api/v1/students", json=item)
        assert resp.status_code == 201, resp.text
        created_students.append(resp.json())

    assert created_students[0]["rfid_uid"] == "A1B2C3D4"
    assert created_students[1]["rfid_uid"] == "11223344"

    # Duplicate NIS rejected
    dup_nis = client.post("/api/v1/students", json=students_payload[0])
    assert dup_nis.status_code == 409

    # 3. Mock embedder to produce well-separated 512-d unit vectors keyed by image color,
    #    and return None for black frames (simulating NO_FACE_DETECTED).
    clusters = _build_deterministic_clusters()
    rng = np.random.default_rng(77)

    def fake_extract_embedding(image_bytes: bytes):
        arr = np.frombuffer(image_bytes, dtype=np.uint8)
        img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        if img is None:
            from app.ml.detector import InvalidImageError
            raise InvalidImageError("Corrupt image")
        mean_bgr = img.mean(axis=(0, 1))
        if mean_bgr.max() < 20:
            return None, None
        # Map dominant BGR channel to identity
        b, g, r = mean_bgr
        if r > 180 and g < 80 and b < 80:
            key = "alice"
        elif g > 180 and r < 80 and b < 80:
            key = "budi"
        elif b > 180 and r < 80 and g < 80:
            key = "citra"
        else:
            key = "stranger"
        noise = rng.normal(scale=0.015, size=EMBEDDING_DIM).astype(np.float32)
        return l2_normalize(clusters[key] + noise), 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", fake_extract_embedding)

    img_alice = _make_jpeg_bytes((10, 10, 230))     # Red -> Alice
    img_budi = _make_jpeg_bytes((10, 230, 10))      # Green -> Budi
    img_citra = _make_jpeg_bytes((230, 10, 10))     # Blue -> Citra
    img_stranger = _make_jpeg_bytes((220, 220, 220))  # White -> Stranger
    img_blank = _make_jpeg_bytes((0, 0, 0))         # Black -> No face

    # Upload 6 face samples per student -> stored as 512-d float32 BLOB in SQLite
    for student, jpeg_data in [
        (created_students[0], img_alice),
        (created_students[1], img_budi),
        (created_students[2], img_citra),
    ]:
        files = [
            ("images", (f"sample_{i}.jpg", jpeg_data, "image/jpeg"))
            for i in range(6)
        ]
        up = client.post(
            f"/api/v1/students/{student['id']}/faces",
            files=files,
            data={"source": "WEBCAM"},
        )
        assert up.status_code == 200, up.text
        up_json = up.json()
        assert up_json["ok"] is True
        assert up_json["saved_count"] == 6
        assert up_json["failed_count"] == 0

    # Blank image rejected as NO_FACE_DETECTED
    up_blank = client.post(
        f"/api/v1/students/{created_students[0]['id']}/faces",
        files=[("images", ("blank.jpg", img_blank, "image/jpeg"))],
        data={"source": "WEBCAM"},
    )
    assert up_blank.status_code == 200
    assert up_blank.json()["saved_count"] == 0
    assert up_blank.json()["results"][0]["code"] == "NO_FACE_DETECTED"

    # Verify SQLite stores exact 2048-byte (512 * float32) embeddings
    with session_factory() as db:
        samples = db.execute(select(FaceSample)).scalars().all()
        assert len(samples) == 18
        for s in samples:
            assert s.embedding_dim == 512
            assert len(s.embedding) == 512 * 4
            vec = np.frombuffer(s.embedding, dtype=np.float32)
            assert abs(float(np.linalg.norm(vec)) - 1.0) < 1e-4

    # 4. Train SVM directly from SQLite embeddings (Split 80/20 + direct student_id label)
    train_resp = client.post("/api/v1/ml/train")
    assert train_resp.status_code == 200, train_resp.text
    t_data = train_resp.json()
    assert t_data["ok"] is True
    assert t_data["num_classes"] == 3
    assert t_data["total_samples"] == 18
    assert t_data["label_mode"] == "DIRECT_STUDENT_ID"
    assert t_data["train_samples"] + t_data["test_samples"] == 18
    assert t_data["test_accuracy"] == 1.0

    # Model artifacts exist in data/models (WITHOUT label_encoder.joblib)
    assert (models_dir / "svm_model.joblib").exists()
    assert not (models_dir / "label_encoder.joblib").exists()
    assert (models_dir / "class_centroids.joblib").exists()
    assert (models_dir / "metadata.json").exists()
    assert (models_dir / "evaluation.json").exists()

    # Synced dataset folder exists with exact matching files
    export_dir: Path = isolated_env["export_dataset_dir"]
    assert (export_dir / "dataset_vektor_wajah.csv").exists()
    assert (export_dir / "dataset_vektor_wajah.xlsx").exists()
    assert (export_dir / "embeddings_dataset.npz").exists()
    assert (export_dir / "dataset_manifest.json").exists()

    ml_status = client.get("/api/v1/ml/status").json()
    assert ml_status["is_ready"] is True
    assert ml_status["num_classes"] == 3
    assert ml_status["label_mode"] == "DIRECT_STUDENT_ID"

    ml_eval = client.get("/api/v1/ml/evaluation").json()
    assert ml_eval["is_ready"] is True
    assert ml_eval["algorithm"]["label_mode"] == "DIRECT_STUDENT_ID"
    assert ml_eval["attributes"]["count"] == 512
    assert len(ml_eval["confusion_matrix"]) == 3
    assert ml_eval["metrics"]["test_accuracy"] == 1.0

    # 5. Face attendance via raw image/jpeg (ESP32-S3-CAM format) -> Alice SUCCESS
    face_alice = client.post(
        "/api/v1/attendance/face",
        content=img_alice,
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert face_alice.status_code == 200
    fa_data = face_alice.json()
    assert fa_data["ok"] is True
    assert fa_data["code"] == "SUCCESS"
    assert fa_data["confidence"] is not None and fa_data["confidence"] >= 0.70
    assert fa_data["accuracy_percent"] is not None and fa_data["accuracy_percent"] >= 70.0
    assert fa_data["cosine_similarity"] is not None
    assert fa_data["distance"] is not None and fa_data["distance"] <= 0.78
    assert fa_data["processing_ms"] is not None and fa_data["processing_ms"] >= 0.0
    assert fa_data["attendance"]["name"] == "Alice Pratama"
    assert fa_data["attendance"]["method"] == "FACE"
    assert fa_data["hardware_feedback"] == {"led": "green", "buzzer": "success"}

    # 5b. Last submitted photo endpoints return exact JPEG + metadata
    photo_meta = client.get("/api/v1/attendance/last-photo/meta").json()
    assert photo_meta["has_photo"] is True
    assert photo_meta["capture_id"] >= 1
    assert photo_meta["ok"] is True
    assert photo_meta["student_name"] == "Alice Pratama"
    photo_img = client.get("/api/v1/attendance/last-photo")
    assert photo_img.status_code == 200
    assert photo_img.content == img_alice

    # 6. Cross-method anti-duplication: Alice (checked in via FACE) tries RFID -> DUPLICATE
    dup_rfid_alice = client.post(
        "/api/v1/attendance/rfid",
        json={"rfid_uid": "A1B2C3D4", "device_id": "esp32s3-cam-1"},
    )
    assert dup_rfid_alice.status_code == 200
    dra = dup_rfid_alice.json()
    assert dra["ok"] is False
    assert dra["code"] == "DUPLICATE_ATTENDANCE"
    assert "FACE" in dra["message"]
    assert dra["hardware_feedback"] == {"led": "red", "buzzer": "duplicate"}

    # 7. RFID attendance for Budi -> SUCCESS (and check latency < 300ms)
    t0 = time.perf_counter()
    rfid_budi = client.post(
        "/api/v1/attendance/rfid",
        json={"rfid_uid": "11223344", "device_id": "laptop-rfid-sim-1"},
    )
    rfid_ms = (time.perf_counter() - t0) * 1000.0
    assert rfid_ms < 300.0
    assert rfid_budi.status_code == 200
    rb = rfid_budi.json()
    assert rb["ok"] is True
    assert rb["code"] == "SUCCESS"
    assert rb["attendance"]["name"] == "Budi Santoso"
    assert rb["attendance"]["method"] == "RFID"
    assert rb["hardware_feedback"] == {"led": "green", "buzzer": "success"}

    # 8. Cross-method anti-duplication reverse: Budi (checked in via RFID) tries FACE (multipart) -> DUPLICATE
    dup_face_budi = client.post(
        "/api/v1/attendance/face",
        files={"image": ("frame.jpg", img_budi, "image/jpeg")},
        data={"device_id": "laptop-webcam-1"},
    )
    assert dup_face_budi.status_code == 200
    dfb = dup_face_budi.json()
    assert dfb["ok"] is False
    assert dfb["code"] == "DUPLICATE_ATTENDANCE"
    assert "RFID" in dfb["message"]
    assert dfb["hardware_feedback"] == {"led": "red", "buzzer": "duplicate"}

    # 9. Unknown face rejected with UNKNOWN_FACE & led=red
    unknown_face = client.post(
        "/api/v1/attendance/face",
        content=img_stranger,
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert unknown_face.status_code == 200
    uf = unknown_face.json()
    assert uf["ok"] is False
    assert uf["code"] == "UNKNOWN_FACE"
    assert uf["confidence"] is not None
    assert uf["accuracy_percent"] is not None
    assert uf["cosine_similarity"] is not None
    assert uf["distance"] is not None
    assert uf["processing_ms"] is not None
    assert uf["attendance"] is None
    assert uf["hardware_feedback"] == {"led": "red", "buzzer": "error"}

    # 10. No face detected
    no_face = client.post(
        "/api/v1/attendance/face",
        content=img_blank,
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert no_face.status_code == 200
    assert no_face.json()["code"] == "NO_FACE_DETECTED"

    # 11. Unregistered RFID card -> UNREGISTERED_CARD + cached in /rfid/last-unregistered
    unreg = client.post(
        "/api/v1/attendance/rfid",
        json={"rfid_uid": "de:ad:be:ef", "device_id": "esp32s3-cam-1"},
    )
    assert unreg.status_code == 200
    ur = unreg.json()
    assert ur["ok"] is False
    assert ur["code"] == "UNREGISTERED_CARD"
    assert ur["hardware_feedback"] == {"led": "red", "buzzer": "error"}

    last_uid = client.get("/api/v1/rfid/last-unregistered").json()
    assert last_uid["rfid_uid"] == "DEADBEEF"
    assert last_uid["device_id"] == "esp32s3-cam-1"

    # 12. Summary, filtered list, CSV export, and audit events
    summary = client.get("/api/v1/attendance/summary").json()
    assert summary["total_students"] == 3
    assert summary["present_count"] == 2
    assert summary["absent_count"] == 1
    assert summary["face_count"] == 1
    assert summary["rfid_count"] == 1

    face_only = client.get("/api/v1/attendance", params={"method": "FACE"}).json()
    assert len(face_only) == 1
    assert face_only[0]["name"] == "Alice Pratama"

    csv_resp = client.get("/api/v1/attendance/export")
    assert csv_resp.status_code == 200
    assert "text/csv" in csv_resp.headers["content-type"]
    assert "Alice Pratama" in csv_resp.text
    assert "Budi Santoso" in csv_resp.text

    with session_factory() as db:
        events = db.execute(select(DeviceEvent)).scalars().all()
        codes = {ev.result_code for ev in events}
        assert "DUPLICATE_ATTENDANCE" in codes
        assert "UNKNOWN_FACE" in codes
        assert "NO_FACE_DETECTED" in codes
        assert "UNREGISTERED_CARD" in codes


def test_real_mtcnn_and_facenet_runtime_smoke():
    """Verifies real PyTorch/MTCNN/InceptionResnetV1 model loads cleanly on CPU."""
    from app.ml.detector import face_detector

    blank = _make_jpeg_bytes((30, 30, 30))
    tensor, prob = face_detector.detect_face_tensor(blank)
    assert tensor is None
    assert prob is None

    # Verify FaceNet InceptionResnetV1 loads weights & produces 512-d output for a 160x160 tensor
    import torch

    resnet, device = face_embedder._ensure_loaded()
    dummy = torch.zeros((1, 3, 160, 160), device=device)
    t0 = time.perf_counter()
    with torch.no_grad():
        out = resnet(dummy).squeeze(0).cpu().numpy()
    elapsed_ms = (time.perf_counter() - t0) * 1000.0

    vec = l2_normalize(out)
    assert vec.shape == (512,)
    assert abs(float(np.linalg.norm(vec)) - 1.0) < 1e-4
    assert elapsed_ms < 3000.0


def test_two_students_two_samples_each_does_not_invert_labels(
    isolated_env, monkeypatch: pytest.MonkeyPatch
):
    """Regression test: 2 classes x 2 samples must never invert predictions."""
    client: TestClient = isolated_env["client"]
    s1 = client.post(
        "/api/v1/students",
        json={"nis": "1001", "name": "Siswa Satu", "class_name": "X-1"},
    ).json()
    s2 = client.post(
        "/api/v1/students",
        json={"nis": "1002", "name": "Siswa Dua", "class_name": "X-2"},
    ).json()

    clusters = _build_deterministic_clusters()

    def fake_extract(image_bytes: bytes):
        arr = np.frombuffer(image_bytes, dtype=np.uint8)
        img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        mean_bgr = img.mean(axis=(0, 1))
        key = "alice" if mean_bgr[2] > 150 else "budi"
        return clusters[key], 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", fake_extract)

    img_1 = _make_jpeg_bytes((10, 10, 230))
    img_2 = _make_jpeg_bytes((10, 230, 10))

    for student, img_data in [(s1, img_1), (s2, img_2)]:
        up = client.post(
            f"/api/v1/students/{student['id']}/faces",
            files=[
                ("images", ("a.jpg", img_data, "image/jpeg")),
                ("images", ("b.jpg", img_data, "image/jpeg")),
            ],
            data={"source": "FLUTTER"},
        )
        assert up.status_code == 200
        assert up.json()["saved_count"] == 2

    tr = client.post("/api/v1/ml/train")
    assert tr.status_code == 200, tr.text

    res1 = client.post(
        "/api/v1/attendance/face",
        files={"image": ("probe1.jpg", img_1, "image/jpeg")},
    ).json()
    assert res1["ok"] is True, res1
    assert res1["attendance"]["student_id"] == s1["id"]

    res2 = client.post(
        "/api/v1/attendance/face",
        files={"image": ("probe2.jpg", img_2, "image/jpeg")},
    ).json()
    assert res2["ok"] is True, res2
    assert res2["attendance"]["student_id"] == s2["id"]


def test_async_non_blocking_health_during_ml_inference(
    isolated_env, monkeypatch: pytest.MonkeyPatch
):
    """Ensures /health does not freeze while ML inference runs in the ML worker pool."""
    import asyncio
    import httpx

    app = isolated_env["client"].app
    clusters = _build_deterministic_clusters()

    # Seed classifier as ready with minimal 2 students
    client: TestClient = isolated_env["client"]
    s1 = client.post(
        "/api/v1/students",
        json={"nis": "2001", "name": "Async Satu", "class_name": "X-1"},
    ).json()
    s2 = client.post(
        "/api/v1/students",
        json={"nis": "2002", "name": "Async Dua", "class_name": "X-2"},
    ).json()

    def fast_extract(image_bytes: bytes):
        arr = np.frombuffer(image_bytes, dtype=np.uint8)
        img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        key = "alice" if img.mean(axis=(0, 1))[2] > 150 else "budi"
        return clusters[key], 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", fast_extract)
    img_1 = _make_jpeg_bytes((10, 10, 230))
    img_2 = _make_jpeg_bytes((10, 230, 10))
    for st, im in [(s1, img_1), (s2, img_2)]:
        client.post(
            f"/api/v1/students/{st['id']}/faces",
            files=[("images", ("1.jpg", im, "image/jpeg")), ("images", ("2.jpg", im, "image/jpeg"))],
        )
    assert client.post("/api/v1/ml/train").status_code == 200

    # Simulate a slow 250ms ML extraction in worker thread
    def slow_extract(image_bytes: bytes):
        time.sleep(0.25)
        return clusters["alice"], 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", slow_extract)

    async def _run_concurrent():
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as ac:
            face_task = asyncio.create_task(
                ac.post(
                    "/api/v1/attendance/face",
                    content=img_1,
                    headers={"Content-Type": "image/jpeg"},
                )
            )
            await asyncio.sleep(0.03)
            t0 = time.perf_counter()
            health_resp = await ac.get("/api/v1/health")
            health_ms = (time.perf_counter() - t0) * 1000.0
            face_resp = await face_task
            return health_resp.status_code, health_ms, face_resp.json()

    status_code, health_ms, face_json = asyncio.run(_run_concurrent())
    assert status_code == 200
    assert health_ms < 150.0, f"Event loop blocked! /health took {health_ms:.1f} ms"
    assert face_json["ok"] is True


def test_lookalike_stranger_rejected_as_unknown_face(
    isolated_env, monkeypatch: pytest.MonkeyPatch
):
    """A stranger partially similar (cosine ~0.60, distance ~0.89) must be rejected."""
    client: TestClient = isolated_env["client"]
    s1 = client.post(
        "/api/v1/students",
        json={"nis": "3001", "name": "Siswa A", "class_name": "X-1"},
    ).json()
    s2 = client.post(
        "/api/v1/students",
        json={"nis": "3002", "name": "Siswa B", "class_name": "X-2"},
    ).json()

    clusters = _build_deterministic_clusters()
    # Construct a lookalike vector with cosine ~0.60 to alice (distance ~0.89)
    ortho = clusters["stranger"] - np.dot(clusters["stranger"], clusters["alice"]) * clusters["alice"]
    ortho = l2_normalize(ortho)
    lookalike = l2_normalize(0.60 * clusters["alice"] + 0.80 * ortho)

    def extract_mock(image_bytes: bytes):
        arr = np.frombuffer(image_bytes, dtype=np.uint8)
        img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        b, g, r = img.mean(axis=(0, 1))
        if r > 180 and g < 80:
            return clusters["alice"], 0.99
        if g > 180 and r < 80:
            return clusters["budi"], 0.99
        return lookalike, 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", extract_mock)

    img_a = _make_jpeg_bytes((10, 10, 230))
    img_b = _make_jpeg_bytes((10, 230, 10))
    img_lookalike = _make_jpeg_bytes((220, 220, 220))

    for st, im in [(s1, img_a), (s2, img_b)]:
        client.post(
            f"/api/v1/students/{st['id']}/faces",
            files=[("images", ("1.jpg", im, "image/jpeg")), ("images", ("2.jpg", im, "image/jpeg"))],
        )
    assert client.post("/api/v1/ml/train").status_code == 200

    # Real Siswa A accepted
    ok_resp = client.post(
        "/api/v1/attendance/face",
        content=img_a,
        headers={"Content-Type": "image/jpeg"},
    ).json()
    assert ok_resp["ok"] is True
    assert ok_resp["attendance"]["student_id"] == s1["id"]

    # Lookalike stranger strictly rejected as UNKNOWN_FACE
    rej_resp = client.post(
        "/api/v1/attendance/face",
        content=img_lookalike,
        headers={"Content-Type": "image/jpeg"},
    ).json()
    assert rej_resp["ok"] is False
    assert rej_resp["code"] == "UNKNOWN_FACE"
    assert rej_resp["hardware_feedback"]["led"] == "red"


def test_attendance_endpoints_always_return_hardware_feedback_on_failure(isolated_env):
    """Every failure path on /attendance/face & /attendance/rfid returns LED + buzzer feedback."""
    client: TestClient = isolated_env["client"]

    # 1. Empty image body -> INVALID_IMAGE + red/error
    empty_face = client.post(
        "/api/v1/attendance/face",
        content=b"",
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert empty_face.status_code == 200
    ef = empty_face.json()
    assert ef["ok"] is False
    assert ef["code"] == "INVALID_IMAGE"
    assert ef["hardware_feedback"] == {"led": "red", "buzzer": "error"}

    # 2. Model not ready -> MODEL_NOT_READY + red/error
    not_ready = client.post(
        "/api/v1/attendance/face",
        content=_make_jpeg_bytes((100, 100, 100)),
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert not_ready.status_code == 200
    nr = not_ready.json()
    assert nr["ok"] is False
    assert nr["code"] == "MODEL_NOT_READY"
    assert nr["hardware_feedback"] == {"led": "red", "buzzer": "error"}

    # 3. Invalid RFID payload (empty UID) -> INVALID_REQUEST + red/error
    bad_rfid = client.post(
        "/api/v1/attendance/rfid",
        json={"rfid_uid": "", "device_id": "esp32s3-cam-1"},
    )
    assert bad_rfid.status_code == 200
    br = bad_rfid.json()
    assert br["ok"] is False
    assert br["code"] == "INVALID_REQUEST"
    assert br["hardware_feedback"] == {"led": "red", "buzzer": "error"}


def test_api_key_authentication_modes(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """When API_KEY is set, /health stays open while other endpoints require key via header/Bearer/query."""
    db_file = tmp_path / "auth.db"
    monkeypatch.setenv("DATABASE_PATH", str(db_file))
    monkeypatch.setenv("DATASET_DIR", str(tmp_path / "dataset"))
    monkeypatch.setenv("MODELS_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("EXPORT_DATASET_DIR", str(tmp_path / "exported_dataset"))
    monkeypatch.setenv("API_KEY", "secret-school-key-2026")
    monkeypatch.setenv("PRELOAD_ML_ON_STARTUP", "false")
    monkeypatch.setenv("ESP_STREAM_URL", "")
    monkeypatch.setenv("ESP_AUTO_PULL_PORT81", "false")

    config_mod.get_settings.cache_clear()
    rfid_cache.clear()
    face_classifier.reset()

    eng = db_mod._build_engine(db_file)
    sess = db_mod.sessionmaker(autocommit=False, autoflush=False, bind=eng, class_=db_mod.Session)
    monkeypatch.setattr(db_mod, "engine", eng)
    monkeypatch.setattr(db_mod, "SessionLocal", sess)
    db_mod.init_db(eng)

    with TestClient(create_app()) as c:
        # /health always open
        assert c.get("/api/v1/health").status_code == 200

        # Without key -> 401
        assert c.get("/api/v1/students").status_code == 401
        assert c.get("/api/v1/attendance/summary").status_code == 401

        # Wrong key -> 401
        assert c.get("/api/v1/students", headers={"X-API-Key": "wrong"}).status_code == 401

        # Valid X-API-Key -> 200
        assert c.get("/api/v1/students", headers={"X-API-Key": "secret-school-key-2026"}).status_code == 200

        # Valid Authorization: Bearer -> 200
        assert c.get("/api/v1/ml/status", headers={"Authorization": "Bearer secret-school-key-2026"}).status_code == 200

        # Valid ?api_key= query -> 200
        assert c.get("/api/v1/attendance/summary", params={"api_key": "secret-school-key-2026"}).status_code == 200

    eng.dispose()
    config_mod.get_settings.cache_clear()
    rfid_cache.clear()
    esp_live_cache.clear()
    face_classifier.reset()


def test_esp32_live_camera_endpoints(
    isolated_env, monkeypatch: pytest.MonkeyPatch
):
    """Verifies ESP32 live camera push, status, latest.jpg, and capture endpoints."""
    client: TestClient = isolated_env["client"]

    # Offline before any frame
    st0 = client.get("/api/v1/camera/esp/status").json()
    assert st0["online"] is False
    assert st0["has_frame"] is False
    assert client.get("/api/v1/camera/esp/latest.jpg").status_code == 404

    cap0 = client.post("/api/v1/camera/esp/capture").json()
    assert cap0["ok"] is False
    assert cap0["code"] == "NO_ESP_FRAME"
    assert cap0["hardware_feedback"] == {"led": "red", "buzzer": "error"}

    # Push live JPEG frame
    img_a = _make_jpeg_bytes((10, 10, 230))
    push = client.post(
        "/api/v1/camera/esp/frame",
        content=img_a,
        headers={"Content-Type": "image/jpeg", "X-Device-Id": "esp32s3-cam-1"},
    )
    assert push.status_code == 200
    assert push.json()["frame_id"] == 1

    st1 = client.get("/api/v1/camera/esp/status").json()
    assert st1["online"] is True
    assert st1["has_frame"] is True
    assert st1["frame_id"] == 1

    jpg = client.get("/api/v1/camera/esp/latest.jpg")
    assert jpg.status_code == 200
    assert jpg.content == img_a

    # Train 2 students & validate cached ESP32 frame via /camera/esp/capture
    s1 = client.post("/api/v1/students", json={"nis": "7001", "name": "Live A", "class_name": "X-1"}).json()
    s2 = client.post("/api/v1/students", json={"nis": "7002", "name": "Live B", "class_name": "X-1"}).json()
    clusters = _build_deterministic_clusters()
    img_b = _make_jpeg_bytes((10, 230, 10))

    def fake_extract(image_bytes: bytes):
        arr = np.frombuffer(image_bytes, dtype=np.uint8)
        im = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        key = "alice" if im.mean(axis=(0, 1))[2] > 150 else "budi"
        return clusters[key], 0.99

    monkeypatch.setattr(face_embedder, "extract_embedding", fake_extract)
    for st, im in [(s1, img_a), (s2, img_b)]:
        client.post(
            f"/api/v1/students/{st['id']}/faces",
            files=[("images", ("1.jpg", im, "image/jpeg")), ("images", ("2.jpg", im, "image/jpeg"))],
            data={"source": "ESP32_CAM"},
        )
    assert client.post("/api/v1/ml/train").status_code == 200

    cap1 = client.post("/api/v1/camera/esp/capture").json()
    assert cap1["ok"] is True
    assert cap1["code"] == "SUCCESS"
    assert cap1["attendance"]["student_id"] == s1["id"]
    assert cap1["hardware_feedback"] == {"led": "green", "buzzer": "success"}

    # WebSocket binary push updates frame_id immediately with 0-latency wakeup
    with client.websocket_connect("/api/v1/camera/esp/ws-push?device_id=esp32s3-ws") as ws:
        ws.send_bytes(img_b)
    st_ws = client.get("/api/v1/camera/esp/status").json()
    assert st_ws["frame_id"] >= 2
    assert st_ws["device_id"] == "esp32s3-ws"
    assert "fps" in st_ws

    # Verify normalize_esp_stream_url & /camera/esp/source normalization + disable
    from app.services.esp_live_cache import normalize_esp_stream_url

    assert normalize_esp_stream_url("10.16.24.110") == "http://10.16.24.110:81/stream"
    assert normalize_esp_stream_url("http://10.16.24.110/") == "http://10.16.24.110:81/stream"
    assert normalize_esp_stream_url("") is None
    src_off = client.post("/api/v1/camera/esp/source", json={"stream_url": ""}).json()
    assert src_off["stream_url"] is None



