import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<String> saveCsvImpl(String filename, String csvContent) async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File('${dir.path}${Platform.pathSeparator}$filename');
  await file.writeAsString(csvContent);
  return file.path;
}
