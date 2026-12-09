import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../core/constants/api_endpoints.dart';
import '../../core/constants/colors.dart';
import '../../core/errors/exceptions.dart';
import '../../core/platform/url_launcher_helper.dart';
import '../../core/theme/typography.dart';
import '../providers/auth_state_provider.dart';

/// Otto sign-in screen — Production RFC 8252 Loopback Browser OAuth (Google & GitHub)
/// and server-verified Clerk Session Token / Ticket authentication.
class ClerkSignInScreen extends ConsumerStatefulWidget {
  const ClerkSignInScreen({super.key});

  @override
  ConsumerState<ClerkSignInScreen> createState() => _ClerkSignInScreenState();
}

class _ClerkSignInScreenState extends ConsumerState<ClerkSignInScreen> {
  final TextEditingController _tokenController = TextEditingController();
  bool _isLoading = false;
  bool _isWaitingForBrowser = false;
  bool _showTokenEntry = false;
  String? _inlineError;
  Timer? _authPollTimer;

  @override
  void dispose() {
    _authPollTimer?.cancel();
    _tokenController.dispose();
    super.dispose();
  }

  /// Triggers RFC 8252 Loopback PKCE OAuth via the daemon's /auth/login endpoint
  Future<void> _handleBrowserOAuthSignIn({String provider = 'google'}) async {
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
      if (mounted) {
        final msg = e is ClerkAuthException
            ? e.message
            : (e is ServerException
                ? e.message
                : e.toString().replaceFirst(RegExp(r'^[A-Za-z]*Exception:\s*'), ''));
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _inlineError = msg;
        });
      }
      return;
    }

    if (!mounted) return;
    final launched = await launchOAuthUrl(authUrl);
    if (!launched) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _inlineError = 'Unable to open system browser for authentication.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _isWaitingForBrowser = true);

    // Poll daemon /auth/session every 1.5s until authenticated
    _authPollTimer?.cancel();
    _authPollTimer = Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
      await ref.read(authStateProvider.notifier).checkActiveSession(silent: true);
      if (!mounted) {
        timer.cancel();
        return;
      }
      final authState = ref.read(authStateProvider);
      if (authState.isAuthenticated) {
        timer.cancel();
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
    Future.delayed(const Duration(seconds: 90), () {
      if (mounted && _isWaitingForBrowser) {
        _authPollTimer?.cancel();
        setState(() {
          _isLoading = false;
          _isWaitingForBrowser = false;
          _inlineError = 'Browser sign-in timed out. Please try again.';
        });
      }
    });
  }

  void _cancelBrowserWait() {
    _authPollTimer?.cancel();
    setState(() {
      _isLoading = false;
      _isWaitingForBrowser = false;
    });
  }

  /// Verifies a Clerk JWT, session ID, or sign-in ticket against POST /auth/clerk-verify.
  Future<void> _handleTokenSignIn() async {
    final token = _tokenController.text.trim();

    if (token.isEmpty) {
      setState(() {
        _inlineError = 'Please enter a valid Clerk session token, JWT, or ticket.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });
    final success = await ref.read(authStateProvider.notifier).signInWithTicket(token);
    if (mounted) setState(() => _isLoading = false);

    if (success && mounted) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } else if (!success && mounted) {
      final err = ref.read(authStateProvider).errorMessage ?? 'Verification failed';
      setState(() => _inlineError = err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.backgroundDark : AppColors.paperLight,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : AppColors.surfaceLight,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? AppColors.borderDark : AppColors.borderLight,
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.3 : 0.04),
                  blurRadius: 32,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Logo
                Center(
                  child: SvgPicture.asset(
                    'assets/icons/otto_logo_empty.svg',
                    width: 48,
                    height: 50,
                  ),
                ),
                const SizedBox(height: 20),

                // Title & Subtitle
                Text(
                  'Welcome to Otto',
                  textAlign: TextAlign.center,
                  style: AppTypography.uiFont.copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Production Atomic PR Slicing & Git Stacking Client',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? AppColors.zinc400 : AppColors.zinc500,
                  ),
                ),
                const SizedBox(height: 24),

                if (_inlineError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: AppColors.rose500.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.rose500.withOpacity(0.4)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline, size: 16, color: AppColors.rose500),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _inlineError!,
                            style: const TextStyle(fontSize: 12, color: AppColors.rose500, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_isWaitingForBrowser) ...[
                  // Waiting for browser handshake state
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E2330) : const Color(0xFFF0F4FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF4285F4).withOpacity(0.3)),
                    ),
                    child: Column(
                      children: [
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF4285F4)),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Waiting for browser authentication...',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF4285F4)),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Please complete sign-in in your default browser. Otto will automatically sync once authenticated.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? AppColors.zinc400 : AppColors.zinc600,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton(
                          onPressed: _cancelBrowserWait,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                          ),
                          child: const Text('Cancel / Try Another Method', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  // Primary Google Sign-In Button
                  FilledButton.icon(
                    onPressed: _isLoading ? null : () => _handleBrowserOAuthSignIn(provider: 'google'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF4285F4),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      elevation: 1,
                    ),
                    icon: Container(
                      width: 20,
                      height: 20,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        'G',
                        style: TextStyle(
                          color: Color(0xFF4285F4),
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    label: const Text(
                      'Sign in with Google',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Secondary GitHub Sign-In Button
                  OutlinedButton.icon(
                    onPressed: _isLoading ? null : () => _handleBrowserOAuthSignIn(provider: 'github'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: isDark ? Colors.white : Colors.black87,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      side: BorderSide(
                        color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFD4D4D8),
                        width: 1,
                      ),
                    ),
                    icon: Icon(Icons.code_rounded, size: 18, color: isDark ? Colors.white : Colors.black87),
                    label: const Text(
                      'Sign in with GitHub',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Divider / Token Verification Toggle
                  Row(
                    children: [
                      Expanded(child: Divider(color: isDark ? AppColors.borderDark : AppColors.borderLight)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: TextButton(
                          onPressed: () => setState(() => _showTokenEntry = !_showTokenEntry),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _showTokenEntry ? 'Hide token entry' : 'Or verify with Clerk token',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: isDark ? AppColors.zinc400 : AppColors.zinc600,
                                ),
                              ),
                              Icon(
                                _showTokenEntry ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                                size: 16,
                                color: isDark ? AppColors.zinc400 : AppColors.zinc600,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: isDark ? AppColors.borderDark : AppColors.borderLight)),
                    ],
                  ),

                  // Expandable Clerk Token / Ticket Verification
                  if (_showTokenEntry) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Clerk Session Token, JWT, or Sign-In Ticket',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: isDark ? AppColors.zinc300 : AppColors.zinc700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _tokenController,
                      style: const TextStyle(fontSize: 13),
                      obscureText: true,
                      decoration: InputDecoration(
                        hintText: 'sess_... or eyJhbG...',
                        hintStyle: TextStyle(
                          color: isDark ? AppColors.zinc600 : AppColors.zinc400,
                          fontSize: 13,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(
                            color: isDark ? AppColors.borderDark : AppColors.borderLight,
                          ),
                        ),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF18181B) : Colors.white,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: _isLoading ? null : _handleTokenSignIn,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.indigo600,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Text(
                              'Verify & Sign In',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                    ),
                  ],
                ],

                const SizedBox(height: 24),
                Center(
                  child: Text(
                    'Otto daemon: ${ApiEndpoints.baseUrl} · Authenticated AI agent sync',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.zinc500 : AppColors.zinc400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
