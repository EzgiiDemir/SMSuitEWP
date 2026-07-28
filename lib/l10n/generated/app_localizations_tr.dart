// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Turkish (`tr`).
class AppLocalizationsTr extends AppLocalizations {
  AppLocalizationsTr([String locale = 'tr']) : super(locale);

  @override
  String get appName => 'SMSuit EWP';

  @override
  String get appTagline => 'Erken Uyarı Sistemi';

  @override
  String get loginTitle => 'Giriş Yap';

  @override
  String get loginUsernameLabel => 'Kullanıcı Adı';

  @override
  String get loginPasswordLabel => 'Şifre';

  @override
  String get loginButton => 'Giriş Yap';

  @override
  String get loginRequiredField => 'Zorunlu alan';

  @override
  String get loginSqlServerLabel => 'SQL Server';

  @override
  String get loginTapToChange => 'Değiştirmek için dokunun';

  @override
  String get loginOfflineBanner =>
      'Çevrimdışı mod — SQL Server\'a ulaşılamıyor. Önbellek verileri gösterilecek.';

  @override
  String get navDashboard => 'Panel';

  @override
  String get navWarnings => 'Uyarılar';

  @override
  String get navStock => 'Stok';

  @override
  String get navCustomers => 'Cariler';

  @override
  String get navSettings => 'Ayarlar';

  @override
  String warningsTitleActive(int count) {
    return 'Uyarılar ($count aktif)';
  }

  @override
  String warningsTitleSeen(int count) {
    return 'Görülen Uyarılar ($count)';
  }

  @override
  String get warningsCategoriesTitle => 'Uyarı Kategorileri';

  @override
  String get warningsSearchHint => 'Ürün, kullanıcı, evrak no ara...';

  @override
  String get warningsClearFilters => 'Filtreleri Temizle';

  @override
  String get warningsExportPdf => 'PDF Olarak Yazdır / Kaydet';

  @override
  String get warningsEmptyTitle => 'Aktif uyarı yok';

  @override
  String get warningsEmptySubtitle =>
      'Seçili filtrede her şey yolunda görünüyor.';

  @override
  String get warningsAcknowledge => 'Gördüm';

  @override
  String get settingsTitle => 'Ayarlar';

  @override
  String get settingsThresholdsSection => 'Uyarı Eşikleri';

  @override
  String get settingsRoleSection => 'Rol & Yetki';

  @override
  String get settingsHelpSection => 'Yardım';

  @override
  String get settingsReplayOnboarding => 'Tanıtım Turunu Tekrar İzle';

  @override
  String get settingsResetButton => 'Ayarları Sıfırla';

  @override
  String get settingsLanguageLabel => 'Dil';

  @override
  String get onboardingSkip => 'Atla';

  @override
  String get onboardingNext => 'İleri';

  @override
  String get onboardingStart => 'Başla';

  @override
  String get commonSave => 'Kaydet';

  @override
  String get commonCancel => 'İptal';

  @override
  String get commonClose => 'Kapat';

  @override
  String get commonTest => 'Test Et';

  @override
  String get commonRetry => 'Tekrar Dene';
}
