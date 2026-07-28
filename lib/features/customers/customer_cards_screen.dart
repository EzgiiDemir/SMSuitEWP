// lib/features/customers/customer_cards_screen.dart
//
// Cari Kartlar modülü — /api/CurrentCards üzerinden canlı müşteri listesi.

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
import 'customer_card_model.dart';
import 'customer_detail_screen.dart';
import 'customer_service.dart';

const _seenNamespace = 'customerCards';

/// CustomerCard'ta zaten hesaplanan durumlardan (isOverLimit/hasDebt)
/// türetilen, birbirini dışlayan 4 durum filtresi.
enum CustomerStatusFilter { all, overLimit, hasDebtInLimit, noDebt }

extension on CustomerStatusFilter {
  String get label => switch (this) {
        CustomerStatusFilter.all => 'Tümü',
        CustomerStatusFilter.overLimit => 'Limit Aşan',
        CustomerStatusFilter.hasDebtInLimit => 'Borçlu (Limit İçinde)',
        CustomerStatusFilter.noDebt => 'Borcu Yok',
      };
  bool matches(CustomerCard c) => switch (this) {
        CustomerStatusFilter.all => true,
        CustomerStatusFilter.overLimit => c.isOverLimit,
        CustomerStatusFilter.hasDebtInLimit => c.hasDebt && !c.isOverLimit,
        CustomerStatusFilter.noDebt => !c.hasDebt,
      };
}

enum CustomerSort { nameAsc, balanceDesc, riskDesc, dueDaysDesc }

extension on CustomerSort {
  String get label => switch (this) {
        CustomerSort.nameAsc => 'İsme Göre (A-Z)',
        CustomerSort.balanceDesc => 'Bakiyeye Göre (Yüksek-Düşük)',
        CustomerSort.riskDesc => 'Riske Göre (Yüksek-Düşük)',
        CustomerSort.dueDaysDesc => 'Vade Süresine Göre (Uzun-Kısa)',
      };
  int Function(CustomerCard, CustomerCard) get comparator => switch (this) {
        CustomerSort.nameAsc => (a, b) => a.name.compareTo(b.name),
        CustomerSort.balanceDesc => (a, b) => b.balance.compareTo(a.balance),
        CustomerSort.riskDesc => (a, b) => b.totalRisk.compareTo(a.totalRisk),
        CustomerSort.dueDaysDesc => (a, b) => b.dueDays.compareTo(a.dueDays),
      };
}

class CustomerCardsScreen extends StatefulWidget {
  const CustomerCardsScreen({super.key});
  @override
  State<CustomerCardsScreen> createState() => _CustomerCardsScreenState();
}

class _CustomerCardsScreenState extends State<CustomerCardsScreen> {
  final List<CustomerCard> _cards = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _exporting = false;
  String? _error;
  int _page = 1;
  bool _hasMore = true;

  String _search = '';
  final _searchController = TextEditingController();
  CustomerStatusFilter _statusFilter = CustomerStatusFilter.all;
  CustomerSort _sort = CustomerSort.nameAsc;

  // "Görüldü" işareti listeden kaldırmaz, isteyen "Sadece Görülmeyenler" ile
  // daraltabilir (bkz. seen_store.dart) — detay ekranındaki toggle ile işaretlenir.
  Set<String> _seenKeys = {};
  bool _onlyUnseen = false;

  Future<void> _loadSeenKeys() async {
    final keys = await SeenStore.getAll(_seenNamespace);
    if (mounted) setState(() => _seenKeys = keys);
  }

  // Durum filtreleri (Limit Aşan vb.) sunucudan sayfalı gelen tek bir
  // sayfayı değil, TÜM cari listesini taramalıdır — aksi halde sonraki
  // sayfalardaki eşleşmeler kaçırılır. Bu yüzden herhangi bir durum
  // filtresi seçildiğinde tüm sayfalar taranır; tarama ekran açılır
  // açılmaz (filtre "Tümü"yken bile) arka planda baştan başlar, böylece
  // kullanıcı bir duruma baktığında gerçek sayı zaten hazırdır.
  List<CustomerCard>? _allCardsScanned;
  bool _scanLoading = false;

  Future<void> _scanAll() async {
    if (_allCardsScanned != null || _scanLoading) return;
    setState(() => _scanLoading = true);
    try {
      final all = await CustomerService.getAllCards();
      if (mounted) setState(() => _allCardsScanned = all);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tüm cariler taranamadı: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _scanLoading = false);
    }
  }

  void _setStatusFilter(CustomerStatusFilter f) {
    setState(() => _statusFilter = f);
    _scanAll();
  }

  @override
  void initState() {
    super.initState();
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
      _allCardsScanned = null; // tazele — hemen arka planda yeniden taranacak
    });
    _scanAll();
    try {
      final data = await CustomerService.getCards(page: 1);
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
      final data = await CustomerService.getCards(page: next);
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

  List<CustomerCard> get _filtered {
    // Durum filtresi "Tümü" değilse ve tam tarama tamamlandıysa TÜM cariler
    // üzerinden süzülür; henüz taranmadıysa boş liste döner — o an yüklenmiş
    // sayfadan yanlış/eksik sonuç göstermek yerine.
    final needsFullScan = _statusFilter != CustomerStatusFilter.all;
    final source = needsFullScan ? (_allCardsScanned ?? const <CustomerCard>[]) : _cards;
    final result = source.where((c) {
      if (!_statusFilter.matches(c)) return false;
      if (_onlyUnseen && _seenKeys.contains(c.code)) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.trim().toLowerCase();
        if (!c.name.toLowerCase().contains(q) && !c.code.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
    result.sort(_sort.comparator);
    return result;
  }

  /// O an ekranda aktif olan filtrelerin okunabilir özeti — dışa aktarılan
  /// dosyanın başında gösterilir (bkz. Pdf/CsvExportService).
  String get _filterSummary {
    final parts = <String>[];
    if (_statusFilter != CustomerStatusFilter.all) parts.add('Durum: ${_statusFilter.label}');
    parts.add('Sıralama: ${_sort.label}');
    if (_search.trim().isNotEmpty) parts.add('Arama: "${_search.trim()}"');
    return parts.join(', ');
  }

  Future<void> _export({required bool asExcel}) async {
    final rows = _filtered;
    if (rows.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final title = _statusFilter == CustomerStatusFilter.all ? 'Cari Kartlar' : _statusFilter.label;
      if (asExcel) {
        await CsvExportService.exportReportRows(
          rows.map((c) => c.toRow()).toList(),
          title: title,
          firmName: Session.firmDisplayName,
          filterSummary: _filterSummary,
        );
      } else {
        await PdfExportService.exportReportRows(
          rows.map((c) => c.toRow()).toList(),
          title: title,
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filtered;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Text('Cari Kartlar (${_cards.length})'),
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
                  hintText: 'Cari adı veya kodu ara...',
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
                  for (final f in CustomerStatusFilter.values) ...[
                    FilterChip(
                      label: Text(f.label),
                      selected: _statusFilter == f,
                      onSelected: (_) => _setStatusFilter(f),
                      selectedColor: f == CustomerStatusFilter.overLimit ? Colors.red.shade700 : cs.primary,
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
                    child: DropdownButton<CustomerSort>(
                      isExpanded: true,
                      isDense: true,
                      value: _sort,
                      style: TextStyle(fontSize: 12, color: cs.onSurface),
                      items: [
                        for (final s in CustomerSort.values)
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
            child: (_loading || (_statusFilter != CustomerStatusFilter.all && _scanLoading))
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
                                if (_statusFilter == CustomerStatusFilter.all &&
                                    n.metrics.pixels >= n.metrics.maxScrollExtent - 200) {
                                  _loadMore();
                                }
                                return false;
                              },
                              child: ListView.separated(
                                padding: const EdgeInsets.all(12),
                                itemCount: 1 + filtered.length + (_statusFilter == CustomerStatusFilter.all && _hasMore ? 1 : 0),
                                separatorBuilder: (_, __) => const SizedBox(height: 8),
                                itemBuilder: (context, i) {
                                  if (i == 0) {
                                    return InsightPanel(insights: InsightEngine.analyzeCustomers(filtered), totalCount: filtered.length);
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
                                  return _CustomerTile(
                                    card: filtered[idx],
                                    isSeen: _seenKeys.contains(filtered[idx].code),
                                    onTap: () async {
                                      await Navigator.push(context,
                                          MaterialPageRoute(builder: (_) => CustomerDetailScreen(card: filtered[idx])));
                                      _loadSeenKeys();
                                    },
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
}

class _CustomerTile extends StatelessWidget {
  final CustomerCard card;
  final VoidCallback onTap;
  final bool isSeen;
  const _CustomerTile({required this.card, required this.onTap, this.isSeen = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final riskColor = card.isOverLimit
        ? Colors.red.shade700
        : card.hasDebt
            ? Colors.orange.shade700
            : null;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isSeen ? cs.surfaceContainerLowest : cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: riskColor?.withOpacity(0.4) ?? cs.outlineVariant),
      ),
      child: Row(children: [
        if (isSeen) ...[
          Icon(Icons.check_circle, size: 16, color: Colors.green.shade600),
          const SizedBox(width: 8),
        ],
        CircleAvatar(
          backgroundColor: riskColor?.withOpacity(0.12) ?? cs.primaryContainer,
          child: Text(
            card.name.isNotEmpty ? card.name[0].toUpperCase() : '?',
            style: TextStyle(
                color: riskColor ?? cs.onPrimaryContainer, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(card.name,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text('Kod: ${card.code}${card.dueDays > 0 ? " · Vade: ${card.dueDays} gün" : ""}',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            Wrap(spacing: 10, runSpacing: 2, children: [
              RichText(
                text: TextSpan(
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  children: [
                    const TextSpan(text: 'Bakiye: '),
                    TextSpan(
                      text: '${card.balance.toStringAsFixed(2)} ${card.currencySymbol}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: riskColor),
                    ),
                  ],
                ),
              ),
              if (card.balanceInTl != null && card.currencyCode != kTlCurrencyCode)
                RichText(
                  text: TextSpan(
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    children: [
                      const TextSpan(text: 'TL Karşılığı: '),
                      TextSpan(
                        text: card.balanceInTl!.toStringAsFixed(2),
                        style: TextStyle(fontWeight: FontWeight.w700, color: Colors.teal.shade700),
                      ),
                    ],
                  ),
                ),
              if (card.creditLimit > 0)
                RichText(
                  text: TextSpan(
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    children: [
                      const TextSpan(text: 'Limit: '),
                      TextSpan(
                        text: card.creditLimit.toStringAsFixed(2),
                        style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
            ]),
          ]),
        ),
        if (card.isOverLimit)
          Icon(Icons.warning_amber_rounded, color: Colors.red.shade700, size: 20),
      ]),
      ),
    );
  }
}
