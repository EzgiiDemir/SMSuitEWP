// lib/features/dashboard/dashboard_screen.dart
//
// Ana dashboard ekranı.
//
// GÜNCELLENDİ (09.07.2026 — temizlik, kullanıcı talimatı): Eski EWP alt
// sistemine (Ek Uyarılar / Kategoriler / Son Uyarılar) bağlı TÜM kod
// (warnings_screen.dart, ewp_service.dart, warning_model.dart,
// warning_poller.dart) kaldırıldı — sunucu tarafı hiç deploy edilmedi
// (/api/ewp/* canlıda 404), hiçbir navigasyondan erişilemiyordu.
//
// Gerçek, canlı veri kaynakları: native `/api/Notifications` sistemi
// (bkz. features/notifications/**), Cari/Stok/Diğer Raporlar.
//
// NOT (09.07.2026): Diğer kategoriler (Sayım Farkı, Yavaş Hareket Eden
// Stok, Ödenmemiş Evraklar) için ayrı bir yerel bildirim mekanizması
// (NewCategoryPoller) denenmişti, kullanıcı talimatıyla KALDIRILDI —
// doğru çözüm backend'in NotificationCheckJob'ının (Hangfire, saatlik
// çalışıyor) bu kategorileri de kapsayacak şekilde genişletilmesi, bkz.
// backend_handoff/YENI_KATEGORILER_09_07_2026.md §0.4.

import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../../core/responsive.dart';
import '../../core/session.dart';
import '../../core/storage_service.dart';
import '../auth/login_screen.dart';
import '../settings/settings_screen.dart';
import '../notifications/native_notification_model.dart';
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
  DateTime? _lastRefresh;

  // ── Native bildirim sistemi — tek gerçek, canlı veri kaynağı
  // (bkz. lib/features/notifications/**).
  int _nativeUnreadCount = 0;
  List<NativeNotification> _nativeRecent = [];

  // EKLENDİ (08.07.2026 — UI/UX turu): kategori özeti — Ayarlar'da
  // kullanıcının kendi belirlediği eşiklerle (minStokEsigi, priceIndex,
  // minProfitMargin) HER kategori için GERÇEK sayıyı gösterir. Eşik
  // Ayarlar'da değişirse, buradaki sayı da (bir sonraki yenilemede) değişir
  // — "eşik → hesapla → eşiği aşanları getir → göster" akışının karşılığı.
  bool _categoryLoading = true;
  final Map<NativeNotificationType, int> _categoryCounts = {};
  static const _summaryTypes = [
    NativeNotificationType.lowStock,
    NativeNotificationType.belowCost,
    NativeNotificationType.belowProfitMargin,
    NativeNotificationType.overdueAccounts,
  ];

  // EKLENDİ (08.07.2026 — API taraması): 5 yeni kategori (Sayım Farkı, Açık
  // Sayım Belgeleri, Çek Takibi, Yavaş Hareket Eden Stok, Ödenmemiş Evraklar)
  // — "Dashboard'da hangi kategori varsa görünmeli" talimatı gereği, native
  // kategorilerle AYNI kart tasarımıyla, aynı gride ekleniyor.
  final Map<ExtraReportType, int> _extraCategoryCounts = {};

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
      await Future.wait(_summaryTypes.map((t) async {
        try {
          final s = settingFor(t);
          int count;
          switch (t) {
            case NativeNotificationType.lowStock:
              count = (await NativeNotificationService.getLowStockReport(minStokEsigi: s?.minStokEsigi ?? 0)).length;
              break;
            case NativeNotificationType.belowCost:
              count = (await NativeNotificationService.getBelowCostReport(priceIndex: s?.priceIndex ?? 1)).length;
              break;
            case NativeNotificationType.belowProfitMargin:
              count = (await NativeNotificationService.getBelowProfitMarginReport(
                priceIndex: s?.priceIndex ?? 1,
                minProfitMargin: s?.minProfitMargin,
              )).length;
              break;
            case NativeNotificationType.overdueAccounts:
              count = (await NativeNotificationService.getOverdueAccountsReport(currentCode: s?.currentCode)).length;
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
      ]);
      final count = results[0] as int;
      final page = results[1] as NativeNotificationPage;
      if (mounted) {
        setState(() {
          _nativeUnreadCount = count;
          _nativeRecent = page.items;
        });
      }
    } catch (_) {
      // Sessizce geç.
    } finally {
      if (mounted) setState(() { _loading = false; _lastRefresh = DateTime.now(); });
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait([_loadNative(), _loadCategorySummary()]);
  }

  Future<void> _logout() async {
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

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SM Guard',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (Session.selectedFirmName != null)
              Text(Session.firmDisplayName,
                  style: const TextStyle(fontSize: 12)),
          ],
        ),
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
                padding: const EdgeInsets.all(16),
                child: ResponsiveCenter(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SessionCard(lastRefresh: _lastRefresh),
                    const SizedBox(height: 16),

                    Row(children: [
                      Expanded(
                        child: _QuickAccessButton(
                          icon: Icons.people_alt_outlined,
                          label: 'Cari Kartlar',
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const CustomerCardsScreen())),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _QuickAccessButton(
                          icon: Icons.inventory_2_outlined,
                          label: 'Stok Kartları',
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const StockCardsScreen())),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 16),

                    // NOT (09.07.2026 — kullanıcı talimatı): "Diğer Raporlar"
                    // hızlı erişim butonu kaldırıldı — o kategoriler zaten
                    // aşağıdaki Kategori Özeti grid'inde tek dokunuşla
                    // erişilebilir durumda, ayrı bir giriş noktasına gerek yok.

                    // ── Kategori Özeti — Ayarlar'daki eşiklere göre GERÇEK
                    // sayılar, tek dokunuşla ilgili rapora gider ──────────
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _Label(text: 'Kategori Özeti'),
                        if (_categoryLoading)
                          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    GridView.count(
                      crossAxisCount: Responsive.gridColumns(context),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.4,
                      children: [
                        for (final t in _summaryTypes)
                          _CategorySummaryCard(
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
                          _CategorySummaryCard(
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
                        // NOT (09.07.2026 — kullanıcı talimatı): "Cari Limit
                        // Aşıldı" kartı buradan kaldırıldı — Cari Kartlar
                        // ekranında zaten "Limit Aşan" filtresi/sayısı var,
                        // burada tekrar göstermeye gerek yok.
                      ],
                    ),
                    const SizedBox(height: 20),

                    // NOT (09.07.2026 — kullanıcı talimatı): "Kategori
                    // Dağılımı" grafiği kaldırıldı — Kategori Özeti
                    // grid'indeki kartlar zaten aynı sayıları gösteriyor.

                    // ── Sistem Bildirimleri — tek gerçek veri kaynağı ──────
                    _NativeNotificationSection(
                      unreadCount: _nativeUnreadCount,
                      recent: _nativeRecent,
                      onOpenAll: () async {
                        await Navigator.push(context,
                            MaterialPageRoute(builder: (_) => const NativeNotificationsScreen()));
                        _loadNative();
                      },
                      onMarkAllRead: () async {
                        final ok = await NativeNotificationService.markAllRead();
                        if (ok) _loadNative();
                      },
                    ),
                    const SizedBox(height: 32),
                  ],
                )),
              ),
            ),
    );
  }
}

// ─── Widget'lar ───────────────────────────────────────────────────────────────

class _Label extends StatelessWidget {
  final String text;
  const _Label({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14));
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

/// Ayarlar'daki eşiğe göre bir kategorinin GERÇEK, canlı sayısını gösteren
/// kart — dokunulunca o kategorinin detaylı raporuna gider.
/// Ortak kategori kartı — hem native (Düşük Stok vb.) hem extra (Sayım
/// Farkı vb.) kategoriler AYNI görsel dili kullanır ("aynı kart yapısı"
/// talimatı). Kategoriye özel bilgi sadece label/icon/color/count/onTap
/// parametreleriyle verilir — yeni bir kategori eklemek bu widget'ta hiçbir
/// değişiklik gerektirmez.
class _CategorySummaryCard extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final int? count; // null = henüz yüklenmedi
  final VoidCallback onTap;
  const _CategorySummaryCard({
    required this.label,
    required this.icon,
    required this.color,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasIssues = (count ?? 0) > 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: hasIssues ? color.withOpacity(0.4) : cs.outlineVariant),
        ),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(
                count == null ? '—' : '$count',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
                    color: hasIssues ? color : cs.onSurfaceVariant),
              ),
              Text(label,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  final DateTime? lastRefresh;
  const _SessionCard({this.lastRefresh});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = lastRefresh;
    final timeStr = t != null
        ? '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}'
        : '--:--:--';

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          _ProfileAvatar(photoPath: Session.profilePhotoPath, cs: cs),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(Session.displayName,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                'Firma: ${Session.firmDisplayName} (${Session.selectedFirmCode ?? "-"})',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Icon(Icons.check_circle_outline, color: cs.primary, size: 18),
            const SizedBox(height: 2),
            Text(timeStr,
                style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                    fontFamily: 'monospace')),
          ]),
        ]),
      ),
    );
  }
}

/// Native bildirim sistemi bölümü — tek gerçek, canlı veri kaynağı.
class _NativeNotificationSection extends StatelessWidget {
  final int unreadCount;
  final List<NativeNotification> recent;
  final VoidCallback onOpenAll;
  final VoidCallback onMarkAllRead;

  const _NativeNotificationSection({
    required this.unreadCount,
    required this.recent,
    required this.onOpenAll,
    required this.onMarkAllRead,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.primary.withOpacity(0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(children: [
            Icon(Icons.notifications_active, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Sistem Bildirimleri',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cs.primary)),
            ),
            if (unreadCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(12)),
                child: Text('$unreadCount', style: TextStyle(color: cs.onPrimary, fontSize: 11, fontWeight: FontWeight.bold)),
              ),
          ]),
        ),
        if (recent.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Text('Bildirim yok.', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          )
        else
          ...recent.map((n) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Row(children: [
                  Icon(
                    n.isRead ? Icons.check_circle_outline : Icons.circle,
                    size: n.isRead ? 16 : 8,
                    color: n.isRead ? cs.onSurfaceVariant : cs.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(n.title,
                          style: TextStyle(fontSize: 12.5, fontWeight: n.isRead ? FontWeight.normal : FontWeight.w600)),
                      Text(n.body, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ]),
              )),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Row(children: [
            TextButton(onPressed: onOpenAll, child: const Text('Tümünü Gör')),
            if (unreadCount > 0)
              TextButton(onPressed: onMarkAllRead, child: const Text('Tümünü Okundu Yap')),
          ]),
        ),
      ]),
    );
  }
}

class _QuickAccessButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAccessButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(label,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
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
  const _ProfileAvatar({this.photoPath, required this.cs});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && photoPath != null && photoPath!.isNotEmpty) {
      final file = File(photoPath!);
      if (file.existsSync()) {
        return CircleAvatar(backgroundImage: FileImage(file), radius: 20);
      }
    }
    final initials = Session.displayName.isNotEmpty
        ? Session.displayName[0].toUpperCase()
        : '?';
    return CircleAvatar(
      backgroundColor: cs.primaryContainer,
      child: Text(initials,
          style: TextStyle(fontWeight: FontWeight.w700, color: cs.onPrimaryContainer)),
    );
  }
}
