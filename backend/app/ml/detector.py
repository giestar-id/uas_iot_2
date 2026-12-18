from __future__ import annotations

import io
import threading
from typing import Any

import cv2
import numpy as np
from PIL import Image, ImageOps

MAX_DETECT_SIDE = 640


class InvalidImageError(ValueError):
    """Raised when uploaded bytes cannot be decoded as a valid image."""


class FaceDetector:
    """Detects and aligns the primary face to a 160x160 normalized tensor using MTCNN."""

    def __init__(self) -> None:
        self._mtcnn: Any = None
        self._lock = threading.Lock()

    def _ensure_loaded(self) -> Any:
        if self._mtcnn is None:
            with self._lock:
                if self._mtcnn is None:
                    import torch
                    from facenet_pytorch import MTCNN

                    device = torch.device("cuda:0" if torch.cuda.is_available() else "cpu")
                    self._mtcnn = MTCNN(
                        image_size=160,
                        margin=20,
                        min_face_size=30,
                        thresholds=[0.55, 0.65, 0.7],
                        factor=0.709,
                        post_process=True,
                        select_largest=True,
                        keep_all=False,
                        device=device,
                    )
        return self._mtcnn

    def warmup(self) -> None:
        self._ensure_loaded()

    @staticmethod
    def decode_image_to_rgb(
        image_bytes: bytes,
        *,
        max_side: int | None = MAX_DETECT_SIDE,
    ) -> Image.Image:
        if not image_bytes:
            raise InvalidImageError("Payload gambar kosong")

        pil_img: Image.Image | None = None
        try:
            with Image.open(io.BytesIO(image_bytes)) as raw_pil:
                # Percepat decode JPEG beresolusi besar (mis. kamera HP) langsung di level decoder
                if max_side and raw_pil.format == "JPEG" and max(raw_pil.size) > max_side * 2:
                    raw_pil.draft("RGB", (max_side, max_side))
                exif = raw_pil.getexif()
                orientation = exif.get(274, 1) if exif else 1
                oriented = ImageOps.exif_transpose(raw_pil) if orientation != 1 else raw_pil
                pil_img = oriented.convert("RGB")
        except Exception:
            buf = np.frombuffer(image_bytes, dtype=np.uint8)
            bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
            if bgr is None or bgr.size == 0:
                raise InvalidImageError("Data gambar tidak valid atau gagal didekode")
            rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
            pil_img = Image.fromarray(rgb)

        if max_side and max(pil_img.size) > max_side:
            pil_img.thumbnail((max_side, max_side), Image.Resampling.BILINEAR)

        return pil_img

    def detect_face_tensor(self, image_bytes: bytes) -> tuple[Any | None, float | None]:
        """Returns (face_tensor [3, 160, 160], prob) or (None, None) if no face detected."""
        import torch

        pil_img = self.decode_image_to_rgb(image_bytes)
        mtcnn = self._ensure_loaded()
        with self._lock:
            with torch.inference_mode():
                face_tensor, prob = mtcnn(pil_img, return_prob=True)
        if face_tensor is None:
            return None, None
        return face_tensor, float(prob) if prob is not None else None


face_detector = FaceDetector()
