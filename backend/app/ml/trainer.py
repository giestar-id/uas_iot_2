from __future__ import annotations

import csv
import hashlib
import json
import shutil
import time
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import joblib
import numpy as np
from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from sklearn.cluster import KMeans
from sklearn.decomposition import PCA
from sklearn.metrics import (
    accuracy_score,
    adjusted_rand_score,
    classification_report,
    confusion_matrix,
    silhouette_score,
)
from sklearn.svm import SVC
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.ml.classifier import FaceClassifier, face_classifier
from app.ml.embedder import EMBEDDING_DIM, MODEL_VERSION, bytes_to_embedding, l2_normalize
from app.models import FaceSample, Student


class TrainingError(ValueError):
    """Raised when dataset prerequisites for training SVM are not satisfied."""


@dataclass
class TrainingSummary:
    num_classes: int
    total_samples: int
    train_samples: int
    test_samples: int
    train_ratio_percent: float
    test_ratio_percent: float
    test_accuracy: float
    macro_precision: float
    macro_recall: float
    macro_f1: float
    c_param: float
    label_mode: str
    source_filter: str | None
    trained_at: str
    student_ids: list[int]
    evaluation: dict[str, Any]


def _export_synced_dataset(
    export_dir: Path,
    *,
    X: np.ndarray,
    y_student_id: np.ndarray,
    records: list[dict[str, Any]],
    train_indices: np.ndarray,
    test_indices: np.ndarray,
    evaluation: dict[str, Any],
    source_images_dir: Path,
) -> None:
    """
    Menyinkronkan dataset aktual yang persis dipakai untuk training SVM ke folder `uas2/dataset/`:
    - dataset_vektor_wajah.csv
    - dataset_vektor_wajah.xlsx
    - embeddings_dataset.npz
    - dataset_manifest.json (dengan checksum SHA-256)
    - images/ (salinan foto wajah mentah siswa)
    """
    export_dir.mkdir(parents=True, exist_ok=True)
    splits = evaluation["split"]["assignments"]

    # 1. NPZ: array biner persis yang masuk ke svm.fit(X_train, y_train)
    np.savez_compressed(
        export_dir / "embeddings_dataset.npz",
        X=X.astype(np.float32),
        y_student_id=y_student_id.astype(np.int64),
        train_indices=train_indices.astype(np.int64),
        test_indices=test_indices.astype(np.int64),
        student_ids=np.asarray(evaluation["student_ids"], dtype=np.int64),
    )

    # 2. CSV lengkap (metadata + 512 atribut f_001..f_512)
    meta_cols = [
        "no",
        "sample_id",
        "student_id",
        "nis",
        "nama_siswa",
        "kelas",
        "sumber_data",
        "split_80_20",
        "l2_norm",
    ]
    feat_cols = [f"f_{i:03d}" for i in range(1, X.shape[1] + 1)]
    headers = meta_cols + feat_cols

    csv_path = export_dir / "dataset_vektor_wajah.csv"
    with csv_path.open("w", newline="", encoding="utf-8-sig") as f:
        writer = csv.writer(f)
        writer.writerow(headers)
        for i, rec in enumerate(records):
            vec_vals = [f"{float(v):.6f}" for v in X[i]]
            writer.writerow(
                [
                    i + 1,
                    rec["sample_id"],
                    rec["student_id"],
                    rec["nis"],
                    rec["name"],
                    rec["class_name"],
                    rec["source"],
                    splits[i],
                    f"{float(np.linalg.norm(X[i])):.6f}",
                ]
                + vec_vals
            )

    # 3. Excel terformat (3 sheet: Dataset_Vektor_512D, Cleansing_dan_Split_80_20, Confusion_Matrix_Metrik)
    wb = Workbook()
    header_fill = PatternFill(start_color="166534", end_color="166534", fill_type="solid")
    diag_fill = PatternFill(start_color="DCFCE7", end_color="DCFCE7", fill_type="solid")
    err_fill = PatternFill(start_color="FEE2E2", end_color="FEE2E2", fill_type="solid")
    header_font = Font(name="Calibri", size=11, bold=True, color="FFFFFF")
    bold_font = Font(name="Calibri", size=11, bold=True, color="111827")
    title_font = Font(name="Calibri", size=13, bold=True, color="166534")
    thin = Side(border_style="thin", color="CBD5E1")
    border = Border(left=thin, right=thin, top=thin, bottom=thin)

    ws1 = wb.active
    ws1.title = "Dataset_Vektor_512D"
    ws1.append(headers)
    for col_idx in range(1, len(headers) + 1):
        cell = ws1.cell(row=1, column=col_idx)
        cell.fill = header_fill
        cell.font = header_font
        cell.alignment = Alignment(horizontal="center", vertical="center")

    for i, rec in enumerate(records):
        vec_vals = [round(float(v), 6) for v in X[i]]
        ws1.append(
            [
                i + 1,
                rec["sample_id"],
                rec["student_id"],
                rec["nis"],
                rec["name"],
                rec["class_name"],
                rec["source"],
                splits[i],
                round(float(np.linalg.norm(X[i])), 6),
            ]
            + vec_vals
        )
    ws1.freeze_panes = "F2"
    ws1.auto_filter.ref = f"A1:I{len(records) + 1}"

    ws2 = wb.create_sheet("Cleansing_dan_Split_80_20")
    ws2["A1"] = "Ringkasan Dataset, Data Cleansing, Split 80/20, & Pola Klasterisasi"
    ws2["A1"].font = title_font
    cln = evaluation["cleansing"]
    spl = evaluation["split"]
    cls_info = evaluation["clustering"]
    met = evaluation["metrics"]
    summary_rows = [
        ("Algoritma Supervised (Utama)", evaluation["algorithm"]["supervised"]),
        ("Algoritma Unsupervised (Klasterisasi)", evaluation["algorithm"]["unsupervised"]),
        ("Ekstraktor Fitur", evaluation["algorithm"]["feature_extractor"]),
        ("Mode Label Target", evaluation["algorithm"]["label_mode"]),
        ("Jumlah Atribut (Fitur)", f"{evaluation['attributes']['count']} fitur numerik (f_001 s/d f_512)"),
        ("Total Siswa Aktif di Database", cln["total_active_students_in_db"]),
        ("Siswa Disaring (< 2 Sampel)", cln["students_dropped_count"]),
        ("Siswa Lolos Training", cln["eligible_students_count"]),
        ("Total Sampel Diperiksa", cln["raw_samples_checked"]),
        ("Sampel Ditolak (Invalid/Korup)", cln["rejected_invalid_samples"]),
        ("Sampel Bersih Lolos Cleansing", cln["clean_samples"]),
        ("Rasio Split Train / Test", f"{spl['train_ratio_percent']}% / {spl['test_ratio_percent']}%"),
        ("Jumlah Training Data", spl["train_samples"]),
        ("Jumlah Testing Data", spl["test_samples"]),
        ("Training Accuracy (80%)", f"{met.get('train_accuracy_percent', 0.0)}%"),
        ("Testing Accuracy (20%)", f"{met['test_accuracy_percent']}%"),
        ("Macro Precision", f"{met['macro_precision_percent']}%"),
        ("Macro Recall", f"{met['macro_recall_percent']}%"),
        ("Macro F1-Score", f"{met['macro_f1_percent']}%"),
        ("Silhouette Score (K-Means)", cls_info["silhouette_score"]),
        ("Adjusted Rand Index (K-Means vs ID)", cls_info["adjusted_rand_index"]),
    ]
    ws2.append([])
    ws2.append(["Parameter", "Nilai"])
    for c in range(1, 3):
        ws2.cell(row=3, column=c).fill = header_fill
        ws2.cell(row=3, column=c).font = header_font
    for k, v in summary_rows:
        ws2.append([k, v])
        r = ws2.max_row
        ws2.cell(row=r, column=1).font = bold_font
        ws2.cell(row=r, column=1).border = border
        ws2.cell(row=r, column=2).border = border

    ws2.append([])
    start_row = ws2.max_row + 1
    ws2.append(["Student ID", "Nama Siswa", "Kelas", "Total", "Train (80%)", "Test (20%)", "Precision", "Recall", "F1-Score"])
    for c in range(1, 10):
        ws2.cell(row=start_row, column=c).fill = header_fill
        ws2.cell(row=start_row, column=c).font = header_font
        ws2.cell(row=start_row, column=c).alignment = Alignment(horizontal="center")
    for item in evaluation["per_class"]:
        ws2.append(
            [
                item["student_id"],
                item["name"],
                item["class_name"],
                item["total_count"],
                item["train_count"],
                item["test_count"],
                item["precision"],
                item["recall"],
                item["f1_score"],
            ]
        )
        r = ws2.max_row
        for c in range(1, 10):
            ws2.cell(row=r, column=c).border = border

    ws3 = wb.create_sheet("Confusion_Matrix_Metrik")
    ws3["A1"] = f"Confusion Matrix — Linear SVM Direct Student ID (Akurasi Testing: {met['test_accuracy_percent']}%)"
    ws3["A1"].font = title_font
    class_headers = [f"ID {sid}" for sid in evaluation["student_ids"]]
    ws3.append([])
    ws3.append(["Aktual \\ Prediksi"] + class_headers)
    for c in range(1, len(class_headers) + 2):
        cell = ws3.cell(row=3, column=c)
        cell.fill = header_fill
        cell.font = header_font
        cell.alignment = Alignment(horizontal="center")

    cm = evaluation["confusion_matrix"]
    for i, sid in enumerate(evaluation["student_ids"]):
        row_vals = [f"ID {sid} ({evaluation['class_names'][i]})"] + cm[i]
        ws3.append(row_vals)
        r = ws3.max_row
        ws3.cell(row=r, column=1).font = bold_font
        ws3.cell(row=r, column=1).border = border
        for j, val in enumerate(cm[i]):
            cell = ws3.cell(row=r, column=j + 2)
            cell.alignment = Alignment(horizontal="center")
            cell.border = border
            if i == j and val > 0:
                cell.fill = diag_fill
                cell.font = bold_font
            elif i != j and val > 0:
                cell.fill = err_fill

    wb.save(export_dir / "dataset_vektor_wajah.xlsx")

    # 4. Salin foto mentah siswa jika tersedia
    images_dest = export_dir / "images"
    if source_images_dir.exists() and any(source_images_dir.iterdir()):
        if images_dest.exists():
            shutil.rmtree(images_dest, ignore_errors=True)
        shutil.copytree(source_images_dir, images_dest)

    # 5. Manifest & SHA-256 pembuktian paritas 100% dengan SQLite & model
    x_sha256 = hashlib.sha256(np.ascontiguousarray(X, dtype=np.float32).tobytes()).hexdigest()
    y_sha256 = hashlib.sha256(np.ascontiguousarray(y_student_id, dtype=np.int64).tobytes()).hexdigest()
    manifest = {
        "synced_at": evaluation["trained_at"],
        "source_database": "backend/data/attendance.db",
        "model_artifact": "backend/data/models/svm_model.joblib",
        "label_mode": "DIRECT_STUDENT_ID",
        "total_samples": int(len(y_student_id)),
        "num_classes": int(len(evaluation["student_ids"])),
        "num_attributes": int(X.shape[1]),
        "student_ids": evaluation["student_ids"],
        "train_samples": int(len(train_indices)),
        "test_samples": int(len(test_indices)),
        "test_accuracy_percent": evaluation["metrics"]["test_accuracy_percent"],
        "checksums": {
            "X_float32_sha256": x_sha256,
            "y_student_id_int64_sha256": y_sha256,
        },
        "files": [
            "dataset_vektor_wajah.csv",
            "dataset_vektor_wajah.xlsx",
            "embeddings_dataset.npz",
            "dataset_manifest.json",
            "images/",
        ],
    }
    (export_dir / "dataset_manifest.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8"
    )


def train_svm_from_db(
    db: Session,
    source_filter: str | None = None,
    test_size: float | None = None,
    c_param: float | None = None,
    models_dir: Path | None = None,
    export_dataset_dir: Path | None = None,
    classifier: FaceClassifier | None = None,
) -> TrainingSummary:
    """
    Membaca vektor wajah 512-d dari SQLite, melakukan data cleansing & processing,
    melakukan Stratified Split 80/20, melatih 1 model Linear SVM dengan label
    langsung `student_id` (tanpa LabelEncoder), menghitung Confusion Matrix +
    pola klasterisasi (K-Means & PCA 2D), lalu menyimpannya sebagai model tunggal
    untuk produksi sekaligus menyinkronkan folder `uas2/dataset/`.
    """
    cfg = get_settings()
    target_models_dir = models_dir or cfg.resolved_models_dir
    target_models_dir.mkdir(parents=True, exist_ok=True)
    target_classifier = classifier or face_classifier

    req_test_size = cfg.test_size if test_size is None else float(test_size)
    req_test_size = max(0.10, min(0.50, req_test_size))
    req_c_param = cfg.svm_c if c_param is None else float(c_param)
    req_c_param = max(0.05, min(100.0, req_c_param))

    active_students = (
        db.execute(
            select(Student).where(Student.is_active.is_(True)).order_by(Student.id)
        )
        .scalars()
        .all()
    )
    active_map = {s.id: s for s in active_students}

    stmt = (
        select(FaceSample, Student)
        .join(Student, FaceSample.student_id == Student.id)
        .where(Student.is_active.is_(True))
        .order_by(Student.id, FaceSample.id)
    )
    normalized_source = source_filter.strip().upper() if source_filter else None
    if normalized_source:
        stmt = stmt.where(FaceSample.source == normalized_source)

    rows = db.execute(stmt).all()
    if not rows:
        raise TrainingError(
            "Belum ada sampel vektor wajah di database SQLite untuk dilatih."
        )

    # Tahap 1: Data Cleansing & Validasi Vektor 512-d
    raw_samples_checked = len(rows)
    rejected_invalid_samples = 0
    grouped: dict[int, list[tuple[FaceSample, Student, np.ndarray]]] = defaultdict(list)

    for sample, student in rows:
        try:
            raw_vec = bytes_to_embedding(sample.embedding, sample.embedding_dim)
            if raw_vec.shape != (EMBEDDING_DIM,) or not np.all(np.isfinite(raw_vec)):
                rejected_invalid_samples += 1
                continue
            if float(np.linalg.norm(raw_vec)) <= 1e-8:
                rejected_invalid_samples += 1
                continue
            norm_vec = l2_normalize(raw_vec)
            grouped[student.id].append((sample, student, norm_vec))
        except Exception:
            rejected_invalid_samples += 1

    dropped_students_info: list[dict[str, Any]] = []
    eligible_grouped: dict[int, list[tuple[FaceSample, Student, np.ndarray]]] = {}
    for sid, st in active_map.items():
        items = grouped.get(sid, [])
        if len(items) < 2:
            dropped_students_info.append(
                {
                    "student_id": sid,
                    "name": st.name,
                    "sample_count": len(items),
                    "reason": "Sampel wajah kurang dari 2",
                }
            )
        else:
            eligible_grouped[sid] = items

    if len(eligible_grouped) < 2:
        raise TrainingError(
            f"Minimal 2 siswa aktif dengan >= 2 sampel wajah diperlukan untuk melatih SVM "
            f"(saat ini hanya ada {len(eligible_grouped)} siswa yang memenuhi syarat)."
        )

    # Tahap 2: Susun Matriks X (fitur 512-d) & y (label langsung student_id, tanpa LabelEncoder)
    sorted_student_ids = sorted(eligible_grouped.keys())
    X_list: list[np.ndarray] = []
    y_list: list[int] = []
    records: list[dict[str, Any]] = []
    source_counter: Counter[str] = Counter()

    for sid in sorted_student_ids:
        for sample, student, vec in eligible_grouped[sid]:
            X_list.append(vec)
            y_list.append(sid)
            src = str(sample.source).upper()
            source_counter[src] += 1
            records.append(
                {
                    "sample_id": f"DB-{sample.id:04d}",
                    "db_sample_id": int(sample.id),
                    "student_id": int(sid),
                    "nis": str(student.nis),
                    "name": str(student.name),
                    "class_name": str(student.class_name),
                    "source": src,
                }
            )

    X = np.vstack(X_list).astype(np.float32)
    y = np.asarray(y_list, dtype=np.int64)  # Label langsung student_id!
    num_classes = len(sorted_student_ids)
    total_samples = int(len(y))

    # Tahap 3: Stratified Split 80% Training / 20% Testing (menjamin tiap kelas >= 1 train & >= 1 test)
    rng = np.random.default_rng(42)
    train_idx_list: list[int] = []
    test_idx_list: list[int] = []
    for sid in sorted_student_ids:
        cls_indices = np.where(y == sid)[0]
        shuffled = rng.permutation(cls_indices)
        n_cls = len(shuffled)
        n_test_cls = max(1, min(n_cls - 1, int(round(n_cls * req_test_size))))
        test_idx_list.extend(int(i) for i in shuffled[:n_test_cls])
        train_idx_list.extend(int(i) for i in shuffled[n_test_cls:])

    idx_train = np.asarray(sorted(train_idx_list), dtype=np.int64)
    idx_test = np.asarray(sorted(test_idx_list), dtype=np.int64)
    X_train, y_train = X[idx_train], y[idx_train]
    X_test, y_test = X[idx_test], y[idx_test]

    # Tahap 4: Latih 1 Model Tunggal Linear SVM pada X_train (80%) dengan label langsung student_id
    t0 = time.perf_counter()
    svm = SVC(kernel="linear", C=req_c_param, random_state=42)
    svm.fit(X_train, y_train)
    train_ms = round((time.perf_counter() - t0) * 1000.0, 2)

    # Hitung centroid tiap siswa dari X_train (80%) agar 100% konsisten dengan model SVM
    centroids: dict[int, np.ndarray] = {}
    for sid in sorted_student_ids:
        cls_vecs = X_train[y_train == sid]
        centroids[sid] = l2_normalize(np.mean(cls_vecs, axis=0))

    # Tahap 5: Evaluasi Model pada X_train (80%) & X_test (20%) -> Akurasi, Confusion Matrix, Precision/Recall/F1
    y_train_pred = svm.predict(X_train)
    train_acc = float(accuracy_score(y_train, y_train_pred))

    t1 = time.perf_counter()
    y_pred = svm.predict(X_test)
    predict_ms = round((time.perf_counter() - t1) * 1000.0, 2)

    test_acc = float(accuracy_score(y_test, y_pred))
    cm = confusion_matrix(y_test, y_pred, labels=sorted_student_ids)
    class_names = [active_map[sid].name for sid in sorted_student_ids]

    report = classification_report(
        y_test,
        y_pred,
        labels=sorted_student_ids,
        target_names=[str(sid) for sid in sorted_student_ids],
        output_dict=True,
        zero_division=0,
    )

    train_counts = Counter(int(v) for v in y_train.tolist())
    test_counts = Counter(int(v) for v in y_test.tolist())
    per_class: list[dict[str, Any]] = []
    for sid in sorted_student_ids:
        st = active_map[sid]
        cls_rep = report.get(str(sid), {})
        tr_c = int(train_counts[sid])
        te_c = int(test_counts[sid])
        per_class.append(
            {
                "student_id": int(sid),
                "nis": str(st.nis),
                "name": str(st.name),
                "class_name": str(st.class_name),
                "train_count": tr_c,
                "test_count": te_c,
                "total_count": tr_c + te_c,
                "precision": round(float(cls_rep.get("precision", 0.0)), 4),
                "recall": round(float(cls_rep.get("recall", 0.0)), 4),
                "f1_score": round(float(cls_rep.get("f1-score", 0.0)), 4),
                "support": int(cls_rep.get("support", te_c)),
            }
        )

    # Tahap 6: Analisis Pola Klasterisasi (Unsupervised: K-Means + PCA 2D)
    kmeans = KMeans(n_clusters=num_classes, n_init=10, random_state=42)
    cluster_labels = kmeans.fit_predict(X)
    sil_score = (
        round(float(silhouette_score(X, cluster_labels, metric="euclidean")), 4)
        if total_samples > num_classes >= 2
        else 0.0
    )
    ari_score = round(float(adjusted_rand_score(y, cluster_labels)), 4)

    n_pca = min(2, X.shape[0], X.shape[1])
    pca = PCA(n_components=n_pca, random_state=42)
    coords = pca.fit_transform(X)
    if n_pca == 1:
        coords = np.hstack([coords, np.zeros((coords.shape[0], 1), dtype=np.float32)])
        explained_var = [round(float(pca.explained_variance_ratio_[0]) * 100.0, 2), 0.0]
    else:
        explained_var = [round(float(v) * 100.0, 2) for v in pca.explained_variance_ratio_]

    centroid_matrix = np.vstack([centroids[sid] for sid in sorted_student_ids])
    centroid_coords = pca.transform(centroid_matrix)
    if n_pca == 1:
        centroid_coords = np.hstack(
            [centroid_coords, np.zeros((centroid_coords.shape[0], 1), dtype=np.float32)]
        )

    # Hitung jarak rata-rata intra-kelas (sampel ke centroid sendiri) vs antar-centroid
    intra_dists = [
        float(np.linalg.norm(X[i] - centroids[int(y[i])])) for i in range(total_samples)
    ]
    inter_dists: list[float] = []
    for i in range(num_classes):
        for j in range(i + 1, num_classes):
            inter_dists.append(float(np.linalg.norm(centroid_matrix[i] - centroid_matrix[j])))

    test_idx_set = set(int(i) for i in idx_test.tolist())
    split_assignments = [
        "TEST" if i in test_idx_set else "TRAIN" for i in range(total_samples)
    ]

    pca_points = [
        {
            "x": round(float(coords[i, 0]), 4),
            "y": round(float(coords[i, 1]), 4),
            "student_id": int(y[i]),
            "name": records[i]["name"],
            "split": split_assignments[i],
            "cluster_id": int(cluster_labels[i]),
        }
        for i in range(total_samples)
    ]
    pca_centroids = [
        {
            "x": round(float(centroid_coords[i, 0]), 4),
            "y": round(float(centroid_coords[i, 1]), 4),
            "student_id": int(sid),
            "name": active_map[sid].name,
        }
        for i, sid in enumerate(sorted_student_ids)
    ]

    trained_at = cfg.iso_now()
    train_samples = int(len(y_train))
    test_samples = int(len(y_test))
    actual_train_pct = round((train_samples / total_samples) * 100.0, 1)
    actual_test_pct = round((test_samples / total_samples) * 100.0, 1)

    macro_prec = round(float(report["macro avg"]["precision"]), 4)
    macro_rec = round(float(report["macro avg"]["recall"]), 4)
    macro_f1 = round(float(report["macro avg"]["f1-score"]), 4)
    weighted_f1 = round(float(report["weighted avg"]["f1-score"]), 4)

    evaluation: dict[str, Any] = {
        "trained_at": trained_at,
        "model_version": MODEL_VERSION,
        "student_ids": sorted_student_ids,
        "class_names": class_names,
        "algorithm": {
            "supervised": f"Linear Support Vector Machine (SVC, kernel='linear', C={req_c_param})",
            "unsupervised": f"K-Means Clustering (k={num_classes}) + PCA 2D",
            "feature_extractor": "MTCNN (160x160) + FaceNet InceptionResnetV1 (vggface2, 512-d)",
            "label_mode": "DIRECT_STUDENT_ID",
            "label_explanation": (
                "Label target SVM langsung memakai student_id asli dari SQLite "
                f"({sorted_student_ids[:4]}{'...' if len(sorted_student_ids) > 4 else ''}) tanpa LabelEncoder."
            ),
            "c_param": req_c_param,
            "num_hyperplanes": int(num_classes * (num_classes - 1) // 2),
            "support_vectors_count": int(svm.support_vectors_.shape[0]),
            "train_ms": train_ms,
            "predict_ms": predict_ms,
        },
        "dataset": {
            "name": "Smart School Attendance Face Embeddings (SQLite + Synced Folder uas2/dataset/)",
            "storage_db": "uas2/backend/data/attendance.db",
            "synced_folder": "uas2/dataset/",
            "total_samples": total_samples,
            "num_classes": num_classes,
            "source_breakdown": dict(source_counter),
        },
        "attributes": {
            "count": EMBEDDING_DIM,
            "dtype": "float32",
            "normalization": "L2-Normalized (||v||2 = 1.0)",
            "target_column": "student_id",
            "sample_names": ["f_001", "f_002", "f_003", "...", "f_511", "f_512"],
            "value_min": round(float(np.min(X)), 4),
            "value_max": round(float(np.max(X)), 4),
            "value_mean": round(float(np.mean(X)), 4),
            "value_std": round(float(np.std(X)), 4),
        },
        "cleansing": {
            "total_active_students_in_db": len(active_students),
            "eligible_students_count": num_classes,
            "students_dropped_count": len(dropped_students_info),
            "students_dropped": dropped_students_info,
            "raw_samples_checked": raw_samples_checked,
            "rejected_invalid_samples": rejected_invalid_samples,
            "clean_samples": total_samples,
            "pass_rate_percent": round((total_samples / max(1, raw_samples_checked)) * 100.0, 2),
            "steps": [
                "Validasi payload gambar JPEG/PNG & koreksi orientasi EXIF",
                "Deteksi & crop wajah utama 160x160 px dengan MTCNN (select_largest=True)",
                "Ekstraksi 512 atribut numerik (f_001 s/d f_512) dengan FaceNet InceptionResnetV1",
                "Cleansing vektor korup/NaN/norm-nol & penyaringan siswa aktif minimal 2 sampel",
                "Normalisasi L2 (||v||2 = 1.0) untuk stabilitas Linear SVM & jarak centroid",
            ],
        },
        "split": {
            "strategy": "Stratified Train/Test Split (Single Production Model)",
            "random_state": 42,
            "train_samples": train_samples,
            "test_samples": test_samples,
            "train_ratio_percent": actual_train_pct,
            "test_ratio_percent": actual_test_pct,
            "assignments": split_assignments,
        },
        "clustering": {
            "method": f"K-Means (k={num_classes}) + Proyeksi PCA 2D",
            "n_clusters": num_classes,
            "silhouette_score": sil_score,
            "adjusted_rand_index": ari_score,
            "avg_intra_class_distance": round(float(np.mean(intra_dists)), 4),
            "avg_inter_centroid_distance": round(float(np.mean(inter_dists)), 4) if inter_dists else 0.0,
            "pca_explained_variance": explained_var,
            "pca_points": pca_points,
            "pca_centroids": pca_centroids,
        },
        "metrics": {
            "train_accuracy": round(train_acc, 4),
            "train_accuracy_percent": round(train_acc * 100.0, 2),
            "test_accuracy": round(test_acc, 4),
            "test_accuracy_percent": round(test_acc * 100.0, 2),
            "macro_precision": macro_prec,
            "macro_precision_percent": round(macro_prec * 100.0, 2),
            "macro_recall": macro_rec,
            "macro_recall_percent": round(macro_rec * 100.0, 2),
            "macro_f1": macro_f1,
            "macro_f1_percent": round(macro_f1 * 100.0, 2),
            "weighted_f1": weighted_f1,
            "weighted_f1_percent": round(weighted_f1 * 100.0, 2),
        },
        "confusion_matrix": cm.tolist(),
        "per_class": per_class,
    }

    metadata = {
        "model_version": MODEL_VERSION,
        "label_mode": "DIRECT_STUDENT_ID",
        "num_classes": num_classes,
        "total_samples": total_samples,
        "train_samples": train_samples,
        "test_samples": test_samples,
        "train_ratio_percent": actual_train_pct,
        "test_ratio_percent": actual_test_pct,
        "train_accuracy": round(train_acc, 4),
        "test_accuracy": round(test_acc, 4),
        "cv_accuracy": round(test_acc, 4),
        "macro_precision": macro_prec,
        "macro_recall": macro_rec,
        "macro_f1": macro_f1,
        "c_param": req_c_param,
        "source_filter": normalized_source,
        "trained_at": trained_at,
        "student_ids": sorted_student_ids,
    }

    # Simpan model tunggal (tanpa label_encoder.joblib!)
    stale_le = target_models_dir / "label_encoder.joblib"
    if stale_le.exists():
        stale_le.unlink(missing_ok=True)

    joblib.dump(svm, target_models_dir / "svm_model.joblib")
    joblib.dump(centroids, target_models_dir / "class_centroids.joblib")
    (target_models_dir / "metadata.json").write_text(
        json.dumps(metadata, indent=2, ensure_ascii=False), encoding="utf-8"
    )
    (target_models_dir / "evaluation.json").write_text(
        json.dumps(evaluation, indent=2, ensure_ascii=False), encoding="utf-8"
    )

    # Sinkronkan dataset persis yang dipakai melatih model ke folder uas2/dataset/
    target_export_dir = (
        export_dataset_dir
        if export_dataset_dir is not None
        else cfg.resolved_export_dataset_dir
    )
    if target_export_dir is not None:
        _export_synced_dataset(
            target_export_dir,
            X=X,
            y_student_id=y,
            records=records,
            train_indices=idx_train,
            test_indices=idx_test,
            evaluation=evaluation,
            source_images_dir=cfg.resolved_dataset_dir,
        )

    target_classifier.load(target_models_dir)

    return TrainingSummary(
        num_classes=num_classes,
        total_samples=total_samples,
        train_samples=train_samples,
        test_samples=test_samples,
        train_ratio_percent=actual_train_pct,
        test_ratio_percent=actual_test_pct,
        test_accuracy=round(test_acc, 4),
        macro_precision=macro_prec,
        macro_recall=macro_rec,
        macro_f1=macro_f1,
        c_param=req_c_param,
        label_mode="DIRECT_STUDENT_ID",
        source_filter=normalized_source,
        trained_at=trained_at,
        student_ids=sorted_student_ids,
        evaluation=evaluation,
    )
