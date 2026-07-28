// lib/core/csv_export_service.dart
//
// 'excel' paketi, projenin kullandığı 'pdf' paketiyle çözülemeyen bir sürüm
// çakışması içinde (ikisi de farklı 'xml' sürümü istiyor). Bunun yerine
// bağımlılıksız 'csv' paketiyle, Excel'in doğrudan açabildiği .csv dosyası
// üretilir.

import 'dart:convert';
import 'dart:typed_data';
import 'package:csv/csv.dart' as csv;
import 'package:file_picker/file_picker.dart';

class CsvExportService {
  /// [filterSummary] verilirse, dosyanın başına o an aktif filtrelerin
  /// okunabilir özetini ayrı satırlar olarak ekler.
  static Future<void> exportReportRows(
    List<Map<String, dynamic>> rows, {
    required String title,
    required String firmName,
    String? filterSummary,
  }) async {
    if (rows.isEmpty) return;

    final columns = <String>[];
    for (final r in rows) {
      for (final k in r.keys) {
        if (!columns.contains(k)) columns.add(k);
      }
    }

    final now = DateTime.now();
    final dateStr = '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final data = <List<dynamic>>[
      ['SMSuit EWP', title],
      ['Firma', firmName],
      if (filterSummary != null && filterSummary.isNotEmpty) ['Filtre', filterSummary],
      ['Oluşturulma', dateStr],
      ['Toplam Kayıt', rows.length],
      [],
      columns,
      for (final r in rows) [for (final c in columns) r[c]?.toString() ?? ''],
    ];
    // Csv.excel(): ';' alan ayracı + UTF-8 BOM (Excel'in Türkçe karakterleri
    // doğru göstermesi için) — paketin kendi Excel-uyumlu hazır ayarı.
    final csvString = csv.Csv.excel().encode(data);
    final bytes = Uint8List.fromList(utf8.encode(csvString));

    final firm = firmName.replaceAll(RegExp(r'^SMSUIT_', caseSensitive: false), '').trim();
    final dateSuffix = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final safeTitle = title.replaceAll(RegExp(r'[^A-Za-z0-9ığüşöçİĞÜŞÖÇ]'), '');
    final filename = 'SMSuitEWP_${firm.isEmpty ? "Firma" : firm}_${safeTitle}_$dateSuffix.csv';

    await FilePicker.platform.saveFile(
      dialogTitle: 'Excel (CSV) Olarak Kaydet',
      fileName: filename,
      bytes: bytes,
      type: FileType.custom,
      allowedExtensions: const ['csv'],
    );
  }
}
