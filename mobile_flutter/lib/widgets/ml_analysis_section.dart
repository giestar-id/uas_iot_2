import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../models/ml_status.dart';

class MlAnalysisSection extends StatelessWidget {
  final MlEvaluation? evaluation;
  final bool retraining;
  final VoidCallback onRetrain;

  const MlAnalysisSection({
    super.key,
    required this.evaluation,
    required this.retraining,
    required this.onRetrain,
  });

  @override
  Widget build(BuildContext context) {
    final ev = evaluation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 22),
        const Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 18),

        // Header Seksi Evaluasi ML
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(
                Icons.analytics_outlined,
                color: AppColors.primary,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Analisis Machine Learning & Matriks',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink,
                      letterSpacing: -0.2,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Supervised Linear SVM • Split 80/20 • Label student_id',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: retraining ? null : onRetrain,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: retraining
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.model_training_rounded, size: 16),
              label: Text(retraining ? 'Melatih...' : 'Latih 80/20'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (ev == null || !ev.isReady)
          _buildNotReadyCard(
            ev?.message ??
                'Model belum dilatih. Tekan "Latih 80/20" untuk melatih model SVM dan menampilkan hasil analisis.',
          )
        else ...[
          // 1. Ringkasan Akurasi Training & Testing (Split 80/20)
          _buildAccuracyHeroCard(ev),
          const SizedBox(height: 12),

          // 2. Data Cleansing, Data Processing & Split Training/Testing 80/20
          _buildCleansingAndSplitCard(ev),
          const SizedBox(height: 12),

          // 3. Hasil Analisis: Confusion Matrix
          _buildConfusionMatrixCard(ev),
        ],
      ],
    );
  }

  Widget _buildNotReadyCard(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.warnBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.info_outline_rounded,
              color: AppColors.warnFg,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.ink,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAccuracyHeroCard(MlEvaluation ev) {
    final accFraction = (ev.testAccuracyPercent / 100.0).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AKURASI TRAINING & TESTING (SPLIT 80/20)',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Supervised Linear SVM • Label student_id',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${ev.numClasses} Kelas',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Akurasi Training (80%)',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${ev.trainAccuracyPercent.toStringAsFixed(2)}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          height: 1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${ev.trainSamples} sampel latih',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.32),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Akurasi Testing (20%)',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${ev.testAccuracyPercent.toStringAsFixed(2)}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          height: 1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${ev.testSamples} sampel uji',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: accFraction,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _heroMetricTile(
                'Precision',
                '${ev.macroPrecisionPercent.toStringAsFixed(1)}%',
              ),
              const SizedBox(width: 8),
              _heroMetricTile(
                'Recall',
                '${ev.macroRecallPercent.toStringAsFixed(1)}%',
              ),
              const SizedBox(width: 8),
              _heroMetricTile(
                'F1-Score',
                '${ev.macroF1Percent.toStringAsFixed(1)}%',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroMetricTile(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCleansingAndSplitCard(MlEvaluation ev) {
    final trainFlex = math.max(1, (ev.trainRatioPercent * 10).round());
    final testFlex = math.max(1, (ev.testRatioPercent * 10).round());

    return _sectionCard(
      icon: Icons.cleaning_services_outlined,
      title: 'Data Cleansing, Processing & Split 80/20',
      subtitle: 'Penyaringan data mentah SQLite & pembagian Training/Testing',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _statBox(
                'Siswa DB',
                '${ev.totalActiveStudentsInDb}',
                AppColors.ink,
                AppColors.surface,
              ),
              const SizedBox(width: 8),
              _statBox(
                'Lolos Uji',
                '${ev.eligibleStudentsCount}',
                AppColors.successFg,
                AppColors.successBg,
              ),
              const SizedBox(width: 8),
              _statBox(
                'Disaring',
                '${ev.studentsDroppedCount}',
                AppColors.warnFg,
                AppColors.warnBg,
              ),
              const SizedBox(width: 8),
              _statBox(
                'Vektor Valid',
                '${ev.cleanSamples}',
                AppColors.faceFg,
                AppColors.faceBg,
              ),
            ],
          ),
          if (ev.studentsDropped.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.warnBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.warnFg.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Siswa Disaring Saat Data Cleansing (< 2 Sampel):',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.warnFg,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...ev.studentsDropped.map(
                    (d) => Text(
                      '- ID ${d.studentId} (${d.name}): ${d.sampleCount} sampel — ${d.reason}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Tahapan Data Cleansing & Preprocessing:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          ...ev.cleansingSteps.asMap().entries.map(
            (entry) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${entry.key + 1}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.value,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Pemilihan Data Training & Testing (80/20)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              Text(
                '${ev.trainRatioPercent.toStringAsFixed(1)}% / ${ev.testRatioPercent.toStringAsFixed(1)}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 22,
              child: Row(
                children: [
                  Expanded(
                    flex: trainFlex,
                    child: Container(
                      color: AppColors.primary,
                      alignment: Alignment.center,
                      child: Text(
                        'Training: ${ev.trainSamples}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    flex: testFlex,
                    child: Container(
                      color: AppColors.faceFg,
                      alignment: Alignment.center,
                      child: Text(
                        'Test: ${ev.testSamples}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Stratified Split 80/20 menjamin setiap siswa terwakili di data Training dan Testing; model hasil latih 80% ini langsung dipakai untuk presensi wajah.',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildConfusionMatrixCard(MlEvaluation ev) {
    final ids = ev.studentIds;
    final cm = ev.confusionMatrix;
    final maxVal = cm
        .expand((r) => r)
        .fold<int>(0, (prev, elem) => elem > prev ? elem : prev);

    return _sectionCard(
      icon: Icons.grid_on_rounded,
      title: 'Confusion Matrix (Hasil Testing 20%)',
      subtitle:
          'Uji ${ev.testSamples} data testing — Baris = Aktual ID, Kolom = Prediksi ID',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            padding: const EdgeInsets.all(10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const SizedBox(
                        width: 68,
                        child: Text(
                          'Akt \\ Prd',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                      ...ids.map(
                        (sid) => Container(
                          width: 34,
                          height: 26,
                          alignment: Alignment.center,
                          margin: const EdgeInsets.only(left: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '$sid',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ...List.generate(cm.length, (i) {
                    final sid = i < ids.length ? ids[i] : i;
                    final row = cm[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        children: [
                          Container(
                            width: 68,
                            height: 30,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: AppColors.card,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Text(
                              'ID $sid',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ...List.generate(row.length, (j) {
                            final val = row[j];
                            final isDiag = i == j;
                            Color bg;
                            Color fg;
                            if (val == 0) {
                              bg = AppColors.card;
                              fg = AppColors.muted.withValues(alpha: 0.45);
                            } else if (isDiag) {
                              final strong = maxVal > 0 && val >= (maxVal / 2);
                              bg = strong
                                  ? AppColors.primary
                                  : AppColors.primarySoft;
                              fg = strong ? Colors.white : AppColors.primary;
                            } else {
                              bg = AppColors.dangerBg;
                              fg = AppColors.dangerFg;
                            }
                            return Container(
                              width: 34,
                              height: 30,
                              margin: const EdgeInsets.only(left: 2),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: bg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: val > 0 && !isDiag
                                      ? AppColors.dangerFg.withValues(alpha: 0.35)
                                      : AppColors.border,
                                ),
                              ),
                              child: Text(
                                '$val',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: val > 0
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  color: fg,
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _cmLegendBox(AppColors.primary, 'Prediksi Benar (Diagonal)'),
              const SizedBox(width: 12),
              _cmLegendBox(
                AppColors.dangerBg,
                'Salah Prediksi',
                borderColor: AppColors.dangerFg,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(ids.length, (i) {
              final sid = ids[i];
              final name = i < ev.classNames.length ? ev.classNames[i] : '-';
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  'ID $sid: $name',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: AppColors.primary, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _statBox(String label, String value, Color fg, Color bg) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: fg.withValues(alpha: 0.16)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                color: fg,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _cmLegendBox(Color bg, String label, {Color? borderColor}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(3),
            border: borderColor != null ? Border.all(color: borderColor) : null,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
      ],
    );
  }
}
