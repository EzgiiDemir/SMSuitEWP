// lib/core/row_detail_sheet.dart
//
// Rapor listesindeki bir satıra dokununca açılan, tüm alanları ve o satıra
// özel otomatik yorumu (InsightEngine) gösteren ortak detay paneli.
// "Görüldü" işareti sadece bu cihazda tutulur — backend'de bu satırlar
// için bir onay/acknowledge ucu yok (bkz. seen_store.dart).

import 'package:flutter/material.dart';
import 'insight_engine.dart';
import 'insight_panel.dart';
import 'seen_store.dart';

class RowDetailSheet extends StatefulWidget {
  final String title;
  final Insight insight;
  final Map<String, dynamic> row;
  /// null verilirse "Görüldü" butonu hiç gösterilmez (namespace bilinmiyorsa).
  final String? seenNamespace;
  final String? seenKey;
  /// İkincil aksiyon (ör. "Cari Kartını Aç") — ikisi de verilmezse hiçbir
  /// buton gösterilmez.
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;

  const RowDetailSheet({
    super.key,
    required this.title,
    required this.insight,
    required this.row,
    this.seenNamespace,
    this.seenKey,
    this.secondaryActionLabel,
    this.onSecondaryAction,
  });

  @override
  State<RowDetailSheet> createState() => _RowDetailSheetState();
}

class _RowDetailSheetState extends State<RowDetailSheet> {
  bool _seen = false;
  bool _loadingSeen = true;

  bool get _tracksSeen => widget.seenNamespace != null && widget.seenKey != null;

  @override
  void initState() {
    super.initState();
    if (_tracksSeen) {
      SeenStore.isSeen(widget.seenNamespace!, widget.seenKey!).then((v) {
        if (mounted) setState(() { _seen = v; _loadingSeen = false; });
      });
    } else {
      _loadingSeen = false;
    }
  }

  Future<void> _toggleSeen() async {
    if (!_tracksSeen) return;
    setState(() => _seen = !_seen);
    if (_seen) {
      await SeenStore.markSeen(widget.seenNamespace!, widget.seenKey!);
    } else {
      await SeenStore.markUnseen(widget.seenNamespace!, widget.seenKey!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => Padding(
          padding: const EdgeInsets.all(16),
          child: ListView(
            controller: scrollController,
            children: [
              Row(children: [
                Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                if (_tracksSeen && !_loadingSeen)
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
              if (_tracksSeen && !_loadingSeen) ...[
                const SizedBox(height: 4),
                Text(
                  'Bu işaret sadece bu cihazda tutulur; kaydı listeden kaldırmaz, kimin işaretlediği kaydedilmez.',
                  style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant, fontStyle: FontStyle.italic),
                ),
              ],
              if (widget.secondaryActionLabel != null && widget.onSecondaryAction != null) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onSecondaryAction!();
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(widget.secondaryActionLabel!),
                ),
              ],
              const SizedBox(height: 12),
              InsightPanel(insights: [widget.insight]),
              const SizedBox(height: 16),
              Text('Tüm Alanlar', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: cs.primary)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in widget.row.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          SizedBox(
                            width: 140,
                            child: Text(e.key, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                          ),
                          Expanded(
                            child: Text(e.value?.toString().isEmpty ?? true ? '-' : e.value.toString(),
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                          ),
                        ]),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
