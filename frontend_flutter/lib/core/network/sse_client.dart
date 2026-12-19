import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../constants/api_endpoints.dart';
import '../platform/daemon_supervisor.dart';
import '../storage/secure_storage_service.dart';

/// Represents a single event received from the SSE event stream.
class SseEvent {
  final String? event;
  final String data;
  final String? id;

  const SseEvent({
    this.event,
    required this.data,
    this.id,
  });

  Map<String, dynamic> parseJson() {
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'raw': data};
    } catch (_) {
      return {'raw': data};
    }
  }

  Map<String, dynamic> get payloadJson {
    final decoded = parseJson();
    final payload = decoded['payload'];
    return payload is Map<String, dynamic> ? payload : decoded;
  }

  bool get isAgentActivity {
    if (event == 'agent_activity') return true;
    final json = parseJson();
    return json['type'] == 'agent_activity' ||
        json['event'] == 'agent_activity';
  }

  /// A save or agent write should refresh the working tree; typing and focus
  /// events only update the connected editor activity snapshot.
  bool get isAgentFileChange {
    if (!isAgentActivity) return false;
    final payload = payloadJson;
    return (payload['status'] ?? payload['agentAction'])
            ?.toString()
            .toLowerCase() ==
        'saved';
  }

  String? get agentWorkspacePath {
    if (!isAgentActivity) return null;
    final value = payloadJson['workspacePath'];
    final path = value?.toString().trim() ?? '';
    return path.isEmpty ? null : path;
  }

  /// Returns true if this event indicates workspace or file changes that require refreshing state.
  /// Handles named events ('workspace_changed', 'file_changed', 'git_diff')
  /// as well as generic messages with JSON payloads containing 'stagedAtomicStack' or 'type: state_updated'.
  bool get isWorkspaceUpdate {
    if (event == 'workspace_changed' ||
        event == 'file_changed' ||
        event == 'git_diff' ||
        event == 'agent_connected' ||
        event == 'agent_disconnected' ||
        event == 'agent_activity' ||
        event == 'workspace_opened' ||
        event == 'github_connected' ||
        event == 'github_disconnected' ||
        event == 'stack_pushed') {
      return true;
    }
    final json = parseJson();
    final evType = json['type'] ?? json['event'];
    if (json.containsKey('stagedAtomicStack') ||
        evType == 'state_updated' ||
        evType == 'workspace_changed' ||
        evType == 'file_changed' ||
        evType == 'agent_connected' ||
        evType == 'agent_disconnected' ||
        evType == 'agent_activity' ||
        evType == 'workspace_opened' ||
        evType == 'github_connected' ||
        evType == 'github_disconnected' ||
        evType == 'stack_pushed') {
      return true;
    }
    return false;
  }

  @override
  String toString() => 'SseEvent(event: $event, id: $id, data: $data)';
}

/// SSE client subscribing to real-time events emitted by the Otto daemon or server.
class SseClient {
  final String url;
  final SecureStorageService secureStorage;
  final Dio _dio;
  final bool _followRuntimeEndpoints;
  final Future<void> Function()? _lockfileRefresher;

  StreamController<SseEvent>? _controller;
  CancelToken? _cancelToken;
  Timer? _reconnectTimer;
  bool _isConnected = false;
  bool _isDisposed = false;

  SseClient({
    required this.url,
    required this.secureStorage,
    Dio? dio,
    bool? followRuntimeEndpoints,
    Future<void> Function()? lockfileRefresher,
  })  : _dio = dio ?? Dio(),
        _followRuntimeEndpoints = followRuntimeEndpoints ??
            (url == ApiEndpoints.defaultSseStreamUrl ||
                url == ApiEndpoints.sseStreamUrl),
        _lockfileRefresher = lockfileRefresher;

  bool get isConnected => _isConnected;

  /// Active target URL resolved for the next SSE connection attempt.
  String get activeUrl =>
      _followRuntimeEndpoints ? ApiEndpoints.sseStreamUrl : url;

  /// Filtered stream that emits whenever a workspace or file change event arrives.
  Stream<SseEvent> get onWorkspaceChanged =>
      subscribe().where((e) => e.isWorkspaceUpdate);

  /// Returns a broadcast stream of server-sent events.
  Stream<SseEvent> subscribe() {
    if (_controller == null || _controller!.isClosed) {
      _controller = StreamController<SseEvent>.broadcast(
        onListen: () => unawaited(_startListening()),
        onCancel: _stopListening,
      );
    }
    return _controller!.stream;
  }

  Future<void> _refreshLockfile() async {
    try {
      final refresher = _lockfileRefresher;
      if (refresher != null) {
        await refresher();
      } else {
        await DaemonSupervisor.instance.refreshEndpointsFromLockfile();
      }
    } catch (_) {
      // Proceed with current URL if lockfile refresh fails.
    }
  }

  Future<void> _startListening() async {
    if (_isConnected || _isDisposed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cancelToken = CancelToken();

    try {
      if (_followRuntimeEndpoints) {
        await _refreshLockfile();
      }
      final jwt = await secureStorage.read(SecureStorageService.keyClerkJwt);
      final headers = <String, String>{
        'Accept': 'text/event-stream',
        'Cache-Control': 'no-cache',
      };
      if (jwt != null && jwt.isNotEmpty) {
        headers['Authorization'] = 'Bearer $jwt';
      }
      final nonce = ApiEndpoints.daemonNonce;
      if (nonce.isNotEmpty) {
        headers['X-Otto-Nonce'] = nonce;
      }

      final response = await _dio.get<ResponseBody>(
        activeUrl,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
        ),
        cancelToken: _cancelToken,
      );

      final responseBody = response.data;
      if (responseBody == null) {
        throw StateError('SSE response body is null');
      }

      _isConnected = true;

      var buffer = '';
      String? currentEvent;
      String? currentId;
      final currentDataLines = <String>[];

      final stream = responseBody.stream;
      await for (final chunk in stream) {
        final decoded = utf8.decode(chunk, allowMalformed: true);
        buffer += decoded;

        final lines = buffer.split('\n');
        // Keep unfinished trailing line in buffer
        buffer = lines.removeLast();

        for (final rawLine in lines) {
          final line = rawLine.trimRight();
          if (line.isEmpty) {
            // Dispatch event on empty line delimiter
            if (currentDataLines.isNotEmpty &&
                !(_controller?.isClosed ?? true)) {
              final payload = currentDataLines.join('\n');
              _controller!.add(
                SseEvent(
                  event: currentEvent,
                  id: currentId,
                  data: payload,
                ),
              );
              currentEvent = null;
              currentId = null;
              currentDataLines.clear();
            }
          } else if (line.startsWith('event:')) {
            currentEvent = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            currentDataLines.add(line.substring(5).trim());
          } else if (line.startsWith('id:')) {
            currentId = line.substring(3).trim();
          }
        }
      }
      _isConnected = false;
      _scheduleReconnectIfNeeded();
    } catch (_) {
      _isConnected = false;
      _scheduleReconnectIfNeeded();
    } finally {
      _isConnected = false;
    }
  }

  void _scheduleReconnectIfNeeded() {
    final isCancelled = _cancelToken?.isCancelled ?? false;
    if (isCancelled ||
        _isDisposed ||
        _controller == null ||
        _controller!.isClosed ||
        !_controller!.hasListener) {
      return;
    }

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!_isDisposed &&
          _controller != null &&
          !_controller!.isClosed &&
          _controller!.hasListener) {
        unawaited(_refreshLockfile().then((_) => _startListening()));
      }
    });
  }

  void _stopListening() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cancelToken?.cancel('Client unsubscribed');
    _isConnected = false;
  }

  void dispose() {
    _isDisposed = true;
    _stopListening();
    final ctrl = _controller;
    if (ctrl != null && !ctrl.isClosed) {
      unawaited(ctrl.close());
    }
  }
}
