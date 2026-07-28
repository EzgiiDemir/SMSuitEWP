// lib/features/reports/extra_reports_screen.dart
//
// Sayım Farkı ve Ödenmemiş Evraklar raporlarının ortak ekranı — hangi
// kategorinin gösterileceği initialType parametresiyle belirlenir (bkz.
// extra_reports_service.dart).

import 'package:flutter/material.dart';
import '../../core/csv_export_service.dart';
import '../../core/export_toolbar.dart';
import '../../core/insight_engine.dart';
import '../../core/insight_panel.dart';
import '../../core/pdf_export_service.dart';
import '../../core/responsive.dart';
import '../../core/row_detail_sheet.dart';
import '../../core/seen_store.dart';
import '../../core/session.dart';
import 'extra_report_model.dart';
import 'extra_reports_service.dart';

class ExtraReportsScreen extends StatefulWidget {
  final ExtraReportType initialType;
  const ExtraReportsScreen({super.key, this.initialType = ExtraReportType.inventoryDiff});

  @override
  State<ExtraReportsScreen> createState() => _ExtraReportsScreenState();
}

/// Sayım Farkı için hızlı tarih aralığı seçimi — karşılaştırma her zaman
/// güncel tarihe göre dinamik hesaplanır (ör. "7 Gün" bugünden 7 gün
/// öncesine kadar olan sayımları gösterir). /api/InventoryCounts/WithDifferences
/// sunucu tarafında tarih parametresi almadığı için bu filtre istemci
/// tarafında, zaten çekilmiş satırların gerçek countDate alanı üzerinden
/// uygulanır.
enum InventoryDateRange { all, today, twoDays, sevenDays, thirtyDays }

extension InventoryDateRangeX on InventoryDateRange {
  String get label => switch (this) {
        InventoryDateRange.all => 'Tümü',
        InventoryDateRange.today => 'Bugün',
        InventoryDateRange.twoDays => 'Son 2 Gün',
        InventoryDateRange.sevenDays => 'Son 7 Gün',
        InventoryDateRange.thirtyDays => 'Son 30 Gün',
      };
  int? get daysBack => switch (this) {
        InventoryDateRange.all => null,
        InventoryDateRange.today => 0,
        InventoryDateRange.twoDays => 2,
        InventoryDateRange.sevenDays => 7,
        InventoryDateRange.thirtyDays => 30,
      };

  bool matches(DateTime? countDate) {
    final back = daysBack;
    if (back == null) return true;
    if (countDate == null) return false;
    final now = DateTime.now();
    final cutoff = DateTime(now.year, now.month, now.day).subtract(Duration(days: back));
    final day = DateTime(countDate.year, countDate.month, countDate.day);
    return !day.isBefore(cutoff);
  }
}

enum _SortMode { defaultOrder, nameAsc, nameDesc, riskDesc, dateDesc, dateAsc }

extension on _SortMode {
  String get label => switch (this) {
        _SortMode.defaultOrder => 'Varsayılan Sıra',
        _SortMode.nameAsc => 'A - Z',
        _SortMode.nameDesc => 'Z - A',
        _SortMode.riskDesc => 'Riskliden Risksize',
        _SortMode.dateDesc => 'Yeniden Eskiye',
        _SortMode.dateAsc => 'Eskiden Yeniye',
      };
}

class _ExtraReportsScreenState extends State<ExtraReportsScreen> {
  late ExtraReportType _type;
  List<InventoryDifference> _invDiffRows = [];
  List<UnpaidVoucher> _voucherRows = [];
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  final _searchCtrl = TextEditingController();
  String _search = '';
  DateTime? _startDate;
  DateTime? _endDate;
  InventoryDateRange _dateRange = InventoryDateRange.all;
  _SortMode _sortMode = _SortMode.defaultOrder;

  // "Görüldü" işareti satırı listeden kaldırmaz (bkz. row_detail_sheet.dart)
  // ama isteyen "Sadece Görülmeyenler" ile listeyi daraltabilir.
  Set<String> _seenKeys = {};
  bool _onlyUnseen = false;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<InventoryDifference> get _invDiffFilteredByDate {
    var rows = _dateRange == InventoryDateRange.all
        ? _invDiffRows
        : _invDiffRows.where((d) => _dateRange.matches(d.countDate)).toList();
    switch (_sortMode) {
      case _SortMode.defaultOrder:
        break;
      case _SortMode.nameAsc:
        rows = [...rows]..sort((a, b) => a.productName.compareTo(b.productName));
        break;
      case _SortMode.nameDesc:
        rows = [...rows]..sort((a, b) => b.productName.compareTo(a.productName));
        break;
      case _SortMode.riskDesc:
        rows = [...rows]..sort((a, b) => b.effectiveDifference.abs().compareTo(a.effectiveDifference.abs()));
        break;
      case _SortMode.dateDesc:
        rows = [...rows]..sort((a, b) => (b.countDate ?? DateTime(1900)).compareTo(a.countDate ?? DateTime(1900)));
        break;
      case _SortMode.dateAsc:
        rows = [...rows]..sort((a, b) => (a.countDate ?? DateTime(1900)).compareTo(b.countDate ?? DateTime(1900)));
        break;
    }
    return rows;
  }

  List<UnpaidVoucher> get _vouchersSorted {
    var rows = _voucherRows;
    switch (_sortMode) {
      case _SortMode.defaultOrder:
        break;
      case _SortMode.nameAsc:
        rows = [...rows]..sort((a, b) => a.currentExplanation.compareTo(b.currentExplanation));
        break;
      case _SortMode.nameDesc:
        rows = [...rows]..sort((a, b) => b.currentExplanation.compareTo(a.currentExplanation));
        break;
      case _SortMode.riskDesc:
        rows = [...rows]..sort((a, b) => b.remainderAmount.abs().compareTo(a.remainderAmount.abs()));
        break;
      case _SortMode.dateDesc:
        rows = [...rows]..sort((a, b) => (b.issueDate ?? DateTime(1900)).compareTo(a.issueDate ?? DateTime(1900)));
        break;
      case _SortMode.dateAsc:
        rows = [...rows]..sort((a, b) => (a.issueDate ?? DateTime(1900)).compareTo(b.issueDate ?? DateTime(1900)));
        break;
    }
    return rows;
  }

  List<Map<String, dynamic>> get _rowsAsMaps => switch (_type) {
        ExtraReportType.inventoryDiff => _invDiffFilteredByDate.map((e) => e.toRow()).toList(),
        ExtraReportType.unpaidVouchers => _vouchersSorted.map((e) => e.toRow()).toList(),
      };

  /// _openRowDetail'daki anahtar mantığıyla BİREBİR aynı olmalı.
  String _rowKeyFor(Map<String, dynamic> row) {
    if (_type == ExtraReportType.inventoryDiff) {
      final match = _invDiffRows.where((d) => d.documentNo == row['Evrak No'] && d.barcode == row['Barkod']);
      if (match.isNotEmpty) return '${match.first.documentNo}|${match.first.barcode}';
    } else if (_type == ExtraReportType.unpaidVouchers) {
      final match = _voucherRows.where((v) => v.voucherNo == row['Evrak No'] && v.currentCode == row['Cari Kodu']);
      if (match.isNotEmpty) return '${match.first.voucherNo}|${match.first.currentCode}';
    }
    return SeenStore.rowKey(row);
  }

  List<Map<String, dynamic>> get _filteredMaps {
    var rows = _rowsAsMaps;
    if (_onlyUnseen) rows = rows.where((r) => !_seenKeys.contains(_rowKeyFor(r))).toList();
    if (_search.trim().isEmpty) return rows;
    final q = _search.trim().toLowerCase();
    return rows.where((r) => r.values.any((v) => (v?.toString() ?? '').toLowerCase().contains(q))).toList();
  }

  Future<void> _loadSeenKeys() async {
    final keys = await SeenStore.getAll(_type.name);
    if (mounted) setState(() => _seenKeys = keys);
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    _loadSeenKeys();
    try {
      switch (_type) {
        case ExtraReportType.inventoryDiff:
          _invDiffRows = await ExtraReportsService.getInventoryDifferences();
          break;
        case ExtraReportType.unpaidVouchers:
          _voucherRows = await ExtraReportsService.getUnpaidVouchers(
            startDate: _startDate,
            endDate: _endDate,
          );
          break;
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = 'Rapor alınamadı: $e'; _loading = false; });
    }
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> _pickDate({required bool isStart}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (isStart ? _startDate : _endDate) ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null) return;
    setState(() { if (isStart) _startDate = picked; else _endDate = picked; });
    _load();
  }

  String get _filterSummary {
    final parts = <String>[];
    if (_type == ExtraReportType.inventoryDiff && _dateRange != InventoryDateRange.all) {
      parts.add('Karşılaştırma Aralığı: ${_dateRange.label} (bugüne göre)');
    }
    if (_type == ExtraReportType.unpaidVouchers && (_startDate != null || _endDate != null)) {
      final s = _startDate != null ? _fmtDate(_startDate!) : 'varsayılan';
      final e = _endDate != null ? _fmtDate(_endDate!) : 'varsayılan';
      parts.add('Tarih: $s – $e');
    }
    if (_sortMode != _SortMode.defaultOrder) parts.add('Sıralama: ${_sortMode.label}');
    if (_search.trim().isNotEmpty) parts.add('Arama: "${_search.trim()}"');
    return parts.isEmpty ? 'Yok' : parts.join(', ');
  }

  Future<void> _export({required bool asExcel}) async {
    final rows = _filteredMaps;
    if (rows.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      if (asExcel) {
        await CsvExportService.exportReportRows(rows, title: _type.label, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
      } else {
        await PdfExportService.exportReportRows(rows, title: _type.label, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${asExcel ? "Excel" : "PDF"} oluşturulamadı: $e'),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  List<Insight> get _insights {
    if (_type == ExtraReportType.inventoryDiff) {
      return InsightEngine.analyzeInventoryDifferences(_invDiffFilteredByDate);
    }
    return InsightEngine.analyzeUnpaidVouchers(_voucherRows);
  }

  /// Her iki kategori de tam şemalı tipli model olduğu için (InventoryDifference
  /// / UnpaidVoucher) ikisi de "Giriş-Gelişme-Sonuç-Çözüm" formatlı analiz
  /// üretir (bkz. insight_engine.dart).
  void _openRowDetail(Map<String, dynamic> row) {
    Insight insight;
    if (_type == ExtraReportType.inventoryDiff) {
      final match = _invDiffRows.where((d) => d.documentNo == row['Evrak No'] && d.barcode == row['Barkod']);
      insight = match.isNotEmpty
          ? InsightEngine.analyzeSingleInventoryDifference(match.first)
          : InsightEngine.analyzeSingleGenericRow(_type.label, row);
    } else {
      final match = _voucherRows.where((v) => v.voucherNo == row['Evrak No'] && v.currentCode == row['Cari Kodu']);
      insight = match.isNotEmpty
          ? InsightEngine.analyzeSingleUnpaidVoucher(match.first)
          : InsightEngine.analyzeSingleGenericRow(_type.label, row);
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => RowDetailSheet(
        title: _type.label,
        insight: insight,
        row: row,
        seenNamespace: _type.name,
        seenKey: _rowKeyFor(row),
      ),
    ).then((_) => _loadSeenKeys());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filteredMaps;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(_type.label),
        actions: [
          ExportToolbar(
            exporting: _exporting,
            hasData: filtered.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      // Kategori sadece giriş noktasından (Dashboard kartı / bildirim
      // listesi) belirlenir — bu ekranda kategori değiştirme seçeneği yok.
      // Başka kategoriye geçmek isteyen kullanıcı geri dönüp ilgili karta
      // tekrar dokunur.
      body: ResponsiveCenter(child: Column(children: [
        // Sayım Farkı karşılaştırması her zaman güncel tarihe göre dinamik
        // hesaplanır. Sunucu tarih parametresi almadığı için (WithDifferences
        // uç noktası parametresiz) bu filtre istemci tarafında, gerçek
        // countDate alanı üzerinden uygulanır.
        if (_type == ExtraReportType.inventoryDiff)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(children: [
              Icon(Icons.event_outlined, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Text('Sayım Tarihi:', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<InventoryDateRange>(
                    isExpanded: true,
                    isDense: true,
                    value: _dateRange,
                    style: TextStyle(fontSize: 12.5, color: cs.onSurface, fontWeight: FontWeight.w600),
                    items: [
                      for (final r in InventoryDateRange.values)
                        DropdownMenuItem(value: r, child: Text(r.label)),
                    ],
                    onChanged: (v) { if (v != null) setState(() => _dateRange = v); },
                  ),
                ),
              ),
            ]),
          ),
        if (_type == ExtraReportType.unpaidVouchers)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.date_range, size: 15),
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                  label: Text(_startDate == null ? 'Başlangıç: varsayılan' : 'Başlangıç: ${_fmtDate(_startDate!)}',
                      style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
                  onPressed: () => _pickDate(isStart: true),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.date_range, size: 15),
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                  label: Text(_endDate == null ? 'Bitiş: varsayılan' : 'Bitiş: ${_fmtDate(_endDate!)}',
                      style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
                  onPressed: () => _pickDate(isStart: false),
                ),
              ),
              if (_startDate != null || _endDate != null)
                IconButton(
                  icon: const Icon(Icons.restart_alt, size: 18),
                  tooltip: 'Varsayılan aralığa dön',
                  onPressed: () { setState(() { _startDate = null; _endDate = null; }); _load(); },
                ),
            ]),
          ),
        if (!_loading && _error == null && _rowsAsMaps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                avatar: Icon(_onlyUnseen ? Icons.visibility_off : Icons.visibility_off_outlined, size: 14),
                label: const Text('Sadece Görülmeyenler'),
                selected: _onlyUnseen,
                onSelected: (v) => setState(() => _onlyUnseen = v),
                visualDensity: VisualDensity.compact,
                labelStyle: const TextStyle(fontSize: 11),
                showCheckmark: false,
              ),
            ),
          ),
        if (!_loading && _error == null && _rowsAsMaps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Sonuçlarda ara...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _search.isEmpty
                    ? null
                    : IconButton(icon: const Icon(Icons.clear, size: 18),
                        onPressed: () { _searchCtrl.clear(); setState(() => _search = ''); }),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        if (!_loading && _error == null && _rowsAsMaps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(children: [
              Icon(Icons.sort, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<_SortMode>(
                    isExpanded: true,
                    isDense: true,
                    value: _sortMode,
                    style: TextStyle(fontSize: 12, color: cs.onSurface),
                    items: [
                      for (final s in _SortMode.values)
                        DropdownMenuItem(value: s, child: Text(s.label)),
                    ],
                    onChanged: (v) { if (v != null) setState(() => _sortMode = v); },
                  ),
                ),
              ),
            ]),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('Tekrar Dene')),
                      ]),
                    ))
                  : filtered.isEmpty
                      ? Center(child: Text(_rowsAsMaps.isEmpty ? 'Kayıt yok.' : 'Aramaya uyan sonuç yok.',
                          style: TextStyle(color: cs.onSurfaceVariant)))
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: 1 + filtered.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              if (i == 0) return InsightPanel(insights: _insights, totalCount: filtered.length);
                              final row = filtered[i - 1];
                              return _RowCard(
                                row: row,
                                onTap: () => _openRowDetail(row),
                                isSeen: _seenKeys.contains(_rowKeyFor(row)),
                              );
                            },
                          ),
                        ),
        ),
      ])),
    );
  }
}

class _RowCard extends StatelessWidget {
  final Map<String, dynamic> row;
  final VoidCallback? onTap;
  final bool isSeen;
  const _RowCard({required this.row, this.onTap, this.isSeen = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSeen ? cs.surfaceContainerLowest : cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (isSeen) ...[
            Icon(Icons.check_circle, size: 16, color: Colors.green.shade600),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                for (final e in row.entries)
                  SizedBox(
                    width: 160,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.key, style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
                      Text(e.value?.toString() ?? '-',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis),
                    ]),
                  ),
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(Icons.chevron_right, size: 18, color: cs.onSurfaceVariant),
          ],
        ]),
      ),
    );
  }
}
