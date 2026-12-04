import 'package:dio/dio.dart';
import '../constants/api_endpoints.dart';
import '../errors/exceptions.dart';
import '../platform/daemon_supervisor.dart';
import '../storage/secure_storage_service.dart';
import 'clerk_auth_interceptor.dart';

/// Primary HTTP client communicating with the Otto Go daemon.
class ApiClient {
  late final Dio dio;
  final SecureStorageService secureStorage;
  final bool _hasFixedBaseUrl;
  final Future<bool> Function()? _lockfileRefresher;

  ApiClient({
    required this.secureStorage,
    Dio? customDio,
    String? baseUrl,
    Future<bool> Function()? lockfileRefresher,
  })  : _hasFixedBaseUrl = baseUrl != null ||
            (customDio != null && customDio.options.baseUrl.isNotEmpty),
        _lockfileRefresher = lockfileRefresher {
    dio = customDio ??
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? ApiEndpoints.baseUrl,
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(seconds: 15),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
          ),
        );

    dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (!_hasFixedBaseUrl &&
              (options.baseUrl.isEmpty ||
                  options.baseUrl == ApiEndpoints.defaultBaseUrl ||
                  options.baseUrl == dio.options.baseUrl)) {
            options.baseUrl = ApiEndpoints.baseUrl;
            dio.options.baseUrl = ApiEndpoints.baseUrl;
          }
          final nonce = ApiEndpoints.daemonNonce;
          if (nonce.isNotEmpty && !options.headers.containsKey('X-Otto-Nonce')) {
            options.headers['X-Otto-Nonce'] = nonce;
          }
          handler.next(options);
        },
      ),
    );

    dio.interceptors.add(
      ClerkAuthInterceptor(
        secureStorage: secureStorage,
        dio: dio,
      ),
    );
  }

  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) {
    return _executeWithLockfileRefresh(
      () => dio.get<T>(
        path,
        queryParameters: queryParameters,
        options: options,
        cancelToken: cancelToken,
      ),
    );
  }

  Future<Response<T>> post<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) {
    return _executeWithLockfileRefresh(
      () => dio.post<T>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
        cancelToken: cancelToken,
      ),
    );
  }

  Future<Response<T>> put<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    return _executeWithLockfileRefresh(
      () => dio.put<T>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      ),
    );
  }

  Future<Response<T>> delete<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    return _executeWithLockfileRefresh(
      () => dio.delete<T>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      ),
    );
  }

  Future<Response<T>> _executeWithLockfileRefresh<T>(
    Future<Response<T>> Function() send,
  ) async {
    try {
      return await send();
    } on DioException catch (e) {
      if (!_hasFixedBaseUrl && _isConnectionFailure(e)) {
        final previousBaseUrl = e.requestOptions.baseUrl.isNotEmpty
            ? e.requestOptions.baseUrl
            : dio.options.baseUrl;
        final previousNonce = ApiEndpoints.daemonNonce;

        final refreshed = await _refreshFromLockfile();
        if (refreshed &&
            (ApiEndpoints.baseUrl != previousBaseUrl ||
                ApiEndpoints.daemonNonce != previousNonce)) {
          dio.options.baseUrl = ApiEndpoints.baseUrl;
          try {
            return await send();
          } on DioException catch (retryErr) {
            throw _handleDioError(retryErr);
          }
        }
      }
      throw _handleDioError(e);
    }
  }

  bool _isConnectionFailure(DioException error) {
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout;
  }

  Future<bool> _refreshFromLockfile() async {
    final refresher = _lockfileRefresher;
    if (refresher != null) {
      return refresher();
    }
    return (await DaemonSupervisor.instance.refreshEndpointsFromLockfile()) != null;
  }

  Exception _handleDioError(DioException error) {
    final statusCode = error.response?.statusCode;
    final respData = error.response?.data;
    final serverError = respData is Map
        ? (respData['error'] ?? respData['message'] ?? respData['details'])?.toString()
        : (respData is String && respData.trim().isNotEmpty ? respData.trim() : null);
    final isVerboseDio = error.message?.contains('RequestOptions.validateStatus') == true;
    final fallbackMsg = isVerboseDio
        ? (statusCode != null
            ? 'HTTP $statusCode: ${error.response?.statusMessage ?? 'Request could not be processed'}'
            : 'Request could not be processed')
        : (error.message ?? 'Unknown network error');
    final message = serverError ?? fallbackMsg;

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return NetworkException('Daemon connection timeout or unreachable: $message');
      case DioExceptionType.badResponse:
        if (statusCode == 401 || statusCode == 403) {
          return ClerkAuthException(message, statusCode: statusCode);
        }
        if (statusCode == 409) {
          final rawConflicts = respData is Map
              ? (respData['conflicting_files'] ?? respData['conflicts'])
              : null;
          final conflicts = rawConflicts is List
              ? rawConflicts
                  .map((e) => e is Map ? (e['file'] ?? e['path'] ?? e).toString() : e.toString())
                  .where((s) => s.isNotEmpty)
                  .toList()
              : const <String>[];
          return GitOperationException(message, conflictingFiles: conflicts);
        }
        return ServerException(message, statusCode: statusCode, responseData: respData);
      case DioExceptionType.cancel:
        return const NetworkException('Request was cancelled');
      case DioExceptionType.badCertificate:
        return const NetworkException('SSL Certificate validation failure');
      default:
        return ServerException('Unexpected communication failure: $message');
    }
  }
}
