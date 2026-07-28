// lib/features/notifications/notification_reports_screen.dart
//
// /api/NotificationReport/* uçlarının detaylı liste görünümü — bildirimlerin
// arkasındaki gerçek ürün/cari satırlarını gösterir (ör. "Düşük Stok: 12
// ürün" bildirimine dokununca hangi 12 ürün olduğunu burada görürsünüz).
// Her satır tipli bir modelden (bkz. native_notification_report_models.dart)
// üretilen Türkçe toRow() çıktısını gösterir; ham sunucu alan adları
// kullanıcıya gösterilmez.
//
// Eşik değerleri (min. stok, fiyat kademesi, min. kâr marjı, cari kodu)
// burada DEĞİL, Ayarlar → Bildirim Ayarları'nda düzenlenir — bu ekran
// sadece o kayıtlı ayarlarla sonucu gösterir (bkz. _loadSetting).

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
import '../customers/customer_detail_screen.dart';
import '../customers/customer_service.dart';
import '../settings/settings_screen.dart';
import 'native_notification_model.dart';
import 'native_notification_report_models.dart';
import 'native_notification_service.dart';

extension SeverityUi on Severity {
  Color get color => switch (this) {
        Severity.critical => const Color(0xFFC62828), // kırmızı
        Severity.warning => const Color(0xFFEF6C00), // turuncu
        Severity.caution => const Color(0xFFF9A825), // sarı
      };
  String get label => switch (this) {
        Severity.critical => 'Kritik',
        Severity.warning => 'Uyarı',
        Severity.caution => 'Dikkat',
      };
}

enum _SortMode { defaultOrder, nameAsc, nameDesc, riskDesc }

extension on _SortMode {
  String get label => switch (this) {
        _SortMode.defaultOrder => 'Varsayılan Sıra',
        _SortMode.nameAsc => 'A - Z',
        _SortMode.nameDesc => 'Z - A',
        _SortMode.riskDesc => 'Riskliden Risksize',
      };
}

class NotificationReportsScreen extends StatefulWidget {
  final NativeNotificationType initialType;
  const NotificationReportsScreen({super.key, this.initialType = NativeNotificationType.lowStock});

  @override
  State<NotificationReportsScreen> createState() => _NotificationReportsScreenState();
}

class _NotificationReportsScreenState extends State<NotificationReportsScreen> {
  late NativeNotificationType _type;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  // Eşik ayarı (minStokEsigi/priceIndex/minProfitMargin/currentCode) artık
  // burada girilmiyor — Ayarlar'da kayıtlı NativeNotificationSetting'den
  // okunur (bkz. _load). null ise henüz ayar kaydedilmemiş demektir,
  // servis varsayılanlarıyla çalışılır.
  NativeNotificationSetting? _setting;

  // Sonuç içi arama — belirli bir kolona göre değil, satırdaki tüm
  // değerlere göre arar.
  final _searchCtrl = TextEditingController();
  String _searchText = '';
  _SortMode _sortMode = _SortMode.defaultOrder;

  // "Görüldü" işareti listeden satırı kaldırmaz, isteyen "Sadece
  // Görülmeyenler" ile daraltabilir (bkz. row_detail_sheet.dart).
  Set<String> _seenKeys = {};
  bool _onlyUnseen = false;

  String get _nameKey => _type == NativeNotificationType.overdueAccounts ? 'Cari Adı' : 'Ürün Adı';

  int _compareRows(int ia, int ib) {
    switch (_sortMode) {
      case _SortMode.defaultOrder:
        return 0;
      case _SortMode.nameAsc:
        return (_rows[ia][_nameKey]?.toString() ?? '').compareTo(_rows[ib][_nameKey]?.toString() ?? '');
      case _SortMode.nameDesc:
        return (_rows[ib][_nameKey]?.toString() ?? '').compareTo(_rows[ia][_nameKey]?.toString() ?? '');
      case _SortMode.riskDesc:
        final sa = ia < _severities.length ? _severities[ia].index : 99;
        final sb = ib < _severities.length ? _severities[ib].index : 99;
        return sa.compareTo(sb);
    }
  }

  // row ile severity'yi hizalı tutmak için önce indeks bazında filtrelenir
  // ve sıralanır, sonra ikisi ayrı listeler olarak (aynı sırada) döndürülür.
  List<int> get _filteredIndices {
    var indices = List<int>.generate(_rows.length, (i) => i);
    if (_onlyUnseen) indices = indices.where((i) => !_seenKeys.contains(SeenStore.rowKey(_rows[i]))).toList();
    if (_searchText.trim().isNotEmpty) {
      final q = _searchText.trim().toLowerCase();
      indices = indices.where((i) => _rows[i].values.any((v) => (v?.toString() ?? '').toLowerCase().contains(q))).toList();
    }
    if (_sortMode != _SortMode.defaultOrder) {
      indices = [...indices]..sort(_compareRows);
    }
    return indices;
  }

  List<Map<String, dynamic>> get _filteredRows => [for (final i in _filteredIndices) _rows[i]];
  List<Severity?> get _filteredSeverities =>
      [for (final i in _filteredIndices) (i < _severities.length ? _severities[i] : null)];

  Future<void> _loadSeenKeys() async {
    final keys = await SeenStore.getAll(_type.name);
    if (mounted) setState(() => _seenKeys = keys);
  }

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

  String get _filterSummary {
    final parts = <String>['Eşik: Ayarlar\'dan'];
    if (_sortMode != _SortMode.defaultOrder) parts.add('Sıralama: ${_sortMode.label}');
    if (_searchText.trim().isNotEmpty) parts.add('Arama: "${_searchText.trim()}"');
    return parts.join(', ');
  }

  Future<void> _export({required bool asExcel}) async {
    if (_filteredRows.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      if (asExcel) {
        await CsvExportService.exportReportRows(
          _filteredRows,
          title: nativeTypeLabel(_type),
          firmName: Session.firmDisplayName,
          filterSummary: _filterSummary,
        );
      } else {
        await PdfExportService.exportReportRows(
          _filteredRows,
          title: nativeTypeLabel(_type),
          firmName: Session.firmDisplayName,
          filterSummary: _filterSummary,
        );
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

  // Tüm tipler AYNI detay panelini (RowDetailSheet) açar — böylece "Görüldü"
  // işareti Vadesi Geçmiş Cari dahil her kategoride tutarlı çalışır. Cari
  // kartının tam detayına gitmek isteyenler için panel içine ayrı bir
  // "Cari Kartını Aç" aksiyonu eklenir (bkz. RowDetailSheet.secondaryAction*).
  void _openRowDetail(Map<String, dynamic> row) {
    String? customerCode;
    if (_type == NativeNotificationType.overdueAccounts) {
      customerCode = row['Cari Kodu']?.toString();
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => RowDetailSheet(
        title: nativeTypeLabel(_type),
        insight: _insightForRow(row),
        row: row,
        seenNamespace: _type.name,
        seenKey: SeenStore.rowKey(row),
        secondaryActionLabel: (customerCode != null && customerCode.isNotEmpty) ? 'Cari Kartını Aç' : null,
        onSecondaryAction: (customerCode != null && customerCode.isNotEmpty)
            ? () => _openCustomerDetail(customerCode!)
            : null,
      ),
    ).then((_) => _loadSeenKeys());
  }

  Future<void> _openCustomerDetail(String code) async {
    showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    try {
      final card = await CustomerService.getCardByCode(code);
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (!mounted) return;
      if (card != null) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerDetailScreen(card: card)));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cari kart bulunamadı: $code')));
      }
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cari kart alınamadı: $e'), backgroundColor: Colors.red.shade700));
      }
    }
  }

  // Tipli satırlar hem Türkçe toRow() (liste gösterimi) hem de
  // InsightEngine'in "Giriş-Gelişme-Sonuç-Çözüm" formatlı analizini
  // üretebilmek için (bkz. analyzeSingleLowStock vb.) ayrıca saklanır.
  List<LowStockRow> _lowStockRows = [];
  List<BelowCostRow> _belowCostRows = [];
  List<BelowProfitMarginRow> _belowMarginRows = [];
  List<OverdueAccountRow> _overdueRows = [];
  List<Severity> _severities = [];

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    _loadSeenKeys();
    try {
      // Eşik ayarı Ayarlar'dan okunur — bu ekranda tekrar sorulmaz.
      NativeNotificationSetting? setting;
      try {
        final all = await NativeNotificationService.getSettings();
        for (final s in all) {
          if (s.type == _type) { setting = s; break; }
        }
      } catch (_) {
        // Ayarlar alınamazsa servis varsayılanlarıyla devam edilir.
      }

      List<Map<String, dynamic>> rows;
      List<Severity> severities;
      switch (_type) {
        case NativeNotificationType.lowStock:
          _lowStockRows = await NativeNotificationService.getLowStockReport(
              minStokEsigi: setting?.minStokEsigi ?? 0);
          rows = _lowStockRows.map((e) => e.toRow()).toList();
          severities = _lowStockRows.map((e) => e.severity).toList();
          break;
        case NativeNotificationType.belowCost:
          _belowCostRows = await NativeNotificationService.getBelowCostReport(priceIndex: setting?.priceIndex ?? 1);
          rows = _belowCostRows.map((e) => e.toRow()).toList();
          severities = _belowCostRows.map((e) => e.severity).toList();
          break;
        case NativeNotificationType.belowProfitMargin:
          final minMargin = setting?.minProfitMargin ?? 20;
          _belowMarginRows = await NativeNotificationService.getBelowProfitMarginReport(
            priceIndex: setting?.priceIndex ?? 1,
            minProfitMargin: minMargin,
          );
          rows = _belowMarginRows.map((e) => e.toRow()).toList();
          severities = _belowMarginRows.map((e) => e.severity(minMargin)).toList();
          break;
        case NativeNotificationType.overdueAccounts:
          _overdueRows = await NativeNotificationService.getOverdueAccountsReport(currentCode: setting?.currentCode);
          rows = _overdueRows.map((e) => e.toRow()).toList();
          final maxAmount = _overdueRows.isEmpty
              ? 0.0
              : _overdueRows.map((e) => e.overdueTotalAmount).reduce((a, b) => a > b ? a : b);
          severities = _overdueRows.map((e) => e.severity(maxAmount)).toList();
          break;
        case NativeNotificationType.unknown:
          rows = const [];
          severities = const [];
          break;
      }
      if (mounted) setState(() { _setting = setting; _rows = rows; _severities = severities; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Rapor alınamadı: $e'; _loading = false; });
    }
  }

  List<Insight> get _insights => switch (_type) {
        NativeNotificationType.lowStock => InsightEngine.analyzeLowStock(_lowStockRows),
        NativeNotificationType.belowCost => InsightEngine.analyzeBelowCost(_belowCostRows),
        NativeNotificationType.belowProfitMargin => InsightEngine.analyzeBelowProfitMargin(_belowMarginRows),
        NativeNotificationType.overdueAccounts => InsightEngine.analyzeOverdueAccounts(_overdueRows),
        NativeNotificationType.unknown => const [],
      };

  Insight _insightForRow(Map<String, dynamic> row) {
    switch (_type) {
      case NativeNotificationType.lowStock:
        final m = _lowStockRows.where((r) => r.code == row['Ürün Kodu']);
        if (m.isNotEmpty) return InsightEngine.analyzeSingleLowStock(m.first);
        break;
      case NativeNotificationType.belowCost:
        final m = _belowCostRows.where((r) => r.code == row['Ürün Kodu']);
        if (m.isNotEmpty) return InsightEngine.analyzeSingleBelowCost(m.first);
        break;
      case NativeNotificationType.belowProfitMargin:
        final m = _belowMarginRows.where((r) => r.code == row['Ürün Kodu']);
        if (m.isNotEmpty) return InsightEngine.analyzeSingleBelowProfitMargin(m.first);
        break;
      case NativeNotificationType.overdueAccounts:
        final m = _overdueRows.where((r) => r.currentCode == row['Cari Kodu']);
        if (m.isNotEmpty) return InsightEngine.analyzeSingleOverdueAccount(m.first);
        break;
      case NativeNotificationType.unknown:
        break;
    }
    return InsightEngine.analyzeSingleGenericRow(nativeTypeLabel(_type), row);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(nativeTypeLabel(_type)),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Eşik Ayarları',
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
              _load();
            },
          ),
          ExportToolbar(
            exporting: _exporting,
            hasData: _filteredRows.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      // Bu ekranda kategori seçici yok — sadece widget.initialType ile
      // gelinen tek kategoriyi gösterir. Başka kategoriye geçmek için
      // kullanıcı geri dönüp ilgili bildirim/karta tekrar dokunur.
      body: ResponsiveCenter(child: Column(children: [
        if (_setting != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(_thresholdSummary(_setting!),
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            ),
          ),
        if (!_loading && _error == null && _rows.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchText = v),
              decoration: InputDecoration(
                hintText: 'Sonuçlarda ara (ürün, kod, isim...)',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchText.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () { _searchCtrl.clear(); setState(() => _searchText = ''); },
                      ),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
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
              const SizedBox(width: 10),
              FilterChip(
                avatar: const Icon(Icons.visibility_off_outlined, size: 14),
                label: const Text('Sadece Görülmeyenler'),
                selected: _onlyUnseen,
                onSelected: (v) => setState(() => _onlyUnseen = v),
                visualDensity: VisualDensity.compact,
                labelStyle: const TextStyle(fontSize: 11),
                showCheckmark: false,
              ),
            ]),
          ),
        ],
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
                  : _filteredRows.isEmpty
                      ? Center(
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(
                              _rows.isEmpty ? Icons.check_circle_outline : Icons.search_off,
                              size: 48,
                              color: _rows.isEmpty ? Colors.green.shade400 : cs.onSurfaceVariant,
                            ),
                            const SizedBox(height: 8),
                            Text(_rows.isEmpty ? 'Bu eşiğe uyan kayıt yok.' : 'Aramaya uyan sonuç yok.'),
                          ]),
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: 1 + _filteredRows.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              if (i == 0) {
                                return InsightPanel(insights: _insights, totalCount: _filteredRows.length);
                              }
                              final row = _filteredRows[i - 1];
                              return _RowCard(
                                row: row,
                                severity: _filteredSeverities[i - 1],
                                onTap: () => _openRowDetail(row),
                                isSeen: _seenKeys.contains(SeenStore.rowKey(row)),
                              );
                            },
                          ),
                        ),
        ),
      ])),
    );
  }

  String _thresholdSummary(NativeNotificationSetting s) {
    switch (_type) {
      case NativeNotificationType.lowStock:
        return 'Eşik (Ayarlar): Min. Stok ${s.minStokEsigi ?? 0}';
      case NativeNotificationType.belowCost:
        return 'Eşik (Ayarlar): Fiyat Kademesi ${s.priceIndex ?? 1}';
      case NativeNotificationType.belowProfitMargin:
        return 'Eşik (Ayarlar): Fiyat Kademesi ${s.priceIndex ?? 1} · Min. Kâr Marjı %${(s.minProfitMargin ?? 20).toStringAsFixed(0)}';
      case NativeNotificationType.overdueAccounts:
        return (s.currentCode == null || s.currentCode!.isEmpty)
            ? 'Eşik (Ayarlar): Tüm cariler'
            : 'Eşik (Ayarlar): Cari Kodu ${s.currentCode}';
      case NativeNotificationType.unknown:
        return '';
    }
  }
}

class _RowCard extends StatelessWidget {
  final Map<String, dynamic> row;
  final Severity? severity;
  final VoidCallback? onTap;
  final bool isSeen;
  const _RowCard({required this.row, this.severity, this.onTap, this.isSeen = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final entries = row.entries.toList();
    final sevColor = severity?.color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: isSeen ? cs.surfaceContainerLowest : cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: sevColor?.withOpacity(isSeen ? 0.35 : 0.6) ?? cs.outlineVariant),
        boxShadow: sevColor == null || isSeen
            ? null
            : [BoxShadow(color: sevColor.withOpacity(0.15), blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (sevColor != null)
        Container(
          width: 4,
          height: 40,
          margin: const EdgeInsets.only(right: 10, top: 2),
          decoration: BoxDecoration(color: sevColor, borderRadius: BorderRadius.circular(2)),
        ),
      if (isSeen) ...[
        Icon(Icons.check_circle, size: 16, color: Colors.green.shade600),
        const SizedBox(width: 8),
      ],
      Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (severity != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Container(width: 7, height: 7, decoration: BoxDecoration(color: sevColor, shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Text(severity!.label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: sevColor)),
            ]),
          ),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final e in entries)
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
      ])),
      if (onTap != null) ...[
        const SizedBox(width: 6),
        Icon(Icons.chevron_right, size: 18, color: cs.onSurfaceVariant),
      ],
      ]),
      ),
    );
  }
}
