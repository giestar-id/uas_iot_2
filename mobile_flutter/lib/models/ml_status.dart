class HealthStatus {
  final String status;
  final String appName;
  final bool databaseOk;
  final bool mlReady;
  final int totalActiveStudents;
  final int totalFaceSamples;
  final String timezone;
  final String serverTime;
  final int latencyMs;

  const HealthStatus({
    required this.status,
    required this.appName,
    required this.databaseOk,
    required this.mlReady,
    required this.totalActiveStudents,
    required this.totalFaceSamples,
    required this.timezone,
    required this.serverTime,
    required this.latencyMs,
  });

  bool get isOk => status == 'ok' && databaseOk;

  factory HealthStatus.fromJson(
    Map<String, dynamic> json, {
    int latencyMs = 0,
  }) {
    return HealthStatus(
      status: json['status'] as String? ?? 'degraded',
      appName: json['app_name'] as String? ?? 'Smart School Attendance',
      databaseOk: json['database_ok'] as bool? ?? false,
      mlReady: json['ml_ready'] as bool? ?? false,
      totalActiveStudents: (json['total_active_students'] as num?)?.toInt() ?? 0,
      totalFaceSamples: (json['total_face_samples'] as num?)?.toInt() ?? 0,
      timezone: json['timezone'] as String? ?? 'Asia/Jakarta',
      serverTime: json['server_time'] as String? ?? '',
      latencyMs: latencyMs,
    );
  }
}

class MlStatus {
  final bool isReady;
  final String modelVersion;
  final String labelMode;
  final int numClasses;
  final int totalSamples;
  final int trainSamples;
  final int testSamples;
  final double trainRatioPercent;
  final double testRatioPercent;
  final String? trainedAt;
  final double? testAccuracy;
  final double? cvAccuracy;
  final double? macroPrecision;
  final double? macroRecall;
  final double? macroF1;
  final double cParam;
  final String? sourceFilter;
  final double confidenceThreshold;
  final double maxEmbeddingDistance;
  final int eligibleStudentsCount;
  final int totalStoredEmbeddings;

  const MlStatus({
    required this.isReady,
    required this.modelVersion,
    required this.labelMode,
    required this.numClasses,
    required this.totalSamples,
    required this.trainSamples,
    required this.testSamples,
    required this.trainRatioPercent,
    required this.testRatioPercent,
    required this.trainedAt,
    required this.testAccuracy,
    required this.cvAccuracy,
    required this.macroPrecision,
    required this.macroRecall,
    required this.macroF1,
    required this.cParam,
    required this.sourceFilter,
    required this.confidenceThreshold,
    required this.maxEmbeddingDistance,
    required this.eligibleStudentsCount,
    required this.totalStoredEmbeddings,
  });

  factory MlStatus.fromJson(Map<String, dynamic> json) {
    final testAcc = (json['test_accuracy'] as num?)?.toDouble();
    return MlStatus(
      isReady: json['is_ready'] as bool? ?? false,
      modelVersion: json['model_version'] as String? ?? 'facenet-vggface2',
      labelMode: json['label_mode'] as String? ?? 'DIRECT_STUDENT_ID',
      numClasses: (json['num_classes'] as num?)?.toInt() ?? 0,
      totalSamples: (json['total_samples'] as num?)?.toInt() ?? 0,
      trainSamples: (json['train_samples'] as num?)?.toInt() ?? 0,
      testSamples: (json['test_samples'] as num?)?.toInt() ?? 0,
      trainRatioPercent:
          (json['train_ratio_percent'] as num?)?.toDouble() ?? 80.0,
      testRatioPercent:
          (json['test_ratio_percent'] as num?)?.toDouble() ?? 20.0,
      trainedAt: json['trained_at'] as String?,
      testAccuracy: testAcc,
      cvAccuracy: (json['cv_accuracy'] as num?)?.toDouble() ?? testAcc,
      macroPrecision: (json['macro_precision'] as num?)?.toDouble(),
      macroRecall: (json['macro_recall'] as num?)?.toDouble(),
      macroF1: (json['macro_f1'] as num?)?.toDouble(),
      cParam: (json['c_param'] as num?)?.toDouble() ?? 1.0,
      sourceFilter: json['source_filter'] as String?,
      confidenceThreshold:
          (json['confidence_threshold'] as num?)?.toDouble() ?? 0.70,
      maxEmbeddingDistance:
          (json['max_embedding_distance'] as num?)?.toDouble() ?? 0.78,
      eligibleStudentsCount:
          (json['eligible_students_count'] as num?)?.toInt() ?? 0,
      totalStoredEmbeddings:
          (json['total_stored_embeddings'] as num?)?.toInt() ?? 0,
    );
  }
}

class MlTrainResult {
  final bool ok;
  final String message;
  final int numClasses;
  final int totalSamples;
  final int trainSamples;
  final int testSamples;
  final double? testAccuracy;
  final double? cvAccuracy;
  final String labelMode;
  final String trainedAt;

  const MlTrainResult({
    required this.ok,
    required this.message,
    required this.numClasses,
    required this.totalSamples,
    required this.trainSamples,
    required this.testSamples,
    required this.testAccuracy,
    required this.cvAccuracy,
    required this.labelMode,
    required this.trainedAt,
  });

  factory MlTrainResult.fromJson(Map<String, dynamic> json) {
    final testAcc = (json['test_accuracy'] as num?)?.toDouble();
    return MlTrainResult(
      ok: json['ok'] as bool? ?? false,
      message: json['message'] as String? ?? '',
      numClasses: (json['num_classes'] as num?)?.toInt() ?? 0,
      totalSamples: (json['total_samples'] as num?)?.toInt() ?? 0,
      trainSamples: (json['train_samples'] as num?)?.toInt() ?? 0,
      testSamples: (json['test_samples'] as num?)?.toInt() ?? 0,
      testAccuracy: testAcc,
      cvAccuracy: (json['cv_accuracy'] as num?)?.toDouble() ?? testAcc,
      labelMode: json['label_mode'] as String? ?? 'DIRECT_STUDENT_ID',
      trainedAt: json['trained_at'] as String? ?? '',
    );
  }
}

class MlDroppedStudent {
  final int studentId;
  final String name;
  final int sampleCount;
  final String reason;

  const MlDroppedStudent({
    required this.studentId,
    required this.name,
    required this.sampleCount,
    required this.reason,
  });

  factory MlDroppedStudent.fromJson(Map<String, dynamic> json) {
    return MlDroppedStudent(
      studentId: (json['student_id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '-',
      sampleCount: (json['sample_count'] as num?)?.toInt() ?? 0,
      reason: json['reason'] as String? ?? '-',
    );
  }
}

class MlPerClassMetric {
  final int studentId;
  final String nis;
  final String name;
  final String className;
  final int trainCount;
  final int testCount;
  final int totalCount;
  final double precision;
  final double recall;
  final double f1Score;
  final int support;

  const MlPerClassMetric({
    required this.studentId,
    required this.nis,
    required this.name,
    required this.className,
    required this.trainCount,
    required this.testCount,
    required this.totalCount,
    required this.precision,
    required this.recall,
    required this.f1Score,
    required this.support,
  });

  factory MlPerClassMetric.fromJson(Map<String, dynamic> json) {
    return MlPerClassMetric(
      studentId: (json['student_id'] as num?)?.toInt() ?? 0,
      nis: json['nis'] as String? ?? '',
      name: json['name'] as String? ?? '-',
      className: json['class_name'] as String? ?? '-',
      trainCount: (json['train_count'] as num?)?.toInt() ?? 0,
      testCount: (json['test_count'] as num?)?.toInt() ?? 0,
      totalCount: (json['total_count'] as num?)?.toInt() ?? 0,
      precision: (json['precision'] as num?)?.toDouble() ?? 0.0,
      recall: (json['recall'] as num?)?.toDouble() ?? 0.0,
      f1Score: (json['f1_score'] as num?)?.toDouble() ?? 0.0,
      support: (json['support'] as num?)?.toInt() ?? 0,
    );
  }
}

class MlPcaPoint {
  final double x;
  final double y;
  final int studentId;
  final String name;
  final String split;
  final int clusterId;

  const MlPcaPoint({
    required this.x,
    required this.y,
    required this.studentId,
    required this.name,
    required this.split,
    required this.clusterId,
  });

  factory MlPcaPoint.fromJson(Map<String, dynamic> json) {
    return MlPcaPoint(
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      studentId: (json['student_id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      split: json['split'] as String? ?? 'TRAIN',
      clusterId: (json['cluster_id'] as num?)?.toInt() ?? 0,
    );
  }
}

class MlPcaCentroid {
  final double x;
  final double y;
  final int studentId;
  final String name;

  const MlPcaCentroid({
    required this.x,
    required this.y,
    required this.studentId,
    required this.name,
  });

  factory MlPcaCentroid.fromJson(Map<String, dynamic> json) {
    return MlPcaCentroid(
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      studentId: (json['student_id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
    );
  }
}

class MlEvaluation {
  final bool isReady;
  final String message;
  final String trainedAt;
  final String modelVersion;
  final List<int> studentIds;
  final List<String> classNames;

  // Algorithm
  final String supervisedAlgorithm;
  final String unsupervisedAlgorithm;
  final String featureExtractor;
  final String labelMode;
  final String labelExplanation;
  final double cParam;
  final int numHyperplanes;
  final int supportVectorsCount;
  final double trainMs;
  final double predictMs;

  // Dataset
  final String datasetName;
  final String storageDb;
  final String syncedFolder;
  final int totalSamples;
  final int numClasses;
  final Map<String, int> sourceBreakdown;

  // Attributes
  final int attributeCount;
  final String attributeDtype;
  final String attributeNormalization;
  final String targetColumn;
  final double valueMin;
  final double valueMax;
  final double valueMean;
  final double valueStd;

  // Cleansing
  final int totalActiveStudentsInDb;
  final int eligibleStudentsCount;
  final int studentsDroppedCount;
  final List<MlDroppedStudent> studentsDropped;
  final int rawSamplesChecked;
  final int rejectedInvalidSamples;
  final int cleanSamples;
  final double passRatePercent;
  final List<String> cleansingSteps;

  // Split 80/20
  final String splitStrategy;
  final int trainSamples;
  final int testSamples;
  final double trainRatioPercent;
  final double testRatioPercent;

  // Clustering (Unsupervised)
  final String clusteringMethod;
  final int nClusters;
  final double silhouetteScore;
  final double adjustedRandIndex;
  final double avgIntraClassDistance;
  final double avgInterCentroidDistance;
  final List<double> pcaExplainedVariance;
  final List<MlPcaPoint> pcaPoints;
  final List<MlPcaCentroid> pcaCentroids;

  // Metrics & Confusion Matrix
  final double trainAccuracyPercent;
  final double testAccuracyPercent;
  final double macroPrecisionPercent;
  final double macroRecallPercent;
  final double macroF1Percent;
  final double weightedF1Percent;
  final List<List<int>> confusionMatrix;
  final List<MlPerClassMetric> perClass;

  const MlEvaluation({
    required this.isReady,
    required this.message,
    required this.trainedAt,
    required this.modelVersion,
    required this.studentIds,
    required this.classNames,
    required this.supervisedAlgorithm,
    required this.unsupervisedAlgorithm,
    required this.featureExtractor,
    required this.labelMode,
    required this.labelExplanation,
    required this.cParam,
    required this.numHyperplanes,
    required this.supportVectorsCount,
    required this.trainMs,
    required this.predictMs,
    required this.datasetName,
    required this.storageDb,
    required this.syncedFolder,
    required this.totalSamples,
    required this.numClasses,
    required this.sourceBreakdown,
    required this.attributeCount,
    required this.attributeDtype,
    required this.attributeNormalization,
    required this.targetColumn,
    required this.valueMin,
    required this.valueMax,
    required this.valueMean,
    required this.valueStd,
    required this.totalActiveStudentsInDb,
    required this.eligibleStudentsCount,
    required this.studentsDroppedCount,
    required this.studentsDropped,
    required this.rawSamplesChecked,
    required this.rejectedInvalidSamples,
    required this.cleanSamples,
    required this.passRatePercent,
    required this.cleansingSteps,
    required this.splitStrategy,
    required this.trainSamples,
    required this.testSamples,
    required this.trainRatioPercent,
    required this.testRatioPercent,
    required this.clusteringMethod,
    required this.nClusters,
    required this.silhouetteScore,
    required this.adjustedRandIndex,
    required this.avgIntraClassDistance,
    required this.avgInterCentroidDistance,
    required this.pcaExplainedVariance,
    required this.pcaPoints,
    required this.pcaCentroids,
    required this.trainAccuracyPercent,
    required this.testAccuracyPercent,
    required this.macroPrecisionPercent,
    required this.macroRecallPercent,
    required this.macroF1Percent,
    required this.weightedF1Percent,
    required this.confusionMatrix,
    required this.perClass,
  });

  factory MlEvaluation.fromJson(Map<String, dynamic> json) {
    final isReady = json['is_ready'] as bool? ?? false;
    if (!isReady) {
      return MlEvaluation(
        isReady: false,
        message: json['message'] as String? ?? 'Model belum dilatih',
        trainedAt: '',
        modelVersion: '',
        studentIds: const [],
        classNames: const [],
        supervisedAlgorithm: '',
        unsupervisedAlgorithm: '',
        featureExtractor: '',
        labelMode: 'DIRECT_STUDENT_ID',
        labelExplanation: '',
        cParam: 1.0,
        numHyperplanes: 0,
        supportVectorsCount: 0,
        trainMs: 0,
        predictMs: 0,
        datasetName: '',
        storageDb: '',
        syncedFolder: '',
        totalSamples: 0,
        numClasses: 0,
        sourceBreakdown: const {},
        attributeCount: 512,
        attributeDtype: 'float32',
        attributeNormalization: '',
        targetColumn: 'student_id',
        valueMin: 0,
        valueMax: 0,
        valueMean: 0,
        valueStd: 0,
        totalActiveStudentsInDb: 0,
        eligibleStudentsCount: 0,
        studentsDroppedCount: 0,
        studentsDropped: const [],
        rawSamplesChecked: 0,
        rejectedInvalidSamples: 0,
        cleanSamples: 0,
        passRatePercent: 0,
        cleansingSteps: const [],
        splitStrategy: '',
        trainSamples: 0,
        testSamples: 0,
        trainRatioPercent: 80,
        testRatioPercent: 20,
        clusteringMethod: '',
        nClusters: 0,
        silhouetteScore: 0,
        adjustedRandIndex: 0,
        avgIntraClassDistance: 0,
        avgInterCentroidDistance: 0,
        pcaExplainedVariance: const [],
        pcaPoints: const [],
        pcaCentroids: const [],
        trainAccuracyPercent: 0,
        testAccuracyPercent: 0,
        macroPrecisionPercent: 0,
        macroRecallPercent: 0,
        macroF1Percent: 0,
        weightedF1Percent: 0,
        confusionMatrix: const [],
        perClass: const [],
      );
    }

    final algo = (json['algorithm'] as Map<String, dynamic>?) ?? {};
    final ds = (json['dataset'] as Map<String, dynamic>?) ?? {};
    final attr = (json['attributes'] as Map<String, dynamic>?) ?? {};
    final cln = (json['cleansing'] as Map<String, dynamic>?) ?? {};
    final spl = (json['split'] as Map<String, dynamic>?) ?? {};
    final clu = (json['clustering'] as Map<String, dynamic>?) ?? {};
    final met = (json['metrics'] as Map<String, dynamic>?) ?? {};

    final rawBreakdown = (ds['source_breakdown'] as Map<String, dynamic>?) ?? {};
    final sourceBreakdown = rawBreakdown.map(
      (k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0),
    );

    final rawCm = (json['confusion_matrix'] as List<dynamic>?) ?? const [];
    final cm = rawCm
        .map(
          (row) => (row as List<dynamic>)
              .map((val) => (val as num?)?.toInt() ?? 0)
              .toList(),
        )
        .toList();

    return MlEvaluation(
      isReady: true,
      message: '',
      trainedAt: json['trained_at'] as String? ?? '',
      modelVersion: json['model_version'] as String? ?? 'facenet-vggface2',
      studentIds: ((json['student_ids'] as List<dynamic>?) ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      classNames: ((json['class_names'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      supervisedAlgorithm: algo['supervised'] as String? ?? 'Linear SVM',
      unsupervisedAlgorithm: algo['unsupervised'] as String? ?? 'K-Means + PCA',
      featureExtractor: algo['feature_extractor'] as String? ?? 'MTCNN + FaceNet',
      labelMode: algo['label_mode'] as String? ?? 'DIRECT_STUDENT_ID',
      labelExplanation: algo['label_explanation'] as String? ?? '',
      cParam: (algo['c_param'] as num?)?.toDouble() ?? 1.0,
      numHyperplanes: (algo['num_hyperplanes'] as num?)?.toInt() ?? 0,
      supportVectorsCount: (algo['support_vectors_count'] as num?)?.toInt() ?? 0,
      trainMs: (algo['train_ms'] as num?)?.toDouble() ?? 0.0,
      predictMs: (algo['predict_ms'] as num?)?.toDouble() ?? 0.0,
      datasetName: ds['name'] as String? ?? 'Face Embeddings Dataset',
      storageDb: ds['storage_db'] as String? ?? '',
      syncedFolder: ds['synced_folder'] as String? ?? 'uas2/dataset/',
      totalSamples: (ds['total_samples'] as num?)?.toInt() ?? 0,
      numClasses: (ds['num_classes'] as num?)?.toInt() ?? 0,
      sourceBreakdown: sourceBreakdown,
      attributeCount: (attr['count'] as num?)?.toInt() ?? 512,
      attributeDtype: attr['dtype'] as String? ?? 'float32',
      attributeNormalization: attr['normalization'] as String? ?? 'L2',
      targetColumn: attr['target_column'] as String? ?? 'student_id',
      valueMin: (attr['value_min'] as num?)?.toDouble() ?? 0.0,
      valueMax: (attr['value_max'] as num?)?.toDouble() ?? 0.0,
      valueMean: (attr['value_mean'] as num?)?.toDouble() ?? 0.0,
      valueStd: (attr['value_std'] as num?)?.toDouble() ?? 0.0,
      totalActiveStudentsInDb:
          (cln['total_active_students_in_db'] as num?)?.toInt() ?? 0,
      eligibleStudentsCount:
          (cln['eligible_students_count'] as num?)?.toInt() ?? 0,
      studentsDroppedCount:
          (cln['students_dropped_count'] as num?)?.toInt() ?? 0,
      studentsDropped: ((cln['students_dropped'] as List<dynamic>?) ?? const [])
          .map((e) => MlDroppedStudent.fromJson(e as Map<String, dynamic>))
          .toList(),
      rawSamplesChecked: (cln['raw_samples_checked'] as num?)?.toInt() ?? 0,
      rejectedInvalidSamples:
          (cln['rejected_invalid_samples'] as num?)?.toInt() ?? 0,
      cleanSamples: (cln['clean_samples'] as num?)?.toInt() ?? 0,
      passRatePercent: (cln['pass_rate_percent'] as num?)?.toDouble() ?? 0.0,
      cleansingSteps: ((cln['steps'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      splitStrategy: spl['strategy'] as String? ?? 'Stratified 80/20',
      trainSamples: (spl['train_samples'] as num?)?.toInt() ?? 0,
      testSamples: (spl['test_samples'] as num?)?.toInt() ?? 0,
      trainRatioPercent: (spl['train_ratio_percent'] as num?)?.toDouble() ?? 80.0,
      testRatioPercent: (spl['test_ratio_percent'] as num?)?.toDouble() ?? 20.0,
      clusteringMethod: clu['method'] as String? ?? 'K-Means + PCA 2D',
      nClusters: (clu['n_clusters'] as num?)?.toInt() ?? 0,
      silhouetteScore: (clu['silhouette_score'] as num?)?.toDouble() ?? 0.0,
      adjustedRandIndex:
          (clu['adjusted_rand_index'] as num?)?.toDouble() ?? 0.0,
      avgIntraClassDistance:
          (clu['avg_intra_class_distance'] as num?)?.toDouble() ?? 0.0,
      avgInterCentroidDistance:
          (clu['avg_inter_centroid_distance'] as num?)?.toDouble() ?? 0.0,
      pcaExplainedVariance:
          ((clu['pca_explained_variance'] as List<dynamic>?) ?? const [])
              .map((e) => (e as num).toDouble())
              .toList(),
      pcaPoints: ((clu['pca_points'] as List<dynamic>?) ?? const [])
          .map((e) => MlPcaPoint.fromJson(e as Map<String, dynamic>))
          .toList(),
      pcaCentroids: ((clu['pca_centroids'] as List<dynamic>?) ?? const [])
          .map((e) => MlPcaCentroid.fromJson(e as Map<String, dynamic>))
          .toList(),
      trainAccuracyPercent:
          (met['train_accuracy_percent'] as num?)?.toDouble() ?? 0.0,
      testAccuracyPercent:
          (met['test_accuracy_percent'] as num?)?.toDouble() ?? 0.0,
      macroPrecisionPercent:
          (met['macro_precision_percent'] as num?)?.toDouble() ?? 0.0,
      macroRecallPercent:
          (met['macro_recall_percent'] as num?)?.toDouble() ?? 0.0,
      macroF1Percent: (met['macro_f1_percent'] as num?)?.toDouble() ?? 0.0,
      weightedF1Percent:
          (met['weighted_f1_percent'] as num?)?.toDouble() ?? 0.0,
      confusionMatrix: cm,
      perClass: ((json['per_class'] as List<dynamic>?) ?? const [])
          .map((e) => MlPerClassMetric.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
