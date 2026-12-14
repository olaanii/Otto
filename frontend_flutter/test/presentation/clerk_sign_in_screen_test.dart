import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/errors/exceptions.dart';
import 'package:otto_frontend/data/datasources/clerk_auth_datasource.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/repositories/i_auth_repository.dart';
import 'package:otto_frontend/domain/usecases/sign_in_with_clerk_usecase.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/screens/clerk_sign_in_screen.dart';

class _FailingOAuth implements IClerkAuthDataSource {
  final providers = <String>[];

  @override
  Future<String> initiateOAuthLogin({String provider = 'google'}) async {
    providers.add(provider);
    throw const ClerkAuthException('Cannot reach the sign-in service.');
  }

  @override
  Future<void> signOut(String sessionToken) async {}

  @override
  Future<ClerkUserSession?> validateSession(String sessionToken) async => null;

  @override
  Future<ClerkUserSession> verifyTicket(String ticket) =>
      throw UnimplementedError();
}

class _SuccessfulOAuth implements IClerkAuthDataSource {
  @override
  Future<String> initiateOAuthLogin({String provider = 'google'}) async =>
      'https://auth.example.test/$provider';

  @override
  Future<void> signOut(String sessionToken) async {}

  @override
  Future<ClerkUserSession?> validateSession(String sessionToken) async => null;

  @override
  Future<ClerkUserSession> verifyTicket(String ticket) =>
      throw UnimplementedError();
}

class _AuthRepository implements IAuthRepository {
  @override
  Future<ClerkUserSession?> getCurrentSession() async => null;

  @override
  Future<String> refreshJwt() async => '';

  @override
  Future<ClerkUserSession> signInWithTicket(String ticket) =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async {}
}

void main() {
  registerDesignFonts();
  testWidgets('sign-in buttons show a high-contrast keyboard focus outline',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const ClerkSignInScreen(),
      ),
    ));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();

    final buttons = tester.widgetList<FilledButton>(find.byType(FilledButton));
    expect(buttons, hasLength(2));
    final githubFocusSide =
        buttons.first.style?.side?.resolve({WidgetState.focused});
    final googleFocusSide =
        buttons.last.style?.side?.resolve({WidgetState.focused});

    expect(githubFocusSide?.width, 2);
    expect(githubFocusSide?.color, const Color(0xFF17232A));
    expect(googleFocusSide?.width, 2);
    expect(googleFocusSide?.color, const Color(0xFF60CDFF));

    final tokenEntryButton = tester.widget<TextButton>(find.ancestor(
      of: find.text('Or verify with Clerk token'),
      matching: find.byType(TextButton),
    ));
    final tokenEntryFocusSide =
        tokenEntryButton.style?.side?.resolve({WidgetState.focused});
    expect(tokenEntryFocusSide?.width, 2);
    expect(tokenEntryFocusSide?.color, const Color(0xFF60CDFF));
  });

  testWidgets('provider handoff can be cancelled and returns to sign-in',
      (tester) async {
    final urls = <String>[];
    final repository = _AuthRepository();
    final container = ProviderContainer(overrides: [
      clerkAuthDataSourceProvider.overrideWithValue(_SuccessfulOAuth()),
      authStateProvider.overrideWith((ref) => AuthNotifier(
            authRepository: repository,
            signInUseCase: SignInWithClerkUseCase(repository),
          )),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: !captureDesigns,
        home: ClerkSignInScreen(launchOAuth: (url) async {
          urls.add(url);
          return true;
        }),
      ),
    ));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('●   Continue with GitHub'));
    // The provider wait animates continuously until cancellation or timeout.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('WAITING FOR PROVIDER'), findsOneWidget);
    await tester.tap(find.text('Reopen browser'));
    await tester.pump();
    expect(urls, hasLength(2));
    expect(urls.last, urls.first);
    await captureDesign(tester, '01');
    expect(find.text('Finish signing in with GitHub'), findsOneWidget);
    expect(container.read(authStateProvider).signInProvider, 'github');
    expect(container.read(interactiveSignInProvider), isTrue);
    await tester.tap(find.text('Cancel sign-in'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to Otto'), findsOneWidget);
    expect(container.read(authStateProvider).signInProvider, isNull);
    expect(container.read(interactiveSignInProvider), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding and recovery remain scrollable in a compact window',
      (tester) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final datasource = _FailingOAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [clerkAuthDataSourceProvider.overrideWithValue(datasource)],
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const ClerkSignInScreen(),
      ),
    ));
    await tester.ensureVisible(find.text('Get started'));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('●   Continue with GitHub'));
    await tester.tap(find.text('●   Continue with GitHub'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Choose other provider'));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Choose other provider'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to Otto'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'authorization recovery retries the selected provider and can switch',
      (tester) async {
    final datasource = _FailingOAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [clerkAuthDataSourceProvider.overrideWithValue(datasource)],
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const ClerkSignInScreen(),
      ),
    ));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('●   Continue with GitHub'));
    await tester.pumpAndSettle();

    expect(find.text('Cannot reach the sign-in service.'), findsOneWidget);
    expect(find.text('SIGN-IN UNAVAILABLE'), findsOneWidget);
    expect(find.text('We couldn’t start sign-in'), findsOneWidget);
    expect(find.textContaining('cancelled'), findsNothing);
    expect(find.textContaining('denied'), findsNothing);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(datasource.providers, ['github', 'github']);

    await tester.ensureVisible(find.text('Choose other provider'));
    await tester.tap(find.text('Choose other provider'));
    await tester.pumpAndSettle();
    expect(find.text('G   Continue with Google'), findsOneWidget);
  });

  testWidgets('empty token recovery returns to token entry', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const ClerkSignInScreen(),
      ),
    ));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Or verify with Clerk token'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Verify & Sign In'));
    await tester.tap(find.text('Verify & Sign In'));
    await tester.pumpAndSettle();

    expect(find.text('That sign-in didn’t work'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });
}
