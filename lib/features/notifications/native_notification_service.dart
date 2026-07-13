// lib/features/notifications/native_notification_service.dart
//
// Backend ekibinin kurduğu, canlıda GERÇEKTEN veri ürettiği doğrulanmış
// native bildirim sistemi (bkz. native_notification_model.dart üst yorumu).

import '../../core/sm_mobile_client.dart';
import 'native_notification_model.dart';
import 'native_notification_report_models.dart';

class NativeNotificationPage {
  final List<NativeNotification> items;
  final bool hasMore; // sunucu toplam sayı döndürmüyor — dolu sayfa geldiyse "daha var" varsayılır
  const NativeNotificationPage({required this.items, required this.hasMore});
}

class NativeNotificationService {
  static Future<NativeNotificationPage> getNotifications({
    int page = 1,
    int pageSize = 20,
    bool unreadOnly = false,
  }) async {
    final res = await SmMobileClient.instance.get('/api/Notifications', queryParameters: {
      'page': page,
      'pageSize': pageSize,
      'unreadOnly': unreadOnly,
    });
    if (res.statusCode != 200 || res.data is! List) {
      throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
    }
    final items = (res.data as List)
        .whereType<Map>()
        .map((m) => NativeNotification.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    return NativeNotificationPage(items: items, hasMore: items.length >= pageSize);
  }

  static Future<int> getUnreadCount() async {
    try {
      final res = await SmMobileClient.instance.get('/api/Notifications/unread-count');
      if (res.statusCode == 200 && res.data is Map) {
        return (res.data['count'] as num?)?.toInt() ?? 0;
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<bool> markRead(int id) async {
    try {
      final res = await SmMobileClient.instance.put('/api/Notifications/$id/read');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> markAllRead() async {
    try {
      final res = await SmMobileClient.instance.put('/api/Notifications/read-all');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<List<NativeNotificationSetting>> getSettings() async {
    final res = await SmMobileClient.instance.get('/api/NotificationSettings');
    if (res.statusCode != 200 || res.data is! List) {
      throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
    }
    return (res.data as List)
        .whereType<Map>()
        .map((m) => NativeNotificationSetting.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  static Future<bool> updateSetting(NativeNotificationSetting setting) async {
    try {
      final res = await SmMobileClient.instance.put(
        '/api/NotificationSettings/${nativeTypeToInt(setting.type)}',
        data: setting.toUpdateJson(),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ── /api/NotificationReport/* — DETAYLI liste (bildirimlerin arkasındaki
  // gerçek ürün/cari satırları). swagger.json bu uçlar için yanıt şemasını
  // BELGELEMİYOR ("200: OK" boş) ama alan adları CANLIDA doğrulandı
  // (10.07.2026, gerçek sunucu yanıtları) — bkz. native_notification_report_models.dart.
  // Tipli modeller sayesinde ekran tarafı artık ham sunucu alan adlarını
  // (mevcutStok, sellingPriceCurrencySymbol, ...) DEĞİL, Türkçe etiketleri gösterir.

  // DÜZELTME/NETLEŞTİRME (10.07.2026 — "düşük stok hesaplama mantığını
  // netleştir" talimatı): canlı testle KESİN doğrulandı — minStokEsigi=0 →
  // 52 kayıt (hepsi mevcutStok < 0), minStokEsigi=1000 → 1868 kayıt. Yani bu
  // uç, GÖNDERİLEN minStokEsigi değerini TÜM ürünler için TEK/ORTAK bir eşik
  // olarak kullanır ve `mevcutStok < minStokEsigi` karşılaştırması yapar.
  // Ürünün KENDİ tanımlı minimum stok seviyesi (StkCard.minAmount / MIN_AMOUNT
  // alanı) bu hesaplamaya HİÇ dahil değildir — o, tamamen ayrı bir mekanizma
  // olan StockCard.isBelowMin'de (Stok Kartları → "Min. Altı" filtresi)
  // kullanılır. İkisi kasıtlı olarak farklı, birbirini tamamlayan iki metrik.
  static Future<List<LowStockRow>> getLowStockReport({int minStokEsigi = 0}) async =>
      (await _getReportRows('/api/NotificationReport/lowstock', {'minStokEsigi': minStokEsigi}))
          .map(LowStockRow.fromJson)
          .toList();

  static Future<List<BelowCostRow>> getBelowCostReport({int priceIndex = 1}) async =>
      (await _getReportRows('/api/NotificationReport/belowcost', {'priceIndex': priceIndex}))
          .map(BelowCostRow.fromJson)
          .toList();

  // DÜZELTME (08.07.2026 — canlıda doğrulandı): 'minProfitMargin' query
  // parametresi swagger'da zorunlu İŞARETLİ DEĞİL ama gönderilmediğinde
  // sunucu HTTP 400 döndürüyor — tıpkı /api/Login'deki 'password' gibi,
  // C# tarafında muhtemelen non-nullable bir parametre. Bu yüzden artık
  // HER ZAMAN gönderiliyor (varsayılan: %20 — Ayarlar'daki standart öneri
  // değeriyle aynı, bkz. native_notification_settings_section.dart).
  static Future<List<BelowProfitMarginRow>> getBelowProfitMarginReport({
    int priceIndex = 1,
    double? minProfitMargin,
  }) async =>
      (await _getReportRows('/api/NotificationReport/belowprofitmargin', {
        'priceIndex': priceIndex,
        'minProfitMargin': minProfitMargin ?? 20.0,
      }))
          .map(BelowProfitMarginRow.fromJson)
          .toList();

  static Future<List<OverdueAccountRow>> getOverdueAccountsReport({String? currentCode}) async =>
      (await _getReportRows('/api/NotificationReport/overdueaccounts', {
        if (currentCode != null && currentCode.isNotEmpty) 'currentCode': currentCode,
      }))
          .map(OverdueAccountRow.fromJson)
          .toList();

  static Future<List<Map<String, dynamic>>> _getReportRows(
      String path, Map<String, dynamic> params) async {
    final res = await SmMobileClient.instance.get(path, queryParameters: params);
    if (res.statusCode != 200) {
      throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
    }
    final data = res.data;
    // Yanıt tek bir nesne (liste değil) olarak da gelebilir (ör. tek satırlık
    // özet) — her iki durumu da satır listesine normalize eder.
    if (data is List) return data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    if (data is Map) return [Map<String, dynamic>.from(data)];
    return const [];
  }
}
