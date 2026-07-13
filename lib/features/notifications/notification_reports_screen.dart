// lib/features/notifications/notification_reports_screen.dart
//
// /api/NotificationReport/* uçlarının DETAYLI liste görünümü — bildirimlerin
// arkasındaki gerçek ürün/cari satırlarını gösterir (ör. "Düşük Stok: 12
// ürün" bildirimine dokununca hangi 12 ürün olduğunu burada görürsünüz).
//
// GÜNCELLENDİ (10.07.2026 — "tüm metinler Türkçe, ham JSON gösterilmesin"
// talimatı): alan adları artık CANLIDA doğrulandı (bkz.
// native_notification_report_models.dart) — her satır tipli bir modelden
// (LowStockRow/BelowCostRow/BelowProfitMarginRow/OverdueAccountRow) üretilen
// Türkçe toRow() çıktısını gösterir, ham sunucu alan adı (mevcutStok,
// sellingPriceCurrencySymbol, ...) hiçbir yerde görünmez.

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
import 'native_notification_model.dart';
import 'native_notification_report_models.dart';
import 'native_notification_service.dart';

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

  // Filtreler
  final _minStokCtrl = TextEditingController(text: '0');
  int _priceIndex = 1;
  // DÜZELTME (08.07.2026): sunucu bu değeri zorunlu istiyor (boşsa HTTP 400
  // döner) — alan boş görünüp arka planda 400 almak yerine, gerçekte
  // gönderilecek değeri baştan gösteriyoruz.
  final _minMarginCtrl = TextEditingController(text: '20');
  final _currentCodeCtrl = TextEditingController();

  // EKLENDİ (08.07.2026 — UI/UX turu): sonuç içi arama. Alan adları
  // doğrulanmadığı için belirli bir kolona göre değil, satırdaki TÜM
  // değerlere göre arar — hangi alan barkot/isim/kod olursa olsun çalışır.
  final _searchCtrl = TextEditingController();
  String _searchText = '';

  // EKLENDİ (09.07.2026 — "görüldü" mekanizması): satır listeden KALKMAZ,
  // isteyen "Sadece Görülmeyenler" ile daraltabilir (bkz. row_detail_sheet.dart).
  Set<String> _seenKeys = {};
  bool _onlyUnseen = false;

  List<Map<String, dynamic>> get _filteredRows {
    var rows = _rows;
    if (_onlyUnseen) rows = rows.where((r) => !_seenKeys.contains(SeenStore.rowKey(r))).toList();
    if (_searchText.trim().isEmpty) return rows;
    final q = _searchText.trim().toLowerCase();
    return rows.where((r) => r.values.any((v) => (v?.toString() ?? '').toLowerCase().contains(q))).toList();
  }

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
    _minStokCtrl.dispose();
    _minMarginCtrl.dispose();
    _currentCodeCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  String get _filterSummary {
    final parts = <String>[];
    switch (_type) {
      case NativeNotificationType.lowStock:
        parts.add('Min. Stok Eşiği: ${_minStokCtrl.text}');
        break;
      case NativeNotificationType.belowCost:
        parts.add('Fiyat Kademesi: $_priceIndex');
        break;
      case NativeNotificationType.belowProfitMargin:
        parts.add('Fiyat Kademesi: $_priceIndex');
        parts.add('Min. Kâr Marjı: %${_minMarginCtrl.text}');
        break;
      case NativeNotificationType.overdueAccounts:
        if (_currentCodeCtrl.text.trim().isNotEmpty) parts.add('Cari Kodu: ${_currentCodeCtrl.text.trim()}');
        break;
      case NativeNotificationType.unknown:
        break;
    }
    if (_searchText.trim().isNotEmpty) parts.add('Arama: "${_searchText.trim()}"');
    return parts.isEmpty ? 'Yok' : parts.join(', ');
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

  /// EKLENDİ (09.07.2026 — "kart tıklayınca detay+AI yorumu" talimatı).
  // GÜNCELLENDİ (10.07.2026 — "vadesi geçmiş listesinden bir cariye
  // girildiğinde toplam bakiye ve tutarları yerel para formatında göster"
  // talimatı): Vadesi Geçmiş Cari satırları artık ham satır paneli yerine
  // GERÇEK cari kart detayına (CustomerDetailScreen) götürür — bu ekran
  // zaten bakiye/limit/vade bilgisini doğru para birimi ve Türkçe sayı
  // formatıyla (302.444,87 TL) gösteriyor.
  void _openRowDetail(Map<String, dynamic> row) {
    if (_type == NativeNotificationType.overdueAccounts) {
      final code = row['Cari Kodu']?.toString();
      if (code != null && code.isNotEmpty) {
        _openCustomerDetail(code);
        return;
      }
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

  // EKLENDİ (10.07.2026): tipli satırlar — hem Türkçe toRow() (liste
  // gösterimi) hem de InsightEngine'in "Giriş-Gelişme-Sonuç-Çözüm" formatlı
  // kesin analizini üretebilmek için (bkz. analyzeSingleLowStock vb.) ham
  // liste de saklanır.
  List<LowStockRow> _lowStockRows = [];
  List<BelowCostRow> _belowCostRows = [];
  List<BelowProfitMarginRow> _belowMarginRows = [];
  List<OverdueAccountRow> _overdueRows = [];

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    _loadSeenKeys();
    try {
      List<Map<String, dynamic>> rows;
      switch (_type) {
        case NativeNotificationType.lowStock:
          _lowStockRows = await NativeNotificationService.getLowStockReport(
              minStokEsigi: int.tryParse(_minStokCtrl.text) ?? 0);
          rows = _lowStockRows.map((e) => e.toRow()).toList();
          break;
        case NativeNotificationType.belowCost:
          _belowCostRows = await NativeNotificationService.getBelowCostReport(priceIndex: _priceIndex);
          rows = _belowCostRows.map((e) => e.toRow()).toList();
          break;
        case NativeNotificationType.belowProfitMargin:
          _belowMarginRows = await NativeNotificationService.getBelowProfitMarginReport(
            priceIndex: _priceIndex,
            minProfitMargin: double.tryParse(_minMarginCtrl.text),
          );
          rows = _belowMarginRows.map((e) => e.toRow()).toList();
          break;
        case NativeNotificationType.overdueAccounts:
          _overdueRows = await NativeNotificationService.getOverdueAccountsReport(
              currentCode: _currentCodeCtrl.text.trim().isEmpty ? null : _currentCodeCtrl.text.trim());
          rows = _overdueRows.map((e) => e.toRow()).toList();
          break;
        case NativeNotificationType.unknown:
          rows = const [];
          break;
      }
      if (mounted) setState(() { _rows = rows; _loading = false; });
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
          ExportToolbar(
            exporting: _exporting,
            hasData: _filteredRows.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      // GÜNCELLENDİ (10.07.2026 — "üstte kategori sekmesi olmasın" talimatı):
      // kategori seçici kaldırıldı — bu ekran SADECE widget.initialType ile
      // gelinen tek kategoriyi gösterir. Başka kategoriye geçmek için
      // kullanıcı geri dönüp ilgili bildirim/karta tekrar dokunur.
      body: ResponsiveCenter(child: Column(children: [
        _buildFilterBar(cs),
        if (!_loading && _error == null && _rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                avatar: const Icon(Icons.visibility_off_outlined, size: 14),
                label: const Text('Sadece Görülmeyenler'),
                selected: _onlyUnseen,
                onSelected: (v) => setState(() => _onlyUnseen = v),
                visualDensity: VisualDensity.compact,
                labelStyle: const TextStyle(fontSize: 11),
                showCheckmark: false,
              ),
            ),
          ),
        if (!_loading && _error == null && _rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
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
                            Text(_rows.isEmpty ? 'Bu filtreye uyan kayıt yok.' : 'Aramaya uyan sonuç yok.'),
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


  Widget _buildFilterBar(ColorScheme cs) {
    Widget field(Widget child) => Padding(padding: const EdgeInsets.only(right: 8), child: SizedBox(width: 150, child: child));
    switch (_type) {
      case NativeNotificationType.lowStock:
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              field(TextField(
                controller: _minStokCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Min. Stok Eşiği', isDense: true, border: OutlineInputBorder()),
              )),
              FilledButton(onPressed: _load, child: const Text('Uygula')),
            ]),
            // EKLENDİ (10.07.2026 — "düşük stok hesaplama mantığını netleştir"
            // talimatı): canlı testle doğrulandı (minStokEsigi=0 → 52 kayıt,
            // minStokEsigi=1000 → 1868 kayıt) — bu TEK, GENEL bir eşik
            // değeridir; ürünün kendi tanımlı minimum stok seviyesi (Stok
            // Kartları → "Min. Altı" filtresinin kullandığı MIN_AMOUNT alanı)
            // İLE İLGİSİ YOKTUR. Burada girilen değerin altında mevcut stoku
            // olan TÜM ürünler (ürüne özel eşik ne olursa olsun) listelenir.
            const Padding(
              padding: EdgeInsets.only(top: 6, bottom: 2),
              child: Text(
                'Buraya girdiğiniz sayı, TÜM ürünler için ortak tek bir eşiktir (ürünün kendi tanımlı minimum '
                'stok seviyesi değil) — mevcut stoku bu değerin altında olan ürünler listelenir. Ürüne özel '
                'minimum stok seviyesine göre filtrelemek isterseniz Stok Kartları ekranındaki "Min. Altı" '
                'filtresini kullanın.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          ]),
        );
      case NativeNotificationType.belowCost:
      case NativeNotificationType.belowProfitMargin:
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              field(DropdownButtonFormField<int>(
                initialValue: _priceIndex,
                decoration: const InputDecoration(labelText: 'Fiyat Kademesi', isDense: true, border: OutlineInputBorder()),
                // GÜNCELLENDİ (08.07.2026): "Satış 1/2/3" hangi iş anlamına
                // (perakende/toptan/bayi gibi) geldiği ERP kurulumuna göre
                // değişir, backend'den kesin karşılığı doğrulanmadı — bu
                // yüzden uydurma bir isim (ör. "Perakende") KULLANILMIYOR,
                // ne olduğu açıkça anlatılıyor (bkz. aşağıdaki not).
                items: const [1, 2, 3]
                    .map((v) => DropdownMenuItem(value: v, child: Text('Satış Fiyatı $v')))
                    .toList(),
                onChanged: (v) => setState(() => _priceIndex = v ?? 1),
              )),
              if (_type == NativeNotificationType.belowProfitMargin)
                field(TextField(
                  controller: _minMarginCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Min. Kâr Marjı (%)', isDense: true, border: OutlineInputBorder()),
                )),
              FilledButton(onPressed: _load, child: const Text('Uygula')),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 6, bottom: 2),
              child: Text(
                'Çoğu üründe 3 farklı satış fiyatı tanımlı olabilir (ör. perakende/toptan/bayi — hangisinin hangisi olduğu ERP kurulumunuza göre değişir). '
                'Hangi fiyatı karşılaştırmak istediğinizi burada seçersiniz.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          ]),
        );
      case NativeNotificationType.overdueAccounts:
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(children: [
            field(TextField(
              controller: _currentCodeCtrl,
              decoration: const InputDecoration(labelText: 'Cari Kodu (boş=tümü)', isDense: true, border: OutlineInputBorder()),
            )),
            FilledButton(onPressed: _load, child: const Text('Uygula')),
          ]),
        );
      case NativeNotificationType.unknown:
        return const SizedBox.shrink();
    }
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
    final entries = row.entries.toList();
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
      )),
      if (onTap != null) ...[
        const SizedBox(width: 6),
        Icon(Icons.chevron_right, size: 18, color: cs.onSurfaceVariant),
      ],
      ]),
      ),
    );
  }
}
