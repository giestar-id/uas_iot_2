import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';

import '../models/attendance.dart';
import '../models/ml_status.dart';
import '../models/student.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class AttendanceApiService {
  final String baseUrl;
  final String apiKey;
  late final Dio _dio;

  AttendanceApiService({required this.baseUrl, this.apiKey = ''}) {
    _dio = Dio(
      BaseOptions(
        baseUrl: '$baseUrl/api/v1',
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 25),
        sendTimeout: const Duration(seconds: 20),
        headers: {
          if (apiKey.isNotEmpty) 'X-API-Key': apiKey,
        },
      ),
    );
  }

  ApiException _handleError(Object error) {
    if (error is DioException) {
      final status = error.response?.statusCode;
      final data = error.response?.data;
      if (data is Map && data['detail'] != null) {
        return ApiException(data['detail'].toString(), statusCode: status);
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.connectionError) {
        return ApiException(
          'Tidak dapat terhubung ke server ($baseUrl). Pastikan backend FastAPI berjalan dan jaringan/port 8000 dapat diakses.',
        );
      }
      if (error.type == DioExceptionType.receiveTimeout) {
        return ApiException('Server terlalu lama merespons (timeout).');
      }
      return ApiException(
        error.message ?? 'Kesalahan jaringan ($status)',
        statusCode: status,
      );
    }
    return ApiException(error.toString());
  }

  Future<HealthStatus> checkHealth() async {
    final sw = Stopwatch()..start();
    try {
      final res = await _dio.get<Map<String, dynamic>>('/health');
      sw.stop();
      return HealthStatus.fromJson(res.data!, latencyMs: sw.elapsedMilliseconds);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<AttendanceSummary> getSummary({String? date}) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/attendance/summary',
        queryParameters: {
          if (date != null && date.isNotEmpty) 'date': date,
        },
      );
      return AttendanceSummary.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<List<AttendanceLog>> getAttendanceLogs({
    String? date,
    String? method,
    String? className,
    String? search,
  }) async {
    try {
      final res = await _dio.get<List<dynamic>>(
        '/attendance',
        queryParameters: {
          if (date != null && date.isNotEmpty) 'date': date,
          if (method != null && method != 'ALL') 'method': method,
          if (className != null && className.isNotEmpty) 'class_name': className,
          if (search != null && search.isNotEmpty) 'search': search,
        },
      );
      return (res.data ?? [])
          .map((e) => AttendanceLog.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<String> exportAttendanceCsv({
    String? date,
    String? method,
  }) async {
    try {
      final res = await _dio.get<String>(
        '/attendance/export',
        queryParameters: {
          if (date != null && date.isNotEmpty) 'date': date,
          if (method != null && method != 'ALL') 'method': method,
        },
        options: Options(responseType: ResponseType.plain),
      );
      return res.data ?? '';
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<String?> getLastUnregisteredRfid() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/rfid/last-unregistered');
      return res.data?['rfid_uid'] as String?;
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<List<DeviceEventItem>> getRecentDeviceEvents({int limit = 5}) async {
    try {
      final res = await _dio.get<List<dynamic>>(
        '/attendance/events',
        queryParameters: {'limit': limit},
      );
      return (res.data ?? [])
          .map((e) => DeviceEventItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw _handleError(e);
    }
  }

  String lastFacePhotoUrl(int captureId) {
    final keyParam = apiKey.isNotEmpty
        ? '&api_key=${Uri.encodeQueryComponent(apiKey)}'
        : '';
    return '$baseUrl/api/v1/attendance/last-photo?v=$captureId$keyParam';
  }

  Future<LastFacePhotoMeta> getLastFacePhotoMeta() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/attendance/last-photo/meta',
      );
      return LastFacePhotoMeta.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  String espLatestFrameUrl(int frameId) {
    final keyParam = apiKey.isNotEmpty
        ? '&api_key=${Uri.encodeQueryComponent(apiKey)}'
        : '';
    return '$baseUrl/api/v1/camera/esp/latest.jpg?v=$frameId$keyParam';
  }

  String espStreamUrl({int maxFps = 30}) {
    final keyParam = apiKey.isNotEmpty
        ? '&api_key=${Uri.encodeQueryComponent(apiKey)}'
        : '';
    return '$baseUrl/api/v1/camera/esp/stream?max_fps=$maxFps$keyParam';
  }

  Future<EspCameraStatus> getEspCameraStatus() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/camera/esp/status');
      return EspCameraStatus.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<EspCameraStatus> setEspCameraSource({
    required String streamUrl,
    String deviceId = 'esp32s3-cam-1',
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/camera/esp/source',
        data: {
          'stream_url': streamUrl.trim(),
          'device_id': deviceId,
        },
      );
      return EspCameraStatus.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<AttendanceActionResult> captureEspFrameAttendance() async {
    final sw = Stopwatch()..start();
    try {
      final res = await _dio.post<Map<String, dynamic>>('/camera/esp/capture');
      sw.stop();
      return AttendanceActionResult.fromJson(
        res.data!,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<AttendanceActionResult> submitFaceAttendance(
    XFile photo, {
    String deviceId = 'laptop-webcam-1',
  }) async {
    final sw = Stopwatch()..start();
    try {
      final bytes = await photo.readAsBytes();
      final name = photo.name.isNotEmpty ? photo.name : 'webcam_capture.jpg';
      final formData = FormData.fromMap({
        'image': MultipartFile.fromBytes(bytes, filename: name),
        'device_id': deviceId,
      });
      final res = await _dio.post<Map<String, dynamic>>(
        '/attendance/face',
        data: formData,
        options: Options(receiveTimeout: const Duration(seconds: 30)),
      );
      sw.stop();
      return AttendanceActionResult.fromJson(
        res.data!,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<List<Student>> getStudents({String? search}) async {
    try {
      final res = await _dio.get<List<dynamic>>(
        '/students',
        queryParameters: {
          if (search != null && search.isNotEmpty) 'search': search,
        },
      );
      return (res.data ?? [])
          .map((e) => Student.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<Student> createStudent({
    required String nis,
    required String name,
    required String className,
    String? rfidUid,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/students',
        data: {
          'nis': nis,
          'name': name,
          'class_name': className,
          if (rfidUid != null && rfidUid.trim().isNotEmpty)
            'rfid_uid': rfidUid.trim(),
        },
      );
      return Student.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<Student> updateStudent({
    required int id,
    required String nis,
    required String name,
    required String className,
    String? rfidUid,
    bool clearRfid = false,
  }) async {
    try {
      final res = await _dio.put<Map<String, dynamic>>(
        '/students/$id',
        data: {
          'nis': nis,
          'name': name,
          'class_name': className,
          if (clearRfid)
            'clear_rfid': true
          else if (rfidUid != null && rfidUid.trim().isNotEmpty)
            'rfid_uid': rfidUid.trim(),
        },
      );
      return Student.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<void> deleteStudent(int id) async {
    try {
      await _dio.delete('/students/$id');
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<FaceUploadResult> uploadStudentFaces({
    required int studentId,
    required List<XFile> imageFiles,
    String source = 'FLUTTER',
  }) async {
    try {
      final multipartFiles = <MultipartFile>[];
      for (final file in imageFiles) {
        final bytes = await file.readAsBytes();
        final name = file.name.isNotEmpty ? file.name : 'face_sample.jpg';
        multipartFiles.add(MultipartFile.fromBytes(bytes, filename: name));
      }
      final formData = FormData.fromMap({
        'images': multipartFiles,
        'source': source,
      });
      final res = await _dio.post<Map<String, dynamic>>(
        '/students/$studentId/faces',
        data: formData,
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      return FaceUploadResult.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<int> deleteStudentFaces({
    required int studentId,
    String? source,
  }) async {
    try {
      final res = await _dio.delete<Map<String, dynamic>>(
        '/students/$studentId/faces',
        queryParameters: {
          if (source != null && source.isNotEmpty) 'source': source,
        },
      );
      return (res.data?['deleted_count'] as num?)?.toInt() ?? 0;
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<MlStatus> getMlStatus() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/ml/status');
      return MlStatus.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<MlEvaluation> getMlEvaluation() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/ml/evaluation');
      return MlEvaluation.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }

  Future<MlTrainResult> trainMlModel({
    String? source,
    double? testSize,
    double? cParam,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/ml/train',
        data: {
          if (source != null && source.isNotEmpty) 'source': source,
          if (testSize != null) 'test_size': testSize,
          if (cParam != null) 'c_param': cParam,
        },
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      return MlTrainResult.fromJson(res.data!);
    } catch (e) {
      throw _handleError(e);
    }
  }
}
