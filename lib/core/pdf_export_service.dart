// lib/core/pdf_export_service.dart
//
// Rapor satırlarını PDF olarak indirir/yazdırır.
// • Fontlar statik cache'de tutulur — her export'ta tekrar yüklenmez.
// • Kontrol karakterleri (U+0000-U+001F, U+007F) temizlenir → "Unable to find
//   a font to draw" hatasını önler.
// • Web'de Printing.sharePdf → doğru isimle indirme; native'de layoutPdf.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class PdfExportService {
  // Font cache — assetleri her seferinde okuma
  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<(pw.Font regular, pw.Font bold)> _loadFonts() async {
    _regular ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Arial.ttf'));
    _bold    ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Arial-Bold.ttf'));
    return (_regular!, _bold!);
  }

  // PDF içindeki görünmez kontrol karakterlerini temizler.
  // U+001E (Record Separator) gibi karakterler Arial'da glyph bulunamadı hatasına yol açar.
  static String _clean(String text) =>
      text.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '').trim();

  /// EKLENDİ (08.07.2026 — UI/UX turu): NotificationReport uçlarının ham
  /// (Map<String,dynamic>) satırlarını PDF'e döker. Alan adları sunucu
  /// tarafında henüz kesinleşmediği için (bkz. notification_reports_screen.dart)
  /// sabit bir kolon şeması VARSAYILMAZ — kolonlar, satırlarda GERÇEKTEN
  /// bulunan anahtarlardan otomatik çıkarılır.
  /// [filterSummary] EKLENDİ (09.07.2026 — "PDF/Excel her kategoride
  /// filtrelere özel olmalı" talimatı): o an ekranda aktif olan filtrelerin
  /// (tarih aralığı, eşik, arama metni vb.) okunabilir özeti — verilirse
  /// PDF başlığının altında ayrı bir satırda gösterilir. Böylece dosya,
  /// uygulama kapatıldıktan sonra da HANGİ filtreyle alındığını belli eder.
  static Future<void> exportReportRows(
    List<Map<String, dynamic>> rows, {
    required String title,
    required String firmName,
    String? filterSummary,
  }) async {
    if (rows.isEmpty) return;
    final (regular, bold) = await _loadFonts();

    final now = DateTime.now();
    final firm = firmName.replaceAll(RegExp(r'^SMSUIT_', caseSensitive: false), '').trim();
    final dateStr = '${now.day.toString().padLeft(2, '0')}.'
        '${now.month.toString().padLeft(2, '0')}.${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final dateSuffix = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final safeTitle = title.replaceAll(RegExp(r'[^A-Za-z0-9ığüşöçİĞÜŞÖÇ]'), '');
    final filename = 'SMGuard_${firm.isEmpty ? "Firma" : firm}_${safeTitle}_$dateSuffix.pdf';

    // Kolonlar: tüm satırlarda görülen anahtarların BİRLEŞİMİ, ilk satırın
    // sırasıyla başlayarak — makul bir genişlik için en fazla 6 kolon.
    final columns = <String>[];
    for (final r in rows) {
      for (final k in r.keys) {
        if (!columns.contains(k)) columns.add(k);
      }
    }
    final visibleColumns = columns.take(6).toList();

    final doc = pw.Document(compress: true);
    doc.addPage(pw.MultiPage(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      header: (ctx) {
        if (ctx.pageNumber > 1) return pw.SizedBox();
        return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('SM Guard · $firm · $title', style: pw.TextStyle(font: bold, fontSize: 16)),
          pw.SizedBox(height: 4),
          pw.Text('Oluşturulma: $dateStr  |  Toplam ${rows.length} kayıt',
              style: pw.TextStyle(font: regular, fontSize: 9, color: PdfColors.grey700)),
          if (filterSummary != null && filterSummary.isNotEmpty) ...[
            pw.SizedBox(height: 2),
            pw.Text('Filtre: ${_clean(filterSummary)}',
                style: pw.TextStyle(font: regular, fontSize: 9, color: PdfColors.grey700, fontStyle: pw.FontStyle.italic)),
          ],
          pw.SizedBox(height: 8),
          pw.Divider(color: PdfColors.grey400),
          pw.SizedBox(height: 6),
        ]);
      },
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Sayfa ${ctx.pageNumber} / ${ctx.pagesCount}',
            style: pw.TextStyle(font: regular, fontSize: 8, color: PdfColors.grey600)),
      ),
      build: (ctx) => [
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey300),
              children: [for (final c in visibleColumns) _cell(c, bold, isHeader: true)],
            ),
            for (final r in rows)
              pw.TableRow(children: [
                for (final c in visibleColumns) _cell(_clean(r[c]?.toString() ?? '-'), regular),
              ]),
          ],
        ),
      ],
    ));

    final bytes = await doc.save();
    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } else {
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: filename);
    }
  }

  static pw.Widget _cell(String text, pw.Font font,
      {bool isHeader = false, PdfColor? color}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          font:     font,
          fontSize: isHeader ? 9 : 8.5,
          color:    color ?? PdfColors.black,
        ),
      ),
    );
  }
}
