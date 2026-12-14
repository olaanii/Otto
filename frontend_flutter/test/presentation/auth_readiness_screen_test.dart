import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/readiness_check.dart';
import 'package:otto_frontend/core/theme/app_theme.dart';
import 'package:otto_frontend/presentation/screens/auth_readiness_screen.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';

void main() {
  testWidgets('readiness confirmation names the selected auth provider',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(authStateProvider.notifier).setSignInProvider('github');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: const AuthReadinessScreen(result: null, onRetry: _noop),
      ),
    ));
    await tester.pump();
    expect(find.text('GitHub · SIGN-IN COMPLETE'), findsOneWidget);
    expect(find.textContaining('Once both checks pass'), findsOneWidget);
  });

  testWidgets('readiness failure remains actionable in a compact window',
      (tester) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var retried = false;
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
      theme: AppTheme.darkTheme.copyWith(splashFactory: NoSplash.splashFactory),
      home: AuthReadinessScreen(
        result: const ReadinessResult(daemonHealthy: false, gitAvailable: true),
        onRetry: () => retried = true,
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Local daemon is offline'), findsOneWidget);
    expect(find.text('Open daemon settings'), findsOneWidget);
    await tester.ensureVisible(find.text('Retry checks'));
    await tester.tap(find.text('Retry checks'));
    expect(retried, isTrue);
    expect(tester.takeException(), isNull);
  });
}

void _noop() {}
