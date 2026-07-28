// lib/features/auth/firm_select_screen.dart
import 'package:flutter/material.dart';
import '../../core/responsive.dart';
import '../../core/session.dart';
import '../../core/storage_service.dart';
import '../dashboard/dashboard_screen.dart';
import '../notifications/native_notification_service.dart';

class FirmSelectScreen extends StatelessWidget {
  final List<Map<String, dynamic>> firms;
  final bool isOffline;
  const FirmSelectScreen({
    super.key,
    required this.firms,
    this.isOffline = false,
  });

  // Firma listesi artık backend'de kullanıcıya göre filtrelenmiş geliyor.
  // Client-side ek filtre gerekmez.
  List<Map<String, dynamic>> get _filteredFirms => firms;

  String _firmCode(Map<String, dynamic> firm, int index) =>
      firm['code']?.toString() ??
      firm['CODE']?.toString() ??
      firm['firmCode']?.toString() ??
      firm['id']?.toString() ??
      '00$index';

  String _firmName(Map<String, dynamic> firm, String code) =>
      firm['name']?.toString() ??
      firm['NAME']?.toString() ??
      firm['explanation']?.toString() ??
      firm['firmName']?.toString() ??
      'Firma $code';

  Future<void> _select(
      BuildContext context, Map<String, dynamic> firm, int index) async {
    final code = _firmCode(firm, index + 1);
    final name = _firmName(firm, code); // DB adı: SMSUIT_DAU

    // code = GIGASOFT.FIRMS.CODE (gerçek ERP firma kodu) — SM Mobile API'nin
    // X-FirmCode header'ı bunu kullanır; API sunucu tarafında doğru firma
    // veritabanına bu kodla yönlenir, istemci sunucu/veritabanı adı bilmez.
    Session.selectedFirmCode        = code;
    Session.selectedFirmName        = name; // sadece görüntü/teşhis amaçlı
    Session.selectedFirmExplanation = firm['explanation']?.toString() ??
        name.replaceAll(RegExp(r'^SMSUIT_', caseSensitive: false), '');
    await StorageService.saveSession();

    // Arka plandaki saatlik bildirim taramasının hangi firmayı kontrol
    // edeceğini sunucuya bildirir (bkz. NativeNotificationService.syncSession).
    // Sonucu beklemeden devam edilir — başarısız olsa da (şu an sunucu
    // tarafı PUT engeli nedeniyle olası) kullanıcı akışını bloklamaz.
    NativeNotificationService.syncSession();

    if (context.mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: const Text('Firma Seciniz'),
        automaticallyImplyLeading: false,
        centerTitle: true,
      ),
      body: Column(
        children: [
          // Offline banner
          if (isOffline)
            Container(
              width: double.infinity,
              color: Colors.orange.shade700,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(children: [
                const Icon(Icons.cloud_off_outlined,
                    color: Colors.white, size: 16),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Cevrimdisi mod — Onceki oturum verileri kullaniliyor',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ]),
            ),

          // Hoşgeldin başlığı
          Container(
            width: double.infinity,
            color: cs.primaryContainer,
            padding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hos geldiniz, ${Session.displayName}',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: cs.onPrimaryContainer,
                      fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(
                  'Hangi firma ile devam etmek istiyorsunuz?',
                  style: TextStyle(
                      color: cs.onPrimaryContainer.withAlpha(200),
                      fontSize: 13),
                ),
              ],
            ),
          ),

          Expanded(
            child: firms.isEmpty
                ? _buildEmpty(context, cs)
                : ResponsiveCenter(
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      itemCount: _filteredFirms.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final firm = _filteredFirms[i];
                        final code =
                            _firmCode(firm, _filteredFirms.indexOf(firm) + 1);
                        final name = _firmName(firm, code);

                        return Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: cs.outlineVariant),
                          ),
                          child: ListTile(
                            onTap: () => _select(
                                context, firm, _filteredFirms.indexOf(firm)),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 8),
                            leading: CircleAvatar(
                              backgroundColor: cs.primaryContainer,
                              child: Text(
                                name.isNotEmpty ? name[0].toUpperCase() : '?',
                                style: TextStyle(
                                    color: cs.onPrimaryContainer,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            title: Text(name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text('Kod: $code',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant)),
                            trailing: Icon(Icons.chevron_right,
                                color: cs.onSurfaceVariant),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.business_outlined,
                size: 64, color: cs.onSurfaceVariant.withAlpha(100)),
            const SizedBox(height: 16),
            Text('Firma listesi bos',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            Text(
              // Kasıtlı olarak sabit/varsayılan bir firma koduyla "devam et"
              // seçeneği YOK — çok kiracılı bir sistemde tahmini bir firma
              // koduyla ilerlemek yanlış müşterinin verisine bağlanma riski
              // taşır. Firma kodu asla tahmin edilmez.
              isOffline
                  ? 'Önbellekte kayıtlı firma yok. Sunucuya bağlanıp tekrar giriş yapmayı deneyin.'
                  : 'Sunucu firma listesi döndürmedi. Lütfen tekrar deneyin; sorun devam ederse yöneticinizle iletişime geçin.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 13,
                  color: cs.onSurfaceVariant.withAlpha(180)),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Geri Dön'),
            ),
          ],
        ),
      ),
    );
  }
}
