// lib/features/notifications/native_notification_service.dart
//
// Backend ekibinin kurduğu, canlıda GERÇEKTEN veri ürettiği doğrulanmış
// native bildirim sistemi (bkz. native_notification_model.dart üst yorumu).

import 'package:dio/dio.dart';
import '../../core/ewp_settings.dart';
import '../../core/session.dart';
import '../../core/sm_mobile_client.dart';
import 'native_notification_model.dart';
import 'native_notification_report_models.dart';

/// Sunucudaki IIS PUT isteklerini engellediği (405) sürece devreye giren
/// geçici köprü servisi — bkz. backend_handoff/notification_bridge/README.md.
/// EwpSettings.notificationBridgeUrl boşsa bu tamamen devre dışıdır ve
/// hiçbir davranış değişmez (native API'ye gidilir, o da 405 alır — bugünkü
/// mevcut durum). Adres girildiğinde şeffafça devreye girer.
Future<bool> _bridgePost(String path, {Map<String, dynamic>? queryParameters, dynamic data}) async {
  try {
    final dio = Dio(BaseOptions(
      baseUrl: EwpSettings.notificationBridgeUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (s) => s != null && s < 500,
    ));
    final res = await dio.post(
      path,
      queryParameters: queryParameters,
      data: data,
      options: Options(
        headers: {'X-Bridge-Key': EwpSettings.notificationBridgeApiKey},
        contentType: data != null ? Headers.jsonContentType : null,
      ),
    );
    return res.statusCode == 200;
  } catch (_) {
    return false;
  }
}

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
    if (EwpSettings.notificationBridgeEnabled) {
      return _bridgePost('/bridge/notifications/$id/read');
    }
    try {
      final res = await SmMobileClient.instance.put('/api/Notifications/$id/read');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> markAllRead() async {
    if (EwpSettings.notificationBridgeEnabled) {
      return _bridgePost('/bridge/notifications/read-all', queryParameters: {'userCode': Session.userCode});
    }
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
    if (EwpSettings.notificationBridgeEnabled) {
      return _bridgePost(
        '/bridge/notification-settings/${nativeTypeToInt(setting.type)}',
        data: {...setting.toUpdateJson(), 'userCode': Session.userCode},
      );
    }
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

  /// PUT /api/NotificationSettings/session?firmCode=... — kullanıcının aktif
  /// firmasını sunucudaki NOTIFICATION_SETTINGS.FIRM_CODE alanına yazar.
  /// Bu, her isteğe eklenen X-FirmCode header'ından FARKLI bir mekanizma:
  /// arka planda saatlik çalışan bildirim taramasının (Hangfire job) HANGİ
  /// firmayı kontrol edeceğini belirler — canlıda FIRM_CODE hep NULL
  /// görüldü, çünkü istemci bu uca hiç çağrı yapmıyordu. Firma seçilir/
  /// değişir değişmez çağrılmalı (bkz. firm_select_screen.dart).
  ///
  /// NOT: Sorgu parametresi adı ("firmCode") başka bir istemcinin referans
  /// kodundan çıkarıldı, bu uç swagger'da parametre belgelemiyor — sunucu
  /// tarafındaki PUT engeli (405, IIS/WebDAV) kalktığında canlı doğrulanmalı.
  static Future<bool> syncSession() async {
    final firmCode = Session.selectedFirmCode;
    if (firmCode == null) return false;
    if (EwpSettings.notificationBridgeEnabled) {
      return _bridgePost('/bridge/session', queryParameters: {'userCode': Session.userCode, 'firmCode': firmCode});
    }
    try {
      final res = await SmMobileClient.instance.put(
        '/api/NotificationSettings/session',
        queryParameters: {'firmCode': firmCode},
      );
      return res.statusCode == 200 || res.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  /// POST /api/NotificationSettings/logout — FIRM_CODE'u NULL'a çeker,
  /// böylece çıkış yapmış kullanıcıya arka plan taramasından bildirim
  /// üretilmeye devam edilmez. Çağıran taraf bunu, oturumu (token/firma)
  /// yerelde TEMİZLEMEDEN ÖNCE çağırmalı (bkz. dashboard_screen.dart
  /// _logout, settings_screen.dart) — aksi halde istek kimliksiz kalır.
  static Future<bool> syncLogout() async {
    if (EwpSettings.notificationBridgeEnabled) {
      return _bridgePost('/bridge/logout', queryParameters: {'userCode': Session.userCode});
    }
    try {
      final res = await SmMobileClient.instance.post('/api/NotificationSettings/logout');
      return res.statusCode == 200 || res.statusCode == 204;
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

  // 'minProfitMargin' query parametresi swagger'da zorunlu işaretli değil
  // ama gönderilmediğinde sunucu HTTP 400 döndürür — bu yüzden her zaman
  // gönderilir (varsayılan: %20, Ayarlar'daki standart öneri değeriyle aynı).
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
