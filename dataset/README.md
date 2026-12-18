# Folder Dataset Terpadu (`uas2/dataset/`)

Folder ini berisi **data yang 100% identik** dengan vektor wajah 512-dimensi yang tersimpan di database produksi (`uas2/backend/data/attendance.db`, tabel `face_samples` + `students`) dan **persis dipakai untuk melatih model Linear SVM** (`uas2/backend/data/models/svm_model.joblib`).

Setiap kali `POST /api/v1/ml/train` dijalankan, backend otomatis menyinkronkan ulang seluruh file di folder ini agar selalu konsisten dengan database & model.

## Daftar File

- `dataset_vektor_wajah.csv` — Dataset tabular lengkap (228 baris x 521 kolom: metadata siswa, label target `student_id`, penanda `split_80_20` (`TRAIN`/`TEST`), `l2_norm`, dan 512 atribut numerik `f_001` s/d `f_512`).
- `dataset_vektor_wajah.xlsx` — Versi Microsoft Excel terformat dengan 3 sheet:
  1. `Dataset_Vektor_512D` (seluruh sampel + 512 atribut)
  2. `Cleansing_dan_Split_80_20` (ringkasan algoritma, data cleansing, split 80/20, metrik per kelas, & klasterisasi)
  3. `Confusion_Matrix_Metrik` (heatmap Confusion Matrix hasil uji 20%)
- `embeddings_dataset.npz` — Array NumPy persis yang dimasukkan ke `svm.fit(X_train, y_train)`:
  - `X` (`float32`, shape `(N, 512)`)
  - `y_student_id` (`int64`, label langsung `student_id` tanpa `LabelEncoder`)
  - `train_indices` & `test_indices` (indeks pembagian Stratified 80/20)
  - `student_ids` (daftar kelas aktif yang ikut training)
- `dataset_manifest.json` — Metadata & checksum **SHA-256** (`X_float32_sha256` & `y_student_id_int64_sha256`) sebagai bukti paritas matematis antara dataset, SQLite, dan model.
- `images/` — Salinan foto mentah siswa yang tersimpan di `uas2/backend/data/dataset/`.
