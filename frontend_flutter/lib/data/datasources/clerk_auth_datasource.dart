import 'package:dio/dio.dart';
import '../../core/constants/api_endpoints.dart';
import '../../core/errors/exceptions.dart';
import '../../core/network/api_client.dart';
import '../../domain/models/clerk_user_session.dart';

abstract class IClerkAuthDataSource {
  Future<String> initiateOAuthLogin({String provider = 'google'});
  Future<ClerkUserSession> verifyTicket(String ticket);
  Future<ClerkUserSession?> validateSession(String sessionToken);
  Future<void> signOut(String sessionToken);
}

/// Auth datasource wired strictly to the Otto daemon's Clerk & PKCE OAuth routes:
///   GET  /auth/login?provider=...&format=json → initiate RFC 8252 PKCE OAuth
///   POST /auth/clerk-verify                   → verify Clerk ticket/token/sessionId
///   GET  /auth/session                        → validate active authenticated session
///   POST /auth/signout                        → terminate session
class ClerkAuthDataSource implements IClerkAuthDataSource {
  final ApiClient apiClient;

  ClerkAuthDataSource(this.apiClient);

  @override
  Future<String> initiateOAuthLogin({String provider = 'google'}) async {
    try {
      final response = await apiClient.get<Map<String, dynamic>>(
        ApiEndpoints.authLogin,
        queryParameters: {'provider': provider, 'format': 'json'},
        options: Options(headers: {'X-Skip-Auth': 'true'}),
      );
      final data = response.data ?? {};
      final url = data['url'] as String? ?? '';
      if (data['ok'] != true || url.isEmpty) {
        throw ClerkAuthException(
          data['error'] as String? ?? 'Failed to initialize OAuth login URL.',
          statusCode: response.statusCode,
        );
      }
      return url;
    } on DioException catch (e) {
      final msg = (e.response?.data is Map)
          ? (e.response?.data['error'] as String? ?? e.message ?? 'OAuth initialization failed')
          : (e.message ?? 'Unable to reach Otto daemon for authentication.');
      throw ClerkAuthException(msg, statusCode: e.response?.statusCode);
    }
  }

  @override
  Future<ClerkUserSession> verifyTicket(String ticket) async {
    final trimmed = ticket.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('A valid Clerk ticket or session token is required.');
    }

    final payload = <String, dynamic>{};
    if (trimmed.startsWith('sess_')) {
      payload['sessionId'] = trimmed;
    } else if (trimmed.contains('.')) {
      payload['token'] = trimmed;
    } else {
      payload['ticket'] = trimmed;
    }

    try {
      final response = await apiClient.post<Map<String, dynamic>>(
        ApiEndpoints.clerkVerify,
        data: payload,
        options: Options(headers: {'X-Skip-Auth': 'true'}),
      );

      final data = response.data ?? {};
      final sessionMap = data['session'] as Map<String, dynamic>?;
      if (data['ok'] != true || sessionMap == null) {
        throw ClerkAuthException(
          data['error'] as String? ?? 'Clerk credential verification failed.',
          statusCode: response.statusCode,
        );
      }
      final session = ClerkUserSession.fromJson(sessionMap);
      if (session.email.isEmpty) {
        throw const ClerkAuthException('Verified session is missing an email address.');
      }
      return session;
    } on DioException catch (e) {
      final msg = (e.response?.data is Map)
          ? (e.response?.data['error'] as String? ?? e.message ?? 'Verification failed')
          : (e.message ?? 'Unable to verify Clerk credential.');
      throw ClerkAuthException(msg, statusCode: e.response?.statusCode);
    }
  }

  @override
  Future<ClerkUserSession?> validateSession(String sessionToken) async {
    try {
      final headers = <String, dynamic>{'X-Skip-Auth': 'true'};
      if (sessionToken.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${sessionToken.trim()}';
      }
      final response = await apiClient.get<Map<String, dynamic>>(
        ApiEndpoints.clerkSession,
        options: Options(headers: headers),
      );
      final data = response.data ?? {};
      if (data['ok'] != true || data['authenticated'] != true || data['session'] == null) {
        return null;
      }
      final sessionMap = Map<String, dynamic>.from(data['session'] as Map);
      final session = ClerkUserSession.fromJson(sessionMap);
      if (session.email.isEmpty || session.isExpired) {
        return null;
      }
      return session;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> signOut(String sessionToken) async {
    try {
      await apiClient.post<void>(
        ApiEndpoints.clerkSignOut,
      );
    } catch (_) {}
  }
}
