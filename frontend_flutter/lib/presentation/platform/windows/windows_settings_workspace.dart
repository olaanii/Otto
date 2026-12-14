import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/daemon_supervisor.dart';
import '../../../core/platform/url_launcher_helper.dart';
import '../../providers/app_preferences_provider.dart';
import '../../providers/app_update_provider.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/workspace_provider.dart';
import '../../screens/settings_dialog.dart';
import 'windows_fluent_theme.dart' show OttoTypography;

/// Settings as a first-class Otto workspace, matching the Figma Settings flow.
class WindowsSettingsWorkspace extends ConsumerStatefulWidget {
  const WindowsSettingsWorkspace({
    super.key,
    required this.onManageAccount,
    this.onOpenRules,
    this.onOpenEditors,
    required this.onSignIn,
    this.restartDaemon,
    this.daemonHealthCheck,
    this.saveTheme,
    this.openExternalUrl,
  });

  final VoidCallback onManageAccount;
  final VoidCallback? onOpenRules;
  final VoidCallback? onOpenEditors;
  final VoidCallback onSignIn;
  final Future<bool> Function()? restartDaemon;
  final Future<bool> Function()? daemonHealthCheck;
  final Future<void> Function(ThemeMode mode)? saveTheme;
  final Future<bool> Function(String url)? openExternalUrl;

  @override
  ConsumerState<WindowsSettingsWorkspace> createState() =>
      _WindowsSettingsWorkspaceState();
}

class _WindowsSettingsWorkspaceState
    extends ConsumerState<WindowsSettingsWorkspace> {
  static const _window = Color(0xff1b1b1b);
  static const _surface = Color(0xff2b2b2b);
  static const _border = Color(0xff3a3a3a);
  static const _text = Color(0xfff3f3f3);
  static const _muted = Color(0xffb3b3b3);
  static const _accent = Color(0xff60cdff);

  int _section = 0;
  String? _detail;
  bool? _daemonConnected;
  bool _checkingDaemon = false;
  bool _restartingDaemon = false;
  ThemeMode? _savedThemeBeforeFailure;
  ThemeMode? _failedRequestedTheme;
  String? _themeSaveError;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_refreshDaemon);
  }

  Future<void> _refreshDaemon() async {
    if (!mounted) return;
    setState(() => _checkingDaemon = true);
    try {
      final connected = await (widget.daemonHealthCheck ??
          DaemonSupervisor.instance.isHealthy)();
      if (mounted) setState(() => _daemonConnected = connected);
    } catch (_) {
      if (mounted) setState(() => _daemonConnected = false);
    } finally {
      if (mounted) setState(() => _checkingDaemon = false);
    }
  }

  Future<void> _restart() async {
    if (_restartingDaemon) return;
    if (_daemonConnected == true) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('Restart local daemon?'),
          content: const Text('Active sessions may briefly disconnect.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Restart daemon'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _restartingDaemon = true);
    try {
      final restart =
          widget.restartDaemon ?? DaemonSupervisor.instance.restartDaemon;
      final connected = await restart();
      if (!mounted) return;
      setState(() => _daemonConnected = connected);
      if (connected) {
        await ref.read(workspaceProvider.notifier).refreshWorkspace();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(connected
            ? 'Otto daemon is running.'
            : 'Could not connect to the Otto daemon.'),
      ));
    } catch (error) {
      if (mounted) {
        setState(() => _daemonConnected = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Daemon restart failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _restartingDaemon = false);
    }
  }

  Future<void> _checkUpdates() async {
    await ref.read(appUpdateProvider.notifier).checkForUpdates();
    if (mounted) {
      setState(() => _detail = 'updateDetails');
    }
  }

  Future<void> _chooseTheme() async {
    final current = ref.read(appThemeModeProvider);
    final selected = await showDialog<ThemeMode>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        backgroundColor: _surface,
        title: const Text('Choose theme', style: TextStyle(color: _text)),
        children: [
          for (final mode in ThemeMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(mode),
              child: Row(children: [
                Icon(
                  current == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: current == mode ? _accent : _muted,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(_themeName(mode), style: const TextStyle(color: _text)),
              ]),
            ),
        ],
      ),
    );
    if (selected != null) {
      await _saveTheme(selected);
    }
  }

  Future<void> _saveTheme(ThemeMode requested) async {
    final saved = ref.read(appThemeModeProvider);
    try {
      await widget.saveTheme?.call(requested);
      ref.read(appThemeModeProvider.notifier).state = requested;
      if (mounted) {
        setState(() {
          _detail = 'appearance';
          _themeSaveError = null;
          _savedThemeBeforeFailure = null;
          _failedRequestedTheme = null;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _savedThemeBeforeFailure = saved;
        _failedRequestedTheme = requested;
        _themeSaveError = error.toString();
        _detail = 'themeSaveFailed';
      });
    }
  }

  Future<void> _openGitHubSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const SettingsDialog(initialTab: 2),
    );
  }

  Future<void> _openUpdateUrl(String url) async {
    final open = widget.openExternalUrl ?? launchExternalUrl;
    final opened = await open(url);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the update page.')),
    );
  }

  String _themeName(ThemeMode mode) => switch (mode) {
        ThemeMode.system => 'System',
        ThemeMode.light => 'Light',
        ThemeMode.dark => 'Dark',
      };

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final update = ref.watch(appUpdateProvider);
    final available = auth.session != null;

    return ColoredBox(
      color: _window,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              final compact = constraints.maxWidth < 620;
              final sideWidth = compact ? 164.0 : 218.0;
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 710),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: sideWidth,
                          child: Column(
                            children: [
                              _sectionButton(
                                  0, 'Preferences', 'Appearance and shortcuts'),
                              const SizedBox(height: 10),
                              _sectionButton(
                                  1, 'Account', 'Profile and GitHub'),
                              const SizedBox(height: 10),
                              _sectionButton(
                                  2, 'Local daemon', 'Status and updates'),
                            ],
                          ),
                        ),
                        SizedBox(width: compact ? 18 : 30),
                        Expanded(child: _buildDetails(available, update)),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _sectionButton(int index, String title, String subtitle) {
    final selected = _section == index;
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      hint: subtitle,
      child: InkWell(
        onTap: () => setState(() {
          _section = index;
          _detail = null;
        }),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 58,
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 9, 8, 8),
          decoration: BoxDecoration(
            color: selected ? _surface : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? _border : Colors.transparent),
          ),
          child: Stack(
            children: [
              if (selected)
                Positioned(
                  left: -8,
                  top: 7,
                  bottom: 7,
                  child: Container(width: 2, color: _accent),
                ),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _text)),
                const SizedBox(height: 3),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'Inter', fontSize: 11, color: _muted)),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetails(bool available, AppUpdateState update) {
    if (_detail != null) return _buildDetail(available, update);
    return switch (_section) {
      0 => _preferencesHome(),
      1 => available ? _accountProfile() : _signedOut(),
      _ => _daemonHome(update),
    };
  }

  Widget _preferencesHome() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading('Preferences', 'Manage Otto on this device'),
          const SizedBox(height: 20),
          _preferenceCard('Theme', 'Change Otto’s appearance', 'appearance'),
          const SizedBox(height: 8),
          _preferenceCard('Accessibility', 'Review display and input options',
              'accessibility'),
          const SizedBox(height: 8),
          _preferenceCard(
              'Keyboard shortcuts', 'See the available commands', 'shortcuts'),
          const SizedBox(height: 24),
          _cardWidget(
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Repository settings', style: OttoTypography.subheading),
            const SizedBox(height: 8),
            if (widget.onOpenRules != null)
              _repositoryLink('Slicing rules', 'View limits and prefixes',
                  widget.onOpenRules!),
            if (widget.onOpenEditors != null)
              _repositoryLink(
                  'Editors', 'Manage connections', widget.onOpenEditors!),
            _repositoryLink('GitHub', 'Review access', _openGitHubSettings),
          ])),
        ],
      );

  Widget _repositoryLink(String label, String action, VoidCallback open) =>
      Row(children: [
        Expanded(child: Text(label, style: OttoTypography.body)),
        Flexible(child: TextButton(onPressed: open, child: Text(action))),
      ]);

  Widget _accountProfile() {
    final session = ref.watch(authStateProvider).session!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading('Account profile', 'Signed in to Otto'),
      const SizedBox(height: 16),
      _actionButton('Manage account', widget.onManageAccount),
      const SizedBox(height: 12),
      _cardWidget(Row(children: [
        const Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('GitHub access',
                style: TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
            SizedBox(height: 4),
            Text('Profile and remote access',
                style:
                    TextStyle(fontFamily: 'Inter', fontSize: 12, color: _text)),
          ]),
        ),
        Text(
          session.isGithubConnected
              ? 'Connected · @${session.githubUsername ?? 'connected'}'
              : 'Not connected',
          style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              color:
                  session.isGithubConnected ? const Color(0xff6ccb5f) : _muted),
        ),
      ])),
      const SizedBox(height: 10),
      _secondaryButton(
        session.isGithubConnected ? 'Manage connection' : 'Connect GitHub',
        _openGitHubSettings,
      ),
    ]);
  }

  Widget _signedOut() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('Signed out', 'Sign in to access account settings'),
        const SizedBox(height: 16),
        _actionButton('Sign in', widget.onSignIn),
      ]);

  Widget _daemonHome(AppUpdateState update) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading(
              'Local daemon',
              _checkingDaemon
                  ? 'Checking connection…'
                  : _daemonConnected == true
                      ? 'Running on this computer'
                      : _daemonConnected == false
                          ? 'Disconnected from this computer'
                          : 'Status not checked'),
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, children: [
            _actionButton('View daemon status', () {
              setState(() => _detail = 'daemonStatus');
              unawaited(_refreshDaemon());
            }),
            _secondaryButton(
                _restartingDaemon
                    ? 'Restarting…'
                    : _daemonConnected == true
                        ? 'Restart daemon'
                        : 'Retry connection',
                _restartingDaemon ? null : _restart),
          ]),
          const SizedBox(height: 10),
          _secondaryButton(
            update.phase == AppUpdatePhase.checking
                ? 'Checking for updates…'
                : update.phase == AppUpdatePhase.error
                    ? 'Retry update check'
                    : 'Check for updates',
            update.phase == AppUpdatePhase.checking ? null : _checkUpdates,
          ),
          if (update.phase == AppUpdatePhase.ready) ...[
            const SizedBox(height: 8),
            _card('Update ready · ${update.latestVersion ?? 'new version'}'),
            _secondaryButton(
                'View update', () => setState(() => _detail = 'updateDetails')),
          ],
          if (update.latestVersion != null &&
              update.latestVersion != update.currentVersion &&
              update.phase != AppUpdatePhase.ready) ...[
            const SizedBox(height: 8),
            _card('Update available · ${update.latestVersion}'),
            _secondaryButton(
                'View update', () => setState(() => _detail = 'updateDetails')),
          ],
        ],
      );

  Widget _buildDetail(bool available, AppUpdateState update) {
    return switch (_detail) {
      'appearance' =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _heading('Appearance', _themeName(ref.watch(appThemeModeProvider))),
          const SizedBox(height: 14),
          const Text('Theme preview',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 13, color: _text)),
          const SizedBox(height: 8),
          _card('Stacked PRs · Sample project / main'),
          const SizedBox(height: 16),
          _actionButton('Choose theme', _chooseTheme),
        ]),
      'themeSaveFailed' => _themeSaveFailed(),
      'accessibility' =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _heading('Accessibility', 'Display and keyboard navigation'),
          const SizedBox(height: 16),
          _card(MediaQuery.disableAnimationsOf(context)
              ? 'Reduced motion is on.'
              : 'Animations are enabled. To reduce motion, turn off Animation effects in Windows Settings under Accessibility › Visual effects.'),
          const SizedBox(height: 12),
          _card(
              'Press Tab or Shift+Tab to move between controls. Press Escape to close a dialog.'),
        ]),
      'shortcuts' => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading('Keyboard shortcuts', 'Windows'),
            const SizedBox(height: 16),
            for (final shortcut in const [
              ('Search sessions', 'Ctrl+K or F3'),
              ('New stack session', 'Ctrl+N'),
              ('Open command palette', 'Ctrl+Shift+P or F1'),
              ('Show Otto and open commands', 'Ctrl+Shift+K'),
              ('Select a command', '↑ / ↓'),
              ('Run selected command', 'Enter'),
              ('Dismiss commands', 'Esc'),
            ]) ...[
              _shortcutRow(shortcut.$1, shortcut.$2),
              const SizedBox(height: 8),
            ],
          ],
        ),
      'github' =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _heading(
            available ? 'GitHub authentication' : 'GitHub not connected',
            'Connect an account for remote access',
          ),
          const SizedBox(height: 20),
          _actionButton(
            available ? 'Manage connection' : 'Connect GitHub',
            _openGitHubSettings,
          ),
        ]),
      'daemonStatus' => _daemonStatus(update),
      'updateDetails' => _updateDetails(update),
      'updateFailed' => _updateDetails(update),
      'updateReady' => _updateDetails(update),
      _ => _preferencesHome(),
    };
  }

  Widget _themeSaveFailed() {
    final current =
        _themeName(_savedThemeBeforeFailure ?? ref.watch(appThemeModeProvider));
    final requested =
        _themeName(_failedRequestedTheme ?? ref.watch(appThemeModeProvider));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('SETTINGS / APPEARANCE',
          style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _accent)),
      const SizedBox(height: 10),
      _heading('Theme change wasn’t saved',
          'Otto restored your last saved theme. The change didn’t need a restart.'),
      const SizedBox(height: 18),
      _accountDetailRow('Current theme', '$current · last saved'),
      const SizedBox(height: 8),
      _accountDetailRow('Requested theme', '$requested · available to retry'),
      const SizedBox(height: 8),
      _accountDetailRow('Guardrails', 'Separate draft · explicit Save'),
      const SizedBox(height: 14),
      Text(
        _themeSaveError == null
            ? 'Retry applies and saves the requested theme. If it fails again, the last saved theme stays active.'
            : 'The theme could not be saved: $_themeSaveError. The last saved theme stays active.',
        style: const TextStyle(
            fontFamily: 'Inter', fontSize: 12, color: _muted, height: 1.4),
      ),
      const SizedBox(height: 18),
      Wrap(spacing: 10, runSpacing: 8, children: [
        _actionButton('Retry theme change', () {
          final requested = _failedRequestedTheme;
          if (requested != null) unawaited(_saveTheme(requested));
        }),
        _secondaryButton('Keep current theme', () {
          setState(() {
            _detail = 'appearance';
            _themeSaveError = null;
            _failedRequestedTheme = null;
          });
        }),
      ]),
    ]);
  }

  Widget _updateDetails(AppUpdateState update) {
    if (update.phase == AppUpdatePhase.error) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('Update failed', 'Try again when Otto is online'),
        const SizedBox(height: 18),
        _cardWidget(Text(update.error ?? 'Otto could not check for updates.',
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _muted))),
        const SizedBox(height: 18),
        _actionButton('Retry', _checkUpdates),
        const SizedBox(height: 8),
        _secondaryButton(
            'Back to Local daemon', () => setState(() => _detail = null)),
      ]);
    }
    if (update.phase == AppUpdatePhase.ready) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('Update ready',
            'Otto ${update.latestVersion ?? ''} is ready to install'.trim()),
        const SizedBox(height: 18),
        _accountDetailRow('Current version', update.currentVersion),
        const SizedBox(height: 8),
        _accountDetailRow(
            'Update version', update.latestVersion ?? 'Available'),
        if (update.releaseNotes?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          Text(update.releaseNotes!,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
        ],
        const SizedBox(height: 20),
        _actionButton('Restart to update',
            () => ref.read(appUpdateProvider.notifier).restartToUpdate()),
        const SizedBox(height: 8),
        _secondaryButton('Restart later', () => setState(() => _detail = null)),
      ]);
    }
    final hasUpdate = update.latestVersion != null &&
        update.latestVersion != update.currentVersion;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(
        hasUpdate ? 'Update available' : 'Otto is up to date',
        hasUpdate
            ? 'Review version details'
            : 'You are using the latest available version.',
      ),
      const SizedBox(height: 18),
      _accountDetailRow('Current version', update.currentVersion),
      if (hasUpdate) ...[
        const SizedBox(height: 8),
        _accountDetailRow('Available version', update.latestVersion!),
        if (update.releaseNotes?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          Text(update.releaseNotes!,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
        ],
        const SizedBox(height: 18),
        if (update.releaseUrl?.isNotEmpty == true)
          _actionButton('View update',
              () => unawaited(_openUpdateUrl(update.releaseUrl!))),
      ],
      const SizedBox(height: 8),
      _secondaryButton(
          'Back to Local daemon', () => setState(() => _detail = null)),
    ]);
  }

  Widget _daemonStatus(AppUpdateState update) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading(
              _daemonConnected == true
                  ? 'Daemon connected'
                  : _daemonConnected == false
                      ? 'Daemon disconnected'
                      : 'Daemon status not checked',
              _checkingDaemon
                  ? 'Checking connection…'
                  : _daemonConnected == true
                      ? 'Local daemon is ready'
                      : 'Otto could not reach the local daemon'),
          const SizedBox(height: 20),
          _card(
              'Connection  ·  ${_daemonConnected == true ? 'Running' : _daemonConnected == false ? 'Unavailable' : 'Unknown'}'),
          const SizedBox(height: 8),
          _card('Version  ·  ${update.currentVersion}'),
          if (update.phase == AppUpdatePhase.error)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(update.error ?? 'Update failed',
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      color: Color(0xffff8a80))),
            ),
          const SizedBox(height: 20),
          _actionButton('Refresh status', _refreshDaemon),
          const SizedBox(height: 8),
          _secondaryButton('Check for updates', _checkUpdates),
          if (update.phase == AppUpdatePhase.ready &&
              update.latestVersion != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Update available · ${update.latestVersion}',
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      color: Color(0xff6ccb5f))),
            ),
        ],
      );

  Widget _heading(String title, String subtitle) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.6,
                  color: _text)),
          const SizedBox(height: 4),
          Text(subtitle,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 13, color: _muted)),
        ],
      );

  Widget _accountDetailRow(String label, String value) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _border),
        ),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontFamily: 'Inter', fontSize: 12, color: _muted)),
          ),
          Text(value,
              style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: _text)),
        ]),
      );

  Widget _preferenceCard(String title, String subtitle, String detail) =>
      Semantics(
        button: true,
        label: title,
        hint: subtitle,
        child: InkWell(
          onTap: () => setState(() => _detail = detail),
          borderRadius: BorderRadius.circular(10),
          child: _cardWidget(Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      style: const TextStyle(
                          fontFamily: 'Inter', fontSize: 13, color: _text)),
                  const SizedBox(height: 3),
                  Text(subtitle,
                      style: const TextStyle(
                          fontFamily: 'Inter', fontSize: 12, color: _muted)),
                ])),
          ])),
        ),
      );

  Widget _card(String text) => _cardWidget(Align(
        alignment: Alignment.centerLeft,
        child: Text(text,
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _text)),
      ));

  Widget _cardWidget(Widget child) => Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border),
        ),
        child: child,
      );

  Widget _shortcutRow(String label, String keys) => _cardWidget(Row(children: [
        Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontFamily: 'Inter', fontSize: 13, color: _text))),
        Text(keys,
            style: const TextStyle(
                fontFamily: 'JetBrains Mono', fontSize: 12, color: _muted)),
      ]));

  Widget _actionButton(String label, VoidCallback onPressed) => SizedBox(
        height: 36,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: const Color(0xff101820),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          child: Text(label,
              style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ),
      );

  Widget _secondaryButton(String label, VoidCallback? onPressed) => SizedBox(
        height: 36,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: _text,
            side: const BorderSide(color: _border),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          child: Text(label,
              style: const TextStyle(fontFamily: 'Inter', fontSize: 12)),
        ),
      );
}
