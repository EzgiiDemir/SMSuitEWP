// lib/features/stock/stock_service.dart
//
// SM Mobile API'den canlı stok kartı verisi çeker.

import '../../core/sm_mobile_client.dart';
import 'stock_card_model.dart';

class StockService {
  // Büyük pageSize'larda (300+) sunucu yanıtı zaman zaman 15-30sn'yi
  // aşabiliyor. 100, ekranın "kaydırınca daha fazla yükle" mekanizmasıyla
  // birlikte hem hızlı hem güvenilir.
  /// Hata durumunda fırlatır (yutmaz) — çağıran ekran "Sonuç bulunamadı"
  /// (gerçekten boş) ile "sunucuya ulaşılamadı" (hata) durumlarını
  /// ayırt edebilsin diye.
  static Future<List<StockCard>> getCards({int page = 1, int pageSize = 100}) async {
    final res = await SmMobileClient.instance.get(
      '/api/StkCards',
      queryParameters: {'page': page, 'pageSize': pageSize},
    );
    if (res.statusCode == 200 && res.data is List) {
      return (res.data as List)
          .whereType<Map<String, dynamic>>()
          .map(StockCard.fromJson)
          .toList();
    }
    throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
  }

  /// "Sadece Sorunlu" gibi filtreler tüm veri setine bakmalıdır — bu metod
  /// tüm sayfaları tarar (bkz. Cari Kartlar'daki aynı desen).
  static Future<List<StockCard>> getAllCards({int pageSize = 200, int maxPages = 50}) async {
    final all = <StockCard>[];
    for (var page = 1; page <= maxPages; page++) {
      final batch = await getCards(page: page, pageSize: pageSize);
      if (batch.isEmpty) break;
      all.addAll(batch);
      if (batch.length < pageSize) break;
    }
    return all;
  }
}
