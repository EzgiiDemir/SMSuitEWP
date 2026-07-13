// lib/features/notifications/native_notification_model.dart
//
// YENİ (07.07.2026 — "native bildirim sistemi" turu). Bu, EWP alt sisteminden
// (lib/features/warnings/**) TAMAMEN AYRI, backend ekibinin kendi kurduğu ve
// canlıda GERÇEKTEN VERİ ÜRETTİĞİ doğrulanmış bir sistemdir:
//   GET  /api/Notifications?page=&pageSize=&unreadOnly=
//   GET  /api/Notifications/unread-count
//   PUT  /api/Notifications/{id}/read
//   PUT  /api/Notifications/read-all
//   GET  /api/NotificationSettings
//   GET/PUT/DELETE /api/NotificationSettings/{notificationType}
//
// Kullanıcı kararı (07.07.2026): bu sistem BİRİNCİL kaynak; EWP sistemi
// (lib/features/warnings/**) sadece bunun kapsamadığı 7 kategori için
// tamamlayıcı olarak kalır. İkisi paralel çalışır, kategoriler çakışmaz.
//
// notificationType eşlemesi (canlı veriyle doğrulandı, 07.07.2026):
//   1 = Düşük Stok Uyarısı        (Ayarlar: minStokEsigi)
//   2 = Maliyet Altı Satış Uyarısı (Ayarlar: priceIndex)
//   3 = Düşük Kâr Marjı Uyarısı    (Ayarlar: priceIndex + minProfitMargin)
//   4 = Vadesi Geçmiş Cari Uyarısı (Ayarlar: currentCode — null=tümü)
//
// DÜRÜSTLÜK NOTU: swagger.json bu uçlar için yanıt şeması BELGELEMİYOR
// ("200: OK" boş) — aşağıdaki alanlar canlı sunucudan gerçek örnek veri
// çekilerek (07.07.2026) doğrulandı, tahmin edilmedi.

enum NativeNotificationType { lowStock, belowCost, belowProfitMargin, overdueAccounts, unknown }

NativeNotificationType nativeTypeFromInt(int t) {
  switch (t) {
    case 1: return NativeNotificationType.lowStock;
    case 2: return NativeNotificationType.belowCost;
    case 3: return NativeNotificationType.belowProfitMargin;
    case 4: return NativeNotificationType.overdueAccounts;
    default: return NativeNotificationType.unknown;
  }
}

int nativeTypeToInt(NativeNotificationType t) {
  switch (t) {
    case NativeNotificationType.lowStock: return 1;
    case NativeNotificationType.belowCost: return 2;
    case NativeNotificationType.belowProfitMargin: return 3;
    case NativeNotificationType.overdueAccounts: return 4;
    case NativeNotificationType.unknown: return 0;
  }
}

String nativeTypeLabel(NativeNotificationType t) {
  switch (t) {
    case NativeNotificationType.lowStock: return 'Düşük Stok';
    case NativeNotificationType.belowCost: return 'Maliyet Altı Satış';
    case NativeNotificationType.belowProfitMargin: return 'Düşük Kâr Marjı';
    case NativeNotificationType.overdueAccounts: return 'Vadesi Geçmiş Cari';
    case NativeNotificationType.unknown: return 'Diğer';
  }
}

class NativeNotification {
  final int id;
  final String userCode;
  final NativeNotificationType type;
  final int firmCode;
  final String title;
  final String body;
  final int itemCount;
  final DateTime sentDate;
  final bool isRead;
  final DateTime? readDate;

  const NativeNotification({
    required this.id,
    required this.userCode,
    required this.type,
    required this.firmCode,
    required this.title,
    required this.body,
    required this.itemCount,
    required this.sentDate,
    required this.isRead,
    required this.readDate,
  });

  factory NativeNotification.fromJson(Map<String, dynamic> json) => NativeNotification(
        id: (json['id'] as num?)?.toInt() ?? 0,
        userCode: json['userCode']?.toString() ?? '',
        type: nativeTypeFromInt((json['notificationType'] as num?)?.toInt() ?? 0),
        firmCode: (json['firmCode'] as num?)?.toInt() ?? 0,
        title: json['title']?.toString() ?? '',
        body: json['body']?.toString() ?? '',
        itemCount: (json['itemCount'] as num?)?.toInt() ?? 0,
        sentDate: DateTime.tryParse(json['sentDate']?.toString() ?? '') ?? DateTime.now(),
        isRead: json['isRead'] == true,
        readDate: json['readDate'] != null ? DateTime.tryParse(json['readDate'].toString()) : null,
      );

  /// PDF export için (PdfExportService.exportReportRows) düz satır.
  Map<String, dynamic> toRow() => {
        'Tarih': '${sentDate.day.toString().padLeft(2, '0')}.${sentDate.month.toString().padLeft(2, '0')}.${sentDate.year}',
        'Kategori': nativeTypeLabel(type),
        'Başlık': title,
        'Mesaj': body,
        'Kayıt Sayısı': itemCount > 0 ? itemCount.toString() : '-',
        'Durum': isRead ? 'Okundu' : 'Okunmadı',
      };
}

/// GET/PUT /api/NotificationSettings — gerçek, canlı veriyle doğrulanmış şema.
class NativeNotificationSetting {
  final int id;
  final NativeNotificationType type;
  final bool isEnabled;
  final String? triggerHours; // ör. "9,10,11,12,13,17" — virgülle ayrılmış saatler
  final int? minStokEsigi;
  final int? priceIndex; // 1/2/3 -> SellingPrice1/2/3
  final double? minProfitMargin;
  final String? currentCode;

  const NativeNotificationSetting({
    required this.id,
    required this.type,
    required this.isEnabled,
    required this.triggerHours,
    required this.minStokEsigi,
    required this.priceIndex,
    required this.minProfitMargin,
    required this.currentCode,
  });

  factory NativeNotificationSetting.fromJson(Map<String, dynamic> json) => NativeNotificationSetting(
        id: (json['id'] as num?)?.toInt() ?? 0,
        type: nativeTypeFromInt((json['notificationType'] as num?)?.toInt() ?? 0),
        isEnabled: json['isEnabled'] == true,
        triggerHours: json['triggerHours']?.toString(),
        minStokEsigi: (json['minStokEsigi'] as num?)?.toInt(),
        priceIndex: (json['priceIndex'] as num?)?.toInt(),
        minProfitMargin: (json['minProfitMargin'] as num?)?.toDouble(),
        currentCode: json['currentCode']?.toString(),
      );

  Map<String, dynamic> toUpdateJson() => {
        'isEnabled': isEnabled,
        'triggerHours': triggerHours,
        'minStokEsigi': minStokEsigi,
        'priceIndex': priceIndex,
        'minProfitMargin': minProfitMargin,
        'currentCode': currentCode,
      };

  NativeNotificationSetting copyWith({
    bool? isEnabled,
    String? triggerHours,
    int? minStokEsigi,
    int? priceIndex,
    double? minProfitMargin,
    String? currentCode,
  }) => NativeNotificationSetting(
        id: id,
        type: type,
        isEnabled: isEnabled ?? this.isEnabled,
        triggerHours: triggerHours ?? this.triggerHours,
        minStokEsigi: minStokEsigi ?? this.minStokEsigi,
        priceIndex: priceIndex ?? this.priceIndex,
        minProfitMargin: minProfitMargin ?? this.minProfitMargin,
        currentCode: currentCode ?? this.currentCode,
      );
}
