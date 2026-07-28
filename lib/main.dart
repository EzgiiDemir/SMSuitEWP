import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/ewp_settings.dart';
import 'core/session.dart';
import 'core/storage_service.dart';
import 'features/auth/login_screen.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'l10n/generated/app_localizations.dart';

// Global Navigator key — bildirime dokununca ilgili sayfaya yönlendirmek için kullanılır
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

// Aktif dil — Ayarlar ekranından değiştirilince MaterialApp'i yeniden çizer.
// TR/EN altyapısı kurulmuştur; şu an sadece bir kısım metin çevrilidir
// (bkz. lib/l10n/), geri kalanı Türkçe sabit — tam çeviri sonraki adımdır.
final ValueNotifier<Locale> appLocale = ValueNotifier<Locale>(
  Locale(EwpSettings.languageCode),
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await EwpSettings.load();
  final sessionRestored = await StorageService.restoreSession();

  // Profil verisini Session'a yükle (uygulama yeniden açıldığında görünür)
  if (settings.profileDisplayName.isNotEmpty) {
    Session.profileDisplayName = settings.profileDisplayName;
  }
  if (settings.profilePhotoPath.isNotEmpty) {
    Session.profilePhotoPath = settings.profilePhotoPath;
  }
  appLocale.value = Locale(EwpSettings.languageCode);

  runApp(SMSuitEWPApp(startLoggedIn: sessionRestored));
}

class SMSuitEWPApp extends StatelessWidget {
  final bool startLoggedIn;
  const SMSuitEWPApp({super.key, required this.startLoggedIn});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: appLocale,
      builder: (context, locale, _) => MaterialApp(
        title: 'SMSuit EWP',
        debugShowCheckedModeBanner: false,
        theme: _buildTheme(Brightness.light),
        darkTheme: _buildTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        navigatorKey: navigatorKey,
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: startLoggedIn ? const DashboardScreen() : const LoginScreen(),
      ),
    );
  }

  ThemeData _buildTheme(Brightness brightness) {
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorSchemeSeed: const Color(0xFF1A5276),
      cardTheme: const CardThemeData(elevation: 0),
      appBarTheme: const AppBarThemeData(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
    );
  }
}
