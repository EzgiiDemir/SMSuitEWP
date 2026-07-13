// lib/core/ewp_settings.dart
//
// SM Guard kullanıcı ayarları — SharedPreferences'ta saklanır.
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
  static String get smMobileApiUrl => _instance?._prefs.getString('sm_mobile_api_url') ?? 'http://192.168.128.153:1525';
  static String get smMobileServiceCode => _instance?._prefs.getString('sm_mobile_service_code') ?? '999';
  /// YEDEK değer — normal akışta kullanılmaz. Gerçek X-FirmCode DAİMA
  /// Session.selectedFirmCode'dan (GIGASOFT.FIRMS.CODE, kullanıcının seçtiği
  /// firma) gelir; bu sadece firma seçilememişse (örn. FIRMS boş döndüyse)
  /// devreye giren bir son çare değeridir.
  static String get smMobileFirmCode    => _instance?._prefs.getString('sm_mobile_firm_code') ?? '4';

  Future<void> setSmMobileApiUrl(String v) async => _prefs.setString('sm_mobile_api_url', v.trim());
  Future<void> setSmMobileServiceCode(String v) async => _prefs.setString('sm_mobile_service_code', v.trim());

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
    await _prefs.remove('sm_mobile_firm_code');
    // Profil temizleme
    await _prefs.remove('profile_display_name');
    await _prefs.remove('profile_photo_path');
    Session.profileDisplayName = null;
    Session.profilePhotoPath   = null;
  }
}
