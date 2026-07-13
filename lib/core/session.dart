// lib/core/session.dart
import 'dart:convert';

class Session {
  static String? token;
  static Map<String, dynamic>? user;
  /// GIGASOFT.FIRMS.CODE — gerçek ERP firma kodu. SM Mobile API'nin
  /// X-FirmCode header'ı için kullanılır. ASLA fabrikasyon/sıralı bir
  /// değer OLMAMALI — yanlış firmanın verisini göstermeye yol açar.
  static String? selectedFirmCode;
  static String? selectedFirmName;        // DB adı (SMSUIT_DAU) — sadece görüntü/teşhis amaçlı
  static String? selectedFirmExplanation; // Kısa ad — görüntü için (DAU)
  static List<Map<String, dynamic>> firms = [];

  // Profil (SharedPreferences'tan ayarlar ekranı yükler, buraya da yansır)
  static String? profileDisplayName;
  static String? profilePhotoPath;

  static void clear() {
    token = null;
    user = null;
    selectedFirmCode = null;
    selectedFirmName = null;
    selectedFirmExplanation = null;
    profileDisplayName = null;
    profilePhotoPath = null;
    firms = [];
  }

  static bool get isLoggedIn => token != null;
  static bool get hasFirm => selectedFirmCode != null;

  // Profil adı önceliği: ayarlardan kaydedilen > login yanıtı
  static String get displayName {
    if (profileDisplayName != null && profileDisplayName!.trim().isNotEmpty) {
      return profileDisplayName!.trim();
    }
    if (user == null) return 'Kullanici';
    final name = user!['firstName']?.toString() ??
        user!['name']?.toString() ??
        user!['explanation']?.toString() ??
        user!['userId']?.toString() ??
        user!['code']?.toString();
    return (name != null && name.trim().isNotEmpty) ? name.trim() : 'Kullanici';
  }

  // Firma görüntü adı: explanation varsa onu kullan (DAU), yoksa DB adından prefix'i sil
  static String get firmDisplayName {
    if (selectedFirmExplanation != null && selectedFirmExplanation!.isNotEmpty) {
      return selectedFirmExplanation!;
    }
    if (selectedFirmName == null) return '-';
    return selectedFirmName!.replaceAll(RegExp(r'^SMSUIT_', caseSensitive: false), '');
  }

  // Kullanıcı kodu (header'larda ASCII güvenli kullanmak için)
  static String get userCode =>
      user?['userId']?.toString() ??
      user?['code']?.toString() ??
      user?['userName']?.toString() ??
      '0';

  // ── JWT Yardımcıları ──────────────────────────────────────────────────────

  /// JWT'den exp (expiry) claim'ini okur, süresi dolmuşsa true döner.
  /// Eski UUID token varsa (nokta içermez) false döner — süresi dolmamış sayılır.
  static bool isJwtExpired(String? tokenStr) {
    if (tokenStr == null) return true;
    try {
      final parts = tokenStr.split('.');
      if (parts.length != 3) return false; // UUID token → geçerli say
      var payload = parts[1];
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      final decoded = utf8.decode(base64Url.decode(payload));
      final claims  = jsonDecode(decoded) as Map<String, dynamic>;
      final exp     = claims['exp'];
      if (exp == null) return false;
      final expiryMs = (exp as int) * 1000;
      return DateTime.now().millisecondsSinceEpoch > expiryMs;
    } catch (_) {
      return false;
    }
  }

  /// Mevcut oturum token'ının süresi dolmuş mu?
  static bool get isTokenExpired => isJwtExpired(token);
}
