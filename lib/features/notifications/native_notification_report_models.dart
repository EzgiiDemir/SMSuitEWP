// lib/features/notifications/native_notification_report_models.dart
//
// /api/NotificationReport/* uçlarının 4 tipi için tipli modeller — sunucu
// alan adları (code, mevcutStok, sellingPriceCurrencySymbol, ...) doğrudan
// kullanıcıya gösterilmez, toRow() Türkçe etiketler üretir.
//
// Şiddet (kritik/uyarı/dikkat) sınıflandırması: sunucuda (NOTIFICATION_TYPES
// tablosu, 214 üzerinde doğrulandı) renk/eşik bilgisi TUTULMUYOR — bu yüzden
// tamamen istemci tarafında, sabit kurallarla hesaplanır (severity getter'ları).

enum Severity { critical, warning, caution }

class LowStockRow {
  final String code;
  final String barcode;
  final String name;
  final double currentStock;
  const LowStockRow({required this.code, required this.barcode, required this.name, required this.currentStock});

  factory LowStockRow.fromJson(Map<String, dynamic> json) => LowStockRow(
        code: json['code']?.toString() ?? '',
        barcode: json['barcodes']?.toString() ?? '',
        name: json['explanation']?.toString() ?? '',
        currentStock: (json['mevcutStok'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toRow() => {
        'Ürün Kodu': code,
        'Barkod': barcode,
        'Ürün Adı': name,
        'Mevcut Stok': currentStock.toStringAsFixed(2),
      };

  /// Negatif stok = kritik, eşiğin altında (ama negatif değil) = uyarı —
  /// dbo.usp_GetLowStockProducts'taki CRITICAL/WARNING mantığıyla aynı.
  Severity get severity => currentStock < 0 ? Severity.critical : Severity.warning;
}

class BelowCostRow {
  final String code;
  final String name;
  final double cost;
  final String costCurrencySymbol;
  final double sellingPrice;
  final String sellingPriceCurrencySymbol;
  final double convertedPrice; // satış fiyatının maliyet para birimine çevrilmiş hali (sunucu hesaplıyor)
  const BelowCostRow({
    required this.code,
    required this.name,
    required this.cost,
    required this.costCurrencySymbol,
    required this.sellingPrice,
    required this.sellingPriceCurrencySymbol,
    required this.convertedPrice,
  });

  factory BelowCostRow.fromJson(Map<String, dynamic> json) => BelowCostRow(
        code: json['code']?.toString() ?? '',
        name: json['explanation']?.toString() ?? '',
        cost: (json['cost'] as num?)?.toDouble() ?? 0,
        costCurrencySymbol: json['currencySymbol']?.toString() ?? '',
        sellingPrice: (json['sellingPrice'] as num?)?.toDouble() ?? 0,
        sellingPriceCurrencySymbol: json['sellingPriceCurrencySymbol']?.toString() ?? '',
        convertedPrice: (json['convertedPrice'] as num?)?.toDouble() ?? 0,
      );

  double get lossPerUnit => cost - convertedPrice;

  /// Birim zararın maliyete oranı — %20 ve üzeri kritik, %5 ve üzeri uyarı,
  /// altı dikkat.
  double get lossPercent => cost != 0 ? (lossPerUnit / cost) * 100 : 0;

  Severity get severity {
    if (lossPercent >= 20) return Severity.critical;
    if (lossPercent >= 5) return Severity.warning;
    return Severity.caution;
  }

  Map<String, dynamic> toRow() => {
        'Ürün Kodu': code,
        'Ürün Adı': name,
        'Maliyet': '${cost.toStringAsFixed(2)} $costCurrencySymbol',
        'Satış Fiyatı': '${sellingPrice.toStringAsFixed(2)} $sellingPriceCurrencySymbol',
        'Satış Fiyatı (Maliyet Kuru İle)': '${convertedPrice.toStringAsFixed(2)} $costCurrencySymbol',
        'Birim Zarar': '${lossPerUnit.toStringAsFixed(2)} $costCurrencySymbol',
      };
}

class BelowProfitMarginRow {
  final String code;
  final String name;
  final double cost;
  final String costCurrencySymbol;
  final double vatPercent;
  final double sellingPrice;
  final String sellingPriceCurrencySymbol;
  final double noVatPrice;
  final double profitPercent;
  const BelowProfitMarginRow({
    required this.code,
    required this.name,
    required this.cost,
    required this.costCurrencySymbol,
    required this.vatPercent,
    required this.sellingPrice,
    required this.sellingPriceCurrencySymbol,
    required this.noVatPrice,
    required this.profitPercent,
  });

  factory BelowProfitMarginRow.fromJson(Map<String, dynamic> json) => BelowProfitMarginRow(
        code: json['code']?.toString() ?? '',
        name: json['explanation']?.toString() ?? '',
        cost: (json['cost'] as num?)?.toDouble() ?? 0,
        costCurrencySymbol: json['currencySymbol']?.toString() ?? '',
        vatPercent: (json['vatPercent'] as num?)?.toDouble() ?? 0,
        sellingPrice: (json['sellingPrice'] as num?)?.toDouble() ?? 0,
        sellingPriceCurrencySymbol: json['sellingPriceCurrencySymbol']?.toString() ?? '',
        noVatPrice: (json['noVatPrice'] as num?)?.toDouble() ?? 0,
        profitPercent: (json['profitPercent'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toRow() => {
        'Ürün Kodu': code,
        'Ürün Adı': name,
        'Maliyet': '${cost.toStringAsFixed(2)} $costCurrencySymbol',
        'KDV Oranı': '%${vatPercent.toStringAsFixed(0)}',
        'Satış Fiyatı': '${sellingPrice.toStringAsFixed(2)} $sellingPriceCurrencySymbol',
        'KDV Hariç Fiyat': '${noVatPrice.toStringAsFixed(2)} $sellingPriceCurrencySymbol',
        'Kâr Marjı': '%${profitPercent.toStringAsFixed(1)}',
      };

  /// Zararına satış (marj negatif) = kritik; eşiğin yarısının altında =
  /// uyarı; eşiğin altında ama yarısından fazlası = dikkat.
  Severity severity(double minMargin) {
    if (profitPercent < 0) return Severity.critical;
    if (profitPercent < minMargin / 2) return Severity.warning;
    return Severity.caution;
  }
}

class OverdueAccountRow {
  final String currentCode;
  final String name;
  final String? phone;
  final String? mobile;
  final String? email;
  final int overdueVoucherCount;
  final double overdueTotalAmount;
  const OverdueAccountRow({
    required this.currentCode,
    required this.name,
    required this.phone,
    required this.mobile,
    required this.email,
    required this.overdueVoucherCount,
    required this.overdueTotalAmount,
  });

  factory OverdueAccountRow.fromJson(Map<String, dynamic> json) => OverdueAccountRow(
        currentCode: json['currentCode']?.toString() ?? '',
        name: json['cariIsmi']?.toString() ?? '',
        phone: (json['telefon1']?.toString().isNotEmpty ?? false) ? json['telefon1'].toString() : null,
        mobile: (json['gsm1']?.toString().isNotEmpty ?? false) ? json['gsm1'].toString() : null,
        email: (json['eMail']?.toString().isNotEmpty ?? false) ? json['eMail'].toString() : null,
        overdueVoucherCount: (json['overdueVoucherCount'] as num?)?.toInt() ?? 0,
        overdueTotalAmount: (json['overdueTotalAmount'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toRow() => {
        'Cari Kodu': currentCode,
        'Cari Adı': name,
        'Telefon': phone ?? mobile ?? '-',
        'E-posta': email ?? '-',
        'Vadesi Geçen Evrak Sayısı': overdueVoucherCount.toString(),
        'Toplam Gecikmiş Tutar': overdueTotalAmount.toStringAsFixed(2),
      };

  /// Sabit bir TL eşiği ERP kurulumundan kurulumuna anlamsız olacağından,
  /// bu listedeki EN YÜKSEK gecikmiş tutara ORANLA hesaplanır: %60 ve üzeri
  /// kritik, %25 ve üzeri uyarı, altı dikkat.
  Severity severity(double maxAmountInList) {
    if (maxAmountInList <= 0) return Severity.caution;
    final ratio = overdueTotalAmount / maxAmountInList;
    if (ratio >= 0.6) return Severity.critical;
    if (ratio >= 0.25) return Severity.warning;
    return Severity.caution;
  }
}
