import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/api_endpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/platform/daemon_supervisor.dart';
import '../../core/platform/window_manager_service.dart';
import 'auth_state_provider.dart';
import 'workspace_provider.dart';

enum AppUpdatePhase {
  idle,
  checking,
  downloading,
  ready,
  applying,
  error,
}

class AppUpdateState {
  final AppUpdatePhase phase;
  final String currentVersion;
  final String? latestVersion;
  final String? releaseNotes;
  final String? releaseUrl;
  final String? error;

  const AppUpdateState({
    this.phase = AppUpdatePhase.idle,
    this.currentVersion = '1.0.0',
    this.latestVersion,
    this.releaseNotes,
    this.releaseUrl,
    this.error,
  });

  bool get isReady => phase == AppUpdatePhase.ready;
  bool get isApplying => phase == AppUpdatePhase.applying;
  bool get showRestartButton => isReady || isApplying;

  factory AppUpdateState.fromJson(Map<String, dynamic> json) {
    final rawStatus =
        (json['status'] as String?)?.trim().toLowerCase() ?? 'idle';
    final phase = switch (rawStatus) {
      'checking' => AppUpdatePhase.checking,
      'downloading' => AppUpdatePhase.downloading,
      'ready' => AppUpdatePhase.ready,
      'applying' => AppUpdatePhase.applying,
      'error' => AppUpdatePhase.error,
      _ => AppUpdatePhase.idle,
    };

    return AppUpdateState(
      phase: phase,
      currentVersion:
          (json['currentVersion'] as String?)?.trim().isNotEmpty == true
              ? (json['currentVersion'] as String).trim()
              : '1.0.0',
      latestVersion: (json['latestVersion'] as String?)?.trim(),
      releaseNotes: (json['releaseNotes'] as String?)?.trim(),
      releaseUrl: (json['releaseUrl'] as String?)?.trim(),
      error: (json['error'] as String?)?.trim(),
    );
  }

  AppUpdateState copyWith({
    AppUpdatePhase? phase,
    String? currentVersion,
    String? latestVersion,
    String? releaseNotes,
    String? releaseUrl,
    String? error,
  }) {
    return AppUpdateState(
      phase: phase ?? this.phase,
      currentVersion: currentVersion ?? this.currentVersion,
      latestVersion: latestVersion ?? this.latestVersion,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      releaseUrl: releaseUrl ?? this.releaseUrl,
      error: error,
    );
  }
}

class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  final ApiClient _client;
  final Future<void> Function() _stopDaemon;
  final Future<void> Function() _quitApp;
  Timer? _pollTimer;

  AppUpdateNotifier({
    required ApiClient client,
    Future<void> Function()? stopDaemon,
    Future<void> Function()? quitApp,
    bool enableAutoPoll = true,
  })  : _client = client,
        _stopDaemon = stopDaemon ?? DaemonSupervisor.instance.stopManagedDaemon,
        _quitApp = quitApp ?? WindowManagerService.instance.requestQuit,
        super(const AppUpdateState()) {
    if (enableAutoPoll && !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(refreshStatus());
      _pollTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        unawaited(refreshStatus());
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void applyPayload(Map<String, dynamic> payload) {
    state = AppUpdateState.fromJson(payload);
  }

  Future<void> refreshStatus() async {
    try {
      final resp =
          await _client.get<Map<String, dynamic>>(ApiEndpoints.updatesStatus);
      final data = resp.data;
      if (data != null && mounted) {
        state = AppUpdateState.fromJson(data);
      }
    } catch (_) {
      // Non-fatal: daemon may still be starting up.
    }
  }

  Future<void> checkForUpdates() async {
    if(state.phase==AppUpdatePhase.checking || state.phase==AppUpdatePhase.applying || state.phase==AppUpdatePhase.downloading)return;
    state = state.copyWith(phase: AppUpdatePhase.checking, error: null);
    try {
      final resp =
          await _client.post<Map<String, dynamic>>(ApiEndpoints.updatesCheck);
      final data = resp.data;
      if(data==null || data.isEmpty)throw StateError("Otto received no update status.");
      if (mounted) {
        state = AppUpdateState.fromJson(data);
      }
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          phase: AppUpdatePhase.error,
          error: e.toString(),
        );
      }
    }
  }

  Future<void> restartToUpdate() async {
    if (!state.isReady) return;
    state = state.copyWith(phase: AppUpdatePhase.applying, error: null);
    try {
      await _client.post<Map<String, dynamic>>(ApiEndpoints.updatesApply);
      await _stopDaemon();
      await _quitApp();
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          phase: AppUpdatePhase.error,
          error: e.toString(),
        );
      }
    }
  }
}

final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>((ref) {
  final client = ref.watch(apiClientProvider);
  final notifier = AppUpdateNotifier(client: client);

  ref.listen(gitEventsStreamProvider, (_, next) {
    final event = next.valueOrNull;
    if (event != null && event.event == 'update_ready') {
      notifier.applyPayload(event.parseJson());
    }
  });

  return notifier;
});
