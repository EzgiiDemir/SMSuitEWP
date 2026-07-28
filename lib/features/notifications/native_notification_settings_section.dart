// lib/features/notifications/native_notification_settings_section.dart
//
// Ayarlar ekranına gömülen, kendi kendine yeten bir bölüm — native bildirim
// sisteminin 4 tipinin eşiklerini (GET/PUT /api/NotificationSettings) yönetir.
// EWP'nin "Uyarı Eşikleri" bölümünden AYRIDIR (o, native'in kapsamadığı 7
// kategori için hâlâ geçerlidir).
//
// ÖNEMLİ: PUT /api/NotificationSettings/{id} şu anda sunucuda (192.168.128.195)
// IIS/WebDAV seviyesinde ENGELLİ (405 — canlı doğrulandı, ASP.NET Core
// uygulamasına hiç ulaşmıyor). Bu ekran o yüzden kaydetme başarısız olunca
// SESSİZCE "kaydedildi gibi" görünmez: değişiklik sunucu gerçeğine geri
// alınır (_load()) ve kalıcı bir uyarı gösterilir — aksi halde kullanıcı
// "değiştirdim ama tutmuyor" diye şaşırır (yaşanan gerçek şikayet buydu).

import 'package:flutter/material.dart';
import 'native_notification_model.dart';
import 'native_notification_service.dart';

class NativeNotificationSettingsSection extends StatefulWidget {
  const NativeNotificationSettingsSection({super.key});

  @override
  State<NativeNotificationSettingsSection> createState() => _NativeNotificationSettingsSectionState();
}

class _NativeNotificationSettingsSectionState extends State<NativeNotificationSettingsSection> {
  List<NativeNotificationSetting> _settings = [];
  bool _loading = true;
  String? _error;
  final Set<int> _saving = {};
  // Kaydetme başarısız olup sunucu gerçeğine geri dönüldüğünde artırılır —
  // _SettingCard'ların Key'ine girer, böylece TextFormField'lar (kendi
  // initialValue'larını normalde tekrar OKUMAZ) ZORLA yeniden oluşturulup
  // gerçek değeri gösterir.
  int _reloadVersion = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final s = await NativeNotificationService.getSettings();
      if (mounted) setState(() { _settings = s; _loading = false; _reloadVersion++; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Ayarlar alınamadı: $e'; _loading = false; });
    }
  }

  Future<void> _saveOne(NativeNotificationSetting s) async {
    setState(() => _saving.add(s.id));
    final ok = await NativeNotificationService.updateSetting(s);
    if (!mounted) return;
    setState(() => _saving.remove(s.id));
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${nativeTypeLabel(s.type)} kaydedildi.'),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    // Kaydetme başarısız — ekranda "değişmiş gibi" duran yanlış değeri
    // TUTMA, sunucudaki gerçek değeri geri getir ve neden başarısız
    // olduğunu AÇIKÇA anlat (bu geçici bir ağ hatası değil, tekrar
    // denemekle düzelmez — sunucu tarafı IIS/WebDAV engeli).
    await _load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        icon: const Icon(Icons.cloud_off, color: Colors.red),
        title: const Text('Kaydedilemedi'),
        content: Text(
          '${nativeTypeLabel(s.type)} ayarındaki değişiklik sunucuya kaydedilemedi. '
          'Sunucu bu tür güncellemeleri (HTTP PUT) şu anda reddediyor — bu geçici bir '
          'ağ sorunu DEĞİL, tekrar denemek sonucu değiştirmez. Ekrandaki değer, '
          'sunucudaki GERÇEK (değişmemiş) değere geri alındı.\n\n'
          'Bu, IT/backend ekibinin sunucu tarafında düzeltmesi gereken bir yapılandırma sorunudur.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anladım')),
        ],
      ),
    );
  }

  void _update(int index, NativeNotificationSetting updated) {
    setState(() => _settings[index] = updated);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (_error != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _load, child: const Text('Tekrar Dene')),
      ]);
    }
    if (_settings.isEmpty) {
      return Text('Henüz bildirim ayarı yok.', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant));
    }

    return Column(
      children: [
        for (var i = 0; i < _settings.length; i++) ...[
          _SettingCard(
            key: ValueKey('${_settings[i].id}_$_reloadVersion'),
            setting: _settings[i],
            saving: _saving.contains(_settings[i].id),
            onChanged: (updated) => _update(i, updated),
            onSave: () => _saveOne(_settings[i]),
          ),
          if (i != _settings.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _SettingCard extends StatelessWidget {
  final NativeNotificationSetting setting;
  final bool saving;
  final ValueChanged<NativeNotificationSetting> onChanged;
  final VoidCallback onSave;

  const _SettingCard({
    super.key,
    required this.setting,
    required this.saving,
    required this.onChanged,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = setting;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(nativeTypeLabel(s.type),
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: cs.primary)),
          ),
          Switch(
            value: s.isEnabled,
            onChanged: (v) => onChanged(s.copyWith(isEnabled: v)),
          ),
        ]),
        const SizedBox(height: 4),
        if (s.type == NativeNotificationType.lowStock)
          _numField('Min. Stok Eşiği', s.minStokEsigi?.toString() ?? '0',
              (v) => onChanged(s.copyWith(minStokEsigi: int.tryParse(v) ?? 0))),
        if (s.type == NativeNotificationType.belowCost || s.type == NativeNotificationType.belowProfitMargin)
          _priceIndexField(s.priceIndex ?? 1, (v) => onChanged(s.copyWith(priceIndex: v))),
        if (s.type == NativeNotificationType.belowProfitMargin)
          _numField('Min. Kâr Marjı (%)', s.minProfitMargin?.toString() ?? '20',
              (v) => onChanged(s.copyWith(minProfitMargin: double.tryParse(v) ?? 20))),
        if (s.type == NativeNotificationType.overdueAccounts)
          _textField('Belirli Cari Kodu (boş = tümü)', s.currentCode ?? '',
              (v) => onChanged(s.copyWith(currentCode: v.isEmpty ? null : v))),
        _textField('Tetikleme Saatleri (virgülle, ör: 9,13,17)', s.triggerHours ?? '',
            (v) => onChanged(s.copyWith(triggerHours: v))),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: saving ? null : onSave,
            icon: saving
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined, size: 16),
            label: const Text('Kaydet'),
          ),
        ),
      ]),
    );
  }

  Widget _numField(String label, String value, ValueChanged<String> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: TextFormField(
          initialValue: value,
          decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: onChanged,
        ),
      );

  Widget _textField(String label, String value, ValueChanged<String> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: TextFormField(
          initialValue: value,
          decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
          onChanged: onChanged,
        ),
      );

  Widget _priceIndexField(int value, ValueChanged<int> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          const Text('Fiyat Kademesi: ', style: TextStyle(fontSize: 12)),
          const SizedBox(width: 6),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 2, label: Text('2')),
              ButtonSegment(value: 3, label: Text('3')),
            ],
            selected: {value},
            onSelectionChanged: (sel) => onChanged(sel.first),
            style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          ),
        ]),
      );
}
