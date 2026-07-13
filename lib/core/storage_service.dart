// lib/core/storage_service.dart
// Uygulama kapanıp açıldığında oturumu geri yükler (otomatik giriş).
// Kimlik bilgisi doğrulaması OfflineSessionCache'de; burada sadece oturum restore.

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'offline_session_cache.dart';
import 'session.dart';

class StorageService {
  static const _kToken            = 'ewp_token';
  static const _kFirmCode         = 'ewp_firm_code';
  static const _kFirmName         = 'ewp_firm_name';
  static const _kFirmExplanation  = 'ewp_firm_explanation';
  static const _kUserName         = 'ewp_user_name';
  static const _kUserMeta         = 'ewp_user_meta';   // tam user map (JSON)

  static Future<void> saveSession() async {
    final prefs = await SharedPreferences.getInstance();
    if (Session.token != null)                    await prefs.setString(_kToken,           Session.token!);
    if (Session.selectedFirmCode != null)         await prefs.setString(_kFirmCode,        Session.selectedFirmCode!);
    if (Session.selectedFirmName != null)         await prefs.setString(_kFirmName,        Session.selectedFirmName!);
    if (Session.selectedFirmExplanation != null)  await prefs.setString(_kFirmExplanation, Session.selectedFirmExplanation!);
    await prefs.setString(_kUserName, Session.displayName);
    if (Session.user != null) {
      await prefs.setString(_kUserMeta, jsonEncode(Session.user));
    }
  }

  static Future<bool> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token    = prefs.getString(_kToken);
    final firmCode = prefs.getString(_kFirmCode);
    final firmName = prefs.getString(_kFirmName);
    final userName = prefs.getString(_kUserName);
    final userMeta = prefs.getString(_kUserMeta);

    if (token == null || firmCode == null) return false;

    // JWT süresi dolmuşsa oturumu temizle ve yeniden giriş iste
    if (Session.isJwtExpired(token)) {
      await clearSession();
      return false;
    }

    Session.token                   = token;
    Session.selectedFirmCode        = firmCode;
    Session.selectedFirmName        = firmName;
    Session.selectedFirmExplanation = prefs.getString(_kFirmExplanation) ??
        (firmName != null
            ? firmName.replaceAll(RegExp(r'^SMSUIT_', caseSensitive: false), '')
            : null);

    if (userMeta != null) {
      try {
        Session.user = Map<String, dynamic>.from(jsonDecode(userMeta) as Map);
      } catch (_) {
        Session.user = {'name': userName ?? 'Kullanici'};
      }
    } else {
      Session.user = {'name': userName ?? 'Kullanici'};
    }

    return true;
  }

  // Tam çıkış: oturum + offline önbellek temizle
  static Future<void> clearSession({bool clearOfflineCache = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kFirmCode);
    await prefs.remove(_kFirmName);
    await prefs.remove(_kFirmExplanation);
    await prefs.remove(_kUserName);
    await prefs.remove(_kUserMeta);
    if (clearOfflineCache) await OfflineSessionCache.clear();
    Session.clear();
  }
}
