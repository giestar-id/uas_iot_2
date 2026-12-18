class HardwareFeedback {
  final String led;
  final String buzzer;

  const HardwareFeedback({required this.led, required this.buzzer});

  bool get isGreen => led.toLowerCase() == 'green';

  String get buzzerDescription {
    switch (buzzer.toLowerCase()) {
      case 'success':
        return 'Beep 1x pendek (Berhasil)';
      case 'duplicate':
        return 'Beep-Beep 2x cepat (Duplikat)';
      default:
        return 'Beep panjang (Ditolak / Gagal)';
    }
  }

  factory HardwareFeedback.fromJson(Map<String, dynamic> json) {
    return HardwareFeedback(
      led: json['led'] as String? ?? 'red',
      buzzer: json['buzzer'] as String? ?? 'error',
    );
  }
}

class AttendanceLog {
  final int? id;
  final int studentId;
  final String? nis;
  final String name;
  final String? className;
  final String method;
  final double? confidence;
  final String? attendanceDate;
  final String checkedInAt;
  final String? deviceId;
  final String status;

  const AttendanceLog({
    required this.id,
    required this.studentId,
    required this.nis,
    required this.name,
    required this.className,
    required this.method,
    required this.confidence,
    required this.attendanceDate,
    required this.checkedInAt,
    required this.deviceId,
    required this.status,
  });

  String get formattedTime {
    try {
      final parsed = DateTime.parse(checkedInAt).toLocal();
      final hh = parsed.hour.toString().padLeft(2, '0');
      final mm = parsed.minute.toString().padLeft(2, '0');
      final ss = parsed.second.toString().padLeft(2, '0');
      return '$hh:$mm:$ss';
    } catch (_) {
      return checkedInAt;
    }
  }

  factory AttendanceLog.fromJson(Map<String, dynamic> json) {
    return AttendanceLog(
      id: (json['id'] as num?)?.toInt(),
      studentId: (json['student_id'] as num).toInt(),
      nis: json['nis'] as String?,
      name: json['name'] as String? ?? 'Unknown',
      className: json['class_name'] as String?,
      method: json['method'] as String? ?? 'FACE',
      confidence: (json['confidence'] as num?)?.toDouble(),
      attendanceDate: json['attendance_date'] as String?,
      checkedInAt: json['checked_in_at'] as String? ?? '',
      deviceId: json['device_id'] as String?,
      status: json['status'] as String? ?? 'PRESENT',
    );
  }
}

class AttendanceSummary {
  final String date;
  final int totalStudents;
  final int presentCount;
  final int absentCount;
  final int faceCount;
  final int rfidCount;
  final double attendanceRate;
  final List<AttendanceLog> recentLogs;

  const AttendanceSummary({
    required this.date,
    required this.totalStudents,
    required this.presentCount,
    required this.absentCount,
    required this.faceCount,
    required this.rfidCount,
    required this.attendanceRate,
    required this.recentLogs,
  });

  factory AttendanceSummary.fromJson(Map<String, dynamic> json) {
    final logs = (json['recent_logs'] as List<dynamic>? ?? [])
        .map((e) => AttendanceLog.fromJson(e as Map<String, dynamic>))
        .toList();
    return AttendanceSummary(
      date: json['date'] as String? ?? '',
      totalStudents: (json['total_students'] as num?)?.toInt() ?? 0,
      presentCount: (json['present_count'] as num?)?.toInt() ?? 0,
      absentCount: (json['absent_count'] as num?)?.toInt() ?? 0,
      faceCount: (json['face_count'] as num?)?.toInt() ?? 0,
      rfidCount: (json['rfid_count'] as num?)?.toInt() ?? 0,
      attendanceRate: (json['attendance_rate'] as num?)?.toDouble() ?? 0.0,
      recentLogs: logs,
    );
  }
}

class AttendanceActionResult {
  final bool ok;
  final String code;
  final String message;
  final double? confidence;
  final AttendanceLog? attendance;
  final HardwareFeedback hardwareFeedback;
  final String? detail;
  final int elapsedMs;

  const AttendanceActionResult({
    required this.ok,
    required this.code,
    required this.message,
    this.confidence,
    required this.attendance,
    required this.hardwareFeedback,
    this.detail,
    this.elapsedMs = 0,
  });

  factory AttendanceActionResult.fromJson(
    Map<String, dynamic> json, {
    int elapsedMs = 0,
  }) {
    final att = json['attendance'] != null
        ? AttendanceLog.fromJson(json['attendance'] as Map<String, dynamic>)
        : null;
    final topConf = (json['confidence'] as num?)?.toDouble();
    return AttendanceActionResult(
      ok: json['ok'] as bool? ?? false,
      code: json['code'] as String? ?? 'UNKNOWN',
      message: json['message'] as String? ?? '',
      confidence: topConf ?? att?.confidence,
      attendance: att,
      hardwareFeedback: HardwareFeedback.fromJson(
        (json['hardware_feedback'] as Map<String, dynamic>?) ?? {},
      ),
      detail: json['detail'] as String?,
      elapsedMs: elapsedMs,
    );
  }
}

class DeviceEventItem {
  final int id;
  final String eventTime;
  final String method;
  final String deviceId;
  final String resultCode;
  final String? detail;

  const DeviceEventItem({
    required this.id,
    required this.eventTime,
    required this.method,
    required this.deviceId,
    required this.resultCode,
    this.detail,
  });

  factory DeviceEventItem.fromJson(Map<String, dynamic> json) {
    return DeviceEventItem(
      id: (json['id'] as num).toInt(),
      eventTime: json['event_time'] as String? ?? '',
      method: json['method'] as String? ?? 'FACE',
      deviceId: json['device_id'] as String? ?? '',
      resultCode: json['result_code'] as String? ?? 'UNKNOWN',
      detail: json['detail'] as String?,
    );
  }
}

class LastFacePhotoMeta {
  final bool hasPhoto;
  final int captureId;
  final String? deviceId;
  final String? capturedAt;
  final bool ok;
  final String code;
  final String message;
  final String? studentName;
  final double? confidence;
  final String? detail;

  const LastFacePhotoMeta({
    required this.hasPhoto,
    required this.captureId,
    this.deviceId,
    this.capturedAt,
    required this.ok,
    required this.code,
    required this.message,
    this.studentName,
    this.confidence,
    this.detail,
  });

  String get formattedTime {
    if (capturedAt == null || capturedAt!.isEmpty) return '-';
    try {
      final parsed = DateTime.parse(capturedAt!).toLocal();
      final hh = parsed.hour.toString().padLeft(2, '0');
      final mm = parsed.minute.toString().padLeft(2, '0');
      final ss = parsed.second.toString().padLeft(2, '0');
      return '$hh:$mm:$ss';
    } catch (_) {
      return capturedAt!;
    }
  }

  factory LastFacePhotoMeta.fromJson(Map<String, dynamic> json) {
    return LastFacePhotoMeta(
      hasPhoto: json['has_photo'] as bool? ?? false,
      captureId: (json['capture_id'] as num?)?.toInt() ?? 0,
      deviceId: json['device_id'] as String?,
      capturedAt: json['captured_at'] as String?,
      ok: json['ok'] as bool? ?? false,
      code: json['code'] as String? ?? '',
      message: json['message'] as String? ?? '',
      studentName: json['student_name'] as String?,
      confidence: (json['confidence'] as num?)?.toDouble(),
      detail: json['detail'] as String?,
    );
  }
}

class EspCameraStatus {
  final bool online;
  final bool hasFrame;
  final int frameId;
  final String? deviceId;
  final String? updatedAt;
  final double? ageSeconds;
  final double fps;
  final String? streamUrl;
  final bool pullConnected;
  final String? pullError;

  const EspCameraStatus({
    required this.online,
    required this.hasFrame,
    required this.frameId,
    this.deviceId,
    this.updatedAt,
    this.ageSeconds,
    this.fps = 0.0,
    this.streamUrl,
    this.pullConnected = false,
    this.pullError,
  });

  factory EspCameraStatus.fromJson(Map<String, dynamic> json) {
    return EspCameraStatus(
      online: json['online'] as bool? ?? false,
      hasFrame: json['has_frame'] as bool? ?? false,
      frameId: (json['frame_id'] as num?)?.toInt() ?? 0,
      deviceId: json['device_id'] as String?,
      updatedAt: json['updated_at'] as String?,
      ageSeconds: (json['age_seconds'] as num?)?.toDouble(),
      fps: (json['fps'] as num?)?.toDouble() ?? 0.0,
      streamUrl: json['stream_url'] as String?,
      pullConnected: json['pull_connected'] as bool? ?? false,
      pullError: json['pull_error'] as String?,
    );
  }
}
