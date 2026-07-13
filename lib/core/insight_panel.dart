// lib/core/insight_panel.dart
//
// InsightEngine'in ürettiği yorumları gösteren ortak, katlanabilir panel —
// Stok Kartları, Cari Kartlar, Raporlar ve Diğer Raporlar ekranlarında aynı
// görünümle kullanılır ("AIAnalysisPanel" — dış LLM DEĞİL, yerel kural
// motoru; bu panelin başlığı ve alt notu bunu açıkça belirtir).

import 'package:flutter/material.dart';
import 'insight_engine.dart';

class InsightPanel extends StatefulWidget {
  final List<Insight> insights;
  // EKLENDİ (10.07.2026 — "sekmelerdeki sayaçlar kaldırıldığı için analizde
  // toplam kaç kayıt üzerinden analiz yapıldığı belirtilebilir" talimatı):
  // opsiyonel — verilirse panel başlığının altında "N kayıt üzerinden
  // analiz edildi" şeklinde gösterilir.
  final int? totalCount;
  const InsightPanel({super.key, required this.insights, this.totalCount});

  @override
  State<InsightPanel> createState() => _InsightPanelState();
}

class _InsightPanelState extends State<InsightPanel> {
  bool _expanded = true;

  Color _color(InsightSeverity s) {
    switch (s) {
      case InsightSeverity.critical: return Colors.red.shade700;
      case InsightSeverity.warning: return Colors.orange.shade700;
      case InsightSeverity.info: return Colors.blue.shade700;
    }
  }

  IconData _icon(InsightSeverity s) {
    switch (s) {
      case InsightSeverity.critical: return Icons.error_outline;
      case InsightSeverity.warning: return Icons.warning_amber_rounded;
      case InsightSeverity.info: return Icons.info_outline;
    }
  }

  String _severityLabel(InsightSeverity s) {
    switch (s) {
      case InsightSeverity.critical: return 'Kritik';
      case InsightSeverity.warning: return 'Orta';
      case InsightSeverity.info: return 'Düşük';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.insights.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final worst = widget.insights.map((i) => i.severity).reduce(
        (a, b) => a.index < b.index ? a : b); // critical=0 en öncelikli

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _color(worst).withOpacity(0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(Icons.auto_awesome, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Otomatik Analiz',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: cs.primary)),
                  if (widget.totalCount != null)
                    Text('${widget.totalCount} kayıt üzerinden analiz edildi',
                        style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
                ]),
              ),
              Icon(_expanded ? Icons.expand_less : Icons.expand_more, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final ins in widget.insights) ...[
                _InsightCard(insight: ins, color: _color(ins.severity), icon: _icon(ins.severity), severityLabel: _severityLabel(ins.severity)),
                const SizedBox(height: 8),
              ],
            ]),
          ),
      ]),
    );
  }
}

class _InsightCard extends StatelessWidget {
  final Insight insight;
  final Color color;
  final IconData icon;
  final String severityLabel;
  const _InsightCard({required this.insight, required this.color, required this.icon, required this.severityLabel});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ins = insight;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(ins.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
            child: Text(severityLabel, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: color)),
          ),
        ]),
        const SizedBox(height: 6),
        // EKLENDİ (10.07.2026 — "Giriş-Gelişme-Sonuç-Çözüm formatı TÜM
        // kategorilere" talimatı): bu 4 aşama artık her kategoride AÇIKÇA
        // etiketlenir — sadece Sayım Farkı'na özel değil, InsightEngine'in
        // ürettiği her Insight (stok, cari, ödenmemiş evrak, native bildirim
        // raporları) aynı görsel yapıyla sunulur.
        _stage(cs, 'GİRİŞ', [Text(ins.summary, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))]),
        if (ins.cause != null || ins.risk != null)
          _stage(cs, 'GELİŞME', [
            if (ins.cause != null) _row(cs, 'Olası neden', ins.cause!, Icons.help_outline),
            if (ins.risk != null) _row(cs, 'Risk', ins.risk!, Icons.report_gmailerrorred_outlined),
          ]),
        if (ins.financialImpact != null || ins.operationalImpact != null)
          _stage(cs, 'SONUÇ', [
            if (ins.financialImpact != null) _row(cs, 'Finansal etki', ins.financialImpact!, Icons.payments_outlined),
            if (ins.operationalImpact != null) _row(cs, 'Operasyonel etki', ins.operationalImpact!, Icons.settings_outlined),
          ]),
        if (ins.solutions.isNotEmpty || ins.actions.isNotEmpty)
          _stage(cs, 'ÇÖZÜM', [
            if (ins.solutions.isNotEmpty) _list(cs, 'Çözüm önerileri', ins.solutions, Icons.lightbulb_outline),
            if (ins.actions.isNotEmpty) _list(cs, 'Aksiyon önerileri', ins.actions, Icons.play_circle_outline),
          ]),
      ]),
    );
  }

  Widget _stage(ColorScheme cs, String label, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: cs.outline)),
          const SizedBox(height: 2),
          ...children,
        ]),
      );

  Widget _row(ColorScheme cs, String label, String value, IconData ic) => Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(ic, size: 13, color: cs.onSurfaceVariant),
          const SizedBox(width: 5),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                children: [
                  TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: value),
                ],
              ),
            ),
          ),
        ]),
      );

  Widget _list(ColorScheme cs, String label, List<String> items, IconData ic) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(ic, size: 13, color: color),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
          ]),
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(left: 18, top: 2),
              child: Text('• $it', style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
            ),
        ]),
      );
}
