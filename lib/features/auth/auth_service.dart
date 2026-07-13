// lib/features/auth/auth_service.dart
//
// GÜNCELLENDİ (08.07.2026) — Swagger UI üzerinden ("Try it out") gerçek,
// başarılı bir /api/Login çağrısı yapılıp tam istek + yanıt canlıda
// doğrulandı. Artık TAHMİN YOK — gerçek şema:
//
//   POST /api/Login?password=Password1        ← SABİT bir "server şifresi"
//                                                 (API-seviyesi ortak sır,
//                                                 kullanıcının kendi şifresi
//                                                 DEĞİL — her kullanıcı için
//                                                 aynı, sabit metin).
//   Body: {"userName": "<kod>", "password": "<kullanıcının kendi şifresi>"}
//
//   200 yanıtı:
//   {
//     "token": "<JWT>",
//     "userId": "999",
//     "firstName": "MOBIL1",
//     "userTypeId": 2,
//     "firms": [
//       {"code": 4, "explanation": "SMMOBILE", "depotCode": 1, ...},
//       ...
//     ],
//     "expiresAt": "...", "createdAt": "..."
//   }
//
// Mobil uygulama SQL Server'ı HİÇ GÖRMEZ.
// SM Mobile API'ye hiç ulaşılamazsa OfflineSessionCache devreye girer.

import '../../core/offline_session_cache.dart';
import '../../core/session.dart';
import '../../core/sm_mobile_client.dart';

/// Query'deki "server şifresi" — kullanıcıya özgü DEĞİLDİR, sabittir
/// (Swagger UI üzerinden doğrulanan gerçek değer).
const _serverPassword = 'Password1';

class AuthResult {
  final bool success;
  final String? errorMessage;
  final List<Map<String, dynamic>> firms;
  final bool isOffline;

  const AuthResult({
    required this.success,
    this.errorMessage,
    this.firms = const [],
    this.isOffline = false,
  });
}

class AuthService {
  static Future<AuthResult> login({
    required String username,
    required String password,
  }) async {
    final code = username.trim();

    try {
      final res = await SmMobileClient.instance.post(
        '/api/Login',
        queryParameters: {'password': _serverPassword},
        data: {'userName': code, 'password': password},
        includeFirmCode: false, // firma henüz seçilmedi
        requiresAuth: false,
      );

      if (res.statusCode == 401 || res.statusCode == 404) {
        // Sunucu geçersiz kimlik bilgisi için 401 yerine 404 da dönebiliyor
        // (bu oturumda canlıda gözlemlendi) — ikisi de "giriş başarısız" sayılır.
        return const AuthResult(
          success: false,
          errorMessage: 'Kullanıcı kodu veya şifre hatalı.',
        );
      }
      if (res.statusCode != 200 || res.data is! Map) {
        throw Exception('Sunucu beklenmeyen yanıt döndü (HTTP ${res.statusCode}).');
      }

      final data = res.data as Map;
      final jwt = data['token']?.toString();
      if (jwt == null || jwt.isEmpty) {
        throw Exception('Sunucu yanıtında token alanı yok.');
      }

      final userId = data['userId']?.toString() ?? code;
      final displayName = data['firstName']?.toString() ?? userId;
      final userTypeId = data['userTypeId']?.toString() ?? '';

      final firms = ((data['firms'] as List?) ?? const [])
          .whereType<Map>()
          .map((f) => {
                'code': f['code']?.toString() ?? '',
                'explanation': f['explanation']?.toString() ?? '',
                'name': f['explanation']?.toString() ?? '',
              })
          .toList();

      Session.token = jwt;
      Session.user = {
        'code': userId,
        'userId': userId,
        'firstName': displayName,
        // ⚠️ 'userTypeId' bir rol İSMİ değil, sunucudan gelen ham sayısal
        // kullanıcı tipi (ör. "2"). Hangi değerin hangi yetkiye karşılık
        // geldiği doğrulanmadı — bu yüzden bir rol adı (system_admin/admin/
        // secretary) UYDURULMUYOR, ham değer olduğu gibi tutuluyor.
        'userTypeId': userTypeId,
      };
      Session.firms = firms;
      Session.profileDisplayName = displayName;

      await OfflineSessionCache.save(username, password);
      return AuthResult(success: true, firms: firms);
    } catch (e) {
      // SM Mobile API'ye hiç ulaşılamıyorsa → offline önbellek dene
      final cachedFirms = await OfflineSessionCache.tryLogin(username, password);
      if (cachedFirms != null) {
        return AuthResult(success: true, firms: cachedFirms, isOffline: true);
      }
      return AuthResult(
        success: false,
        errorMessage: '$e\nSunucuya ulaşılamadı. Bağlantınızı kontrol edin.',
      );
    }
  }
}
