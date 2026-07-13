// lib/features/customers/customer_service.dart
//
// Gerçek SM Mobile API'den (192.168.128.153) canlı cari kart verisi
// DOĞRUDAN çekilir (EwpLocalApi yok).
// regionFilterOn/personnelFilterOn = false: oturum sahibinin bölge/personel
// kısıtı olmadan TÜM carileri görebilmesi için (genel tarama ekranı).

import '../../core/sm_mobile_client.dart';
import 'customer_card_model.dart';

class CustomerService {
  // NOT: 192.168.128.153 büyük pageSize'larda (300+) zaman zaman 15-30sn'yi
  // aşıyor — bu, "current card tablosuna hatalı istek" gibi görünen asıl
  // sebepti (istek hatalı değildi, sunucu yavaştı). 100 + "kaydırınca daha
  // fazla yükle" hem hızlı hem güvenilir.
  /// Hata durumunda fırlatır (yutmaz) — çağıran ekran "Sonuç bulunamadı"
  /// (gerçekten boş) ile "sunucuya ulaşılamadı" (hata) durumlarını
  /// ayırt edebilsin diye. Önceki sürüm hatayı yutup [] döndürüyordu,
  /// bu da zaman aşımını "veri yok" gibi gösteriyordu.
  static Future<List<CustomerCard>> getCards({int page = 1, int pageSize = 100}) async {
    final res = await SmMobileClient.instance.get(
      '/api/CurrentCards',
      queryParameters: {
        'page': page,
        'pageSize': pageSize,
        'regionFilterOn': false,
        'personnelFilterOn': false,
      },
    );
    if (res.statusCode == 200 && res.data is List) {
      return (res.data as List)
          .whereType<Map<String, dynamic>>()
          .map(CustomerCard.fromJson)
          .toList();
    }
    throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
  }

  /// DÜZELTME (08.07.2026): "Limit Aşan" filtresi önceden sadece o an
  /// YÜKLENMİŞ sayfadaki carileri süzüyordu — limiti aşan cari sonraki
  /// sayfalardaysa hiç görünmüyordu (bkz. kullanıcı bulgusu). Bu metod
  /// TÜM sayfaları tarar, boş sayfa gelene kadar durmaz — "Limit Aşan"
  /// gibi tüm veri setine bakması gereken filtreler için kullanılır.
  static Future<List<CustomerCard>> getAllCards({int pageSize = 200, int maxPages = 50}) async {
    final all = <CustomerCard>[];
    for (var page = 1; page <= maxPages; page++) {
      final batch = await getCards(page: page, pageSize: pageSize);
      if (batch.isEmpty) break;
      all.addAll(batch);
      if (batch.length < pageSize) break; // son sayfa
    }
    return all;
  }

  /// GET /api/CurrentCards/movements/{currentCode} — bir cari'nin evrak/
  /// hareket geçmişi ("detaylı evrağın ne olduğunu görmek").
  static Future<List<CustomerMovement>> getMovements(
    String currentCode, {
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final res = await SmMobileClient.instance.get(
      '/api/CurrentCards/movements/$currentCode',
      queryParameters: {
        if (startDate != null) 'startDate': startDate.toIso8601String(),
        if (endDate != null) 'endDate': endDate.toIso8601String(),
      },
    );
    if (res.statusCode == 200 && res.data is List) {
      return (res.data as List)
          .whereType<Map<String, dynamic>>()
          .map(CustomerMovement.fromJson)
          .toList();
    }
    throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
  }


  /// GET /api/CurrentCards/due-check?currentCode=... — swagger'da yanıt
  /// şeması BELGELİ DEĞİLDİ ama canlıda doğrulandı (10.07.2026): bkz.
  /// DueCheckInfo.fromJson (customer_card_model.dart).
  static Future<DueCheckInfo?> getDueCheck(String currentCode) async {
    final res = await SmMobileClient.instance.get(
      '/api/CurrentCards/due-check',
      queryParameters: {'currentCode': currentCode},
    );
    if (res.statusCode == 200) {
      if (res.data is Map<String, dynamic>) return DueCheckInfo.fromJson(res.data as Map<String, dynamic>);
      if (res.data is List && (res.data as List).isNotEmpty) {
        final first = (res.data as List).first;
        if (first is Map<String, dynamic>) return DueCheckInfo.fromJson(first);
      }
      return null;
    }
    throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
  }

  /// GET /api/CurrentCards/code1/{code} — bir cari'yi kodundan tek seferde
  /// çeker (canlıda doğrulandı, 10.07.2026 — CurrentCardView şemasıyla
  /// AYNI, tek nesne döner). "Vadesi Geçmiş Cari" bildirim listesinden bir
  /// kayda dokunulduğunda tam cari kart detayına gitmek için kullanılır.
  static Future<CustomerCard?> getCardByCode(String code) async {
    final res = await SmMobileClient.instance.get('/api/CurrentCards/code1/$code');
    if (res.statusCode == 200 && res.data is Map<String, dynamic>) {
      return CustomerCard.fromJson(res.data as Map<String, dynamic>);
    }
    return null;
  }
}
