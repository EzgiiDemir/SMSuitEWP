// lib/features/onboarding/onboarding_screen.dart
//
// İlk girişten sonra bir kez gösterilen kısa tanıtım turu. Kullanıcı "Atla"
// veya son sayfada "Başla"ya bastığında EwpSettings.hasSeenOnboarding = true
// olur ve bir daha gösterilmez (Ayarlar'dan tekrar izlenebilir).

import 'package:flutter/material.dart';
import '../../core/ewp_settings.dart';
import '../../core/responsive.dart';

class OnboardingScreen extends StatefulWidget {
  final VoidCallback onDone;
  const OnboardingScreen({super.key, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingPage {
  final IconData icon;
  final String title;
  final String description;
  final List<String> bullets;
  const _OnboardingPage({
    required this.icon,
    required this.title,
    required this.description,
    this.bullets = const [],
  });
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;

  static const _pages = [
    _OnboardingPage(
      icon: Icons.shield_outlined,
      title: 'SMSuit EWP\'ye Hoş Geldiniz',
      description:
          'SMSuit EWP, işletmenizdeki riskli ve olağandışı durumları gerçek '
          'zamanlı olarak tespit edip size bildirir — zararına satış, düşük '
          'stok, cari risk ve daha fazlası.',
    ),
    _OnboardingPage(
      icon: Icons.bolt_outlined,
      title: 'Gerçek Zamanlı İzleme',
      description:
          'Veritabanınızdaki her satış, iptal, stok hareketi ve cari işlem '
          'anında değerlendirilir. Bir sorun oluştuğu anda uyarı üretilir — '
          'beklemeye gerek yok.',
      bullets: [
        'Zararına satış / düşük kâr marjı',
        'Negatif veya minimum altı stok',
        'Cari kredi limiti / vadesi geçmiş borç',
        'Yüksek iskonto / manuel fiyat değişikliği',
        'Fiş iptali ve banka işlemi anormallikleri',
      ],
    ),
    _OnboardingPage(
      icon: Icons.notifications_active_outlined,
      title: 'Bildirimler ve Uyarılar Listesi',
      description:
          'Bildirimler sadece BUGÜN oluşan yeni uyarıları gösterir. Uyarılar '
          'ekranındaki liste ise her zaman TÜM ZAMANLARA ait uyarıları '
          'gösterir — geçmişi incelemek için tarih filtresini kullanabilirsiniz.',
    ),
    _OnboardingPage(
      icon: Icons.fact_check_outlined,
      title: 'Onaylama ve Denetim Kaydı',
      description:
          'Bir uyarıyı incelediğinizde "Gördüm" olarak işaretleyebilirsiniz. '
          'Kim, ne zaman onayladı bilgisi denetim kaydına otomatik olarak '
          'işlenir. Her kategori kartındaki ⓘ simgesiyle o uyarının nasıl '
          'tespit edildiğini görebilirsiniz.',
    ),
  ];

  Future<void> _finish() async {
    final settings = await EwpSettings.load();
    await settings.setHasSeenOnboarding(true);
    widget.onDone();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isLast = _page == _pages.length - 1;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12, top: 4),
                child: TextButton(
                  onPressed: _finish,
                  child: const Text('Atla'),
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _pages.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) => _PageView(page: _pages[i]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (int i = 0; i < _pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _page ? 20 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == _page ? cs.primary : cs.outlineVariant,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: ResponsiveCenter(
                maxWidth: 400,
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      if (isLast) {
                        _finish();
                      } else {
                        _controller.nextPage(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                        );
                      }
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(
                      isLast ? 'Başla' : 'İleri',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageView extends StatelessWidget {
  final _OnboardingPage page;
  const _PageView({required this.page});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      child: ResponsiveCenter(maxWidth: 520, child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withAlpha(140),
              shape: BoxShape.circle,
            ),
            child: Icon(page.icon, size: 48, color: cs.primary),
          ),
          const SizedBox(height: 28),
          Text(
            page.title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: cs.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            page.description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: cs.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          if (page.bullets.isNotEmpty) ...[
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final b in page.bullets)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            size: 16,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              b,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      )),
    );
  }
}
