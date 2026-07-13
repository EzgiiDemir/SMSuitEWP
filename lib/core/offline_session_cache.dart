// lib/core/offline_session_cache.dart
//
// Başarılı online girişten sonra kimlik bilgileri + oturum bilgisi kaydedilir.
// Sonraki açılışta API erişilemez olsa bile kullanıcı giriş yapabilir.
//
// GÜVENLİK (DÜZELTİLDİ — önceden şifre düz metin saklanıyordu):
//   - Kullanıcı adı/şifre artık SharedPreferences'ta DEĞİL, işletim sisteminin
//     güvenli deposunda (Android Keystore / iOS Keychain / Windows DPAPI —
//     flutter_secure_storage) tutulur.
//   - Şifrenin KENDİSİ hiç saklanmaz — yalnızca SHA-256 hash'i saklanır ve
//     çevrimdışı girişte hash karşılaştırması yapılır (aynı online giriş
//     akışındaki gibi, bkz. auth_service.dart _hashPassword).

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'session.dart';

class OfflineSessionCache {
  static const _kUser     = 'ewp_oc_username';
  static const _kPassHash = 'ewp_oc_password_hash';
  static const _kToken    = 'ewp_oc_token';
  static const _kMeta     = 'ewp_oc_user_meta';
  static const _kFirms    = 'ewp_oc_firms';

  static const _secureStorage = FlutterSecureStorage();

  static String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

  // ── Kaydet ────────────────────────────────────────────────────────────────
  // Başarılı online girişten hemen sonra çağrılır.
  static Future<void> save(String username, String password) async {
    await _secureStorage.write(key: _kUser, value: username.trim().toLowerCase());
    await _secureStorage.write(key: _kPassHash, value: _hash(password));

    // Firma/oturum meta verisi kimlik bilgisi değildir; SharedPreferences'ta
    // kalabilir (kod değişikliğini minimumda tutmak için mevcut yapı korundu).
    final prefs = await SharedPreferences.getInstance();
    if (Session.token != null) {
      await prefs.setString(_kToken, Session.token!);
    }
    if (Session.user != null) {
      await prefs.setString(_kMeta, jsonEncode(Session.user));
    }
    if (Session.firms.isNotEmpty) {
      await prefs.setString(_kFirms, jsonEncode(Session.firms));
    }
  }

  // ── Offline Giriş ─────────────────────────────────────────────────────────
  // Kullanıcı adı + şifre HASH'i önbellek ile eşleşirse Session'ı doldurur ve
  // önbellekteki firma listesini döner (boş liste de başarı sayılır).
  // Eşleşmezse null döner → "yanlış şifre" değil, "önbellek yok/eşleşmez".
  static Future<List<Map<String, dynamic>>?> tryLogin(
      String username, String password) async {
    final cu = await _secureStorage.read(key: _kUser);
    final cpHash = await _secureStorage.read(key: _kPassHash);

    if (cu == null || cpHash == null) return null;
    if (cu != username.trim().toLowerCase()) return null;
    if (cpHash != _hash(password)) return null;

    final prefs = await SharedPreferences.getInstance();

    // Kimlik doğrulandı → Session doldur
    Session.token = prefs.getString(_kToken);

    final metaJson = prefs.getString(_kMeta);
    if (metaJson != null) {
      try {
        Session.user =
            Map<String, dynamic>.from(jsonDecode(metaJson) as Map);
      } catch (_) {
        Session.user = {};
      }
    }

    var firms = <Map<String, dynamic>>[];
    final firmsJson = prefs.getString(_kFirms);
    if (firmsJson != null) {
      try {
        final list = jsonDecode(firmsJson) as List;
        firms = list
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        Session.firms = firms;
      } catch (_) {}
    }

    return firms;
  }

  // ── Temizle ───────────────────────────────────────────────────────────────
  static Future<void> clear() async {
    await _secureStorage.delete(key: _kUser);
    await _secureStorage.delete(key: _kPassHash);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kMeta);
    await prefs.remove(_kFirms);
  }

  static Future<bool> hasCached() async {
    return await _secureStorage.read(key: _kUser) != null;
  }
}
