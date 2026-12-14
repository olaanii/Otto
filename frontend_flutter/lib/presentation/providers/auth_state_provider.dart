import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/secure_storage_service.dart';
import '../../data/datasources/clerk_auth_datasource.dart';
import '../../data/repositories/auth_repository_impl.dart';
import '../../domain/models/clerk_user_session.dart';
import '../../domain/repositories/i_auth_repository.dart';
import '../../domain/usecases/sign_in_with_clerk_usecase.dart';

/// True only while the user has explicitly started a sign-in in this run.
final interactiveSignInProvider = StateProvider<bool>((ref) => false);

final secureStorageProvider = Provider<SecureStorageService>((ref) {
  return SecureStorageService();
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureStorageProvider);
  return ApiClient(secureStorage: storage);
});

final clerkAuthDataSourceProvider = Provider<IClerkAuthDataSource>((ref) {
  final client = ref.watch(apiClientProvider);
  return ClerkAuthDataSource(client);
});

final authRepositoryProvider = Provider<IAuthRepository>((ref) {
  final ds = ref.watch(clerkAuthDataSourceProvider);
  final storage = ref.watch(secureStorageProvider);
  return AuthRepositoryImpl(authDataSource: ds, secureStorage: storage);
});

final signInWithClerkUseCaseProvider = Provider<SignInWithClerkUseCase>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  return SignInWithClerkUseCase(repo);
});

enum AuthStatus {
  initial,
  authenticating,
  authenticated,
  unauthenticated,
  error,
}

class AuthState {
  final AuthStatus status;
  final ClerkUserSession? session;
  final String? errorMessage;
  final String? signInProvider;

  const AuthState({
    this.status = AuthStatus.initial,
    this.session,
    this.errorMessage,
    this.signInProvider,
  });

  bool get isAuthenticated =>
      status == AuthStatus.authenticated &&
      session != null &&
      !session!.isExpired;

  AuthState copyWith({
    AuthStatus? status,
    ClerkUserSession? session,
    String? errorMessage,
    String? signInProvider,
    bool clearSignInProvider = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      session: session ?? this.session,
      errorMessage: errorMessage,
      signInProvider:
          clearSignInProvider ? null : signInProvider ?? this.signInProvider,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final IAuthRepository _authRepository;
  final SignInWithClerkUseCase _signInUseCase;

  AuthNotifier({
    required IAuthRepository authRepository,
    required SignInWithClerkUseCase signInUseCase,
  })  : _authRepository = authRepository,
        _signInUseCase = signInUseCase,
        super(const AuthState()) {
    checkActiveSession();
  }

  void setSignInProvider(String? provider) {
    final normalized = provider?.trim().toLowerCase();
    state = state.copyWith(
      signInProvider:
          normalized == 'github' || normalized == 'google' ? normalized : null,
      clearSignInProvider: normalized != 'github' && normalized != 'google',
    );
  }

  Future<void> checkActiveSession({bool silent = false}) async {
    if (!silent) {
      state = state.copyWith(status: AuthStatus.authenticating);
    }
    try {
      final session = await _authRepository.getCurrentSession();
      if (session != null && !session.isExpired) {
        state = state.copyWith(
          status: AuthStatus.authenticated,
          session: session,
        );
      } else if (!silent) {
        state = state.copyWith(status: AuthStatus.unauthenticated);
      }
    } catch (e) {
      if (!silent) {
        state = state.copyWith(
          status: AuthStatus.unauthenticated,
          errorMessage: e.toString(),
        );
      }
    }
  }

  /// Polls an interactive browser sign-in without applying a late response
  /// after the user has cancelled or restarted the attempt.
  Future<void> checkInteractiveSession(
      {required bool Function() shouldApply}) async {
    try {
      final session = await _authRepository.getCurrentSession();
      if (shouldApply() && session != null && !session.isExpired) {
        state =
            state.copyWith(status: AuthStatus.authenticated, session: session);
      }
    } catch (_) {
      // The browser may not have returned yet; a later poll can retry.
    }
  }

  Future<bool> signInWithTicket(String ticket) async {
    state =
        state.copyWith(status: AuthStatus.authenticating, errorMessage: null);
    try {
      final session = await _signInUseCase(ticket);
      state = state.copyWith(
        status: AuthStatus.authenticated,
        session: session,
        clearSignInProvider: true,
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  Future<void> signOut() async {
    await _authRepository.signOut();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}

final authStateProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  final signIn = ref.watch(signInWithClerkUseCaseProvider);
  return AuthNotifier(authRepository: repo, signInUseCase: signIn);
});
