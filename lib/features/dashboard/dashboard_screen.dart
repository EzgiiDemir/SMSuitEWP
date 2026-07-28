// lib/features/dashboard/dashboard_screen.dart
//
// Ana dashboard ekranı. Gerçek, canlı veri kaynakları: native
// `/api/Notifications` sistemi (bkz. features/notifications/**) ve
// Cari/Stok/Raporlar servisleri.
//
// Sayım Farkı ve Ödenmemiş Evraklar gibi kategoriler için istemci
// tarafında yerel bir bildirim/poller mekanizması kasıtlı olarak
// kurulmadı — doğru çözüm backend'deki NotificationCheckJob'ın
// (Hangfire, saatlik çalışır) bu kategorileri de kapsayacak şekilde
// genişletilmesidir, bkz. backend_handoff/YENI_KATEGORILER_09_07_2026.md §0.4.

import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../../core/responsive.dart';
import '../../core/session.dart';
import '../../core/storage_service.dart';
import '../auth/login_screen.dart';
import '../settings/settings_screen.dart';
import '../notifications/native_notification_model.dart';
import '../notifications/native_notification_report_models.dart';
import '../notifications/native_notification_service.dart';
import '../customers/customer_cards_screen.dart';
import '../stock/stock_cards_screen.dart';
import '../notifications/native_notifications_screen.dart';
import '../notifications/notification_reports_screen.dart';
import '../reports/extra_report_model.dart';
import '../reports/extra_reports_screen.dart';
import '../reports/extra_reports_service.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _loading = true;

  // ── Native bildirim sistemi — tek gerçek, canlı veri kaynağı
  // (bkz. lib/features/notifications/**).
  int _nativeUnreadCount = 0;
  List<NativeNotification> _nativeRecent = [];

  // Kategori özeti — Ayarlar'da kullanıcının belirlediği eşiklerle
  // (minStokEsigi, priceIndex, minProfitMargin) her kategori için gerçek
  // sayıyı gösterir. Eşik Ayarlar'da değişirse sayı bir sonraki
  // yenilemede güncellenir.
  bool _categoryLoading = true;
  final Map<NativeNotificationType, int> _categoryCounts = {};
  static const _summaryTypes = [
    NativeNotificationType.lowStock,
    NativeNotificationType.belowCost,
    NativeNotificationType.belowProfitMargin,
    NativeNotificationType.overdueAccounts,
  ];

  // Sayım Farkı ve Ödenmemiş Evraklar — ayrı bir API ailesi, ama native
  // kategorilerle aynı kart tasarımıyla aynı gride ekleniyor.
  final Map<ExtraReportType, int> _extraCategoryCounts = {};

  // ── Üst özet şeridi (Toplam Aktif / Kritik / Bugünkü Yeni) — tamamen
  // gerçek veriden hesaplanır, uydurma sayı yok:
  //   • Toplam Aktif = 4 native kategori + 2 extra kategorideki (Sayım
  //     Farkı, Ödenmemiş Evraklar) satırların toplamı.
  //   • Kritik = 4 native kategorideki satırlardan severity==critical
  //     olanların toplamı (bkz. native_notification_report_models.dart
  //     — DB'de resmi bir renk/eşik tablosu YOK, bu istemci tarafı sabit
  //     kurallarla hesaplanıyor).
  //   • Bugünkü Yeni = NOTIFICATION_LOG'dan (/api/Notifications), sentDate
  //     bugün olan kayıtların sayısı.
  int _totalActiveCount = 0;
  int _criticalCount = 0;
  int _todayNewCount = 0;

  @override
  void initState() {
    super.initState();
    _loadNative();
    _loadCategorySummary();
  }

  /// Ayarlar'daki eşiklere göre 4 kategorinin GERÇEK sayısını çeker.
  /// Herhangi bir kategori başarısız olursa o kategori sessizce 0 gösterir,
  /// diğerlerini etkilemez.
  Future<void> _loadCategorySummary() async {
    setState(() => _categoryLoading = true);
    try {
      final settings = await NativeNotificationService.getSettings();
      NativeNotificationSetting? settingFor(NativeNotificationType t) {
        for (final s in settings) {
          if (s.type == t) return s;
        }
        return null;
      }

      final counts = <NativeNotificationType, int>{};
      int criticalTotal = 0;
      await Future.wait(_summaryTypes.map((t) async {
        try {
          final s = settingFor(t);
          int count;
          switch (t) {
            case NativeNotificationType.lowStock:
              final rows = await NativeNotificationService.getLowStockReport(minStokEsigi: s?.minStokEsigi ?? 0);
              count = rows.length;
              criticalTotal += rows.where((r) => r.severity == Severity.critical).length;
              break;
            case NativeNotificationType.belowCost:
              final rows = await NativeNotificationService.getBelowCostReport(priceIndex: s?.priceIndex ?? 1);
              count = rows.length;
              criticalTotal += rows.where((r) => r.severity == Severity.critical).length;
              break;
            case NativeNotificationType.belowProfitMargin:
              final minMargin = s?.minProfitMargin ?? 20;
              final rows = await NativeNotificationService.getBelowProfitMarginReport(
                priceIndex: s?.priceIndex ?? 1,
                minProfitMargin: minMargin,
              );
              count = rows.length;
              criticalTotal += rows.where((r) => r.severity(minMargin) == Severity.critical).length;
              break;
            case NativeNotificationType.overdueAccounts:
              final rows = await NativeNotificationService.getOverdueAccountsReport(currentCode: s?.currentCode);
              count = rows.length;
              final maxAmount = rows.isEmpty ? 0.0 : rows.map((r) => r.overdueTotalAmount).reduce((a, b) => a > b ? a : b);
              criticalTotal += rows.where((r) => r.severity(maxAmount) == Severity.critical).length;
              break;
            case NativeNotificationType.unknown:
              count = 0;
              break;
          }
          counts[t] = count;
        } catch (_) {
          counts[t] = 0;
        }
      }));

      // Extra kategoriler (Sayım Farkı, Ödenmemiş Evraklar) — ayrı bir API
      // ailesi (ExtraReportsService), ama Dashboard'da AYNI grid'de gösteriliyor.
      final extraCounts = <ExtraReportType, int>{};
      await Future.wait(ExtraReportType.values.map((t) async {
        try {
          switch (t) {
            case ExtraReportType.inventoryDiff:
              extraCounts[t] = (await ExtraReportsService.getInventoryDifferences()).length;
              break;
            case ExtraReportType.unpaidVouchers:
              extraCounts[t] = (await ExtraReportsService.getUnpaidVouchers()).length;
              break;
          }
        } catch (_) {
          extraCounts[t] = 0;
        }
      }));

      if (mounted) {
        setState(() {
          _categoryCounts
            ..clear()
            ..addAll(counts);
          _extraCategoryCounts
            ..clear()
            ..addAll(extraCounts);
          _criticalCount = criticalTotal;
          _totalActiveCount = counts.values.fold(0, (a, b) => a + b) +
              extraCounts.values.fold(0, (a, b) => a + b);
          _categoryLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _categoryLoading = false);
    }
  }

  /// Native bildirim sistemi — tek yükleme yolu. Erişilemezse sessizce
  /// 0/boş gösterir, ekran çökmez.
  Future<void> _loadNative() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        NativeNotificationService.getUnreadCount(),
        NativeNotificationService.getNotifications(page: 1, pageSize: 3, unreadOnly: false),
        // "Bugünkü Yeni" için son 50 kaydı çekip sentDate'i bugün olanları
        // sayıyoruz — sunucuda ayrı bir "bugün" uç noktası yok.
        NativeNotificationService.getNotifications(page: 1, pageSize: 50, unreadOnly: false),
      ]);
      final count = results[0] as int;
      final page = results[1] as NativeNotificationPage;
      final recentBatch = results[2] as NativeNotificationPage;
      final now = DateTime.now();
      final todayCount = recentBatch.items
          .where((n) => n.sentDate.year == now.year && n.sentDate.month == now.month && n.sentDate.day == now.day)
          .length;
      if (mounted) {
        setState(() {
          _nativeUnreadCount = count;
          _nativeRecent = page.items;
          _todayNewCount = todayCount;
        });
      }
    } catch (_) {
      // Sessizce geç.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait([_loadNative(), _loadCategorySummary()]);
  }

  Future<void> _logout() async {
    // Yerel oturumu temizlemeden ÖNCE sunucuya haber verilir (token/firma
    // hâlâ geçerliyken) — aksi halde istek kimliksiz kalır ve arka plandaki
    // saatlik tarama bu kullanıcı için FIRM_CODE'u NULL'a çekmeyi kaçırır.
    await NativeNotificationService.syncLogout();
    // clearOfflineCache: true — aksi halde çıkış yapılsa bile eski kullanıcı
    // adı/şifre/firma listesi cihazda kalır ve bir sonraki "sunucuya
    // ulaşılamadı" anında SESSİZCE o eski (artık yanlış olabilecek) veriyle
    // devam edilir. Kullanıcı açıkça çıkış yaptığında tamamen temiz başlamalı.
    await StorageService.clearSession(clearOfflineCache: true);
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Native + extra kategoriler TEK bir akan listede birleşir, en çok
    // sorunlu olan en üstte — ayrı ayrı "kategori kutuları" taramak yerine
    // kullanıcı doğrudan en önemliyi görür (bkz. "az yorucu, akan tasarım"
    // talimatı).
    final items = <_CategoryItem>[
      for (final t in _summaryTypes)
        _CategoryItem(
          label: nativeTypeLabel(t),
          icon: _iconForNativeType(t),
          color: _colorForNativeType(t),
          count: _categoryCounts[t],
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(
                builder: (_) => NotificationReportsScreen(initialType: t)));
            _loadCategorySummary();
          },
        ),
      for (final t in ExtraReportType.values)
        _CategoryItem(
          label: t.label,
          icon: t.icon,
          color: t.color,
          count: _extraCategoryCounts[t],
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(
                builder: (_) => ExtraReportsScreen(initialType: t)));
            _loadCategorySummary();
          },
        ),
    ]..sort((a, b) => (b.count ?? -1).compareTo(a.count ?? -1));

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(children: [
          _ProfileAvatar(photoPath: Session.profilePhotoPath, cs: cs, radius: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(Session.displayName,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis),
                Text(Session.firmDisplayName,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Yenile',
            onPressed: _loading ? null : _refreshAll,
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Ayarlar',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ).then((_) => _refreshAll()),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Çıkış',
            onPressed: _logout,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refreshAll,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                child: ResponsiveCenter(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SummaryStrip(
                      totalActive: _totalActiveCount,
                      critical: _criticalCount,
                      todayNew: _todayNewCount,
                      loading: _categoryLoading || _loading,
                    ),
                    const SizedBox(height: 14),

                    Row(children: [
                      Expanded(
                        child: _QuickAccessChip(
                          icon: Icons.people_alt_outlined,
                          label: 'Cari Kartlar',
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const CustomerCardsScreen())),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAccessChip(
                          icon: Icons.inventory_2_outlined,
                          label: 'Stok Kartları',
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const StockCardsScreen())),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 22),

                    // ── Uyarı kategorileri — en sorunlu en üstte, tek akan liste ──
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _SectionHeading(text: 'Uyarı Kategorileri'),
                        if (_categoryLoading)
                          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ...items.map((it) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _CategoryRow(item: it),
                        )),
                    const SizedBox(height: 18),

                    // ── Son bildirimler — NOTIFICATION_LOG, tek gerçek kaynak ──
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _SectionHeading(text: 'Son Bildirimler'),
                        Row(children: [
                          if (_nativeUnreadCount > 0)
                            TextButton(
                              onPressed: () async {
                                final ok = await NativeNotificationService.markAllRead();
                                if (ok) _loadNative();
                              },
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                              child: const Text('Tümünü Okundu Yap', style: TextStyle(fontSize: 11.5)),
                            ),
                          TextButton(
                            onPressed: () async {
                              await Navigator.push(context,
                                  MaterialPageRoute(builder: (_) => const NativeNotificationsScreen()));
                              _loadNative();
                            },
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                            child: const Text('Tümünü Gör', style: TextStyle(fontSize: 11.5)),
                          ),
                        ]),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_nativeRecent.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text('Bildirim yok.', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                      )
                    else
                      ..._nativeRecent.map((n) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _NotificationRow(notification: n),
                          )),
                  ],
                )),
              ),
            ),
    );
  }
}

// ─── Widget'lar ───────────────────────────────────────────────────────────────

class _SectionHeading extends StatelessWidget {
  final String text;
  const _SectionHeading({required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Text(text.toUpperCase(),
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, letterSpacing: 0.6, color: cs.onSurfaceVariant));
  }
}

/// Native + extra kategorileri TEK bir listede birleştirmek için ortak,
/// hafif veri taşıyıcı — bkz. build()'teki sıralama.
class _CategoryItem {
  final String label;
  final IconData icon;
  final Color color;
  final int? count;
  final VoidCallback onTap;
  const _CategoryItem({
    required this.label,
    required this.icon,
    required this.color,
    required this.count,
    required this.onTap,
  });
}

/// Üst özet şeridi — tek bakışta genel durum. 3 rakam da gerçek veriden
/// hesaplanır (bkz. _loadCategorySummary / _loadNative), hiçbiri uydurma
/// değildir.
class _SummaryStrip extends StatelessWidget {
  final int totalActive;
  final int critical;
  final int todayNew;
  final bool loading;
  const _SummaryStrip({
    required this.totalActive,
    required this.critical,
    required this.todayNew,
    required this.loading,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget stat(String value, String label, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: color.withOpacity(0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(children: [
              Text(loading ? '—' : value,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center),
            ]),
          ),
        );
    return Row(children: [
      stat('$totalActive', 'Toplam Aktif Uyarı', cs.primary),
      const SizedBox(width: 8),
      stat('$critical', 'Kritik Uyarı', const Color(0xFFC62828)),
      const SizedBox(width: 8),
      stat('$todayNew', 'Bugünkü Yeni', const Color(0xFFEF6C00)),
    ]);
  }
}

IconData _iconForNativeType(NativeNotificationType t) {
  switch (t) {
    case NativeNotificationType.lowStock: return Icons.inventory_2_outlined;
    case NativeNotificationType.belowCost: return Icons.money_off_outlined;
    case NativeNotificationType.belowProfitMargin: return Icons.percent_outlined;
    case NativeNotificationType.overdueAccounts: return Icons.person_off_outlined;
    case NativeNotificationType.unknown: return Icons.help_outline;
  }
}

Color _colorForNativeType(NativeNotificationType t) {
  switch (t) {
    case NativeNotificationType.lowStock: return Colors.orange.shade700;
    case NativeNotificationType.belowCost: return Colors.red.shade700;
    case NativeNotificationType.belowProfitMargin: return Colors.purple.shade700;
    case NativeNotificationType.overdueAccounts: return Colors.blue.shade700;
    case NativeNotificationType.unknown: return Colors.blueGrey;
  }
}

/// Bir kategorinin GERÇEK, canlı sayısını gösteren tek satır — tam renkli
/// tint arka plan (kutu-içinde-kutu değil, düz akan liste), dokunulunca
/// ilgili detay raporuna gider. Native (Düşük Stok vb.) ve extra (Sayım
/// Farkı vb.) kategoriler AYNI görsel dili kullanır — yeni bir kategori
/// eklemek bu widget'ta hiçbir değişiklik gerektirmez.
class _CategoryRow extends StatelessWidget {
  final _CategoryItem item;
  const _CategoryRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasIssues = (item.count ?? 0) > 0;
    final tint = hasIssues ? item.color : cs.onSurfaceVariant;
    return InkWell(
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: tint.withOpacity(hasIssues ? 0.09 : 0.05),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          Icon(item.icon, color: tint, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(item.label,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cs.onSurface),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Text(
            item.count == null ? '—' : '${item.count}',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: tint),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, size: 18, color: cs.onSurfaceVariant),
        ]),
      ),
    );
  }
}

/// Tek bir NOTIFICATION_LOG satırı — okunmamışsa renkli nokta + kalın metin,
/// aksi halde soluk. Kategori kartlarıyla aynı akan, düz tasarım dili.
class _NotificationRow extends StatelessWidget {
  final NativeNotification notification;
  const _NotificationRow({required this.notification});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = notification;
    final color = _colorForNativeType(n.type);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: n.isRead ? cs.onSurfaceVariant.withOpacity(0.05) : color.withOpacity(0.09),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          margin: const EdgeInsets.only(top: 4),
          width: 8, height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: n.isRead ? cs.onSurfaceVariant : color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n.title,
                style: TextStyle(fontSize: 13, fontWeight: n.isRead ? FontWeight.normal : FontWeight.w700)),
            const SizedBox(height: 2),
            Text(n.body, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ]),
    );
  }
}

class _QuickAccessChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAccessChip({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: cs.primary.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 17, color: cs.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(label,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: cs.primary),
                overflow: TextOverflow.ellipsis),
          ),
        ]),
      ),
    );
  }
}

/// Profil fotoğrafı avatar — fotoğraf yoluysa dosyadan, yoksa baş harf
class _ProfileAvatar extends StatelessWidget {
  final String? photoPath;
  final ColorScheme cs;
  final double radius;
  const _ProfileAvatar({this.photoPath, required this.cs, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && photoPath != null && photoPath!.isNotEmpty) {
      final file = File(photoPath!);
      if (file.existsSync()) {
        return CircleAvatar(backgroundImage: FileImage(file), radius: radius);
      }
    }
    final initials = Session.displayName.isNotEmpty
        ? Session.displayName[0].toUpperCase()
        : '?';
    return CircleAvatar(
      radius: radius,
      backgroundColor: cs.primaryContainer,
      child: Text(initials,
          style: TextStyle(fontWeight: FontWeight.w700, color: cs.onPrimaryContainer, fontSize: radius * 0.75)),
    );
  }
}
