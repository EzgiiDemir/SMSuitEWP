// lib/features/stock/stock_service.dart
//
// Gerçek SM Mobile API'den (192.168.128.153) canlı stok kartı verisi
// DOĞRUDAN çekilir (EwpLocalApi yok). Mock veri yoktur.

import '../../core/sm_mobile_client.dart';
import 'stock_card_model.dart';

class StockService {
  // NOT: 192.168.128.153 büyük pageSize'larda (300+) zaman zaman 15-30sn'yi
  // aşıyor. 100, ekranın "kaydırınca daha fazla yükle" mekanizmasıyla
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

  /// DÜZELTME (08.07.2026 — cari kartlardaki aynı sorunun karşılığı):
  /// "Sadece Sorunlu" filtresi sadece o an yüklenmiş sayfayı süzüyordu.
  /// Bu metod TÜM sayfaları tarar.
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
