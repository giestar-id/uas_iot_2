import 'csv_saver_stub.dart'
    if (dart.library.io) 'csv_saver_io.dart'
    if (dart.library.js_interop) 'csv_saver_web.dart';

Future<String> saveCsvContent(String filename, String csvContent) {
  return saveCsvImpl(filename, csvContent);
}
