// lib/features/stock/stock_card_model.dart
//
// /api/StkCards'tan gelen gerçek StkCard şemasının (swagger.json,
// 2026-06-29 doğrulaması) ihtiyaç duyulan alt kümesi.
//
// GÜNCELLENDİ (10.07.2026 — "finansal ve maliyet hesaplamaları" talimatı):
// para birimi ve KDV alanları eklendi (canlı /api/StkCards örneğiyle
// doğrulandı, 10.07.2026): currencyCode (maliyetin para birimi),
// sellingPrice1CurrencyCode, sellingPrice1VatIncluded (0=KDV hariç fiyat,
// 1=KDV zaten dahil — sunucu alan adı ve anlamı buna göre). Kur dönüşümü
// CurrencyService üzerinden yapılır (bkz. lib/core/currency_service.dart).

import '../../core/currency_service.dart';

class StockCard {
  final String code;
  final String barcode;
  final String name;
  final double quantity;
  final double sellingPrice1;
  final double sellingPrice2;
  final double cost;
  final double minAmount;
  final double maxAmount;
  final double vatPercent;
  final bool active;
  // EKLENDİ (08.07.2026 — "SKT yaklaşan/geçmiş" kategorisi): 'expDate'
  // alanı StkCard şemasında zaten belgeliydi (swagger), sadece hiç
  // kullanılmıyordu. Ana /api/StkCards listesi bu alanı ZATEN içeriyor —
  // ayrı bir uç noktaya gerek yok.
  final DateTime? expDate;
  // EKLENDİ (10.07.2026): maliyet ve satış fiyatı 1 FARKLI para
  // birimlerinde olabilir (canlı veride doğrulandı) — kur dönüşümü ve KDV
  // hesaplaması için gerekli.
  final int currencyCode;
  final int sellingPrice1CurrencyCode;
  final bool sellingPrice1VatIncluded;

  const StockCard({
    required this.code,
    required this.barcode,
    required this.name,
    required this.quantity,
    required this.sellingPrice1,
    required this.sellingPrice2,
    required this.cost,
    required this.minAmount,
    required this.maxAmount,
    required this.vatPercent,
    required this.active,
    this.expDate,
    this.currencyCode = kTlCurrencyCode,
    this.sellingPrice1CurrencyCode = kTlCurrencyCode,
    this.sellingPrice1VatIncluded = false,
  });

  factory StockCard.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return StockCard(
      code: json['code']?.toString() ?? '',
      barcode: json['barcodes']?.toString() ?? '',
      name: json['explanation']?.toString() ?? '(isimsiz)',
      quantity: num_(json['quantity']),
      sellingPrice1: num_(json['sellingPrice1']),
      sellingPrice2: num_(json['sellingPrice2']),
      cost: num_(json['cost']),
      minAmount: num_(json['minAmount']),
      maxAmount: num_(json['maxAmount']),
      vatPercent: num_(json['vatPercent']),
      active: json['active'] == 1 || json['active'] == true,
      expDate: DateTime.tryParse(json['expDate']?.toString() ?? ''),
      currencyCode: (json['currencyCode'] as num?)?.toInt() ?? kTlCurrencyCode,
      sellingPrice1CurrencyCode: (json['sellingPrice1CurrencyCode'] as num?)?.toInt() ?? kTlCurrencyCode,
      sellingPrice1VatIncluded: json['sellingPrice1VatIncluded'] == 1 || json['sellingPrice1VatIncluded'] == true,
    );
  }

  bool get isNegative => quantity < 0;
  // NETLEŞTİRME (10.07.2026 — "düşük stok hesaplama mantığını netleştir"
  // talimatı): burada referans alınan `minAmount`, ÜRÜNÜN KENDİ ERP'de
  // tanımlı minimum stok seviyesidir (StkCard.minAmount / MIN_AMOUNT alanı
  // — her ürün için farklı olabilir, ör. bir üründe 10, başka bir üründe
  // 500). Bu, native "Düşük Stok" bildiriminin (NotificationReport/lowstock)
  // kullandığı TEK/ORTAK minStokEsigi eşiğiyle KARIŞTIRILMAMALI — o, ürüne
  // özel değil, kullanıcının tek bir seferde girdiği genel bir sayıdır (bkz.
  // native_notification_service.dart üst yorumu). İkisi kasıtlı olarak
  // farklı, birbirini tamamlayan iki ayrı metriktir.
  bool get isBelowMin => !isNegative && minAmount > 0 && quantity < minAmount;
  // EKLENDİ (08.07.2026): 'maxAmount' alanı zaten API'den geliyordu ama
  // hiç kullanılmıyordu — "maximum stok uyarısı" kategorisi için gereken
  // tam olarak buydu (daha önce "sistemde hiç yok" denmişti, bu YANLIŞTI:
  // alan zaten vardı, sadece bir kontrol/UI eksikti).
  bool get isAboveMax => maxAmount > 0 && quantity > maxAmount;

  /// KDV Dahil Satış Fiyatı (kullanıcı talimatı, 10.07.2026): sunucudan
  /// gelen sellingPrice1VatIncluded=1 ise fiyata KDV zaten dahildir; 0 ise
  /// KDV HARİÇ fiyattır ve nihai (KDV dahil) tutar burada hesaplanır.
  double get vatInclusivePrice1 =>
      sellingPrice1VatIncluded ? sellingPrice1 : sellingPrice1 * (1 + vatPercent / 100);

  /// Maliyet ve satış fiyatı 1'in TL karşılığı — kur verisi yüklenmemişse
  /// veya ilgili kur bulunamazsa null (UYDURULMAZ, bkz. CurrencyService).
  double? get costInTl => CurrencyService.instance.convertToTl(cost, currencyCode);
  double? get sellingPrice1InTl => CurrencyService.instance.convertToTl(vatInclusivePrice1, sellingPrice1CurrencyCode);

  /// Maliyet ve satış fiyatı FARKLI para biriminde tanımlanmışsa, kur
  /// dönüşümü yapılmadan doğrudan çıkarma/oran YANLIŞ sonuç verir (ör.
  /// maliyet USD, satış EUR). Bu durumda mümkünse TL bazında hesaplanır;
  /// kur verisi yoksa ham değerlerle hesaplanır (bkz. marginIsApproximate).
  bool get _currenciesDiffer => currencyCode != sellingPrice1CurrencyCode;
  bool get marginIsApproximate => _currenciesDiffer && (costInTl == null || sellingPrice1InTl == null);

  double get marginPercent {
    if (cost <= 0) return 0;
    if (_currenciesDiffer) {
      final cTl = costInTl;
      final sTl = sellingPrice1InTl;
      if (cTl != null && sTl != null && cTl > 0) return (sTl - cTl) / cTl * 100;
    }
    return (vatInclusivePrice1 - cost) / cost * 100;
  }

  /// SKT geçmiş (bugünden önce) — sadece gerçek bir expDate varsa (1900/0001
  /// gibi "boş" tarih değerleri swagger'da nullable olduğu için burada da
  /// filtrelenir: yıl < 1901 ise "veri girilmemiş" kabul edilir, uydurulmaz).
  bool get isExpired => expDate != null && expDate!.year > 1901 && expDate!.isBefore(DateTime.now());
  bool get isExpiringSoon =>
      expDate != null &&
      expDate!.year > 1901 &&
      !isExpired &&
      expDate!.difference(DateTime.now()).inDays <= 30;

  /// PDF export için (PdfExportService.exportReportRows) düz satır — sadece
  /// en önemli/kritik alanlar gösterilir, ham JSON/İngilizce alan adı YOK
  /// (kullanıcı talimatı, 10.07.2026).
  Map<String, dynamic> toRow() {
    final symbol = CurrencyService.instance.symbolFor(sellingPrice1CurrencyCode);
    final tl = sellingPrice1InTl;
    return {
      'Kod': code,
      'Barkod': barcode,
      'Ürün Adı': name,
      'Stok': quantity.toStringAsFixed(2),
      'Min. Stok': minAmount.toStringAsFixed(2),
      'Maks. Stok': maxAmount > 0 ? maxAmount.toStringAsFixed(2) : '-',
      'KDV Dahil Satış Fiyatı': '${vatInclusivePrice1.toStringAsFixed(2)}${symbol.isNotEmpty ? ' $symbol' : ''}',
      if (tl != null && sellingPrice1CurrencyCode != kTlCurrencyCode) 'TL Karşılığı (Satış)': '${tl.toStringAsFixed(2)} TL',
      'Maliyet': cost.toStringAsFixed(2),
      'Marj %': cost > 0 ? '${marginPercent.toStringAsFixed(1)}${marginIsApproximate ? ' (kur verisi eksik, yaklaşık)' : ''}' : '-',
      if (expDate != null && expDate!.year > 1901)
        'SKT': '${expDate!.day.toString().padLeft(2, '0')}.${expDate!.month.toString().padLeft(2, '0')}.${expDate!.year}',
    };
  }
}
