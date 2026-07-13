// lib/features/reports/extra_reports_service.dart

import '../../core/sm_mobile_client.dart';
import 'extra_report_model.dart';

class ExtraReportsService {
  // startDate/endDate swagger'da 'required' işaretli olmasa da, boş
  // bırakılınca /api/Vouchers/report HTTP 400 ("Başlangıç ve bitiş
  // tarihleri gerekli") döndürür. Bu yüzden bu raporlar hiçbir zaman
  // tarihsiz çağrılmaz — kullanıcı seçmediyse makul bir varsayılan aralık
  // gönderilir.
  static DateTime _defaultStart(int daysBack) => DateTime.now().subtract(Duration(days: daysBack));
  static DateTime _defaultEnd(int daysForward) => DateTime.now().add(Duration(days: daysForward));

  /// GET /api/InventoryCounts/WithDifferences — tam şema belgeli, parametre almaz.
  static Future<List<InventoryDifference>> getInventoryDifferences() async {
    final res = await SmMobileClient.instance.get('/api/InventoryCounts/WithDifferences');
    if (res.statusCode == 200 && res.data is List) {
      return (res.data as List)
          .whereType<Map<String, dynamic>>()
          .map(InventoryDifference.fromJson)
          .toList();
    }
    throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
  }

  /// GET /api/Vouchers/report?isPaymentDone=false — ödenmemiş evraklar.
  /// Yanıt şeması swagger'da belgesiz, gerçek `Voucher`-benzeri alanlar
  /// döner (voucherNo, currentCode, voucherRemainderAmount, issueDate,
  /// documentType, ...) — bkz. UnpaidVoucher.fromJson (extra_report_model.dart).
  /// `startDate`/`endDate` ve `isPaymentDone` her zaman açıkça gönderilir
  /// (boş bırakılırsa sunucu HTTP 400 döner).
  ///
  /// Bilinen sunucu kısıtı: SMSUIT_DAU ve VOLTECH firma veritabanlarında bu
  /// uç HTTP 400 + "'usp_GetVouchers' saklı yordamı bulunamadı" hatası
  /// veriyor — sadece SMMOBILE (firma 4) çalışıyor. İlgili saklı yordamın
  /// diğer firma DB'lerine de eklenmesi backend'den istenmeli.
  static Future<List<UnpaidVoucher>> getUnpaidVouchers({
    DateTime? startDate,
    DateTime? endDate,
    String? searchQuery,
  }) async {
    final res = await SmMobileClient.instance.get('/api/Vouchers/report', queryParameters: {
      'startDate': (startDate ?? _defaultStart(730)).toIso8601String(),
      'endDate': (endDate ?? _defaultEnd(90)).toIso8601String(),
      if (searchQuery != null && searchQuery.isNotEmpty) 'searchQuery': searchQuery,
      'isPaymentDone': false,
    });
    return _normalizeRows(res.statusCode, res.data).map(UnpaidVoucher.fromJson).toList();
  }

  static List<Map<String, dynamic>> _normalizeRows(int? statusCode, dynamic data) {
    if (statusCode != 200) {
      // Sunucu hata durumunda düz metin veya {title:...} bir problem-details
      // gövdesi döndürebiliyor — varsa bu, "sunucu beklenmeyen yanıt döndü"
      // gibi anlamsız bir mesajdan çok daha kullanışlı (ör. "'usp_GetVouchers'
      // saklı yordamı bulunamadı").
      String? serverMsg;
      if (data is String && data.trim().isNotEmpty) serverMsg = data.trim();
      if (data is Map) {
        serverMsg = (data['title'] ?? data['message'] ?? data['error'])?.toString();
      }
      throw Exception(serverMsg?.isNotEmpty == true ? serverMsg : 'Sunucu beklenmeyen yanıt döndü (HTTP $statusCode).');
    }
    if (data is List) return data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    if (data is Map) {
      // Bazı raporlar diziyi doğrudan değil bir anahtarın altında
      // sarmalanmış döndürebiliyor.
      for (final key in const ['rows', 'items', 'data', 'result']) {
        final inner = data[key];
        if (inner is List) return inner.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
      return [Map<String, dynamic>.from(data)];
    }
    return const [];
  }
}
