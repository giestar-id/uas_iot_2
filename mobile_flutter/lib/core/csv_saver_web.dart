import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

Future<String> saveCsvImpl(String filename, String csvContent) async {
  final bytes = utf8.encode(csvContent);
  final blob = web.Blob(
    <JSUint8Array>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename;
  anchor.click();
  web.URL.revokeObjectURL(url);
  return 'Diunduh melalui browser ($filename)';
}
