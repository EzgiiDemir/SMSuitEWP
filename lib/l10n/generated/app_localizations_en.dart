// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'SMSuit EWP';

  @override
  String get appTagline => 'Early Warning System';

  @override
  String get loginTitle => 'Sign In';

  @override
  String get loginUsernameLabel => 'Username';

  @override
  String get loginPasswordLabel => 'Password';

  @override
  String get loginButton => 'Sign In';

  @override
  String get loginRequiredField => 'Required field';

  @override
  String get loginSqlServerLabel => 'SQL Server';

  @override
  String get loginTapToChange => 'Tap to change';

  @override
  String get loginOfflineBanner =>
      'Offline mode — SQL Server unreachable. Showing cached data.';

  @override
  String get navDashboard => 'Dashboard';

  @override
  String get navWarnings => 'Warnings';

  @override
  String get navStock => 'Stock';

  @override
  String get navCustomers => 'Customers';

  @override
  String get navSettings => 'Settings';

  @override
  String warningsTitleActive(int count) {
    return 'Warnings ($count active)';
  }

  @override
  String warningsTitleSeen(int count) {
    return 'Reviewed Warnings ($count)';
  }

  @override
  String get warningsCategoriesTitle => 'Warning Categories';

  @override
  String get warningsSearchHint => 'Search product, user, document no...';

  @override
  String get warningsClearFilters => 'Clear Filters';

  @override
  String get warningsExportPdf => 'Export / Print as PDF';

  @override
  String get warningsEmptyTitle => 'No active warnings';

  @override
  String get warningsEmptySubtitle =>
      'Everything looks good for the selected filter.';

  @override
  String get warningsAcknowledge => 'Mark as Seen';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsThresholdsSection => 'Warning Thresholds';

  @override
  String get settingsRoleSection => 'Role & Permissions';

  @override
  String get settingsHelpSection => 'Help';

  @override
  String get settingsReplayOnboarding => 'Replay Onboarding Tour';

  @override
  String get settingsResetButton => 'Reset Settings';

  @override
  String get settingsLanguageLabel => 'Language';

  @override
  String get onboardingSkip => 'Skip';

  @override
  String get onboardingNext => 'Next';

  @override
  String get onboardingStart => 'Get Started';

  @override
  String get commonSave => 'Save';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonClose => 'Close';

  @override
  String get commonTest => 'Test';

  @override
  String get commonRetry => 'Retry';
}
