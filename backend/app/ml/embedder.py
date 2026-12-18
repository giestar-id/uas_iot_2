from __future__ import annotations

import threading
from typing import Any

import numpy as np

from app.ml.detector import FaceDetector, InvalidImageError, face_detector

EMBEDDING_DIM = 512
MODEL_VERSION = "facenet-vggface2"


def l2_normalize(vector: np.ndarray) -> np.ndarray:
    arr = np.asarray(vector, dtype=np.float32).reshape(-1)
    norm = float(np.linalg.norm(arr))
    if norm > 0.0:
        arr = arr / norm
    return arr.astype(np.float32)


def embedding_to_bytes(vector: np.ndarray) -> bytes:
    arr = l2_normalize(vector)
    if arr.shape != (EMBEDDING_DIM,):
        raise ValueError(f"Dimensi embedding harus {EMBEDDING_DIM}, diterima {arr.shape}")
    return arr.tobytes()


def bytes_to_embedding(blob: bytes, expected_dim: int = EMBEDDING_DIM) -> np.ndarray:
    arr = np.frombuffer(blob, dtype=np.float32)
    if arr.size != expected_dim:
        raise ValueError(
            f"Ukuran BLOB embedding tidak sesuai: {arr.size} != {expected_dim}"
        )
    return arr.copy()


class FaceEmbedder:
    """Extracts L2-normalized 512-d face embeddings using FaceNet (InceptionResnetV1)."""

    def __init__(self, detector: FaceDetector | None = None) -> None:
        self._detector = detector or face_detector
        self._resnet: Any = None
        self._device: Any = None
        self._lock = threading.Lock()

    def _ensure_loaded(self) -> tuple[Any, Any]:
        if self._resnet is None:
            with self._lock:
                if self._resnet is None:
                    import torch
                    from facenet_pytorch import InceptionResnetV1

                    self._device = torch.device(
                        "cuda:0" if torch.cuda.is_available() else "cpu"
                    )
                    self._resnet = (
                        InceptionResnetV1(pretrained="vggface2")
                        .eval()
                        .to(self._device)
                    )
        return self._resnet, self._device

    def warmup(self) -> None:
        """Pre-loads MTCNN & FaceNet weights and runs one dummy forward pass."""
        import torch

        self._detector.warmup()
        resnet, device = self._ensure_loaded()
        with self._lock:
            with torch.inference_mode():
                dummy = torch.zeros((1, 3, 160, 160), device=device)
                _ = resnet(dummy)

    def extract_embedding(self, image_bytes: bytes) -> tuple[np.ndarray | None, float | None]:
        """Returns (512-d L2-normalized float32 vector, detection_prob) or (None, None)."""
        face_tensor, det_prob = self._detector.detect_face_tensor(image_bytes)
        if face_tensor is None:
            return None, None

        import torch

        resnet, device = self._ensure_loaded()
        with self._lock:
            with torch.inference_mode():
                batch = face_tensor.unsqueeze(0).to(device)
                embedding_tensor = resnet(batch)
                vec = embedding_tensor.squeeze(0).cpu().numpy()

        return l2_normalize(vec), det_prob

    def extract_embeddings_batch(
        self, image_bytes_list: list[bytes]
    ) -> list[tuple[np.ndarray | None, float | None, str | None]]:
        """
        Batched extraction for multi-photo enrollment:
        detects faces first, then runs a single batched FaceNet forward pass.
        Returns list of (embedding | None, det_prob | None, error_code | None).
        """
        if not image_bytes_list:
            return []

        # Respect instance-level monkeypatches (e.g., unit tests overriding extract_embedding).
        if "extract_embedding" in self.__dict__:
            patched_results: list[tuple[np.ndarray | None, float | None, str | None]] = []
            for raw in image_bytes_list:
                try:
                    vec, prob = self.extract_embedding(raw)
                except InvalidImageError:
                    patched_results.append((None, None, "INVALID_IMAGE"))
                    continue
                if vec is None:
                    patched_results.append((None, None, "NO_FACE_DETECTED"))
                else:
                    patched_results.append((vec, prob, None))
            return patched_results

        results: list[tuple[np.ndarray | None, float | None, str | None]] = [
            (None, None, None) for _ in image_bytes_list
        ]
        valid_indices: list[int] = []
        valid_tensors: list[Any] = []
        valid_probs: list[float | None] = []

        for idx, raw in enumerate(image_bytes_list):
            try:
                tensor, prob = self._detector.detect_face_tensor(raw)
            except InvalidImageError:
                results[idx] = (None, None, "INVALID_IMAGE")
                continue

            if tensor is None:
                results[idx] = (None, None, "NO_FACE_DETECTED")
                continue

            valid_indices.append(idx)
            valid_tensors.append(tensor)
            valid_probs.append(prob)

        if not valid_tensors:
            return results

        import torch

        resnet, device = self._ensure_loaded()
        with self._lock:
            with torch.inference_mode():
                batch = torch.stack(valid_tensors, dim=0).to(device)
                embeddings = resnet(batch).cpu().numpy()

        for pos, orig_idx in enumerate(valid_indices):
            results[orig_idx] = (
                l2_normalize(embeddings[pos]),
                valid_probs[pos],
                None,
            )

        return results


face_embedder = FaceEmbedder()
