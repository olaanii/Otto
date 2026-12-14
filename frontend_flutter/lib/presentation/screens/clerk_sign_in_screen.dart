import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../core/errors/exceptions.dart';
import '../../core/platform/url_launcher_helper.dart';
import '../providers/auth_state_provider.dart';

/// Otto sign-in screen — Production RFC 8252 Loopback Browser OAuth (Google & GitHub)
/// and server-verified Clerk Session Token / Ticket authentication.
class ClerkSignInScreen extends ConsumerStatefulWidget {
  const ClerkSignInScreen({super.key, this.launchOAuth});

  /// Allows a host or test to supply its browser launcher.
  final Future<bool> Function(String url)? launchOAuth;

  @override
  ConsumerState<ClerkSignInScreen> createState() => _ClerkSignInScreenState();
}

class _ClerkSignInScreenState extends ConsumerState<ClerkSignInScreen> {
  final TextEditingController _tokenController = TextEditingController();
  bool _isLoading = false;
  bool _isWaitingForBrowser = false;
  String? _pendingUrl;
  bool _reopening = false;
  bool _reopenFailed = false;

  Future<bool> _openBrowser(String url) async {
    try {
      return await (widget.launchOAuth ?? launchOAuthUrl)(url);
    } catch (_) {
      return false;
    }
  }

  Future<void> _reopenBrowser() async {
    final url = _pendingUrl;
    if (url == null || !_isWaitingForBrowser || _reopening) return;
    final attempt = _authAttempt;
    setState(() => _reopening = true);
    final opened = await _openBrowser(url);
    if (!mounted || attempt != _authAttempt || !_isWaitingForBrowser) return;
    setState(() {
      _reopening = false;
      _reopenFailed = !opened;
    });
  }

  bool _showTokenEntry = false;
  bool _showWelcome = true;
  String? _inlineError;
  _SignInFailureKind _failureKind = _SignInFailureKind.authorization;
  String? _lastProvider;
  bool _tokenError = false;
  Timer? _authPollTimer;
  Timer? _authTimeoutTimer;
  int _authAttempt = 0;

  @override
  void dispose() {
    _authAttempt++;
    _authPollTimer?.cancel();
    _authTimeoutTimer?.cancel();
    _tokenController.dispose();
    super.dispose();
  }

  /// Triggers RFC 8252 Loopback PKCE OAuth via the daemon's /auth/login endpoint
  Future<void> _handleBrowserOAuthSignIn({String provider = 'google'}) async {
    _lastProvider = provider;
    _tokenError = false;
    ref.read(authStateProvider.notifier).setSignInProvider(provider);
    ref.read(interactiveSignInProvider.notifier).state = true;
    final attempt = ++_authAttempt;
    _authPollTimer?.cancel();
    _authTimeoutTimer?.cancel();
    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    String authUrl;
    try {
      authUrl = await ref
          .read(clerkAuthDataSourceProvider)
          .initiateOAuthLogin(provider: provider);
    } catch (e) {
      if (mounted && attempt == _authAttempt) {
        ref.read(authStateProvider.notifier).setSignInProvider(null);
        ref.read(interactiveSignInProvider.notifier).state = false;
        final msg = e is ClerkAuthException
            ? e.message
            : (e is ServerException
                ? e.message
                : e
                    .toString()
                    .replaceFirst(RegExp(r'^[A-Za-z]*Exception:\s*'), ''));
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _failureKind = _SignInFailureKind.couldNotStart;
          _inlineError = msg;
        });
      }
      return;
    }

    if (!mounted || attempt != _authAttempt) return;
    final launched = await _openBrowser(authUrl);
    if (!launched) {
      if (mounted && attempt == _authAttempt) {
        ref.read(authStateProvider.notifier).setSignInProvider(null);
        ref.read(interactiveSignInProvider.notifier).state = false;
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _failureKind = _SignInFailureKind.couldNotStart;
          _inlineError = 'Unable to open system browser for authentication.';
        });
      }
      return;
    }
    if (!mounted || attempt != _authAttempt) return;
    setState(() {
      _pendingUrl = authUrl;
      _reopening = _reopenFailed = false;
      _isWaitingForBrowser = true;
    });

    // Poll daemon /auth/session every 1.5s until authenticated
    _authPollTimer?.cancel();
    _authPollTimer =
        Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
      await ref.read(authStateProvider.notifier).checkInteractiveSession(
            shouldApply: () => mounted && attempt == _authAttempt,
          );
      if (!mounted || attempt != _authAttempt) {
        timer.cancel();
        return;
      }
      final authState = ref.read(authStateProvider);
      if (authState.isAuthenticated) {
        timer.cancel();
        _authTimeoutTimer?.cancel();
        if (mounted) {
          setState(() {
            _isLoading = false;
            _isWaitingForBrowser = false;
          });
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        }
      }
    });

    // Auto-timeout after 90 seconds
    _authTimeoutTimer = Timer(const Duration(seconds: 90), () {
      if (mounted && attempt == _authAttempt && _isWaitingForBrowser) {
        ref.read(authStateProvider.notifier).setSignInProvider(null);
        ref.read(interactiveSignInProvider.notifier).state = false;
        _authAttempt++;
        _authPollTimer?.cancel();
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _failureKind = _SignInFailureKind.authorization;
          _inlineError = 'Browser sign-in timed out. Please try again.';
        });
      }
    });
  }

  void _cancelBrowserWait() {
    _pendingUrl = null;
    ref.read(authStateProvider.notifier).setSignInProvider(null);
    ref.read(interactiveSignInProvider.notifier).state = false;
    _authAttempt++;
    _authPollTimer?.cancel();
    _authTimeoutTimer?.cancel();
    setState(() {
      _isLoading = false;
      _isWaitingForBrowser = false;
    });
  }

  /// Verifies a Clerk JWT, session ID, or sign-in ticket against POST /auth/clerk-verify.
  Future<void> _handleTokenSignIn() async {
    final token = _tokenController.text.trim();

    ref.read(authStateProvider.notifier).setSignInProvider(null);
    _lastProvider = null;
    _tokenError = true;

    if (token.isEmpty) {
      setState(() {
        _failureKind = _SignInFailureKind.token;
        _inlineError =
            'Please enter a valid Clerk session token, JWT, or ticket.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _failureKind = _SignInFailureKind.token;
      _inlineError = null;
    });
    ref.read(interactiveSignInProvider.notifier).state = true;
    final success =
        await ref.read(authStateProvider.notifier).signInWithTicket(token);
    if (mounted) setState(() => _isLoading = false);

    if (success && mounted) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } else if (!success && mounted) {
      ref.read(interactiveSignInProvider.notifier).state = false;
      final err =
          ref.read(authStateProvider).errorMessage ?? 'Verification failed';
      setState(() => _inlineError = err);
    }
  }

  static const _background = Color(0xFF171819);
  static const _surface = Color(0xFF2A2C2E);
  static const _border = Color(0xFF3B3F42);
  static const _text = Color(0xFFF3F4F5);
  static const _muted = Color(0xFFA6ADB3);
  static const _accent = Color(0xFF60CDFF);

  TextStyle _style(double size,
          {Color color = _text, FontWeight weight = FontWeight.w400}) =>
      TextStyle(
          fontFamily: 'Inter',
          fontSize: size,
          color: color,
          fontWeight: weight);

  @override
  Widget build(BuildContext context) {
    final step = _showWelcome
        ? 'STEP 1 OF 3  ·  ONBOARDING'
        : _isWaitingForBrowser
            ? 'STEP 3 OF 3  ·  SECURE AUTHORIZATION'
            : _inlineError != null
                ? 'STEP 3 OF 3  ·  AUTHORIZATION · RECOVERY'
                : 'STEP 2 OF 3  ·  SIGN IN';
    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          child: Column(children: [
            SizedBox(
                height: 28,
                child: Row(children: [
                  SvgPicture.asset('assets/icons/otto_auth_figma.svg',
                      width: 23, height: 24),
                  const SizedBox(width: 8),
                  Text('Otto', style: _style(17, weight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(step,
                          textAlign: TextAlign.right,
                          style: _style(11,
                              color: _accent, weight: FontWeight.w600))),
                ])),
            const SizedBox(height: 16),
            Expanded(
                child: SingleChildScrollView(
              child: Center(
                  child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 808),
                child: _showWelcome
                    ? _welcome()
                    : _isWaitingForBrowser
                        ? _handoff()
                        : _inlineError != null
                            ? _recovery()
                            : _signIn(),
              )),
            )),
          ]),
        ),
      ),
    );
  }

  Widget _heading(String title, String subtitle) => Column(children: [
        const SizedBox(height: 24),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 41),
          child: Text(title,
              textAlign: TextAlign.center,
              style: _style(30, weight: FontWeight.w700)),
        ),
        const SizedBox(height: 3),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 23),
          child: Text(subtitle,
              textAlign: TextAlign.center, style: _style(15, color: _muted)),
        ),
      ]);

  Widget _button(String label, VoidCallback? onPressed,
          {bool primary = false}) =>
      SizedBox(
        height: 48,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: primary ? _accent : _surface,
            foregroundColor: primary ? const Color(0xFF17232A) : _text,
            disabledBackgroundColor: _surface,
            side: primary ? BorderSide.none : const BorderSide(color: _border),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ).copyWith(
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return BorderSide(
                  color: primary ? const Color(0xFF17232A) : _accent,
                  width: 2,
                );
              }
              return primary
                  ? BorderSide.none
                  : const BorderSide(color: _border);
            }),
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: _style(14, weight: FontWeight.w600)
                  .copyWith(color: primary ? const Color(0xFF17232A) : _text)),
        ),
      );

  Widget _welcome() => Column(children: [
        _heading('Ship cleaner, more reviewable changes',
            'Otto helps you shape related Git changes into a clear, reviewable stack.'),
        const SizedBox(height: 48),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(36, 20, 36, 49),
          decoration: BoxDecoration(
              color: const Color(0xFF202326),
              border: Border.all(color: const Color(0xFF3C4348)),
              borderRadius: BorderRadius.circular(18)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('A SIMPLE FLOW',
                style: _style(11, color: _accent, weight: FontWeight.w600)),
            const SizedBox(height: 20),
            LayoutBuilder(builder: (context, constraints) {
              final tiles = [
                _flowTile('PLAN', 'Group related work'),
                _flowTile('SLICE', 'Keep each change focused'),
                _flowTile('REVIEW', 'Ship with confidence'),
              ];
              if (constraints.maxWidth < 500)
                return Column(children: [
                  for (final tile in tiles)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 8), child: tile),
                ]);
              return Row(children: [
                Expanded(child: tiles[0]),
                _arrow(),
                Expanded(child: tiles[1]),
                _arrow(),
                Expanded(child: tiles[2]),
              ]);
            }),
          ]),
        ),
        const SizedBox(height: 40),
        LayoutBuilder(builder: (context, constraints) {
          return Center(
              child: Transform.translate(
            offset: Offset(constraints.maxWidth >= 400 ? -40 : 0, 0),
            child: SizedBox(
                width: 300,
                child: _button(
                    'Get started', () => setState(() => _showWelcome = false),
                    primary: true)),
          ));
        }),
        const SizedBox(height: 22),
        Text('Local-first by design · your repository stays on your machine.',
            textAlign: TextAlign.center, style: _style(14, color: _muted)),
      ]);

  Widget _arrow() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text('→',
          style: _style(22, color: _accent, weight: FontWeight.w700)));

  Widget _flowTile(String label, String description) => Container(
        height: 91,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: const Color(0xFF2A2E32),
            border: Border.all(color: const Color(0xFF42494E)),
            borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                  color: const Color(0xFF183441),
                  borderRadius: BorderRadius.circular(14)),
              child: Text(label,
                  style: _style(11,
                      color: const Color(0xFF8DE0FF),
                      weight: FontWeight.w600))),
          const SizedBox(height: 10),
          Text(description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _style(12, weight: FontWeight.w500)),
        ]),
      );

  Widget _signIn() => Column(children: [
        _heading('Sign in to Otto',
            'Choose the account you want to use. You can continue with either provider.'),
        const SizedBox(height: 48),
        SizedBox(
            width: 300,
            child: _button(
                '●   Continue with GitHub',
                _isLoading
                    ? null
                    : () => _handleBrowserOAuthSignIn(provider: 'github'),
                primary: true)),
        const SizedBox(height: 12),
        SizedBox(
            width: 300,
            child: _button(
                'G   Continue with Google',
                _isLoading
                    ? null
                    : () => _handleBrowserOAuthSignIn(provider: 'google'))),
        if (_isLoading) ...[
          const SizedBox(height: 16),
          const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent)),
          const SizedBox(height: 8),
          Text('Starting sign-in…', style: _style(12, color: _muted)),
        ],
        const SizedBox(height: 36),
        Text('Otto never asks for your GitHub or Google password.',
            textAlign: TextAlign.center, style: _style(12, color: _muted)),
        const SizedBox(height: 12),
        Text(
            'Your provider handles sign-in securely. Otto receives the authorization result.',
            textAlign: TextAlign.center,
            style: _style(12, color: _muted)),
        const SizedBox(height: 16),
        TextButton(
            onPressed: () => setState(() => _showTokenEntry = !_showTokenEntry),
            style: TextButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.focused)
                      ? const BorderSide(color: _accent, width: 2)
                      : BorderSide.none),
            ),
            child: Text(
                _showTokenEntry
                    ? 'Hide token entry'
                    : 'Or verify with Clerk token',
                style: _style(12, color: _muted))),
        if (_showTokenEntry)
          SizedBox(
              width: 300,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                        controller: _tokenController,
                        obscureText: true,
                        style: _style(13),
                        decoration: const InputDecoration(
                            labelText: 'Clerk session token or ticket',
                            border: OutlineInputBorder())),
                    const SizedBox(height: 12),
                    _button('Verify & Sign In',
                        _isLoading ? null : _handleTokenSignIn,
                        primary: true),
                  ])),
      ]);

  Widget _handoff() => Column(children: [
        _heading('Continue with your provider',
            'Complete sign-in in your browser, then return to Otto.'),
        const SizedBox(height: 48),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          decoration: BoxDecoration(
              color: _surface,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(14)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
                decoration: BoxDecoration(
                    color: const Color(0xFF173746),
                    borderRadius: BorderRadius.circular(14)),
                child: Text('WAITING FOR PROVIDER',
                    style: _style(11,
                        color: const Color(0xFF8DE0FF),
                        weight: FontWeight.w600))),
            const SizedBox(height: 22),
            Text(
                'Finish signing in with ${_lastProvider == 'github' ? 'GitHub' : 'Google'}',
                style: _style(21, weight: FontWeight.w600)),
            const SizedBox(height: 12),
            const LinearProgressIndicator(
              minHeight: 3,
              color: Color(0xff60cdff),
              backgroundColor: Color(0xff173746),
              semanticsLabel: 'Waiting for authorization',
            ),
            const SizedBox(height: 10),
            Text(
                'Credentials stay with the provider. Return here when authorization finishes.',
                style: _style(14, color: _muted)),
            const SizedBox(height: 18),
            if (_reopenFailed)
              Semantics(
                  liveRegion: true,
                  child: const Text(
                      'Could not reopen the browser. Try again or cancel sign-in.')),
            Wrap(spacing: 12, runSpacing: 8, children: [
              SizedBox(
                  width: 190,
                  child: _button(
                      'Reopen browser', _reopening ? null : _reopenBrowser,
                      primary: true)),
              SizedBox(
                  width: 190,
                  child: _button('Cancel sign-in', _cancelBrowserWait)),
            ]),
          ]),
        ),
      ]);

  Widget _recovery() => Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(40),
          decoration: BoxDecoration(
              color: const Color(0xFF3B2B1C),
              border: Border.all(color: const Color(0xFF8A6136)),
              borderRadius: BorderRadius.circular(15)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF55371F),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                  _tokenError
                      ? 'SIGN-IN ERROR'
                      : _failureKind == _SignInFailureKind.couldNotStart
                          ? 'SIGN-IN UNAVAILABLE'
                          : 'AUTHORIZATION NOT COMPLETED',
                  style: _style(11,
                      color: const Color(0xFFF3C48D), weight: FontWeight.w600)),
            ),
            const SizedBox(height: 24),
            Text(
                _tokenError
                    ? 'That sign-in didn’t work'
                    : _failureKind == _SignInFailureKind.couldNotStart
                        ? 'We couldn’t start sign-in'
                        : 'We couldn’t finish connecting',
                style: _style(25, weight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text(_inlineError!,
                style: _style(15, color: const Color(0xFFD5C5B6))),
            const SizedBox(height: 16),
            if (_tokenError)
              Text('Check your token or ticket, then try again.',
                  style: _style(14, color: const Color(0xFFC4B5A7)))
            else if (_failureKind == _SignInFailureKind.couldNotStart)
              Text('Check your connection or browser availability, then retry.',
                  style: _style(14, color: const Color(0xFFC4B5A7)))
            else ...[
              Text(
                  'The provider flow may have been cancelled, access may have been denied, or Otto may not have received a response.',
                  style: _style(14, color: const Color(0xFFC4B5A7))),
              const SizedBox(height: 16),
              _recoveryAdvice(
                  'Access denied', 'Review the permissions and try again.'),
              _recoveryAdvice(
                  'Cancelled', 'Choose a provider to restart sign-in.'),
              _recoveryAdvice('Network / callback error',
                  'Check the connection, then retry.'),
            ],
            const SizedBox(height: 24),
            Wrap(spacing: 16, runSpacing: 12, children: [
              SizedBox(
                width: 190,
                child: _button('Try again', () {
                  final provider = _lastProvider;
                  if (provider != null) {
                    _handleBrowserOAuthSignIn(provider: provider);
                  } else {
                    setState(() {
                      _inlineError = null;
                      _showTokenEntry = true;
                    });
                  }
                }, primary: true),
              ),
              SizedBox(
                width: 230,
                child: _button(
                    'Choose other provider',
                    () => setState(() {
                          _inlineError = null;
                          _showTokenEntry = false;
                        })),
              ),
            ]),
          ]),
        ),
      );

  Widget _recoveryAdvice(String label, String advice) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: LayoutBuilder(builder: (context, constraints) {
          if (constraints.maxWidth < 420) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: _style(13, weight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(advice,
                      style: _style(13, color: const Color(0xFFC4B5A7))),
                ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 205,
                child: Text(label, style: _style(13, weight: FontWeight.w600))),
            Expanded(
                child: Text(advice,
                    style: _style(13, color: const Color(0xFFC4B5A7)))),
          ]);
        }),
      );
}

enum _SignInFailureKind { couldNotStart, authorization, token }
