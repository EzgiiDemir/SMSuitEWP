// lib/features/notifications/native_notifications_screen.dart
//
// Backend'in native /api/Notifications sistemi için liste ekranı — sunucu
// taraflı sayfalama kullanır (page/pageSize API'de destekleniyor), Cari/
// Stok ekranlarındaki gibi tüm listeyi tarayıp istemcide filtreleme
// gerekmez.

import 'package:flutter/material.dart';
import '../../core/csv_export_service.dart';
import '../../core/export_toolbar.dart';
import '../../core/pdf_export_service.dart';
import '../../core/responsive.dart';
import '../../core/session.dart';
import 'native_notification_model.dart';
import 'native_notification_service.dart';
import 'notification_reports_screen.dart';

class NativeNotificationsScreen extends StatefulWidget {
  const NativeNotificationsScreen({super.key});

  @override
  State<NativeNotificationsScreen> createState() => _NativeNotificationsScreenState();
}

class _NativeNotificationsScreenState extends State<NativeNotificationsScreen> {
  final List<NativeNotification> _items = [];
  final _scrollController = ScrollController();

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _exporting = false;
  String? _error;
  int _page = 1;
  bool _unreadOnly = false;
  static const _pageSize = 20;

  Future<void> _export({required bool asExcel}) async {
    if (_items.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = _items.map((n) => n.toRow()).toList();
      final title = _unreadOnly ? 'Okunmamış Bildirimler' : 'Sistem Bildirimleri';
      final filterSummary = _unreadOnly ? 'Sadece Okunmamışlar' : 'Yok (tümü)';
      if (asExcel) {
        await CsvExportService.exportReportRows(rows, title: title, firmName: Session.firmDisplayName, filterSummary: filterSummary);
      } else {
        await PdfExportService.exportReportRows(rows, title: title, firmName: Session.firmDisplayName, filterSummary: filterSummary);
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
  void initState() {
    super.initState();
    _load();
    _scrollController.addListener(() {
      if (!_loadingMore &&
          _hasMore &&
          _scrollController.position.pixels > _scrollController.position.maxScrollExtent - 200) {
        _loadMore();
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _page = 1; });
    try {
      final page = await NativeNotificationService.getNotifications(
          page: 1, pageSize: _pageSize, unreadOnly: _unreadOnly);
      if (mounted) {
        setState(() {
          _items..clear()..addAll(page.items);
          _hasMore = page.hasMore;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Bildirimler alınamadı: $e'; _loading = false; });
    }
  }

  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    try {
      final next = _page + 1;
      final page = await NativeNotificationService.getNotifications(
          page: next, pageSize: _pageSize, unreadOnly: _unreadOnly);
      if (mounted) {
        setState(() {
          _page = next;
          _items.addAll(page.items);
          _hasMore = page.hasMore;
        });
      }
    } catch (_) {
      // Sessizce geç — kullanıcı aşağı kaydırmaya devam edebilir, tekrar dener.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _markRead(NativeNotification n) async {
    if (n.isRead) return;
    final ok = await NativeNotificationService.markRead(n.id);
    if (ok && mounted) {
      setState(() {
        final i = _items.indexWhere((x) => x.id == n.id);
        if (i != -1) {
          _items[i] = NativeNotification(
            id: n.id, userCode: n.userCode, type: n.type, firmCode: n.firmCode,
            title: n.title, body: n.body, itemCount: n.itemCount,
            sentDate: n.sentDate, isRead: true, readDate: DateTime.now(),
          );
        }
      });
    }
  }

  Future<void> _markAllRead() async {
    final ok = await NativeNotificationService.markAllRead();
    if (ok) _load();
  }

  // Rapor ekranı kategori değiştirme sekmesi göstermez — bu yüzden
  // "Detaylı Rapor" butonu doğrudan bir kategoriye atlamak yerine önce
  // kategori seçtirir, sonra seçilen tek kategoriyi gösteren rapor
  // ekranını açar.
  static const _reportCategories = [
    NativeNotificationType.lowStock,
    NativeNotificationType.belowCost,
    NativeNotificationType.belowProfitMargin,
    NativeNotificationType.overdueAccounts,
  ];

  Future<void> _pickReportCategory(BuildContext context) async {
    final chosen = await showModalBottomSheet<NativeNotificationType>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Rapor Kategorisi Seçin', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            ),
          ),
          for (final t in _reportCategories)
            ListTile(
              title: Text(nativeTypeLabel(t)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pop(t),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (chosen != null && context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => NotificationReportsScreen(initialType: chosen)),
      );
    }
  }

  String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year} '
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final unreadInList = _items.where((n) => !n.isRead).length;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Sistem Bildirimleri'),
        actions: [
          IconButton(
            icon: const Icon(Icons.list_alt_outlined),
            tooltip: 'Detaylı Rapor',
            onPressed: () => _pickReportCategory(context),
          ),
          ExportToolbar(
            exporting: _exporting,
            hasData: _items.isNotEmpty,
            onExportPdf: () => _export(asExcel: false),
            onExportExcel: () => _export(asExcel: true),
          ),
          IconButton(
            icon: Icon(_unreadOnly ? Icons.filter_alt : Icons.filter_alt_outlined),
            tooltip: _unreadOnly ? 'Tümünü Göster' : 'Sadece Okunmamışlar',
            onPressed: () { setState(() => _unreadOnly = !_unreadOnly); _load(); },
          ),
          if (unreadInList > 0)
            IconButton(icon: const Icon(Icons.done_all), tooltip: 'Tümünü Okundu Yap', onPressed: _markAllRead),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: ResponsiveCenter(child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _load, child: const Text('Tekrar Dene')),
                  ]),
                ))
              : _items.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.notifications_off_outlined, size: 48, color: cs.onSurfaceVariant),
                        const SizedBox(height: 8),
                        Text(_unreadOnly ? 'Okunmamış bildirim yok.' : 'Bildirim yok.'),
                      ]),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        controller: _scrollController,
                        padding: const EdgeInsets.all(12),
                        itemCount: _items.length + (_hasMore ? 1 : 0),
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          if (i >= _items.length) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                            );
                          }
                          final n = _items[i];
                          return _NotificationTile(
                            notification: n,
                            dateLabel: _formatDate(n.sentDate),
                            onTap: () {
                              _markRead(n);
                              Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => NotificationReportsScreen(initialType: n.type),
                              ));
                            },
                          );
                        },
                      ),
                    ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  final NativeNotification notification;
  final String dateLabel;
  final VoidCallback onTap;
  const _NotificationTile({required this.notification, required this.dateLabel, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = notification;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: n.isRead ? cs.surface : cs.primaryContainer.withOpacity(0.25),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: n.isRead ? cs.outlineVariant : cs.primary.withOpacity(0.4)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            margin: const EdgeInsets.only(top: 4),
            width: 8, height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: n.isRead ? cs.outlineVariant : cs.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(4)),
                child: Text(nativeTypeLabel(n.type), style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
              ),
              const SizedBox(height: 4),
              Text(n.title,
                  style: TextStyle(fontSize: 13.5, fontWeight: n.isRead ? FontWeight.normal : FontWeight.w700)),
              const SizedBox(height: 2),
              Text(n.body, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Row(children: [
                Icon(Icons.person_outline, size: 11, color: cs.onSurfaceVariant),
                const SizedBox(width: 3),
                Text(n.userCode, style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
                const SizedBox(width: 10),
                Icon(Icons.schedule, size: 11, color: cs.onSurfaceVariant),
                const SizedBox(width: 3),
                Text(dateLabel, style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
