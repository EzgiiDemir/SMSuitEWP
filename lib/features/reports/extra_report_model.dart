// lib/features/reports/extra_report_model.dart
//
// Sayım Farkı ve Ödenmemiş Evraklar kategorilerinin modelleri. İkisi de
// tipli sınıflarla çalışır — sunucu alan adları (voucherNo, currentCode
// vb.) kullanıcıya gösterilmez, toRow() Türkçe etiketler üretir.

import 'package:flutter/material.dart';

/// Dashboard Kategori Özeti ve extra_reports_screen.dart'ın ORTAK olarak
/// kullandığı, bu kategorileri tanımlayan tip — tek bir yerde tanımlı
/// olması, kategori eklerken kod tekrarını önler.
enum ExtraReportType { inventoryDiff, unpaidVouchers }

extension ExtraReportTypeX on ExtraReportType {
  String get label => switch (this) {
        ExtraReportType.inventoryDiff => 'Sayım Farkı',
        ExtraReportType.unpaidVouchers => 'Ödenmemiş Evraklar',
      };
  IconData get icon => switch (this) {
        ExtraReportType.inventoryDiff => Icons.fact_check_outlined,
        ExtraReportType.unpaidVouchers => Icons.request_quote_outlined,
      };
  Color get color => switch (this) {
        ExtraReportType.inventoryDiff => Colors.deepOrange,
        ExtraReportType.unpaidVouchers => Colors.pink.shade700,
      };
}

/// GET /api/InventoryCounts/WithDifferences — InventoryCount şeması
/// (swagger.json'da TAM belgeli: barcode, productName, countedQuantity,
/// currentQuantity, difference, countDate, documentNo, warehouseCode, ...).
class InventoryDifference {
  final String barcode;
  final String productName;
  final double countedQuantity;
  final double currentQuantity;
  final double? difference;
  final DateTime? countDate;
  final String documentNo;
  final String warehouseCode;

  const InventoryDifference({
    required this.barcode,
    required this.productName,
    required this.countedQuantity,
    required this.currentQuantity,
    required this.difference,
    required this.countDate,
    required this.documentNo,
    required this.warehouseCode,
  });

  factory InventoryDifference.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return InventoryDifference(
      barcode: json['barcode']?.toString() ?? '',
      productName: json['productName']?.toString() ?? '',
      countedQuantity: num_(json['countedQuantity']),
      currentQuantity: num_(json['currentQuantity']),
      difference: json['difference'] == null ? null : num_(json['difference']),
      countDate: DateTime.tryParse(json['countDate']?.toString() ?? ''),
      documentNo: json['documentNo']?.toString() ?? '',
      warehouseCode: json['warehouseCode']?.toString() ?? '',
    );
  }

  double get effectiveDifference => difference ?? (countedQuantity - currentQuantity);

  Map<String, dynamic> toRow() => {
        'Barkod': barcode,
        'Ürün Adı': productName,
        'Sistem Stoku': currentQuantity.toStringAsFixed(2),
        'Sayılan': countedQuantity.toStringAsFixed(2),
        'Fark': effectiveDifference.toStringAsFixed(2),
        'Depo': warehouseCode,
        'Evrak No': documentNo,
        'Sayım Tarihi': countDate != null
            ? '${countDate!.day.toString().padLeft(2, '0')}.${countDate!.month.toString().padLeft(2, '0')}.${countDate!.year}'
            : '-',
      };
}

/// GET /api/Vouchers/report?isPaymentDone=false — Ödenmemiş Evraklar.
/// Şema swagger'da belgesiz, canlı test edilerek doğrulandı:
/// düz dizi, alanlar: totalQuantity, cost, issueDate, documentType,
/// documentName, voucherNo, currentCode, currencySymbol, currentExplanation,
/// currencyCode, voucherRemainderAmount, voucherCharge, voucherNetChargeTL,
/// paymentDocNo, costTL, hasCommissionTransaction,
/// hasCurrentDetailMovementCount, totalCommissionTL.
class UnpaidVoucher {
  final String voucherNo;
  final String currentCode;
  final String currentExplanation;
  final String documentName;
  final int? documentType;
  final DateTime? issueDate;
  final double remainderAmount;
  final double charge;
  final double netChargeTL;
  final int currencyCode;
  final String currencySymbol;
  final double costTL;
  final String? paymentDocNo;

  const UnpaidVoucher({
    required this.voucherNo,
    required this.currentCode,
    required this.currentExplanation,
    required this.documentName,
    required this.documentType,
    required this.issueDate,
    required this.remainderAmount,
    required this.charge,
    required this.netChargeTL,
    required this.currencyCode,
    required this.currencySymbol,
    required this.costTL,
    required this.paymentDocNo,
  });

  factory UnpaidVoucher.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return UnpaidVoucher(
      voucherNo: json['voucherNo']?.toString() ?? '',
      currentCode: json['currentCode']?.toString() ?? '',
      currentExplanation: json['currentExplanation']?.toString() ?? '',
      documentName: json['documentName']?.toString() ?? '',
      documentType: (json['documentType'] as num?)?.toInt(),
      issueDate: DateTime.tryParse(json['issueDate']?.toString() ?? ''),
      remainderAmount: num_(json['voucherRemainderAmount']),
      charge: num_(json['voucherCharge']),
      netChargeTL: num_(json['voucherNetChargeTL']),
      currencyCode: (json['currencyCode'] as num?)?.toInt() ?? 0,
      currencySymbol: json['currencySymbol']?.toString() ?? '',
      costTL: num_(json['costTL']),
      paymentDocNo: json['paymentDocNo']?.toString(),
    );
  }

  bool get isOverdue => issueDate != null && DateTime.now().difference(issueDate!).inDays > 30;
  int get daysOpen => issueDate != null ? DateTime.now().difference(issueDate!).inDays : 0;

  Map<String, dynamic> toRow() => {
        'Evrak No': voucherNo,
        'Cari Kodu': currentCode,
        'Cari Adı': currentExplanation,
        'Evrak Türü': documentName,
        'Düzenleme Tarihi': issueDate != null
            ? '${issueDate!.day.toString().padLeft(2, '0')}.${issueDate!.month.toString().padLeft(2, '0')}.${issueDate!.year}'
            : '-',
        'Açık Gün': issueDate != null ? daysOpen.toString() : '-',
        'Kalan Tutar': '${remainderAmount.toStringAsFixed(2)} $currencySymbol',
        'Tutar (TL Karşılığı)': netChargeTL > 0 ? '${netChargeTL.toStringAsFixed(2)} TL' : '-',
      };
}
