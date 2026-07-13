// lib/features/settings/settings_screen.dart
//
// SM Guard Ayarlar ekranı.
// Kullanıcı burada:
//   • EWP sunucu adresini (EwpLocalApi URL'si) değiştirir
//   • Uyarı eşiklerini (marj, indirim, stok vb.) kişiselleştirir
//   • Rolünü / göreceği uyarı kategorilerini seçer

import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../../core/ewp_settings.dart';
import '../../core/responsive.dart';
import '../../core/session.dart';
import '../../core/sm_mobile_client.dart';
import '../../core/storage_service.dart';
import '../auth/login_screen.dart';
import '../notifications/native_notification_settings_section.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  EwpSettings? _settings;
  bool _loading = true;
  bool _saving  = false;
  // SM Mobile API bağlantı testi
  bool    _ewpTesting  = false;
  bool    _ewpTestOk   = false;
  String? _ewpTestMsg;

  // Controllers — SM Mobile API
  final _smUrlCtrl        = TextEditingController();
  final _smServiceCodeCtrl= TextEditingController();
  // Eşikler
  final _marginCtrl       = TextEditingController();
  final _discountCtrl     = TextEditingController();
  final _cancelsCtrl      = TextEditingController();
  final _invDiffCtrl      = TextEditingController();
  final _stockCtrl        = TextEditingController();
  final _bankCtrl         = TextEditingController();
  final _tolerCtrl        = TextEditingController();
  final _scanLookbackCtrl = TextEditingController();

  // Profil
  final _displayNameCtrl  = TextEditingController();
  bool  _profileSaving    = false;
  String? _profileStatus;
  String? _profilePhotoPath;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final s = await EwpSettings.load();
    setState(() {
      _settings              = s;
      _smUrlCtrl.text         = EwpSettings.smMobileApiUrl;
      _smServiceCodeCtrl.text = EwpSettings.smMobileServiceCode;
      _marginCtrl.text       = s.minMarginPercent.toString();
      _discountCtrl.text     = s.maxDiscountPercent.toString();
      _cancelsCtrl.text      = s.maxCancelsPerUserDay.toString();
      _invDiffCtrl.text      = s.inventoryDiffThreshold.toString();
      _stockCtrl.text        = s.stockWarningThreshold.toString();
      _bankCtrl.text         = s.bankAnomalyMultiplier.toString();
      _tolerCtrl.text        = s.manualPriceTolerancePct.toString();
      _scanLookbackCtrl.text = s.scanLookbackDays.toString();
      _displayNameCtrl.text  = s.profileDisplayName;
      _profilePhotoPath      = s.profilePhotoPath.isNotEmpty ? s.profilePhotoPath : null;
      _loading               = false;
    });
  }

  Future<void> _testEwpConnection() async {
    setState(() { _ewpTesting = true; _ewpTestMsg = null; });
    await _settings!.setSmMobileApiUrl(_smUrlCtrl.text);
    await _settings!.setSmMobileServiceCode(_smServiceCodeCtrl.text);
    try {
      // Aktif firma koduyla (Session — GIGASOFT.FIRMS.CODE) gerçek bir istek
      // atarak test eder; "X-FirmCode" artık elle girilmiyor, seçili firmadan
      // otomatik gelir (bkz. sm_mobile_client.dart).
      final r = await SmMobileClient.instance.get('/api/EmpDashboard', queryParameters: {'minStokEsigi': 0});
      final ok = r.statusCode == 200;
      setState(() {
        _ewpTestOk  = ok;
        _ewpTestMsg = ok
            ? 'SM Mobile API\'ye bağlandı! (Firma kodu: ${Session.selectedFirmCode ?? EwpSettings.smMobileFirmCode})'
            : 'SM Mobile API\'ye ulaşılamadı (HTTP ${r.statusCode}). Adres/servis kodunu kontrol edin.';
      });
    } catch (e) {
      setState(() { _ewpTestOk = false; _ewpTestMsg = 'Hata: $e'; });
    } finally {
      setState(() => _ewpTesting = false);
    }
  }

  /// Standart öneri değerler — "Sıfırla" her zaman bunlara döner.
  /// NOT (06.07.2026): inventoryDiffThreshold ve manualPriceTolerancePct
  /// canlı veride kalibre edildi — eski değerler (1 / %0.5) SMSUIT_DAU'da tek
  /// günde 19.500+ uyarı üretip ekranı kullanılamaz hale getirdi.
  static const Map<String, String> standardThresholds = {
    'minMarginPercent': '10',
    'maxDiscountPercent': '20',
    'maxCancelsPerUserDay': '3',
    'inventoryDiffThreshold': '3',
    'stockWarningThreshold': '5',
    'bankAnomalyMultiplier': '8',
    'manualPriceTolerancePct': '3',
    'scanLookbackDays': '365',
  };

  Future<void> _save() async {
    final s = _settings!;
    setState(() => _saving = true);
    try {
      // 1. Yerel kaydet (SharedPreferences)
      await s.setSmMobileApiUrl(_smUrlCtrl.text);
      await s.setSmMobileServiceCode(_smServiceCodeCtrl.text);
      await s.setMinMarginPercent(double.tryParse(_marginCtrl.text) ?? 10);
      await s.setMaxDiscountPercent(double.tryParse(_discountCtrl.text) ?? 20);
      await s.setMaxCancelsPerUserDay(double.tryParse(_cancelsCtrl.text) ?? 3);
      await s.setInventoryDiffThreshold(double.tryParse(_invDiffCtrl.text) ?? 1);
      await s.setStockWarningThreshold(int.tryParse(_stockCtrl.text) ?? 5);
      await s.setBankAnomalyMultiplier(double.tryParse(_bankCtrl.text) ?? 8);
      await s.setManualPriceTolerancePct(double.tryParse(_tolerCtrl.text) ?? 0.5);
      await s.setScanLookbackDays(int.tryParse(_scanLookbackCtrl.text) ?? 365);
      // NOT: Rol artık BURADA kaydedilmiyor — kullanıcı kendi rolünü
      // ayarlayamaz (bkz. _loadMyRole, RBAC kararı). "Rol & Yetki" bölümü
      // artık salt-okunur bir gösterge.

      // GÜNCELLENDİ (07.07.2026 — temizlik): /api/ewp/thresholds gerçek
      // sunucuda YOK (404) — eşikler artık sadece yerel (SharedPreferences)
      // kaydediliyor, sunucuya yazma denemesi yapılmıyor. Bu eşikler zaten
      // EWP_WARNING_LOG'u besleyen tetikleyici sisteminin deploy edilmemiş
      // bir parçası (bkz. backend_handoff/TALEP_LISTESI.md).

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Ayarlar kaydedildi (yerel).'),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickProfilePhoto() async {
    if (kIsWeb) return; // Web'de dosya yolu desteklenmiyor
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result != null && result.files.single.path != null) {
      final path = result.files.single.path!;
      await _settings!.setProfilePhotoPath(path);
      setState(() => _profilePhotoPath = path);
    }
  }

  Future<void> _saveProfile() async {
    setState(() { _profileSaving = true; _profileStatus = null; });
    try {
      // Görünen adı yerel olarak kaydet. GÜNCELLENDİ (07.07.2026 — temizlik):
      // /api/ewp/auth/display-name ve /api/ewp/auth/change-password gerçek
      // sunucuda YOK (404) — şifre değiştirme bu yüzden şu an sunulmuyor
      // (çalışmayan bir işlemi "başarılı" gibi göstermek yanıltıcı olurdu).
      // Gerçek şifre değişikliği için SM Mobile API'nin kendi mekanizması
      // kullanılmalı (bkz. backend_handoff/TALEP_LISTESI.md).
      await _settings!.setProfileDisplayName(_displayNameCtrl.text);
      setState(() => _profileStatus = 'Profil kaydedildi (yerel).');
    } catch (e) {
      setState(() => _profileStatus = 'Hata: $e');
    } finally {
      setState(() => _profileSaving = false);
    }
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Çıkış Yap'),
        content: const Text('Oturumunuz kapatılacak, tekrar giriş yapmanız gerekecek.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('İptal')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Çıkış Yap'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    // dashboard_screen.dart'taki _logout ile aynı mantık — bkz. oradaki
    // clearOfflineCache notu (çıkışta eski oturum verisi tamamen silinmeli).
    await StorageService.clearSession(clearOfflineCache: true);
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    }
  }

  Future<void> _reset() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Ayarları Sıfırla'),
        content: const Text(
            'Tüm ayarlar (eşikler, rol, profil) varsayılan değerlere döndürülecek. '
            'Sunucudaki eşikler de sıfırlanacak ve yeniden tarama yapılacak.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('İptal')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Sıfırla'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    await _settings!.reset();

    // Standart eşik değerlerini kontrollere geri yaz (sadece yerel — bkz. _save).
    _marginCtrl.text   = standardThresholds['minMarginPercent']!;
    _discountCtrl.text = standardThresholds['maxDiscountPercent']!;
    _cancelsCtrl.text  = standardThresholds['maxCancelsPerUserDay']!;
    _invDiffCtrl.text  = standardThresholds['inventoryDiffThreshold']!;
    _stockCtrl.text    = standardThresholds['stockWarningThreshold']!;
    _bankCtrl.text     = standardThresholds['bankAnomalyMultiplier']!;
    _tolerCtrl.text    = standardThresholds['manualPriceTolerancePct']!;
    _scanLookbackCtrl.text = standardThresholds['scanLookbackDays']!;

    EwpSettings.invalidate();
    await _loadSettings();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Ayarlar standart değerlere sıfırlandı.'),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  void dispose() {
    for (final c in [_smUrlCtrl,_smServiceCodeCtrl,
                     _marginCtrl,_discountCtrl,_cancelsCtrl,_invDiffCtrl,_stockCtrl,
                     _bankCtrl,_tolerCtrl,_scanLookbackCtrl,
                     _displayNameCtrl]) c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Ayarlar'),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.save_outlined),
            label: const Text('Kaydet'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ResponsiveCenter(child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [

            // ── Kullanıcı Profili ────────────────────────────────────────────
            _section(cs, 'Kullanıcı Profili', Icons.account_circle_outlined, [
              _note(cs, 'Görünen adınızı ve profil fotoğrafınızı değiştirin. '
                  'Şifrenizi güncellemek için eski şifrenizi girin.'),
              const SizedBox(height: 12),
              Row(children: [
                // Avatar
                GestureDetector(
                  onTap: kIsWeb ? null : _pickProfilePhoto,
                  child: Stack(children: [
                    _buildProfileAvatar(cs),
                    if (!kIsWeb)
                      Positioned(
                        bottom: 0, right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.camera_alt, size: 14, color: cs.onPrimary),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Session.displayName,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  Text('Kod: ${Session.userCode}',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  Text('Kullanıcı Tipi: ${Session.user?['userTypeId'] ?? '-'}',
                      style: TextStyle(fontSize: 12, color: cs.primary)),
                ])),
              ]),
              const SizedBox(height: 12),
              TextFormField(
                controller: _displayNameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Görünen Ad',
                  prefixIcon: Icon(Icons.badge_outlined),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 6),
              // Şifre değiştirme UI'ı kaldırıldı (07.07.2026 — temizlik):
              // sunucuda bunu yapacak gerçek bir uç yok (/api/ewp/auth/
              // change-password hiç deploy edilmedi, 404) — çalışmayan bir
              // formu göstermek yanıltıcı olurdu. Şifre değişikliği için
              // SM Mobile API'nin kendi (ERP'nin var olan) mekanizması
              // kullanılmalı.
              Row(children: [
                Icon(Icons.info_outline, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Şifre değiştirme bu uygulamadan henüz desteklenmiyor.',
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                ),
              ]),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _profileSaving ? null : _saveProfile,
                  icon: _profileSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Profili Kaydet'),
                ),
              ),
              if (_profileStatus != null) ...[
                const SizedBox(height: 6),
                Text(_profileStatus!,
                    style: TextStyle(
                        fontSize: 12,
                        color: _profileStatus!.startsWith('Hata')
                            ? Colors.red.shade700 : Colors.green.shade700)),
              ],
            ]),
            const SizedBox(height: 16),

            // ── SM Mobile API ─────────────────────────────────────────────
            _section(cs, 'SM Mobile API', Icons.dns_outlined, [
              _note(cs, 'Dashboard/Stok/Cari verileri buradan doğrudan çekilir. '
                  'Vendor ERP servisinin adresi — kurulum sırasında bir kez ayarlanır.'),
              const SizedBox(height: 8),
              TextFormField(
                controller: _smUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'SM Mobile API Adresi',
                  hintText: 'http://192.168.128.153:1525',
                  prefixIcon: Icon(Icons.dns_outlined),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _smServiceCodeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Servis Hesabı Kodu',
                  hintText: '999',
                  prefixIcon: Icon(Icons.person_pin_outlined),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              // Firma kodu artık ELLE GİRİLMİYOR — seçili firmadan (GIGASOFT.FIRMS.CODE)
              // otomatik gelir. Yanlış firma verisi gösterme riskini ortadan kaldırır.
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withAlpha(120),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Row(children: [
                  Icon(Icons.tag_outlined, size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Aktif Firma Kodu (X-FirmCode)',
                            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Text(
                          '${Session.selectedFirmExplanation ?? "-"}  →  kod ${Session.selectedFirmCode ?? EwpSettings.smMobileFirmCode}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: _ewpTesting ? null : _testEwpConnection,
                    child: _ewpTesting
                        ? const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2))
                        : const Text('Bağlantıyı Test Et'),
                  ),
                ),
                if (_ewpTestMsg != null) ...[
                  const SizedBox(width: 10),
                  Icon(
                    _ewpTestOk ? Icons.check_circle : Icons.error_outline,
                    color: _ewpTestOk ? Colors.green.shade700 : Colors.red.shade700,
                    size: 22,
                  ),
                ],
              ]),
              if (_ewpTestMsg != null) ...[
                const SizedBox(height: 4),
                Text(_ewpTestMsg!,
                    style: TextStyle(
                        fontSize: 11,
                        color: _ewpTestOk ? Colors.green.shade700 : Colors.red.shade700)),
              ],
            ]),
            const SizedBox(height: 16),

            // ── Sistem Bildirimi Ayarları (NATIVE — birincil, 4 kategori) ────
            _section(cs, 'Bildirim Ayarları (Stok / Fiyat / Cari)', Icons.notifications_active_outlined, [
              _note(cs, 'Bunlar backend\'in native bildirim sistemine aittir '
                  '(Düşük Stok, Maliyet Altı Satış, Düşük Kâr Marjı, Vadesi Geçmiş '
                  'Cari) — her biri ayrı ayrı açılıp kapatılabilir, eşiği '
                  'değiştirilebilir.'),
              const SizedBox(height: 12),
              const NativeNotificationSettingsSection(),
            ]),
            const SizedBox(height: 16),

            // GÜNCELLENDİ (08.07.2026 — temizlik, kullanıcı talimatı): "Ek
            // Uyarı Eşikleri (Diğer Kategoriler)" bölümü KALDIRILDI — bu
            // eşikleri sunucuya taşıyacak hiçbir API yok (/api/ewp/thresholds
            // canlıda 404), bu yüzden sadece yerelde saklanıp hiçbir yere
            // etkisi olmayan bir form sunmak yanıltıcıydı. Kontroller
            // (_marginCtrl vb.) ve EwpSettings'teki karşılıkları SİLİNMEDİ —
            // dormant durumda duruyor, backend deploy edince geri eklenir.

            // ── Kullanıcı Tipi (SALT-OKUNUR) ──────────────────────────────────
            // GÜNCELLENDİ (08.07.2026): /api/Login'in gerçek yanıtı doğrulandı —
            // isimli bir "rol" alanı YOK, sadece ham bir "userTypeId" (sayı) var.
            // Hangi değerin hangi yetkiye karşılık geldiği bilinmediği için
            // (backend onaylamadı) bir rol adı (system_admin/admin/secretary)
            // UYDURULMUYOR — sunucudan gelen ham değer olduğu gibi gösteriliyor.
            _section(cs, 'Kullanıcı Bilgisi', Icons.badge_outlined, [
              _note(cs, 'Kullanıcı tipi sunucudan gelir, burada değiştirilemez.'),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Icon(Icons.badge_outlined, size: 22, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Kod: ${Session.userCode}',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cs.primary)),
                      Text('Kullanıcı Tipi: ${Session.user?['userTypeId'] ?? '-'}',
                          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ]),
              ),
            ]),
            const SizedBox(height: 16),

            OutlinedButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.restore, color: Colors.red),
              label: const Text('Ayarları Sıfırla', style: TextStyle(color: Colors.red)),
              style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.red)),
            ),
            const SizedBox(height: 10),
            // EKLENDİ (08.07.2026 — temizlik): çıkış eskiden sadece Dashboard'da
            // vardı (bkz. Tüm Problemler raporu §UX, Düşük) — kullanıcı
            // beklentisiyle uyumlu olsun diye Ayarlar'a da eklendi, Dashboard'daki
            // hızlı erişim kaldırılmadı.
            OutlinedButton.icon(
              onPressed: _logout,
              icon: const Icon(Icons.logout),
              label: const Text('Çıkış Yap'),
            ),
            const SizedBox(height: 32),
          ],
        )),
      ),
    );
  }

  Widget _buildProfileAvatar(ColorScheme cs) {
    if (!kIsWeb && _profilePhotoPath != null && _profilePhotoPath!.isNotEmpty) {
      final file = File(_profilePhotoPath!);
      if (file.existsSync()) {
        return CircleAvatar(backgroundImage: FileImage(file), radius: 32);
      }
    }
    final initials = Session.displayName.isNotEmpty ? Session.displayName[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: 32,
      backgroundColor: cs.primaryContainer,
      child: Text(initials,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: cs.onPrimaryContainer)),
    );
  }

  // Card (Material widget) kullanılır — ListTile/RadioListTile içeren section'larda
  // Container+DecoratedBox kullanmak "ListTile background may be invisible" assertion'ına
  // yol açar çünkü Material ancestor kaybolur.
  Widget _section(ColorScheme cs, String title, IconData icon, List<Widget> children) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: cs.outlineVariant),
      ),
      color: cs.surface,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cs.primary)),
          ]),
          const SizedBox(height: 12),
          ...children,
        ]),
      ),
    );
  }

  Widget _note(ColorScheme cs, String text) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: cs.primaryContainer.withOpacity(0.4),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(text, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
  );

}
