class Student {
  final int id;
  final String nis;
  final String name;
  final String className;
  final String? rfidUid;
  final bool isActive;
  final bool hasRfid;
  final int faceSampleCount;
  final Map<String, int> faceSources;
  final String createdAt;
  final String updatedAt;

  const Student({
    required this.id,
    required this.nis,
    required this.name,
    required this.className,
    required this.rfidUid,
    required this.isActive,
    required this.hasRfid,
    required this.faceSampleCount,
    required this.faceSources,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Student.fromJson(Map<String, dynamic> json) {
    final rawSources = (json['face_sources'] as Map<String, dynamic>?) ?? {};
    return Student(
      id: (json['id'] as num).toInt(),
      nis: json['nis'] as String? ?? '',
      name: json['name'] as String? ?? '',
      className: json['class_name'] as String? ?? '',
      rfidUid: json['rfid_uid'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      hasRfid: json['has_rfid'] as bool? ?? (json['rfid_uid'] != null),
      faceSampleCount: (json['face_sample_count'] as num?)?.toInt() ?? 0,
      faceSources: rawSources.map(
        (key, value) => MapEntry(key, (value as num).toInt()),
      ),
      createdAt: json['created_at'] as String? ?? '',
      updatedAt: json['updated_at'] as String? ?? '',
    );
  }
}

class FaceUploadResult {
  final bool ok;
  final int studentId;
  final String source;
  final int savedCount;
  final int failedCount;
  final int totalSamples;
  final List<String> messages;

  const FaceUploadResult({
    required this.ok,
    required this.studentId,
    required this.source,
    required this.savedCount,
    required this.failedCount,
    required this.totalSamples,
    required this.messages,
  });

  factory FaceUploadResult.fromJson(Map<String, dynamic> json) {
    final items = (json['results'] as List<dynamic>? ?? []);
    return FaceUploadResult(
      ok: json['ok'] as bool? ?? false,
      studentId: (json['student_id'] as num).toInt(),
      source: json['source'] as String? ?? 'FLUTTER',
      savedCount: (json['saved_count'] as num?)?.toInt() ?? 0,
      failedCount: (json['failed_count'] as num?)?.toInt() ?? 0,
      totalSamples: (json['total_samples'] as num?)?.toInt() ?? 0,
      messages: items
          .map(
            (e) =>
                '${e['filename']}: ${e['code']} (${e['message'] ?? ''})',
          )
          .toList(),
    );
  }
}
