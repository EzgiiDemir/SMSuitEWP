// lib/core/seen_store.dart
//
// EKLENDİ (09.07.2026 — "detay kartına görüldü butonu" talimatı): rapor
// satırları için basit, İSTEMCİ TARAFINDA tutulan "görüldü" işareti.
// Backend'de bu ad-hoc rapor satırları (NotificationReport/ExtraReports)
// için bir "acknowledge" ucu YOK — bu yüzden gerçek bir sunucu senkronu
// UYDURULMADI. Bunun yerine yalnızca bu cihazda hatırlanan, kullanıcının
// kendi takibi için bir işaretleme (SharedPreferences). Cihaz değişirse
// veya uygulama silinirse sıfırlanır — bu AÇIKÇA bir sınırlama, gizlenmiyor.

import 'package:shared_preferences/shared_preferences.dart';

class SeenStore {
  static const _prefPrefix = 'seen_rows_';

  static Future<Set<String>> _load(String namespace) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList('$_prefPrefix$namespace') ?? <String>[]).toSet();
  }

  static Future<void> _save(String namespace, Set<String> keys) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('$_prefPrefix$namespace', keys.toList());
  }

  static Future<bool> isSeen(String namespace, String key) async {
    final seen = await _load(namespace);
    return seen.contains(key);
  }

  /// EKLENDİ (09.07.2026 — "sadece görülmeyenler" filtresi + liste
  /// üzerinde görüldü rozeti için): tüm namespace'in görüldü kümesini
  /// TEK seferde döner — her satır için ayrı ayrı SharedPreferences
  /// okumak yerine, liste bir kez yüklenirken bu çağrılır.
  static Future<Set<String>> getAll(String namespace) => _load(namespace);

  static Future<void> markSeen(String namespace, String key) async {
    final seen = await _load(namespace);
    seen.add(key);
    await _save(namespace, seen);
  }

  static Future<void> markUnseen(String namespace, String key) async {
    final seen = await _load(namespace);
    seen.remove(key);
    await _save(namespace, seen);
  }

  /// Şeması belgesiz/tipsiz raporlar için: satırın TÜM içeriğinden
  /// (anahtar=değer, sıralı) tekil bir kimlik üretir.
  static String rowKey(Map<String, dynamic> row) {
    final keys = row.keys.toList()..sort();
    return keys.map((k) => '$k=${row[k]}').join('|');
  }
}
