import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/clerk_user_session.dart';
import 'package:otto_frontend/domain/repositories/i_auth_repository.dart';
import 'package:otto_frontend/domain/usecases/sign_in_with_clerk_usecase.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';

class _Repository implements IAuthRepository {
  int calls = 0;
  final response = Completer<ClerkUserSession?>();

  @override
  Future<ClerkUserSession?> getCurrentSession() =>
      ++calls == 1 ? Future.value(null) : response.future;
  @override
  Future<String> refreshJwt() async => '';
  @override
  Future<ClerkUserSession> signInWithTicket(String ticket) =>
      throw UnimplementedError();
  @override
  Future<void> signOut() async {}
}

void main() {
  test('cancelled browser poll does not authenticate on a late response',
      () async {
    final repository = _Repository();
    final notifier = AuthNotifier(
      authRepository: repository,
      signInUseCase: SignInWithClerkUseCase(repository),
    );
    await Future<void>.delayed(Duration.zero);
    var active = true;
    final poll = notifier.checkInteractiveSession(shouldApply: () => active);
    active = false;
    repository.response.complete(ClerkUserSession(
      userId: 'user',
      email: 'user@example.com',
      fullName: 'User',
      sessionToken: 'session',
      jwt: 'jwt',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    ));
    await poll;
    expect(notifier.state.isAuthenticated, isFalse);
    notifier.dispose();
  });
}
