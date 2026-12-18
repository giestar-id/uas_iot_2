# Smart School Attendance System — Versi UAS 2 (`uas2/`)

Versi terpadu yang menggabungkan **1 model tunggal Linear SVM (Stratified Split 80/20, label langsung `student_id` tanpa `LabelEncoder`)** di backend FastAPI dengan tampilan **Analisis Machine Learning, Pola Klasterisasi, & Confusion Matrix** langsung di bagian bawah Dashboard utama Flutter (Web & Mobile) serta folder **`dataset/`** yang tersinkronisasi 100% dengan data training aktual.

## Struktur Folder `uas2/`

```text
uas2/
├── backend/         # FastAPI + MTCNN/FaceNet + Linear SVM (Split 80/20, label student_id) + SQLite
├── dataset/         # Dataset aktual yang persis tersimpan di SQLite & dipakai melatih model SVM
└── mobile_flutter/  # Aplikasi Flutter (Web Chrome & Android) — warna & UI identik + Analisis ML di Dashboard
```

## Pemenuhan Poin Analisis Machine Learning

1. **Algoritma (Supervised & Unsupervised):**
   - **Supervised Learning (Utama):** Linear Support Vector Machine (`SVC`, `kernel='linear'`, `C=1.0`), label target langsung `student_id` tanpa `LabelEncoder`.
   - **Unsupervised Learning (Klasterisasi):** `K-Means Clustering` + `PCA 2D` untuk menganalisis pola pengelompokan vektor wajah (`Silhouette Score` & `Adjusted Rand Index`).
   - **Feature Extractor:** `MTCNN (160x160)` + `FaceNet InceptionResnetV1 (vggface2, 512-d)`.
2. **Dataset:** 228 vektor wajah bersih dari 14 siswa aktif (`backend/data/attendance.db` <-> `uas2/dataset/`).
3. **Atribut:** 512 atribut numerik (`f_001` s/d `f_512`, `float32`, normalisasi L2 `||v||2 = 1.0`) + label target `student_id`.
4. **Data Cleansing, Data Processing & Analisis ML:** Validasi gambar & orientasi EXIF, deteksi & crop wajah MTCNN, ekstraksi 512 fitur, penyaringan siswa dengan `< 2` sampel (misal ID `6` / `enggal` dengan 0 sampel otomatis disaring), dan normalisasi L2.
5. **Pemilihan Training & Testing Data (Supervised):** Stratified Split 80% Training / 20% Testing (menjamin setiap kelas memiliki minimal 1 data training dan 1 data testing). Model 80% ini langsung disimpan sebagai `svm_model.joblib` untuk produksi.
6. **Pola Klasterisasi (Unsupervised):** Visualisasi Scatter Plot PCA 2D, Centroid per ID siswa, Silhouette Score, Adjusted Rand Index (ARI), serta jarak intra-kelas vs antar-centroid.
7. **Hasil Analisis (Confusion Matrix & Akurasi):** Heatmap Confusion Matrix, Akurasi Testing, Macro Precision, Macro Recall, Macro F1-Score, dan rincian metrik per `student_id` langsung di bagian bawah Dashboard Flutter.

## Cara Menjalankan

### 1. Backend FastAPI
```powershell
cd uas2/backend
uv sync
uv run uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```
- Lokal (Chrome laptop ini): `http://127.0.0.1:8000`
- LAN / Wi-Fi Aktif (SSID `.`): `http://10.201.77.31:8000`
- `API_BASE_URL` untuk ESP32: `http://10.201.77.31:8000/api/v1`
- Swagger UI: `http://10.201.77.31:8000/docs`
- Endpoint Evaluasi ML & Confusion Matrix: `GET http://10.201.77.31:8000/api/v1/ml/evaluation`

### 2. Aplikasi Flutter (Web Chrome / Android)
```powershell
cd uas2/mobile_flutter
flutter pub get
flutter run -d chrome
```
Buka tab utama **Hari Ini** lalu gulir ke bawah untuk melihat seksi **Analisis Machine Learning & Matriks**.
