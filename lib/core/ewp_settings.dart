// lib/core/ewp_settings.dart
//
// SMSuit EWP kullanıcı ayarları — SharedPreferences'ta saklanır.
//
// Uygulama SQL Server'ı hiç görmez — tek bağlantı noktası SM Mobile API'dir
// (smMobileApiUrl). Ofis dışından erişmek için bu API'yi başka bir adrese
// taşıdığınızda sadece bu URL'yi güncellemeniz yeterlidir.

import 'package:shared_preferences/shared_preferences.dart';
import 'session.dart';

class EwpSettings {
  EwpSettings._();

  // ── Singleton + in-memory cache ──────────────────────────────────────────
  static EwpSettings? _instance;
  static Future<EwpSettings> load() async {
    if (_instance != null) return _instance!;
    final prefs = await SharedPreferences.getInstance();
    _instance = EwpSettings._();
    _instance!._prefs = prefs;
    return _instance!;
  }
  static void invalidate() => _instance = null;

  late final SharedPreferences _prefs;

  // ── SM Mobile API (vendor ERP servisi) ───────────────────────────────────
  // Mobil uygulamanın tek bağlantı noktası. SQL Server'a hiç doğrudan
  // bağlanılmaz — giriş ve tüm ERP verisi (dashboard/stok/cari) bu API
  // üzerinden gelir.
  static String get smMobileApiUrl => _instance?._prefs.getString('sm_mobile_api_url') ?? 'http://192.168.128.195:1525';
  static String get smMobileServiceCode => _instance?._prefs.getString('sm_mobile_service_code') ?? '999';
  /// POST /api/Login?password=... sorgu parametresindeki sabit API-seviyesi
  /// ortak sır — kullanıcının kendi şifresi DEĞİL, sunucuya özgü tek bir
  /// değer (bkz. auth_service.dart). Kurulumdan kuruluma değişebileceği
  /// için Ayarlar/Giriş ekranından düzenlenebilir.
  static String get smMobileServerPassword => _instance?._prefs.getString('sm_mobile_server_password') ?? 'Password1';
  /// YEDEK değer — normal akışta kullanılmaz. Gerçek X-FirmCode DAİMA
  /// Session.selectedFirmCode'dan (GIGASOFT.FIRMS.CODE, kullanıcının seçtiği
  /// firma) gelir; bu sadece firma seçilememişse (örn. FIRMS boş döndüyse)
  /// devreye giren bir son çare değeridir.
  static String get smMobileFirmCode    => _instance?._prefs.getString('sm_mobile_firm_code') ?? '4';

  Future<void> setSmMobileApiUrl(String v) async => _prefs.setString('sm_mobile_api_url', v.trim());
  Future<void> setSmMobileServiceCode(String v) async => _prefs.setString('sm_mobile_service_code', v.trim());
  Future<void> setSmMobileServerPassword(String v) async => _prefs.setString('sm_mobile_server_password', v.trim());

  // ── Köprü servisi (NotificationBridge) ───────────────────────────────────
  // Sunucudaki IIS'in PUT isteklerini engellemesine (405) geçici bir çözüm —
  // bkz. backend_handoff/notification_bridge/README.md. Kasıtlı olarak
  // Ayarlar ekranında GÖSTERİLMİYOR — sabit, gömülü bir değer olarak
  // çalışır, kullanıcı bunun varlığından haberdar olmaz. IIS engeli
  // düzeldiğinde bu iki sabiti boş string yapmak yeterli, köprü devre dışı
  // kalır ve native API'ye geri dönülür.
  // GEÇİCİ: 195'e henüz kurulmadı, şimdilik geliştirme bilgisayarında
  // (192.168.128.41) çalışıyor — 195'e taşınınca bu satır güncellenecek.
  static const String notificationBridgeUrl = 'http://192.168.128.41:6060';
  static const String notificationBridgeApiKey = 'fe6c3a24-67d6-4d31-ace3-bac0516976d2';
  static bool get notificationBridgeEnabled => notificationBridgeUrl.trim().isNotEmpty;

  // ── Kullanıcı Profili ─────────────────────────────────────────────────────
  String get profileDisplayName => _prefs.getString('profile_display_name') ?? '';
  Future<void> setProfileDisplayName(String v) async {
    await _prefs.setString('profile_display_name', v.trim());
    Session.profileDisplayName = v.trim().isNotEmpty ? v.trim() : null;
  }

  String get profilePhotoPath => _prefs.getString('profile_photo_path') ?? '';
  Future<void> setProfilePhotoPath(String v) async {
    await _prefs.setString('profile_photo_path', v);
    Session.profilePhotoPath = v.isNotEmpty ? v : null;
  }

  // ── İlk kullanım rehberi ──────────────────────────────────────────────────
  bool get hasSeenOnboarding => _prefs.getBool('has_seen_onboarding') ?? false;
  Future<void> setHasSeenOnboarding(bool v) async =>
      _prefs.setBool('has_seen_onboarding', v);

  // ── Dil (TR/EN) ───────────────────────────────────────────────────────────
  // Şu an sadece altyapı + birkaç ekran çevrilidir (bkz. lib/l10n/). Geri
  // kalan metinler henüz Türkçe sabit — tam çeviri sonraki bir adımdır.
  static String get languageCode => _instance?._prefs.getString('language_code') ?? 'tr';
  Future<void> setLanguageCode(String code) async =>
      _prefs.setString('language_code', code);

  Future<void> reset() async {
    await _prefs.remove('sm_mobile_api_url');
    await _prefs.remove('sm_mobile_service_code');
    await _prefs.remove('sm_mobile_server_password');
    await _prefs.remove('sm_mobile_firm_code');
    // Profil temizleme
    await _prefs.remove('profile_display_name');
    await _prefs.remove('profile_photo_path');
    Session.profileDisplayName = null;
    Session.profilePhotoPath   = null;
  }
}
