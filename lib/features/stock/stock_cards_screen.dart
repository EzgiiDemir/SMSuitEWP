// lib/features/stock/stock_cards_screen.dart
//
// Stok Kartları modülü — /api/StkCards üzerinden canlı ürün listesi.
// Arama, "sadece sorunlu stoklar" filtresi, detay + PDF export.

import 'package:flutter/material.dart';
import '../../core/csv_export_service.dart';
import '../../core/currency_service.dart';
import '../../core/export_toolbar.dart';
import '../../core/insight_engine.dart';
import '../../core/insight_panel.dart';
import '../../core/pdf_export_service.dart';
import '../../core/responsive.dart';
import '../../core/seen_store.dart';
import '../../core/session.dart';
import 'stock_card_model.dart';
import 'stock_service.dart';

const _seenNamespace = 'stockCards';

/// StockCard'ta zaten hesaplanan durumlardan türetilen, ayırt edilebilir
/// filtreler — "Sadece Sorunlu" birleşik filtresi kaldırıldı, granüler
/// (Negatif/Min. Altı/Maks. Üstü) filtreler tek başlarına yeterli.
enum StockStatusFilter { all, negative, belowMin, aboveMax }

extension on StockStatusFilter {
  String get label => switch (this) {
        StockStatusFilter.all => 'Tümü',
        StockStatusFilter.negative => 'Negatif Stok',
        StockStatusFilter.belowMin => 'Min. Altı',
        StockStatusFilter.aboveMax => 'Maks. Üstü',
      };
  bool matches(StockCard c) => switch (this) {
        StockStatusFilter.all => true,
        StockStatusFilter.negative => c.isNegative,
        StockStatusFilter.belowMin => c.isBelowMin,
        StockStatusFilter.aboveMax => c.isAboveMax,
      };
}

enum StockSort { nameAsc, quantityAsc, marginAsc, priceDesc }

extension on StockSort {
  String get label => switch (this) {
        StockSort.nameAsc => 'İsme Göre (A-Z)',
        StockSort.quantityAsc => 'Stok Miktarına Göre (Az-Çok)',
        StockSort.marginAsc => 'Kâr Marjına Göre (Düşük-Yüksek)',
        StockSort.priceDesc => 'Satış Fiyatına Göre (Yüksek-Düşük)',
      };
  int Function(StockCard, StockCard) get comparator => switch (this) {
        StockSort.nameAsc => (a, b) => a.name.compareTo(b.name),
        StockSort.quantityAsc => (a, b) => a.quantity.compareTo(b.quantity),
        StockSort.marginAsc => (a, b) => a.marginPercent.compareTo(b.marginPercent),
        StockSort.priceDesc => (a, b) => b.vatInclusivePrice1.compareTo(a.vatInclusivePrice1),
      };
}

class StockCardsScreen extends StatefulWidget {
  const StockCardsScreen({super.key});
  @override
  State<StockCardsScreen> createState() => _StockCardsScreenState();
}

class _StockCardsScreenState extends State<StockCardsScreen> {
  final List<StockCard> _cards = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _exporting = false;
  String? _error;
  int _page = 1;
  bool _hasMore = true;

  String _search = '';
  final _searchController = TextEditingController();
  StockStatusFilter _statusFilter = StockStatusFilter.all;
  StockSort _sort = StockSort.nameAsc;

  // "Görüldü" işareti listeden kaldırmaz, isteyen "Sadece Görülmeyenler" ile
  // daraltabilir (bkz. seen_store.dart) — detay panelindeki toggle ile işaretlenir.
  Set<String> _seenKeys = {};
  bool _onlyUnseen = false;

  Future<void> _loadSeenKeys() async {
    final keys = await SeenStore.getAll(_seenNamespace);
    if (mounted) setState(() => _seenKeys = keys);
  }

  String _seenKeyFor(StockCard c) => c.code.isNotEmpty ? c.code : c.barcode;

  // Durum filtreleri tüm ürün listesini taramalıdır, sadece o an yüklenmiş
  // sayfayı değil (bkz. Cari Kartlar'daki aynı desen).
  List<StockCard>? _allCardsScanned;
  bool _scanLoading = false;

  @override
  void initState() {
    super.initState();
    // Döviz kuru verisi ekran açılır açılmaz yüklenir — StockCard'ın
    // costInTl/sellingPrice1InTl getter'ları bu önbelleği kullanır.
    CurrencyService.instance.ensureLoaded().then((_) { if (mounted) setState(() {}); });
    _load();
    _scanAll();
    _loadSeenKeys();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _page = 1;
      _hasMore = true;
      _allCardsScanned = null;
    });
    _scanAll();
    try {
      final data = await StockService.getCards(page: 1);
      if (mounted) {
        setState(() {
          _cards
            ..clear()
            ..addAll(data);
          _hasMore = data.isNotEmpty;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Veri alınamadı: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final next = _page + 1;
      final data = await StockService.getCards(page: next);
      if (mounted) {
        setState(() {
          _page = next;
          _cards.addAll(data);
          _hasMore = data.isNotEmpty;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Daha fazla yüklenemedi: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  // Tarama, filtre seçilmeden önce ekran açılır açılmaz arka planda
  // başlar — kullanıcı bir duruma baktığında gerçek sayı zaten hazırdır.
  Future<void> _scanAll() async {
    if (_allCardsScanned != null || _scanLoading) return;
    setState(() => _scanLoading = true);
    try {
      final all = await StockService.getAllCards();
      if (mounted) setState(() => _allCardsScanned = all);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tüm stoklar taranamadı: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _scanLoading = false);
    }
  }

  void _setStatusFilter(StockStatusFilter f) {
    setState(() => _statusFilter = f);
    _scanAll();
  }

  List<StockCard> get _filtered {
    final needsFullScan = _statusFilter != StockStatusFilter.all;
    final source = needsFullScan ? (_allCardsScanned ?? const <StockCard>[]) : _cards;
    final result = source.where((c) {
      if (!_statusFilter.matches(c)) return false;
      if (_onlyUnseen && _seenKeys.contains(_seenKeyFor(c))) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.trim().toLowerCase();
        if (!c.name.toLowerCase().contains(q) &&
            !c.barcode.toLowerCase().contains(q) &&
            !c.code.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
    result.sort(_sort.comparator);
    return result;
  }

  String get _filterSummary {
    final parts = <String>[];
    if (_statusFilter != StockStatusFilter.all) parts.add('Durum: ${_statusFilter.label}');
    parts.add('Sıralama: ${_sort.label}');
    if (_search.trim().isNotEmpty) parts.add('Arama: "${_search.trim()}"');
    return parts.join(', ');
  }

  Future<void> _export({required bool asExcel}) async {
    final rows = _filtered;
    if (rows.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final data = rows.map((c) => c.toRow()).toList();
      final title = _statusFilter == StockStatusFilter.all ? 'Stok Kartları' : _statusFilter.label;
      if (asExcel) {
        await CsvExportService.exportReportRows(data, title: title, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
      } else {
        await PdfExportService.exportReportRows(data, title: title, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filtered;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Text('Stok Kartları (${_cards.length})'),
        actions: [
          ExportToolbar(
            exporting: _exporting,
            hasData: filtered.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loading ? null : _load),
        ],
      ),
      body: ResponsiveCenter(child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            color: cs.surface,
            child: Column(children: [
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Ürün adı, barkod veya kod ara...',
                  hintStyle: const TextStyle(fontSize: 13),
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _search.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () => setState(() {
                            _search = '';
                            _searchController.clear();
                          }),
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: cs.outlineVariant),
                  ),
                  filled: true,
                  fillColor: cs.surfaceContainerHighest.withOpacity(0.4),
                ),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final f in StockStatusFilter.values) ...[
                    FilterChip(
                      label: Text(f.label),
                      selected: _statusFilter == f,
                      onSelected: (_) => _setStatusFilter(f),
                      selectedColor: f == StockStatusFilter.all ? cs.primary : Colors.red.shade700,
                      labelStyle: TextStyle(fontSize: 11.5, color: _statusFilter == f ? Colors.white : null),
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                    ),
                    const SizedBox(width: 6),
                  ],
                  FilterChip(
                    avatar: Icon(_onlyUnseen ? Icons.visibility_off : Icons.visibility_off_outlined, size: 14),
                    label: const Text('Sadece Görülmeyenler'),
                    selected: _onlyUnseen,
                    onSelected: (v) => setState(() => _onlyUnseen = v),
                    visualDensity: VisualDensity.compact,
                    labelStyle: const TextStyle(fontSize: 11.5),
                    showCheckmark: false,
                  ),
                ]),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Icon(Icons.sort, size: 16, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<StockSort>(
                      isExpanded: true,
                      isDense: true,
                      value: _sort,
                      style: TextStyle(fontSize: 12, color: cs.onSurface),
                      items: [
                        for (final s in StockSort.values)
                          DropdownMenuItem(value: s, child: Text(s.label)),
                      ],
                      onChanged: (v) { if (v != null) setState(() => _sort = v); },
                    ),
                  ),
                ),
              ]),
            ]),
          ),
          Expanded(
            child: (_loading || (_statusFilter != StockStatusFilter.all && _scanLoading))
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _buildError(cs)
                    : filtered.isEmpty
                        ? Center(
                            child: Text('Sonuç bulunamadı',
                                style: TextStyle(color: cs.onSurfaceVariant)))
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (n) {
                                if (_statusFilter == StockStatusFilter.all &&
                                    n.metrics.pixels >= n.metrics.maxScrollExtent - 200) {
                                  _loadMore();
                                }
                                return false;
                              },
                              child: ListView.separated(
                                padding: const EdgeInsets.all(12),
                                itemCount: 1 + filtered.length + (_statusFilter == StockStatusFilter.all && _hasMore ? 1 : 0),
                                separatorBuilder: (_, __) => const SizedBox(height: 8),
                                itemBuilder: (context, i) {
                                  if (i == 0) {
                                    return InsightPanel(insights: InsightEngine.analyzeStock(filtered), totalCount: filtered.length);
                                  }
                                  final idx = i - 1;
                                  if (idx >= filtered.length) {
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 16),
                                      child: Center(
                                        child: _loadingMore
                                            ? const SizedBox(
                                                width: 20, height: 20,
                                                child: CircularProgressIndicator(strokeWidth: 2))
                                            : const SizedBox.shrink(),
                                      ),
                                    );
                                  }
                                  return _StockTile(
                                    card: filtered[idx],
                                    isSeen: _seenKeys.contains(_seenKeyFor(filtered[idx])),
                                    onTap: () => _showDetail(context, filtered[idx]),
                                  );
                                },
                              ),
                            ),
                          ),
          ),
        ],
      )),
    );
  }

  void _showDetail(BuildContext context, StockCard c) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      // Geniş ekranlarda (web/masaüstü) sayfa genişliğinde bir alt panel
      // yerine makul genişlikte, ortalanmış bir panel gösterilir.
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => _StockDetailSheet(card: c, seenKey: _seenKeyFor(c)),
    ).then((_) => _loadSeenKeys());
  }

  Widget _buildError(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.cloud_off_outlined, size: 48, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Tekrar Dene'),
          ),
        ]),
      ),
    );
  }
}

class _StockTile extends StatelessWidget {
  final StockCard card;
  final VoidCallback onTap;
  final bool isSeen;
  const _StockTile({required this.card, required this.onTap, this.isSeen = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final problemColor = card.isNegative
        ? Colors.red.shade700
        : card.isExpired
            ? Colors.red.shade700
            : card.isBelowMin
                ? Colors.orange.shade700
                : card.isExpiringSoon
                    ? Colors.orange.shade700
                    : card.isAboveMax
                        ? Colors.blue.shade700
                        : null;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSeen ? cs.surfaceContainerLowest : cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: problemColor?.withOpacity(0.4) ?? cs.outlineVariant),
        ),
        child: Row(children: [
          Container(
            width: 4, height: 52,
            decoration: BoxDecoration(
              color: problemColor ?? cs.outlineVariant,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 10),
          if (isSeen) ...[
            Icon(Icons.check_circle, size: 16, color: Colors.green.shade600),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(card.name,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text('${card.barcode.isNotEmpty ? card.barcode : card.code} · KDV %${card.vatPercent.toStringAsFixed(0)}',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Wrap(spacing: 10, runSpacing: 2, children: [
                _stat('Stok', card.quantity.toStringAsFixed(2), problemColor),
                _stat('Satış (KDV Dahil)',
                    '${card.vatInclusivePrice1.toStringAsFixed(2)} ${CurrencyService.instance.symbolFor(card.sellingPrice1CurrencyCode)}'.trim(),
                    null),
                if (card.sellingPrice1InTl != null && card.sellingPrice1CurrencyCode != kTlCurrencyCode)
                  _stat('TL Karşılığı', card.sellingPrice1InTl!.toStringAsFixed(2), Colors.teal.shade700),
                _stat('Maliyet', card.cost.toStringAsFixed(2), null),
                if (card.cost > 0)
                  _stat('Marj', '%${card.marginPercent.toStringAsFixed(1)}',
                      card.marginPercent < 0 ? Colors.red.shade700 : null),
              ]),
              if (card.isAboveMax)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Maksimum stok aşıldı', style: TextStyle(fontSize: 10.5, color: Colors.blue.shade700, fontWeight: FontWeight.w600)),
                ),
              if (card.isExpired)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('SKT geçmiş (${_fmtDate(card.expDate!)})', style: TextStyle(fontSize: 10.5, color: Colors.red.shade700, fontWeight: FontWeight.w600)),
                )
              else if (card.isExpiringSoon)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('SKT yaklaşıyor (${_fmtDate(card.expDate!)})', style: TextStyle(fontSize: 10.5, color: Colors.orange.shade700, fontWeight: FontWeight.w600)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Widget _stat(String label, String value, Color? color) {
    return RichText(
      text: TextSpan(
        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        children: [
          TextSpan(text: '$label: '),
          TextSpan(
            text: value,
            style: TextStyle(
                fontWeight: FontWeight.w700, color: color ?? Colors.black87),
          ),
        ],
      ),
    );
  }
}

/// Ürüne dokununca detay + "sorun ne" açıklaması gösterir. Ayrı bir detay
/// API'si yok, listede zaten bilinen alanlar kullanılır.
class _StockDetailSheet extends StatefulWidget {
  final StockCard card;
  final String seenKey;
  const _StockDetailSheet({required this.card, required this.seenKey});

  @override
  State<_StockDetailSheet> createState() => _StockDetailSheetState();
}

class _StockDetailSheetState extends State<_StockDetailSheet> {
  bool _seen = false;
  bool _loadingSeen = true;

  StockCard get card => widget.card;

  @override
  void initState() {
    super.initState();
    SeenStore.isSeen(_seenNamespace, widget.seenKey).then((v) {
      if (mounted) setState(() { _seen = v; _loadingSeen = false; });
    });
  }

  Future<void> _toggleSeen() async {
    setState(() => _seen = !_seen);
    if (_seen) {
      await SeenStore.markSeen(_seenNamespace, widget.seenKey);
    } else {
      await SeenStore.markUnseen(_seenNamespace, widget.seenKey);
    }
  }

  String? get _problemExplanation {
    if (card.isNegative) return 'Stok eksiye düşmüş — sistemde ${card.quantity.toStringAsFixed(2)} adet görünüyor. Muhtemelen fiili sayımdan önce satış/çıkış işlenmiş.';
    if (card.isExpired) return 'Son kullanma tarihi geçmiş (${_fmtDate(card.expDate!)}) — satışa/kullanıma uygun olmayabilir.';
    if (card.isBelowMin) return 'Stok, tanımlı minimum seviyenin (${card.minAmount.toStringAsFixed(2)}) altında — yeniden sipariş zamanı gelmiş olabilir.';
    if (card.isExpiringSoon) return 'Son kullanma tarihi yaklaşıyor (${_fmtDate(card.expDate!)}, 30 gün içinde) — öncelikli satış/kontrol gerekebilir.';
    if (card.isAboveMax) return 'Stok, tanımlı maksimum seviyenin (${card.maxAmount.toStringAsFixed(2)}) üzerinde — fazla stok/atıl sermaye riski olabilir.';
    return null;
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final problem = _problemExplanation;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(card.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            if (!_loadingSeen)
              FilterChip(
                avatar: Icon(_seen ? Icons.check_circle : Icons.check_circle_outline,
                    size: 16, color: _seen ? Colors.white : cs.primary),
                label: Text(_seen ? 'Görüldü' : 'Görüldü İşaretle',
                    style: TextStyle(fontSize: 11, color: _seen ? Colors.white : null)),
                selected: _seen,
                onSelected: (_) => _toggleSeen(),
                selectedColor: Colors.green.shade600,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
              ),
          ]),
          const SizedBox(height: 4),
          Text('${card.barcode.isNotEmpty ? "Barkod: ${card.barcode}" : ""}${card.code.isNotEmpty ? " · Kod: ${card.code}" : ""}',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          if (problem != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(10)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18, color: Colors.orange.shade800),
                const SizedBox(width: 8),
                Expanded(child: Text(problem, style: TextStyle(fontSize: 12.5, color: Colors.orange.shade900))),
              ]),
            ),
            const SizedBox(height: 14),
          ],
          _row('Stok Miktarı', card.quantity.toStringAsFixed(2)),
          _row('Min. Stok', card.minAmount.toStringAsFixed(2)),
          _row('Maks. Stok', card.maxAmount > 0 ? card.maxAmount.toStringAsFixed(2) : '-'),
          _row('KDV Oranı', '%${card.vatPercent.toStringAsFixed(0)}'),
          _row('Satış Fiyatı (KDV Hariç)',
              '${card.sellingPrice1.toStringAsFixed(2)} ${CurrencyService.instance.symbolFor(card.sellingPrice1CurrencyCode)}'.trim()),
          _row('KDV Dahil Satış Fiyatı',
              '${card.vatInclusivePrice1.toStringAsFixed(2)} ${CurrencyService.instance.symbolFor(card.sellingPrice1CurrencyCode)}'.trim()),
          if (card.sellingPrice1InTl != null && card.sellingPrice1CurrencyCode != kTlCurrencyCode)
            _row('TL Karşılığı (Satış)', '${card.sellingPrice1InTl!.toStringAsFixed(2)} TL'),
          _row('Maliyet', '${card.cost.toStringAsFixed(2)} ${CurrencyService.instance.symbolFor(card.currencyCode)}'.trim()),
          if (card.costInTl != null && card.currencyCode != kTlCurrencyCode)
            _row('TL Karşılığı (Maliyet)', '${card.costInTl!.toStringAsFixed(2)} TL'),
          if (card.cost > 0)
            _row('Kâr Marjı', '%${card.marginPercent.toStringAsFixed(1)}${card.marginIsApproximate ? " (yaklaşık)" : ""}'),
          if (card.expDate != null && card.expDate!.year > 1901) _row('Son Kullanma Tarihi', _fmtDate(card.expDate!)),
          if (CurrencyService.instance.rateDate != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Kur kaynağı: ${CurrencyService.instance.rateSourceLabel} — TL karşılıkları bu kura göre hesaplanmıştır.',
                style: TextStyle(
                  fontSize: 10.5,
                  color: CurrencyService.instance.isRateStale ? Colors.orange.shade800 : Colors.grey,
                  fontStyle: FontStyle.italic,
                  fontWeight: CurrencyService.instance.isRateStale ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
        ]),
      );
}
