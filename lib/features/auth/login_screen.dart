// lib/features/auth/login_screen.dart
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'auth_service.dart';
import '../../core/ewp_settings.dart';
import '../../core/sm_mobile_client.dart';
import '../../core/storage_service.dart';
import 'firm_select_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../../l10n/generated/app_localizations.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  bool _loading = false;
  String? _errorMessage;
  bool _passwordVisible = false;
  bool _offlineMode = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // SM Mobile API adresi, kurulumdan kuruluma değişebilir — giriş
  // yapmadan önce (nadiren) düzeltilebilmesi için küçük bir acil durum
  // erişimi. Normalde bu Ayarlar ekranından yapılır.
  Future<void> _editServerUrl() async {
    final urlCtrl = TextEditingController(text: EwpSettings.smMobileApiUrl);
    final passwordCtrl = TextEditingController(
      text: EwpSettings.smMobileServerPassword,
    );
    bool passwordVisible = false;
    String? testMsg;
    bool testing = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Sunucu Bağlantısı'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Api Adresi',
                    hintText: 'http://192.168.128.195:1525',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.url,
                  autofocus: true,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passwordCtrl,
                  obscureText: !passwordVisible,
                  decoration: InputDecoration(
                    labelText: 'Şifre',
                    hintText: 'Password1',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(passwordVisible ? Icons.visibility_off : Icons.visibility, size: 20),
                      onPressed: () => setDialogState(() => passwordVisible = !passwordVisible),
                    ),
                  ),
                ),
                if (testMsg != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    testMsg!,
                    style: TextStyle(
                      color: testMsg!.startsWith('Bağlandı')
                          ? Colors.green.shade700
                          : Theme.of(dialogContext).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      setDialogState(() {
                        testing = true;
                        testMsg = null;
                      });
                      final settings = await EwpSettings.load();
                      await settings.setSmMobileApiUrl(urlCtrl.text);
                      await settings.setSmMobileServerPassword(passwordCtrl.text);
                      bool ok;
                      try {
                        // requiresAuth:false — burada sadece SUNUCUNUN
                        // ulaşılabilir olup olmadığı test edilir, gerçek
                        // kimlik doğrulama değil. (Eski paylaşılan
                        // servis-hesabı akışı — /api/Login/token — canlı
                        // sunucuda artık YOK, 404 dönüyor; bu yüzden test
                        // ARTIK ONA bağımlı değil.)
                        final res = await SmMobileClient.instance.get(
                          '/api/NotificationSettings',
                          includeFirmCode: false,
                          requiresAuth: false,
                        );
                        ok = res.statusCode != null;
                      } catch (_) {
                        ok = false;
                      }
                      // Sunucu yanıt vermekte gecikirse kullanıcı diyaloğu
                      // kapatıp gidebilir — istek dönene kadar dialog artık
                      // ağaçta olmayabilir, setState'ten önce kontrol edilir.
                      if (!dialogContext.mounted) return;
                      setDialogState(() {
                        testMsg = ok
                            ? 'Bağlandı! (${EwpSettings.smMobileApiUrl})'
                            : 'Sunucuya ulaşılamadı. (${EwpSettings.smMobileApiUrl})';
                        testing = false;
                      });
                    },
              child: const Text('Test Et'),
            ),
            TextButton(
              onPressed: () async {
                // Test Et'e basmadan kapatılırsa da girilen değerler kaybolmasın.
                final settings = await EwpSettings.load();
                await settings.setSmMobileApiUrl(urlCtrl.text);
                await settings.setSmMobileServerPassword(passwordCtrl.text);
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
              child: const Text('Kapat'),
            ),
          ],
        ),
      ),
    );

    if (!mounted) return;
    setState(() {});
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _loading = true;
      _errorMessage = null;
      _offlineMode = false;
    });

    final result = await AuthService.login(
      username: _usernameController.text.trim(),
      password: _passwordController.text.trim(),
    );

    if (!mounted) return;
    setState(() => _loading = false);

    if (!result.success) {
      setState(() => _errorMessage = result.errorMessage);
      return;
    }

    // Başarılı giriş → oturumu kaydet (firm seçildikten sonra da çağrılır)
    if (!result.isOffline) {
      await StorageService.saveSession();
    }

    if (!mounted) return;

    // Offline modda banner göster
    if (result.isOffline) {
      setState(() => _offlineMode = true);
    }

    final destination = result.firms.isNotEmpty
        ? FirmSelectScreen(firms: result.firms, isOffline: result.isOffline)
        : const DashboardScreen();

    // İlk giriş — kısa tanıtım turu göster, ardından asıl hedefe geç.
    final settings = await EwpSettings.load();
    if (!mounted) return;

    // NavigatorState'i ÖNCEDEN yakala — pushReplacement bu ekranı (LoginScreen)
    // hemen kaldırıp context'ini geçersiz kılar. "context" ile yakalanan bir
    // callback (onDone) daha sonra çalıştığında "defunct widget" hatasıyla
    // sessizce başarısız olur ("Başla" butonu hiçbir şey yapmıyor gibi görünür).
    // NavigatorState nesnesinin kendisi ise route değişse de yaşamaya devam eder.
    final navigator = Navigator.of(context);
    if (!settings.hasSeenOnboarding) {
      navigator.pushReplacement(
        MaterialPageRoute(
          builder: (_) => OnboardingScreen(
            onDone: () => navigator.pushReplacement(
              MaterialPageRoute(builder: (_) => destination),
            ),
          ),
        ),
      );
    } else {
      navigator.pushReplacement(MaterialPageRoute(builder: (_) => destination));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(Icons.shield_outlined, size: 56, color: cs.primary),
                    const SizedBox(height: 16),
                    Text(
                      l10n.appName,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                    ),
                    Text(
                      l10n.appTagline,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 32),

                    // Web CORS uyarısı
                    if (kIsWeb)
                      _Banner(
                        color: Colors.amber.shade700,
                        icon: Icons.info_outline,
                        text:
                            'Web modunda calisiyorsunuz. Sunucu CORS izni '
                            'vermiyorsa giris basarisiz olabilir. Uygulamayi '
                            'mobil veya masaustunde calistirmaniz onerilir.',
                      ),

                    // Offline mod bildirimi
                    if (_offlineMode) ...[
                      _Banner(
                        color: Colors.orange.shade700,
                        icon: Icons.cloud_off_outlined,
                        text: l10n.loginOfflineBanner,
                      ),
                      const SizedBox(height: 4),
                    ],

                    // Kullanıcı adı
                    TextFormField(
                      controller: _usernameController,
                      decoration: InputDecoration(
                        labelText: l10n.loginUsernameLabel,
                        prefixIcon: const Icon(Icons.person_outline),
                        border: const OutlineInputBorder(),
                      ),
                      textInputAction: TextInputAction.next,
                      enabled: !_loading,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? l10n.loginRequiredField
                          : null,
                    ),
                    const SizedBox(height: 16),

                    // Şifre
                    TextFormField(
                      controller: _passwordController,
                      decoration: InputDecoration(
                        labelText: l10n.loginPasswordLabel,
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _passwordVisible
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                          onPressed: () => setState(
                            () => _passwordVisible = !_passwordVisible,
                          ),
                        ),
                      ),
                      obscureText: !_passwordVisible,
                      textInputAction: TextInputAction.done,
                      enabled: !_loading,
                      onFieldSubmitted: (_) => _handleLogin(),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? l10n.loginRequiredField
                          : null,
                    ),
                    const SizedBox(height: 12),

                    // Hata mesajı
                    if (_errorMessage != null)
                      _Banner(
                        color: cs.error,
                        icon: Icons.warning_amber_outlined,
                        text: _errorMessage!,
                      ),

                    const SizedBox(height: 16),

                    FilledButton(
                      onPressed: _loading ? null : _handleLogin,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              l10n.loginButton,
                              style: const TextStyle(fontSize: 16),
                            ),
                    ),
                    const SizedBox(height: 12),

                    // Farklı bir müşteri kurulumunda SM Mobile API adresi
                    // burada değiştirilir — kuruluma giderken ilk yapılacak
                    // iş budur (giriş yapmadan önce).
                    TextButton.icon(
                      onPressed: _editServerUrl,
                      icon: const Icon(Icons.dns_outlined, size: 16),
                      label: const Text('Sunucu Bağlantısı'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;
  const _Banner({required this.color, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withAlpha(28),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
