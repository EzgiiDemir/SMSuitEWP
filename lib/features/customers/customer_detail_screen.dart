// lib/features/customers/customer_detail_screen.dart
//
// Bir cari kartının hareket/evrak geçmişini (GET /api/CurrentCards/movements/
// {currentCode}) ve vade/gecikme durumunu (due-check) gösterir; liste PDF/
// Excel olarak dışa aktarılabilir. Hareket satırları bilgi amaçlıdır, ek bir
// belge detay paneli açmaz. Bakiye/limit/vade tutarları Türkçe yerel sayı
// formatında (ör. 302.444,87 TL) gösterilir.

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
import 'customer_service.dart';

const _seenNamespace = 'customerCards';

class CustomerDetailScreen extends StatefulWidget {
  final CustomerCard card;
  const CustomerDetailScreen({super.key, required this.card});

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  List<CustomerMovement> _movements = [];
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  DueCheckInfo? _dueCheck;
  bool _dueCheckLoading = true;

  // GET /api/CurrentCards/movements/{currentCode} startDate/endDate kabul
  // eder (bkz. CustomerService.getMovements) — sunucu tarafında filtrelenir.
  DateTime? _startDate;
  DateTime? _endDate;

  bool _seen = false;
  bool _loadingSeen = true;

  @override
  void initState() {
    super.initState();
    _load();
    _loadDueCheck();
    SeenStore.isSeen(_seenNamespace, widget.card.code).then((v) {
      if (mounted) setState(() { _seen = v; _loadingSeen = false; });
    });
  }

  Future<void> _toggleSeen() async {
    setState(() => _seen = !_seen);
    if (_seen) {
      await SeenStore.markSeen(_seenNamespace, widget.card.code);
    } else {
      await SeenStore.markUnseen(_seenNamespace, widget.card.code);
    }
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final m = await CustomerService.getMovements(widget.card.code, startDate: _startDate, endDate: _endDate);
      if (mounted) setState(() { _movements = m; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Hareketler alınamadı: $e'; _loading = false; });
    }
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> _pickDate({required bool isStart}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (isStart ? _startDate : _endDate) ?? now,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 1),
    );
    if (picked == null) return;
    setState(() { if (isStart) _startDate = picked; else _endDate = picked; });
    _load();
  }

  /// due-check yanıt şeması belgesiz olduğu için ayrı ve sessizce
  /// başarısız olabilir bir çağrı — ana ekranı (hareketler) etkilemez.
  Future<void> _loadDueCheck() async {
    try {
      final d = await CustomerService.getDueCheck(widget.card.code);
      if (mounted) setState(() { _dueCheck = d; _dueCheckLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _dueCheckLoading = false);
    }
  }

  String get _filterSummary {
    if (_startDate == null && _endDate == null) return 'Yok (tüm geçmiş)';
    final s = _startDate != null ? _fmtDate(_startDate!) : 'baştan';
    final e = _endDate != null ? _fmtDate(_endDate!) : 'bugüne';
    return 'Tarih: $s – $e';
  }

  Future<void> _export({required bool asExcel}) async {
    if (_movements.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = _movements.map((m) => m.toRow()).toList();
      final title = '${widget.card.name} — Hareketler';
      if (asExcel) {
        await CsvExportService.exportReportRows(rows, title: title, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
      } else {
        await PdfExportService.exportReportRows(rows, title: title, firmName: Session.firmDisplayName, filterSummary: _filterSummary);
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
    final c = widget.card;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ExportToolbar(
            exporting: _exporting,
            hasData: _movements.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: ResponsiveCenter(child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (!_loadingSeen)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilterChip(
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
              ),
            ),
          _InfoCard(card: c),
          if (!_dueCheckLoading && _dueCheck != null) ...[
            const SizedBox(height: 12),
            _DueCheckCard(data: _dueCheck!, currencySymbol: c.currencySymbol),
          ],
          const SizedBox(height: 12),
          InsightPanel(insights: InsightEngine.analyzeCustomers([c])),
          const SizedBox(height: 16),
          Text('Hareketler / Evraklar', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cs.primary)),
          const SizedBox(height: 4),
          Text('Bir harekete dokununca tam belge detayını görebilirsiniz.',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.date_range, size: 15),
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                label: Text(_startDate == null ? 'Başlangıç: tümü' : 'Başlangıç: ${_fmtDate(_startDate!)}',
                    style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
                onPressed: () => _pickDate(isStart: true),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.date_range, size: 15),
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                label: Text(_endDate == null ? 'Bitiş: tümü' : 'Bitiş: ${_fmtDate(_endDate!)}',
                    style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
                onPressed: () => _pickDate(isStart: false),
              ),
            ),
            if (_startDate != null || _endDate != null)
              IconButton(
                icon: const Icon(Icons.restart_alt, size: 18),
                tooltip: 'Tüm geçmişi göster',
                onPressed: () { setState(() { _startDate = null; _endDate = null; }); _load(); },
              ),
          ]),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(children: [
                Text(_error!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                FilledButton(onPressed: _load, child: const Text('Tekrar Dene')),
              ]),
            )
          else if (_movements.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('Bu cari için hareket kaydı yok.', style: TextStyle(color: cs.onSurfaceVariant)),
            )
          else
            for (final m in _movements) _MovementTile(movement: m),
        ],
      )),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final CustomerCard card;
  const _InfoCard({required this.card});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final over = card.isOverLimit;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: over ? Colors.red.shade200 : cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Kod: ${card.code}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
          if (over)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(20)),
              child: Text('LİMİT AŞILDI', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.red.shade700)),
            ),
        ]),
        const SizedBox(height: 10),
        _row('Bakiye', formatMoneyTr(card.balance, card.currencySymbol), highlight: over),
        if (card.balanceInTl != null && card.currencyCode != kTlCurrencyCode)
          _row('TL Karşılığı', formatMoneyTr(card.balanceInTl!, 'TL')),
        _row('Kredi Limiti', formatMoneyTr(card.creditLimit, card.currencySymbol)),
        if (card.creditLimit > 0)
          _row('Kalan Limit', formatMoneyTr(card.remainingLimit, card.currencySymbol), highlight: card.remainingLimit < 0),
        if (over) _row('Toplam Risk', formatMoneyTr(card.totalRisk, card.currencySymbol), highlight: true),
        _row('Risk Limiti', formatMoneyTr(card.riskLimit, card.currencySymbol)),
        if (card.dueDays > 0) _row('Vade Süresi', '${card.dueDays} gün'),
        if (card.phone.isNotEmpty) _row('Telefon', card.phone),
        if (card.address.isNotEmpty) _row('Adres', card.address),
      ]),
    );
  }

  Widget _row(String label, String value, {bool highlight = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 100, child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey))),
          Expanded(
            child: Text(value,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: highlight ? Colors.red.shade700 : null)),
          ),
        ]),
      );
}

/// GET /api/CurrentCards/due-check — tipli DueCheckInfo (bkz.
/// customer_card_model.dart) ile Türkçe etiketlerle gösterilir; ham sunucu
/// alan adları (currenT_CODE vb.) kullanıcıya asla gösterilmez.
class _DueCheckCard extends StatelessWidget {
  final DueCheckInfo data;
  final String currencySymbol;
  const _DueCheckCard({required this.data, required this.currencySymbol});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = data;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: d.isOverdue ? Colors.red.shade200 : cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.event_available_outlined, size: 16, color: cs.primary),
          const SizedBox(width: 6),
          Text('Vade Bilgisi', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: cs.primary)),
        ]),
        const SizedBox(height: 8),
        if (d.statusMessage.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(d.statusMessage,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: d.isOverdue ? Colors.red.shade700 : cs.onSurface)),
          ),
        if (d.overdueVoucherCount > 0) _row('Vadesi Geçen Evrak Sayısı', d.overdueVoucherCount.toString()),
        if (d.overdueTotalAmount > 0) _row('Toplam Gecikmiş Tutar', formatMoneyTr(d.overdueTotalAmount, currencySymbol)),
      ]),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 160, child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
        ]),
      );
}

/// Bilgi amaçlı, tıklanamayan bir hareket satırı.
class _MovementTile extends StatelessWidget {
  final CustomerMovement movement;
  const _MovementTile({required this.movement});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final m = movement;
    final dateStr = m.date != null
        ? '${m.date!.day.toString().padLeft(2, '0')}.${m.date!.month.toString().padLeft(2, '0')}.${m.date!.year}'
        : '-';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.documentType.isNotEmpty ? m.documentType : 'Hareket',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 2),
            Text('$dateStr${m.documentNo.isNotEmpty ? " · Evrak No: ${m.documentNo}" : ""}',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            if (m.note.isNotEmpty)
              Text(m.note, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (m.debt != 0)
            Text('Borç: ${formatMoneyTr(m.debt, m.currencySymbol)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.red.shade700)),
          if (m.credit != 0)
            Text('Alacak: ${formatMoneyTr(m.credit, m.currencySymbol)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.green.shade700)),
        ]),
      ]),
    );
  }
}

