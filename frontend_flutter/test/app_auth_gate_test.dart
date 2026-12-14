import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/app.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/repositories/i_auth_repository.dart';
import 'package:otto_frontend/domain/usecases/sign_in_with_clerk_usecase.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/screens/clerk_sign_in_screen.dart';

class _FakeAuthRepository implements IAuthRepository {
  ClerkUserSession? currentSession;

  _FakeAuthRepository({this.currentSession});

  @override
  Future<ClerkUserSession?> getCurrentSession() async => currentSession;

  @override
  Future<String> refreshJwt() async => currentSession?.jwt ?? '';

  @override
  Future<ClerkUserSession> signInWithTicket(String ticket) async {
    throw UnimplementedError();
  }

  @override
  Future<void> signOut() async {
    currentSession = null;
  }
}

class _TestAuthNotifier extends AuthNotifier {
  _TestAuthNotifier(AuthState initialState, IAuthRepository repo)
      : super(
          authRepository: repo,
          signInUseCase: SignInWithClerkUseCase(repo),
        ) {
    state = initialState;
  }

  @override
  Future<void> checkActiveSession({bool silent = false}) async {
    // Keep deterministic state in widget test
  }
}

void main() {
  testWidgets('OttoApp blocks unauthenticated users on ClerkSignInScreen',
      (WidgetTester tester) async {
    final fakeRepo = _FakeAuthRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _TestAuthNotifier(
              const AuthState(status: AuthStatus.unauthenticated),
              fakeRepo,
            ),
          ),
        ],
        child: const OttoApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ClerkSignInScreen), findsOneWidget);
    expect(find.text('Ship cleaner, more reviewable changes'), findsOneWidget);
  });

  testWidgets('OttoApp blocks initial/error states from entering workspace',
      (WidgetTester tester) async {
    final fakeRepo = _FakeAuthRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _TestAuthNotifier(
              const AuthState(
                status: AuthStatus.error,
                errorMessage: 'Session invalid',
              ),
              fakeRepo,
            ),
          ),
        ],
        child: const OttoApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ClerkSignInScreen), findsOneWidget);
  });
}
