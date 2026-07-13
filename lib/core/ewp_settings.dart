// lib/core/ewp_settings.dart
//
// SM Guard kullanıcı ayarları — SharedPreferences'ta saklanır.
//
// Neden burada?
// Eşik değerleri (kâr marjı, indirim oranı vb.) artık hardcoded değil.
// Her kullanıcı kendi işletmesine göre bu değerleri değiştirebilir.
// SM Mobile API'ye her istekte bu değerler gönderilir/oradan okunur.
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
  // bağlanılmaz — giriş, uyarılar, eşikler ve ERP verisi (dashboard/stok/
  // cari) hepsi bu API üzerinden gelir.
  // Dashboard/Stok/Cari verileri buradan doğrudan çekilir.
  static String get smMobileApiUrl => _instance?._prefs.getString('sm_mobile_api_url') ?? 'http://192.168.128.153:1525';
  static String get smMobileServiceCode => _instance?._prefs.getString('sm_mobile_service_code') ?? '999';
  /// YEDEK değer — normal akışta kullanılmaz. Gerçek X-FirmCode DAİMA
  /// Session.selectedFirmCode'dan (GIGASOFT.FIRMS.CODE, kullanıcının seçtiği
  /// firma) gelir; bu sadece firma seçilememişse (örn. FIRMS boş döndüyse)
  /// devreye giren bir son çare değeridir.
  static String get smMobileFirmCode    => _instance?._prefs.getString('sm_mobile_firm_code') ?? '4';

  Future<void> setSmMobileApiUrl(String v) async => _prefs.setString('sm_mobile_api_url', v.trim());
  Future<void> setSmMobileServiceCode(String v) async => _prefs.setString('sm_mobile_service_code', v.trim());

  // ── Uyarı eşik değerleri ─────────────────────────────────────────────────
  double get minMarginPercent      => _prefs.getDouble('min_margin_pct')      ?? 10.0;
  double get maxDiscountPercent    => _prefs.getDouble('max_discount_pct')    ?? 20.0;
  double get maxCancelsPerUserDay  => _prefs.getDouble('max_cancels_day')     ?? 3.0;
  double get inventoryDiffThreshold=> _prefs.getDouble('inv_diff_threshold')  ?? 3.0;
  int    get stockWarningThreshold => _prefs.getInt('stock_warn_threshold')    ?? 5;
  double get bankAnomalyMultiplier => _prefs.getDouble('bank_anomaly_mult')   ?? 8.0;
  // NOT (06.07.2026): Canlı veride %0.5 tolerans tek günde 11.000+ uyarı
  // üretti (neredeyse her satış manuel fiyat sayıldı) — kullanılamaz alarm
  // yorgunluğu. %3'e gevşetildi; gerçek dışı fiyatları yine yakalar ama
  // normal yuvarlama/pazarlık fiyatlamasını anomali saymaz.
  double get manualPriceTolerancePct => _prefs.getDouble('price_tolerance_pct') ?? 3.0;

  Future<void> setMinMarginPercent(double v)       async => _prefs.setDouble('min_margin_pct', v);
  Future<void> setMaxDiscountPercent(double v)     async => _prefs.setDouble('max_discount_pct', v);
  Future<void> setMaxCancelsPerUserDay(double v)   async => _prefs.setDouble('max_cancels_day', v);
  Future<void> setInventoryDiffThreshold(double v) async => _prefs.setDouble('inv_diff_threshold', v);
  Future<void> setStockWarningThreshold(int v)     async => _prefs.setInt('stock_warn_threshold', v);
  Future<void> setBankAnomalyMultiplier(double v)  async => _prefs.setDouble('bank_anomaly_mult', v);
  Future<void> setManualPriceTolerancePct(double v) async => _prefs.setDouble('price_tolerance_pct', v);

  /// Tarama geriye bakış penceresi (gün). Demo ortamında 365+, üretimde 2 önerilir.
  int get scanLookbackDays => _prefs.getInt('scan_lookback_days') ?? 365;
  Future<void> setScanLookbackDays(int v) async => _prefs.setInt('scan_lookback_days', v.clamp(1, 9999));

  // ── Rol / Yetki ───────────────────────────────────────────────────────────
  // 'system_admin' | 'admin' | 'secretary' | 'custom'
  String get role => _prefs.getString('user_role') ?? 'admin';
  Future<void> setRole(String r) async => _prefs.setString('user_role', r);

  /// Özel yetki: hangi uyarı tipleri görünecek (sadece 'custom' rolde geçerli).
  Set<String> get visibleWarningTypes {
    final raw = _prefs.getString('visible_warning_types');
    if (raw == null || raw.isEmpty) return {};
    return raw.split(',').toSet();
  }
  Future<void> setVisibleWarningTypes(Set<String> types) async =>
      _prefs.setString('visible_warning_types', types.join(','));

  // ── Rol bazlı izin verilen uyarı tipleri ─────────────────────────────────
  // Bu liste Flutter UI'da filtreleme için kullanılır.
  // Doğrudan `WarningType` import'u almamak için String key kullanır.
  static const allWarningTypeKeys = [
    'negativeStock', 'lowStock', 'lossSale', 'lowMargin',
    'customerRisk', 'manualPriceChange', 'highDiscount',
    'inventoryDifference', 'bankTransactionAnomaly',
  ];

  static const _stockOnlyKeys = [
    'negativeStock', 'lowStock', 'inventoryDifference',
  ];

  static Set<String> get currentAllowedTypes =>
      _instance?.allowedWarningTypeKeys ?? Set.from(allWarningTypeKeys);

  Set<String> get allowedWarningTypeKeys {
    switch (role) {
      case 'system_admin':
        return Set.from(allWarningTypeKeys); // her şeyi görür
      case 'admin':
        return Set.from(allWarningTypeKeys); // admin da her şeyi görür ama message detay farklı
      case 'secretary':
        return Set.from(_stockOnlyKeys);      // sadece stok uyarıları
      case 'custom':
        final custom = visibleWarningTypes;
        return custom.isEmpty ? Set.from(allWarningTypeKeys) : custom;
      default:
        return Set.from(allWarningTypeKeys);
    }
  }

  /// Secretary ve Admin'e göre mesaj içeriğini maskeleme kararı.
  bool get shouldHideFinancialDetails => role == 'secretary';
  bool get isSystemAdmin => role == 'system_admin';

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
    await _prefs.remove('min_margin_pct');
    await _prefs.remove('max_discount_pct');
    await _prefs.remove('max_cancels_day');
    await _prefs.remove('inv_diff_threshold');
    await _prefs.remove('stock_warn_threshold');
    await _prefs.remove('bank_anomaly_mult');
    await _prefs.remove('price_tolerance_pct');
    await _prefs.remove('user_role');
    await _prefs.remove('visible_warning_types');
    await _prefs.remove('scan_lookback_days');
    // Profil temizleme
    await _prefs.remove('profile_display_name');
    await _prefs.remove('profile_photo_path');
    Session.profileDisplayName = null;
    Session.profilePhotoPath   = null;
  }
}
