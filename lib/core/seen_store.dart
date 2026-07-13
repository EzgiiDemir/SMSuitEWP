// lib/core/seen_store.dart
//
// Rapor satırları için istemci tarafında tutulan "görüldü" işareti.
// Backend'de bu rapor satırları için bir onay/acknowledge ucu yok — bu
// yüzden yalnızca bu cihazda hatırlanan, kullanıcının kendi takibi için
// bir işaretleme (SharedPreferences). Cihaz değişirse veya uygulama
// silinirse sıfırlanır.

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

  /// Tüm namespace'in görüldü kümesini tek seferde döner — liste
  /// yüklenirken bir kez çağrılır, her satır için ayrı okuma yapılmaz.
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
