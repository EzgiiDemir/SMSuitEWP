// lib/core/export_toolbar.dart
//
// PDF ve Excel (CSV) dışa aktarma butonlarını tek bir ortak bileşende
// toplar — Cari Kartlar, Cari Detay, Stok Kartları, Raporlar ve Bildirimler
// ekranlarının hepsi aynı bileşeni kullanır.

import 'package:flutter/material.dart';

class ExportToolbar extends StatelessWidget {
  final bool exporting;
  final bool hasData;
  final VoidCallback onExportPdf;
  final VoidCallback onExportExcel;

  const ExportToolbar({
    super.key,
    required this.exporting,
    required this.hasData,
    required this.onExportPdf,
    required this.onExportExcel,
  });

  @override
  Widget build(BuildContext context) {
    if (exporting) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return PopupMenuButton<void Function()>(
      tooltip: 'Dışa Aktar',
      icon: const Icon(Icons.ios_share_outlined),
      enabled: hasData,
      onSelected: (fn) => fn(),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: onExportPdf,
          child: const Row(children: [
            Icon(Icons.picture_as_pdf_outlined, size: 18),
            SizedBox(width: 10),
            Text('PDF Olarak Dışa Aktar'),
          ]),
        ),
        PopupMenuItem(
          value: onExportExcel,
          child: const Row(children: [
            Icon(Icons.grid_on_outlined, size: 18),
            SizedBox(width: 10),
            Text('Excel Olarak Dışa Aktar'),
          ]),
        ),
      ],
    );
  }
}
