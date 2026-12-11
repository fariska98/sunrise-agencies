import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:web/web.dart' as web;

import 'xlsx.dart';

/// Saves [text] as a file through the browser (the app is web-only in v1).
void downloadTextFile(String filename, String text, {String mime = 'text/csv'}) {
  // BOM so Excel opens UTF-8 (₹, regional names) correctly.
  final bytes = utf8.encode('﻿$text');
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: '$mime;charset=utf-8'));
  final url = web.URL.createObjectURL(blob);
  (web.document.createElement('a') as web.HTMLAnchorElement)
    ..href = url
    ..download = filename
    ..click();
  web.URL.revokeObjectURL(url);
}

/// Saves binary [bytes] (e.g. a PDF) as a file through the browser.
void downloadBytes(String filename, List<int> bytes, {String mime = 'application/pdf'}) {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final blob = web.Blob([data.toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  (web.document.createElement('a') as web.HTMLAnchorElement)
    ..href = url
    ..download = filename
    ..click();
  web.URL.revokeObjectURL(url);
}

/// Saves a table as CSV or Excel (.xlsx). The first row is the header.
void downloadTable(String fileBase, List<List<Object?>> rows, {required bool excel, String? sheet}) {
  if (excel) {
    downloadBytes('$fileBase.xlsx', buildXlsx(rows, sheetName: sheet ?? 'Report'), mime: xlsxMime);
  } else {
    downloadTextFile('$fileBase.csv', csv.encode(rows));
  }
}
