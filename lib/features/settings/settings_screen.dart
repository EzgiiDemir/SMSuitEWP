// lib/features/settings/settings_screen.dart
//
// SMSuit EWP Ayarlar ekranı.
// Kullanıcı burada:
//   • SM Mobile API sunucu adresini değiştirir
//   • Profilini (görünen ad, fotoğraf) günceller
//   • Native bildirim eşiklerini (Bildirim Ayarları bölümü) yönetir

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
import '../notifications/native_notification_service.dart';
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
  final _smPasswordCtrl   = TextEditingController();
  bool _smPasswordVisible = false;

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
      _smPasswordCtrl.text    = EwpSettings.smMobileServerPassword;
      _displayNameCtrl.text  = s.profileDisplayName;
      _profilePhotoPath      = s.profilePhotoPath.isNotEmpty ? s.profilePhotoPath : null;
      _loading               = false;
    });
  }

  Future<void> _testEwpConnection() async {
    setState(() { _ewpTesting = true; _ewpTestMsg = null; });
    await _settings!.setSmMobileApiUrl(_smUrlCtrl.text);
    await _settings!.setSmMobileServerPassword(_smPasswordCtrl.text);
    try {
      // Aktif firma koduyla (Session — GIGASOFT.FIRMS.CODE) gerçek bir istek
      // atarak test eder; "X-FirmCode" elle girilmez, seçili firmadan
      // otomatik gelir (bkz. sm_mobile_client.dart). requiresAuth zaten
      // varsayılan true — kullanıcı burada oturum açmış durumda, gerçek JWT
      // kullanılır (eski, artık canlıda mevcut olmayan servis-hesabı
      // akışına — /api/Login/token, 404 — DÜŞMEZ).
      final r = await SmMobileClient.instance.get('/api/NotificationSettings');
      final ok = r.statusCode == 200;
      setState(() {
        _ewpTestOk  = ok;
        _ewpTestMsg = ok
            ? 'SM Mobile API\'ye bağlandı! (Firma kodu: ${Session.selectedFirmCode ?? EwpSettings.smMobileFirmCode})'
            : 'SM Mobile API\'ye ulaşılamadı (HTTP ${r.statusCode}). Adres/şifreyi kontrol edin.';
      });
    } catch (e) {
      setState(() { _ewpTestOk = false; _ewpTestMsg = 'Hata: $e'; });
    } finally {
      setState(() => _ewpTesting = false);
    }
  }

  Future<void> _save() async {
    final s = _settings!;
    setState(() => _saving = true);
    try {
      await s.setSmMobileApiUrl(_smUrlCtrl.text);
      await s.setSmMobileServerPassword(_smPasswordCtrl.text);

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
      // Görünen ad yerel olarak kaydedilir. Şifre değiştirme sunulmuyor —
      // bunu kalıcı yapan bir sunucu ucu yok, çalışmayan bir işlemi
      // "başarılı" gibi göstermek yanıltıcı olurdu.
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
    // clearOfflineCache notu (çıkışta eski oturum verisi tamamen silinmeli)
    // ve syncLogout notu (sunucuya oturum temizlenmeden ÖNCE haber verilir).
    await NativeNotificationService.syncLogout();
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
            'SM Mobile API adresi ve profil bilgileri varsayılan değerlere döndürülecek.'),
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
    for (final c in [_smUrlCtrl, _smPasswordCtrl, _displayNameCtrl]) {
      c.dispose();
    }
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
              // Sunucu tarafında şifre değiştirmeyi kalıcı yapan bir uç yok —
              // çalışmayan bir form göstermek yerine bu açıkça belirtilir.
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
                  labelText: 'Api Adresi',
                  hintText: 'http://192.168.128.195:1525',
                  prefixIcon: Icon(Icons.dns_outlined),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _smPasswordCtrl,
                obscureText: !_smPasswordVisible,
                decoration: InputDecoration(
                  labelText: 'Şifre',
                  hintText: 'Password1',
                  prefixIcon: const Icon(Icons.key_outlined),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(_smPasswordVisible ? Icons.visibility_off : Icons.visibility, size: 20),
                    onPressed: () => setState(() => _smPasswordVisible = !_smPasswordVisible),
                  ),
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

            // ── Kullanıcı Tipi (salt okunur) ──────────────────────────────────
            // /api/Login yanıtında isimli bir "rol" alanı yok, sadece ham bir
            // "userTypeId" (sayı) var. Hangi değerin hangi yetkiye karşılık
            // geldiği backend tarafından doğrulanmadığı için bir rol adı
            // (system_admin/admin/secretary) uydurulmaz — sunucudan gelen ham
            // değer olduğu gibi gösterilir.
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
