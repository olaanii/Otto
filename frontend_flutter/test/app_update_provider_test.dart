import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/presentation/platform/windows/restart_to_update_button.dart';
import 'package:otto_frontend/presentation/providers/app_update_provider.dart';

class _NoopSecureStorage extends SecureStorageService {
  @override
  Future<String?> read(String key) async => null;
}

void main() {
  test('AppUpdateState.fromJson parses ready status and versions', () {
    final state = AppUpdateState.fromJson({
      'status': 'ready',
      'currentVersion': '1.0.0',
      'latestVersion': '1.0.1',
      'releaseNotes': 'Patch release',
    });

    expect(state.phase, AppUpdatePhase.ready);
    expect(state.currentVersion, '1.0.0');
    expect(state.latestVersion, '1.0.1');
    expect(state.isReady, isTrue);
    expect(state.showRestartButton, isTrue);
  });

  testWidgets('RestartToUpdateButton is hidden when idle and visible when ready',
      (WidgetTester tester) async {
    final notifier = AppUpdateNotifier(
      client: ApiClient(secureStorage: _NoopSecureStorage()),
      enableAutoPoll: false,
      stopDaemon: () async {},
      quitApp: () async {},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateProvider.overrideWith((_) => notifier),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [RestartToUpdateButton()],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Restart to Update'), findsNothing);

    notifier.applyPayload({
      'status': 'ready',
      'currentVersion': '1.0.0',
      'latestVersion': '1.0.1',
    });
    await tester.pump();

    expect(find.text('Restart to Update'), findsOneWidget);
  });
}
