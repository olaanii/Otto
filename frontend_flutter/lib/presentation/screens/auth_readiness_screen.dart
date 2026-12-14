import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../core/platform/readiness_check.dart';
import '../providers/auth_state_provider.dart';
import 'settings_dialog.dart';

class AuthReadinessScreen extends ConsumerWidget {
  final ReadinessResult? result;
  final VoidCallback onRetry;

  const AuthReadinessScreen({
    super.key,
    required this.result,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const foreground = Color(0xFFF3F4F5);
    const muted = Color(0xFFA6ADB3);
    const accent = Color(0xFF60CDFF);
    final failed = result != null;
    final provider = ref.watch(authStateProvider).signInProvider;
    final providerName = switch (provider) {
      'github' => 'GitHub',
      'google' => 'Google',
      _ => null,
    };
    return Scaffold(
      backgroundColor: const Color(0xFF171819),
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
                const Text('Otto',
                    style: TextStyle(
                        color: foreground,
                        fontSize: 17,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text('AUTO CHECK · GIT + LOCAL DAEMON',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          color: accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: SingleChildScrollView(
                child: Center(
                  child: Column(children: [
                    const SizedBox(height: 40),
                    Container(
                      width: 64,
                      height: 64,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: const Color(0xFF18372A),
                          border: Border.all(
                              color: const Color(0xFF6BCC92), width: 2),
                          shape: BoxShape.circle),
                      child: const Icon(Icons.check,
                          color: Color(0xFF6BCC92), size: 30),
                    ),
                    const SizedBox(height: 32),
                    const Text('You’re signed in',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: foreground,
                            fontSize: 30,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(
                        failed
                            ? 'Otto could not complete the local checks.'
                            : 'Otto is checking Git and the local daemon automatically.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: muted, fontSize: 15)),
                    const SizedBox(height: 40),
                    Container(
                      width: 300,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF18372A),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        '${providerName == null ? '' : '$providerName · '}SIGN-IN COMPLETE',
                        style: const TextStyle(
                          color: Color(0xFF9BE7B8),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 38),
                    if (!failed)
                      Container(
                        width: 390,
                        constraints:
                            const BoxConstraints(maxWidth: double.infinity),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 15),
                        decoration: BoxDecoration(
                            color: const Color(0xFF1B232A),
                            border: Border.all(color: const Color(0xFF4594BA)),
                            borderRadius: BorderRadius.circular(8)),
                        child: const Text('Checking Git + local daemon…',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w600,
                                fontSize: 14)),
                      )
                    else
                      _ReadinessFailure(
                        result: result!,
                        onRetry: onRetry,
                      ),
                    const SizedBox(height: 16),
                    Text(
                        failed
                            ? 'Resolve the issue, then retry the checks.'
                            : 'Once both checks pass, Otto opens your repository automatically.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: muted, fontSize: 13)),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ReadinessFailure extends StatelessWidget {
  const _ReadinessFailure({required this.result, required this.onRetry});

  final ReadinessResult result;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final failures = <Widget>[];
    if (!result.gitAvailable) {
      failures.add(_FailureCard(
        title: 'Git isn’t available',
        message:
            'Otto can’t open or inspect this repository until Git is installed and on PATH.',
        fix: 'Fix: install Git or add it to PATH.',
        buttonLabel: 'Retry Git',
        onRetry: onRetry,
      ));
    }
    if (!result.daemonHealthy) {
      failures.add(_FailureCard(
        title: 'Local daemon is offline',
        message:
            'Otto can’t access files or open this repository while the local daemon is stopped.',
        fix: 'Fix: start Otto’s local daemon in Settings.',
        buttonLabel: 'Retry checks',
        onRetry: onRetry,
        onOpenSettings: () => showDialog<void>(
          context: context,
          builder: (_) => const SettingsDialog(initialSection: 2),
        ),
      ));
    }
    return Column(
      children: [
        for (final failure in failures) ...[
          failure,
          const SizedBox(height: 12),
        ],
        const Text(
          'Retry returns to “Checking Git + local daemon” and reruns both checks.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFFA6ADB3), fontSize: 12),
        ),
      ],
    );
  }
}

class _FailureCard extends StatelessWidget {
  const _FailureCard({
    required this.title,
    required this.message,
    required this.fix,
    required this.buttonLabel,
    required this.onRetry,
    this.onOpenSettings,
  });

  final String title;
  final String message;
  final String fix;
  final String buttonLabel;
  final VoidCallback onRetry;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 420,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF211E1D),
        border: Border.all(color: const Color(0xFF8C5D42)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: const TextStyle(
                color: Color(0xFFFFD7C2),
                fontSize: 16,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(message,
            style: const TextStyle(color: Color(0xFFD6D0CD), fontSize: 13)),
        const SizedBox(height: 8),
        Text(fix,
            style: const TextStyle(color: Color(0xFFF0B58E), fontSize: 12)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(onPressed: onRetry, child: Text(buttonLabel)),
          if (onOpenSettings != null)
            OutlinedButton(
                onPressed: onOpenSettings,
                child: const Text('Open daemon settings')),
        ]),
      ]),
    );
  }
}
