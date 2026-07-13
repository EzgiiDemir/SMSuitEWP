// lib/features/customers/customer_card_model.dart
//
// /api/CurrentCards'tan gelen gerçek CurrentCardView şemasının (swagger.json,
// 2026-06-29 doğrulaması — alan adları Türkçe/özel karakterli, canlı API'den
// AYNEN bu şekilde gelir) ihtiyaç duyulan alt kümesi.
//
// GÜNCELLENDİ (10.07.2026 — "finansal hesaplamalar tüm kategorileri
// etkilesin" talimatı): paraBİrİmİKodu/paraBİrİmİSembolü eklendi — canlı
// veriyle doğrulandı (10.07.2026), cari bakiyeleri GERÇEKTEN farklı para
// birimlerinde olabiliyor (ör. TL, EUR karışık). TL karşılığı
// CurrencyService üzerinden hesaplanır.

import '../../core/currency_service.dart';

class CustomerCard {
  final String code;
  final String name;
  final double balance;
  final double creditLimit;
  final double riskLimit;
  final int dueDays;
  final String phone;
  final String address;
  final String activeStatus;
  final int currencyCode;
  final String currencySymbol;

  const CustomerCard({
    required this.code,
    required this.name,
    required this.balance,
    required this.creditLimit,
    required this.riskLimit,
    required this.dueDays,
    required this.phone,
    required this.address,
    required this.activeStatus,
    this.currencyCode = kTlCurrencyCode,
    this.currencySymbol = 'TL',
  });

  factory CustomerCard.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return CustomerCard(
      code: json['carİKodu']?.toString() ?? '',
      name: json['carİİsmİ']?.toString() ?? '(isimsiz)',
      balance: num_(json['bakİye']),
      creditLimit: num_(json['kredİLİmİtİ']),
      riskLimit: num_(json['rİskLİmİtİ']),
      dueDays: (json['vadeSüresİ'] as num?)?.toInt() ?? 0,
      phone: json['telefon1']?.toString().isNotEmpty == true
          ? json['telefon1'].toString()
          : json['gsm1']?.toString() ?? '',
      address: json['adres1']?.toString() ?? '',
      activeStatus: json['aktİflİkDurumu']?.toString() ?? '',
      currencyCode: (json['paraBİrİmİKodu'] as num?)?.toInt() ?? kTlCurrencyCode,
      currencySymbol: json['paraBİrİmİSembolü']?.toString() ?? 'TL',
    );
  }

  bool get isOverLimit => creditLimit > 0 && balance > creditLimit;
  bool get hasDebt => balance > 0;

  /// EKLENDİ (08.07.2026 — "kalan limit / toplam risk" talebi): sunucudan
  /// AYRI bir alan olarak gelmiyor, mevcut bakiye/limit alanlarından
  /// hesaplanıyor — hiçbir yeni veri uydurulmadı, sadece basit aritmetik.
  double get remainingLimit => creditLimit > 0 ? (creditLimit - balance) : 0;
  double get totalRisk => isOverLimit ? (balance - creditLimit) : 0;

  /// Bakiyenin TL karşılığı — kur verisi yoksa null (UYDURULMAZ).
  double? get balanceInTl => CurrencyService.instance.convertToTl(balance, currencyCode);

  /// PDF export için (PdfExportService.exportReportRows) düz satır.
  Map<String, dynamic> toRow() => {
        'Kod': code,
        'Cari Adı': name,
        'Bakiye': '${balance.toStringAsFixed(2)} $currencySymbol',
        if (balanceInTl != null && currencyCode != kTlCurrencyCode) 'TL Karşılığı': '${balanceInTl!.toStringAsFixed(2)} TL',
        'Kredi Limiti': creditLimit > 0 ? creditLimit.toStringAsFixed(2) : '-',
        'Kalan Limit': creditLimit > 0 ? remainingLimit.toStringAsFixed(2) : '-',
        'Toplam Risk': isOverLimit ? totalRisk.toStringAsFixed(2) : '-',
        'Risk Limiti': riskLimit > 0 ? riskLimit.toStringAsFixed(2) : '-',
        'Vade (gün)': dueDays > 0 ? dueDays.toString() : '-',
        'Telefon': phone,
      };
}

/// GET /api/CurrentCards/movements/{currentCode} — gerçek CurrentMovement
/// şeması (swagger.json'da tam belgeli, alan adları İngilizce bu sefer).
/// Bir cari'nin evrak/hareket geçmişi — "detaylı evrağın ne olduğunu görmek"
/// ihtiyacının karşılığı.
class CustomerMovement {
  final DateTime? date;
  final String documentType;
  final String documentNo;
  final double debt;
  final double credit;
  final double amount;
  final String note;
  final String currencySymbol;

  const CustomerMovement({
    required this.date,
    required this.documentType,
    required this.documentNo,
    required this.debt,
    required this.credit,
    required this.amount,
    required this.note,
    required this.currencySymbol,
  });

  factory CustomerMovement.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return CustomerMovement(
      date: DateTime.tryParse(json['date']?.toString() ?? ''),
      documentType: json['documentType']?.toString() ?? '',
      documentNo: json['documentNo']?.toString() ?? '',
      debt: num_(json['debt']),
      credit: num_(json['credit']),
      amount: num_(json['amount']),
      note: json['note']?.toString() ?? '',
      currencySymbol: json['currencySymbol']?.toString() ?? '',
    );
  }

  /// PDF export için (PdfExportService.exportReportRows) düz satır.
  Map<String, dynamic> toRow() => {
        'Tarih': date != null
            ? '${date!.day.toString().padLeft(2, '0')}.${date!.month.toString().padLeft(2, '0')}.${date!.year}'
            : '-',
        'Evrak Tipi': documentType,
        'Evrak No': documentNo,
        'Borç': debt.toStringAsFixed(2),
        'Alacak': credit.toStringAsFixed(2),
        'Tutar': amount.toStringAsFixed(2),
        'Not': note,
      };
}

/// GET /api/CurrentCards/due-check?currentCode=... — canlıda doğrulandı
/// (10.07.2026): {currenT_CODE, overduE_VOUCHER_COUNT, overduE_TOTAL_AMOUNT,
/// statuS_MESSAGE, iS_OVERDUE}. Sunucu alan adları tutarsız büyük/küçük
/// harfle geliyor (ham SQL sütun adı serileştirme kalıntısı, ör.
/// "currenT_CODE") — bu tipli model sayesinde bu ham adlar kullanıcıya
/// ASLA gösterilmez, sadece Türkçe etiketlerle sunulur (bkz. toRow()).
class DueCheckInfo {
  final String currentCode;
  final int overdueVoucherCount;
  final double overdueTotalAmount;
  final String statusMessage;
  final bool isOverdue;

  const DueCheckInfo({
    required this.currentCode,
    required this.overdueVoucherCount,
    required this.overdueTotalAmount,
    required this.statusMessage,
    required this.isOverdue,
  });

  factory DueCheckInfo.fromJson(Map<String, dynamic> json) => DueCheckInfo(
        currentCode: json['currenT_CODE']?.toString() ?? '',
        overdueVoucherCount: (json['overduE_VOUCHER_COUNT'] as num?)?.toInt() ?? 0,
        overdueTotalAmount: (json['overduE_TOTAL_AMOUNT'] as num?)?.toDouble() ?? 0,
        statusMessage: json['statuS_MESSAGE']?.toString() ?? '',
        isOverdue: json['iS_OVERDUE'] == 1 || json['iS_OVERDUE'] == true,
      );
}
