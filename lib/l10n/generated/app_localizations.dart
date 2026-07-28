import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_tr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('tr'),
  ];

  /// Uygulama adı — genellikle çevrilmez ama altyapı gereği burada tutulur.
  ///
  /// In tr, this message translates to:
  /// **'SMSuit EWP'**
  String get appName;

  /// No description provided for @appTagline.
  ///
  /// In tr, this message translates to:
  /// **'Erken Uyarı Sistemi'**
  String get appTagline;

  /// No description provided for @loginTitle.
  ///
  /// In tr, this message translates to:
  /// **'Giriş Yap'**
  String get loginTitle;

  /// No description provided for @loginUsernameLabel.
  ///
  /// In tr, this message translates to:
  /// **'Kullanıcı Adı'**
  String get loginUsernameLabel;

  /// No description provided for @loginPasswordLabel.
  ///
  /// In tr, this message translates to:
  /// **'Şifre'**
  String get loginPasswordLabel;

  /// No description provided for @loginButton.
  ///
  /// In tr, this message translates to:
  /// **'Giriş Yap'**
  String get loginButton;

  /// No description provided for @loginRequiredField.
  ///
  /// In tr, this message translates to:
  /// **'Zorunlu alan'**
  String get loginRequiredField;

  /// No description provided for @loginSqlServerLabel.
  ///
  /// In tr, this message translates to:
  /// **'SQL Server'**
  String get loginSqlServerLabel;

  /// No description provided for @loginTapToChange.
  ///
  /// In tr, this message translates to:
  /// **'Değiştirmek için dokunun'**
  String get loginTapToChange;

  /// No description provided for @loginOfflineBanner.
  ///
  /// In tr, this message translates to:
  /// **'Çevrimdışı mod — SQL Server\'a ulaşılamıyor. Önbellek verileri gösterilecek.'**
  String get loginOfflineBanner;

  /// No description provided for @navDashboard.
  ///
  /// In tr, this message translates to:
  /// **'Panel'**
  String get navDashboard;

  /// No description provided for @navWarnings.
  ///
  /// In tr, this message translates to:
  /// **'Uyarılar'**
  String get navWarnings;

  /// No description provided for @navStock.
  ///
  /// In tr, this message translates to:
  /// **'Stok'**
  String get navStock;

  /// No description provided for @navCustomers.
  ///
  /// In tr, this message translates to:
  /// **'Cariler'**
  String get navCustomers;

  /// No description provided for @navSettings.
  ///
  /// In tr, this message translates to:
  /// **'Ayarlar'**
  String get navSettings;

  /// No description provided for @warningsTitleActive.
  ///
  /// In tr, this message translates to:
  /// **'Uyarılar ({count} aktif)'**
  String warningsTitleActive(int count);

  /// No description provided for @warningsTitleSeen.
  ///
  /// In tr, this message translates to:
  /// **'Görülen Uyarılar ({count})'**
  String warningsTitleSeen(int count);

  /// No description provided for @warningsCategoriesTitle.
  ///
  /// In tr, this message translates to:
  /// **'Uyarı Kategorileri'**
  String get warningsCategoriesTitle;

  /// No description provided for @warningsSearchHint.
  ///
  /// In tr, this message translates to:
  /// **'Ürün, kullanıcı, evrak no ara...'**
  String get warningsSearchHint;

  /// No description provided for @warningsClearFilters.
  ///
  /// In tr, this message translates to:
  /// **'Filtreleri Temizle'**
  String get warningsClearFilters;

  /// No description provided for @warningsExportPdf.
  ///
  /// In tr, this message translates to:
  /// **'PDF Olarak Yazdır / Kaydet'**
  String get warningsExportPdf;

  /// No description provided for @warningsEmptyTitle.
  ///
  /// In tr, this message translates to:
  /// **'Aktif uyarı yok'**
  String get warningsEmptyTitle;

  /// No description provided for @warningsEmptySubtitle.
  ///
  /// In tr, this message translates to:
  /// **'Seçili filtrede her şey yolunda görünüyor.'**
  String get warningsEmptySubtitle;

  /// No description provided for @warningsAcknowledge.
  ///
  /// In tr, this message translates to:
  /// **'Gördüm'**
  String get warningsAcknowledge;

  /// No description provided for @settingsTitle.
  ///
  /// In tr, this message translates to:
  /// **'Ayarlar'**
  String get settingsTitle;

  /// No description provided for @settingsThresholdsSection.
  ///
  /// In tr, this message translates to:
  /// **'Uyarı Eşikleri'**
  String get settingsThresholdsSection;

  /// No description provided for @settingsRoleSection.
  ///
  /// In tr, this message translates to:
  /// **'Rol & Yetki'**
  String get settingsRoleSection;

  /// No description provided for @settingsHelpSection.
  ///
  /// In tr, this message translates to:
  /// **'Yardım'**
  String get settingsHelpSection;

  /// No description provided for @settingsReplayOnboarding.
  ///
  /// In tr, this message translates to:
  /// **'Tanıtım Turunu Tekrar İzle'**
  String get settingsReplayOnboarding;

  /// No description provided for @settingsResetButton.
  ///
  /// In tr, this message translates to:
  /// **'Ayarları Sıfırla'**
  String get settingsResetButton;

  /// No description provided for @settingsLanguageLabel.
  ///
  /// In tr, this message translates to:
  /// **'Dil'**
  String get settingsLanguageLabel;

  /// No description provided for @onboardingSkip.
  ///
  /// In tr, this message translates to:
  /// **'Atla'**
  String get onboardingSkip;

  /// No description provided for @onboardingNext.
  ///
  /// In tr, this message translates to:
  /// **'İleri'**
  String get onboardingNext;

  /// No description provided for @onboardingStart.
  ///
  /// In tr, this message translates to:
  /// **'Başla'**
  String get onboardingStart;

  /// No description provided for @commonSave.
  ///
  /// In tr, this message translates to:
  /// **'Kaydet'**
  String get commonSave;

  /// No description provided for @commonCancel.
  ///
  /// In tr, this message translates to:
  /// **'İptal'**
  String get commonCancel;

  /// No description provided for @commonClose.
  ///
  /// In tr, this message translates to:
  /// **'Kapat'**
  String get commonClose;

  /// No description provided for @commonTest.
  ///
  /// In tr, this message translates to:
  /// **'Test Et'**
  String get commonTest;

  /// No description provided for @commonRetry.
  ///
  /// In tr, this message translates to:
  /// **'Tekrar Dene'**
  String get commonRetry;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'tr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'tr':
      return AppLocalizationsTr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
