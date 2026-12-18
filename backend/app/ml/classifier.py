from __future__ import annotations

import json
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import joblib
import numpy as np

from app.config import get_settings
from app.ml.embedder import MODEL_VERSION, l2_normalize


@dataclass
class PredictionResult:
    is_known: bool
    student_id: int | None
    confidence: float
    distance: float
    cosine_similarity: float
    reason: str


class FaceClassifier:
    """
    Linear SVM (direct student_id labels, without LabelEncoder)
    + strict centroid verification for open-set unknown face rejection.
    """

    _SOFTMAX_TEMPERATURE = 0.08

    def __init__(self, models_dir: Path | None = None) -> None:
        self._models_dir = models_dir
        self._lock = threading.RLock()
        self._svm: Any = None
        self._centroids: dict[int, np.ndarray] = {}
        self._metadata: dict[str, Any] = {}
        self._evaluation: dict[str, Any] | None = None

    @property
    def models_dir(self) -> Path:
        return self._models_dir or get_settings().resolved_models_dir

    @property
    def is_ready(self) -> bool:
        with self._lock:
            return self._svm is not None and len(self._centroids) >= 2

    @property
    def metadata(self) -> dict[str, Any]:
        with self._lock:
            return dict(self._metadata)

    @property
    def evaluation(self) -> dict[str, Any] | None:
        with self._lock:
            return dict(self._evaluation) if self._evaluation is not None else None

    def reset(self) -> None:
        with self._lock:
            self._models_dir = None
            self._svm = None
            self._centroids = {}
            self._metadata = {}
            self._evaluation = None

    def load(self, models_dir: Path | None = None) -> bool:
        target_dir = models_dir or self.models_dir
        svm_path = target_dir / "svm_model.joblib"
        centroids_path = target_dir / "class_centroids.joblib"
        meta_path = target_dir / "metadata.json"
        eval_path = target_dir / "evaluation.json"

        if not (svm_path.exists() and centroids_path.exists()):
            self.reset()
            return False

        with self._lock:
            self._models_dir = target_dir
            self._svm = joblib.load(svm_path)
            raw_centroids = joblib.load(centroids_path)
            self._centroids = {
                int(k): l2_normalize(np.asarray(v, dtype=np.float32))
                for k, v in raw_centroids.items()
            }
            if meta_path.exists():
                self._metadata = json.loads(meta_path.read_text(encoding="utf-8"))
            else:
                self._metadata = {
                    "model_version": MODEL_VERSION,
                    "num_classes": len(self._centroids),
                    "label_mode": "DIRECT_STUDENT_ID",
                }
            if eval_path.exists():
                self._evaluation = json.loads(eval_path.read_text(encoding="utf-8"))
            else:
                self._evaluation = None
        return True

    def ensure_loaded(self) -> bool:
        if self.is_ready:
            return True
        return self.load()

    def predict(
        self,
        embedding: np.ndarray,
        confidence_threshold: float | None = None,
        max_embedding_distance: float | None = None,
    ) -> PredictionResult:
        with self._lock:
            if not self.ensure_loaded():
                raise RuntimeError("Model SVM belum dilatih")

            cfg = get_settings()
            conf_thresh = (
                cfg.confidence_threshold
                if confidence_threshold is None
                else confidence_threshold
            )
            dist_thresh = (
                cfg.max_embedding_distance
                if max_embedding_distance is None
                else max_embedding_distance
            )

            vec = l2_normalize(embedding)

            # 1. Prediksi langsung mengembalikan student_id asli (tanpa LabelEncoder)
            svm_student_id = int(self._svm.predict(vec.reshape(1, -1))[0])

            # 2. Hitung jarak Euclidean & cosine similarity ke semua centroid kelas
            student_ids = sorted(self._centroids.keys())
            cosines = np.array(
                [float(np.dot(vec, self._centroids[sid])) for sid in student_ids],
                dtype=np.float64,
            )
            distances = np.array(
                [float(np.linalg.norm(vec - self._centroids[sid])) for sid in student_ids],
                dtype=np.float64,
            )

            # Softmax relatif antar kelas terdaftar
            scaled = (cosines - np.max(cosines)) / self._SOFTMAX_TEMPERATURE
            exp_scores = np.exp(scaled)
            probs = exp_scores / np.sum(exp_scores)

            nearest_pos = int(np.argmin(distances))
            predicted_student_id = student_ids[nearest_pos]
            distance = float(distances[nearest_pos])
            cosine_sim = float(cosines[nearest_pos])
            rel_prob = float(probs[nearest_pos])

            # Batasi confidence oleh cosine similarity absolut agar wajah asing
            # tidak pernah mendapat confidence tinggi hanya karena softmax 2 kelas.
            abs_sim = max(0.0, min(1.0, cosine_sim))
            confidence = min(rel_prob, abs_sim)

            if svm_student_id != predicted_student_id:
                return PredictionResult(
                    is_known=False,
                    student_id=predicted_student_id,
                    confidence=confidence,
                    distance=distance,
                    cosine_similarity=cosine_sim,
                    reason=(
                        f"svm({svm_student_id}) != centroid({predicted_student_id}) "
                        f"(distance={distance:.3f}, cos={cosine_sim:.3f})"
                    ),
                )

            if confidence < conf_thresh:
                return PredictionResult(
                    is_known=False,
                    student_id=predicted_student_id,
                    confidence=confidence,
                    distance=distance,
                    cosine_similarity=cosine_sim,
                    reason=(
                        f"confidence {confidence:.3f} < threshold {conf_thresh:.2f} "
                        f"(distance={distance:.3f}, cos={cosine_sim:.3f})"
                    ),
                )

            if distance > dist_thresh:
                return PredictionResult(
                    is_known=False,
                    student_id=predicted_student_id,
                    confidence=confidence,
                    distance=distance,
                    cosine_similarity=cosine_sim,
                    reason=(
                        f"distance {distance:.3f} > max_distance {dist_thresh:.2f} "
                        f"(confidence={confidence:.3f}, cos={cosine_sim:.3f})"
                    ),
                )

            return PredictionResult(
                is_known=True,
                student_id=predicted_student_id,
                confidence=confidence,
                distance=distance,
                cosine_similarity=cosine_sim,
                reason=f"matched (svm_id={svm_student_id}, cos={cosine_sim:.3f})",
            )


face_classifier = FaceClassifier()
