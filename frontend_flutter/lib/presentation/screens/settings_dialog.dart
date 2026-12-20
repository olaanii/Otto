import '../platform/windows/desktop_controls.dart' as desk;
import '../platform/windows/device_options.dart';
import '../providers/app_preferences_provider.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/api_endpoints.dart';
import '../../domain/models/guardrail_policy.dart';
import '../../core/platform/daemon_supervisor.dart';
import '../platform/windows/windows_fluent_theme.dart';
import '../providers/auth_state_provider.dart';
import '../providers/app_update_provider.dart';
import '../providers/llm_selector_provider.dart';
import '../providers/workspace_provider.dart';
import '../widgets/settings/ai_models_tab.dart';
import '../widgets/settings/github_settings_tab.dart';
import '../widgets/settings/guardrails_tab.dart';
import 'clerk_sign_in_screen.dart';

/// Settings & Integrations modal redesigned to match Figma nodes 242:150..242:385.
class SettingsDialog extends ConsumerStatefulWidget {
  const SettingsDialog({
    super.key,
    this.initialSection = 0,
    this.initialTab = 0,
    this.daemonHealthCheck,
    this.daemonRestart,
    this.guardrailSettingsSave,
  });

  final int initialSection;
  final int initialTab;

  @visibleForTesting
  final Future<bool> Function()? daemonHealthCheck;

  @visibleForTesting
  final Future<bool> Function()? daemonRestart;

  @visibleForTesting
  final Future<void> Function(GuardrailPolicy policy)? guardrailSettingsSave;

  @override
  ConsumerState<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  int _selectedTab = 0;
  int _section = 0;
  bool? _daemonConnected;
  bool _isCheckingDaemon = false;
  bool _isRestartingDaemon = false;

  // Guardrails
  late double _maxLoc;
  late int _maxFiles;
  late bool _enforceConventional;
  bool _isSavingGuardrails = false;
  bool _guardrailsSaved = false;
  String? _guardrailSaveError;

  // GitHub
  final _patController = TextEditingController();
  bool _obscurePat = true;
  bool _isConnectingGithub = false;
  String? _githubError;
  Map<String, dynamic>? _connectedGithubUser;

  // LLM Providers
  int _llmArchitectureMode = 0; // 0 = Local CLI, 1 = Bring Your Own Key (BYOK)
  bool _isLoadingLlmProviders = true;
  List<Map<String, dynamic>> _localClis = const [];
  final _geminiKeyController = TextEditingController();
  final _anthropicKeyController = TextEditingController();
  final _openaiKeyController = TextEditingController();
  final _openrouterKeyController = TextEditingController();
  final _ollamaUrlController =
      TextEditingController(text: 'http://localhost:11434');
  final _ollamaModelController = TextEditingController(text: 'llama3:latest');
  bool _isSavingLlm = false;
  String? _llmStatusMessage;

  static const _tabs = [
    'Overview',
    'Atomic Guardrails',
    'GitHub & Clerk Auth',
    'AI providers & BYOK',
  ];

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection.clamp(0, 2);
    _selectedTab = widget.initialTab.clamp(0, _tabs.length - 1);
    final policy = ref.read(workspaceProvider).guardrailPolicy;
    _maxLoc = policy.maxLocPerCommit.toDouble();
    _maxFiles = policy.maxFilesPerCommit;
    _enforceConventional = policy.enforceConventionalCommits;

    unawaited(_restoreLlmArchitectureMode());
    _fetchGithubStatus();
    _fetchLlmProviders();
    _refreshDaemonStatus();
  }

  @override
  void dispose() {
    _patController.dispose();
    _geminiKeyController.dispose();
    _anthropicKeyController.dispose();
    _openaiKeyController.dispose();
    _openrouterKeyController.dispose();
    _ollamaUrlController.dispose();
    _ollamaModelController.dispose();
    super.dispose();
  }

  Future<void> _fetchGithubStatus() async {
    try {
      final resp = await ref
          .read(apiClientProvider)
          .get<Map<String, dynamic>>(ApiEndpoints.githubUser);
      if (mounted && resp.data?['ok'] == true && resp.data?['user'] != null) {
        setState(() {
          _connectedGithubUser = resp.data!['user'] as Map<String, dynamic>;
        });
      }
    } catch (_) {
      // Disconnected state
    }
  }

  Future<void> _fetchLlmProviders() async {
    try {
      final client = ref.read(apiClientProvider);
      final resp =
          await client.get<Map<String, dynamic>>(ApiEndpoints.providers);
      final data = resp.data;
      if (data != null &&
          (data['ok'] == true ||
              data['localClis'] != null ||
              data['providers'] != null)) {
        final rawClis = data['localClis'] as List<dynamic>? ?? const [];
        if (mounted) {
          setState(() {
            _localClis = rawClis
                .whereType<Map<dynamic, dynamic>>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            _isLoadingLlmProviders = false;
          });
        }
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _isLoadingLlmProviders = false);
    }
  }

  Future<void> _restoreLlmArchitectureMode() async {
    try {
      final saved = await ref
          .read(secureStorageProvider)
          .read(DeviceSetting.aiConnectionMode.key);
      if (!mounted) return;
      final mode = switch (saved) {
        'byok' => 1,
        'cli' => 0,
        _ => null,
      };
      if (mode != null) setState(() => _llmArchitectureMode = mode);
    } catch (_) {
      // Keep the local CLI default if this device cannot read preferences.
    }
  }

  Future<void> _setLlmArchitectureMode(int mode) async {
    if (mode == _llmArchitectureMode) return;
    final previous = _llmArchitectureMode;
    setState(() {
      _llmArchitectureMode = mode;
      _llmStatusMessage = null;
    });
    try {
      await ref.read(secureStorageProvider).write(
            DeviceSetting.aiConnectionMode.key,
            mode == 1 ? 'byok' : 'cli',
          );
    } catch (error) {
      if (mounted) {
        setState(() {
          _llmArchitectureMode = previous;
          _llmStatusMessage =
              'AI connection preference could not be saved: $error';
        });
      }
    }
  }

  Future<void> _connectGithub({required String method}) async {
    setState(() {
      _isConnectingGithub = true;
      _githubError = null;
    });

    try {
      final client = ref.read(apiClientProvider);
      final token = _patController.text.trim();
      final resp = await client.post<Map<String, dynamic>>(
        ApiEndpoints.githubConnect,
        data: {'token': token, 'method': method},
      );

      if (!mounted) return;
      if (resp.data?['ok'] == true && resp.data?['user'] != null) {
        setState(() {
          _connectedGithubUser = resp.data!['user'] as Map<String, dynamic>;
          _patController.clear();
        });
        unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
      } else {
        setState(() {
          _githubError = resp.data?['error']?.toString() ?? 'Connection failed';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _githubError = 'Failed to connect: $e');
      }
    } finally {
      if (mounted) setState(() => _isConnectingGithub = false);
    }
  }

  Future<void> _disconnectGithub() async {
    try {
      await ref
          .read(apiClientProvider)
          .post<Map<String, dynamic>>(ApiEndpoints.githubDisconnect);
      if (!mounted) return;
      setState(() {
        _connectedGithubUser = null;
        _githubError = null;
      });
      unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
    } catch (e) {
      if (mounted) {
        setState(() => _githubError = 'Failed to disconnect: $e');
      }
    }
  }

  Future<void> _configureLlmProvider(
    String providerId,
    String key, {
    String? baseUrl,
    String? model,
  }) async {
    if (key.trim().isEmpty && baseUrl == null && model == null) {
      setState(() => _llmStatusMessage = 'Enter an API key before saving.');
      return;
    }
    setState(() {
      _isSavingLlm = true;
      _llmStatusMessage = null;
    });

    try {
      await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.llmConfigure,
        data: {
          'providerId': providerId,
          'apiKey': key,
          if (baseUrl != null) 'baseUrl': baseUrl,
          if (model != null) 'model': model,
        },
      );
      if (!mounted) return;
      setState(() {
        _llmStatusMessage = 'Configuration saved for $providerId';
      });
      unawaited(ref.read(llmSelectorProvider.notifier).loadProviders());
    } catch (e) {
      if (mounted) {
        setState(() => _llmStatusMessage = 'Failed to save $providerId: $e');
      }
    } finally {
      if (mounted) setState(() => _isSavingLlm = false);
    }
  }

  Future<void> _testLlmConnection({
    required String mode,
    required String providerId,
    String? apiKey,
    String? baseUrl,
  }) async {
    setState(() {
      _isSavingLlm = true;
      _llmStatusMessage = 'Testing $providerId connection...';
    });
    try {
      final resp = await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.llmTestConnection,
        data: {
          'mode': mode,
          'providerId': providerId,
          if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
          if (baseUrl != null && baseUrl.isNotEmpty) 'baseUrl': baseUrl,
        },
      );
      if (!mounted) return;
      final ok = resp.data?['ok'] == true;
      final msg = resp.data?['message']?.toString() ??
          (ok ? 'Connected successfully' : 'Connection failed');
      setState(() => _llmStatusMessage = ok ? '✓ $msg' : '✗ $msg');
    } catch (e) {
      if (mounted) {
        setState(() => _llmStatusMessage = '✗ Test failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isSavingLlm = false);
    }
  }

  Future<void> _saveGuardrailSettings() async {
    if (_isSavingGuardrails) return;
    final updatedPolicy = GuardrailPolicy(
      maxLocPerCommit: _maxLoc.toInt(),
      maxFilesPerCommit: _maxFiles,
      enforceConventionalCommits: _enforceConventional,
    );
    setState(() {
      _isSavingGuardrails = true;
      _guardrailsSaved = false;
      _guardrailSaveError = null;
    });
    try {
      await widget.guardrailSettingsSave?.call(updatedPolicy);
      if (!mounted) return;
      await ref
          .read(workspaceProvider.notifier)
          .updateGuardrailPolicy(updatedPolicy);
      setState(() => _guardrailsSaved = true);
    } catch (error) {
      if (mounted) setState(() => _guardrailSaveError = error.toString());
    } finally {
      if (mounted) setState(() => _isSavingGuardrails = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1028, maxHeight: 585),
        child: Container(
          decoration: BoxDecoration(
            color: OttoColors.mainBg,
            borderRadius: BorderRadius.circular(OttoRadii.window),
            border: Border.all(color: OttoColors.border, width: 1),
            boxShadow: const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSidebar(),
              Expanded(
                child: Container(
                  color: OttoColors.mainBg,
                  child: _buildActiveTab(isDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      width: MediaQuery.sizeOf(context).width < 700 ? 172 : 264,
      padding: const EdgeInsets.fromLTRB(20, 20, 12, 12),
      decoration: const BoxDecoration(
        color: OttoColors.windowBg,
        border: Border(right: BorderSide(color: OttoColors.border, width: 1)),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Settings & Profile',
                      style: OttoTypography.inter(
                        size: 16,
                        weight: FontWeight.w600,
                        color: OttoColors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Tooltip(
                    message: 'Close',
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(4),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: OttoColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < 3; i++) ...[
              _settingsSectionRow(
                title: const ['Preferences', 'Account', 'Local daemon'][i],
                subtitle: const [
                  'Appearance and shortcuts',
                  'Profile and GitHub',
                  'Status and updates',
                ][i],
                selected: _section == i,
                onTap: () => setState(() => _section = i),
              ),
              const SizedBox(height: 10),
            ],
            if (_section == 0) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text('Advanced settings',
                    style: OttoTypography.inter(
                        size: 11,
                        weight: FontWeight.w600,
                        color: OttoColors.textMuted)),
              ),
              for (var i = 0; i < _tabs.length; i++) ...[
                InkWell(
                  onTap: () => setState(() => _selectedTab = i),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _selectedTab == i
                          ? OttoColors.selectedSlice
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(_tabs[i],
                        style: OttoTypography.inter(
                            size: 12,
                            weight: _selectedTab == i
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: _selectedTab == i
                                ? OttoColors.textPrimary
                                : OttoColors.textSecondary)),
                  ),
                ),
                const SizedBox(height: 3),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _settingsSectionRow(
          {required String title,
          required String subtitle,
          required bool selected,
          required VoidCallback onTap}) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
          decoration: BoxDecoration(
            color: selected ? OttoColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected ? OttoColors.border : Colors.transparent),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w600,
                    color: OttoColors.textPrimary)),
            const SizedBox(height: 3),
            Text(subtitle,
                style: OttoTypography.inter(
                    size: 11, color: OttoColors.textSecondary)),
          ]),
        ),
      );

  Widget _buildActiveTab(bool isDark) {
    final authState = ref.watch(authStateProvider);
    final workspace = ref.watch(workspaceProvider);
    final llmState = ref.watch(llmSelectorProvider);
    ref.watch(appUpdateProvider);

    if (_section == 1) return _buildAccountSection(authState.session != null);
    if (_section == 2) return _buildDaemonSection();
    switch (_selectedTab) {
      case 0:
        final userName = (authState.session?.fullName.isNotEmpty ?? false)
            ? authState.session!.fullName
            : (workspace.githubUser ?? 'Local user');
        final initial = userName.isNotEmpty ? userName[0].toUpperCase() : 'O';
        final ghHandle = _connectedGithubUser?['login']?.toString() ??
            workspace.githubUser ??
            'Not connected';
        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Preferences',
                  style: OttoTypography.inter(
                      size: 24,
                      weight: FontWeight.w600,
                      letterSpacing: -0.6,
                      color: OttoColors.textPrimary)),
              const SizedBox(height: 4),
              Text('Manage Otto on this device',
                  style: OttoTypography.inter(
                      size: 13, color: OttoColors.textSecondary)),
              const SizedBox(height: 20),
              for (final item in const [
                ('Theme', 'Change Otto’s appearance', Icons.palette_outlined),
                (
                  'Accessibility',
                  'Review display and input options',
                  Icons.accessibility_new_outlined
                ),
                (
                  'Keyboard shortcuts',
                  'See the available commands',
                  Icons.keyboard_outlined
                ),
                (
                  'Notifications',
                  'Choose which updates Otto shows',
                  Icons.notifications_none_outlined
                ),
              ]) ...[
                desk.Fold(
                    title: Text(item.$1),
                    subtitle: Text(item.$2),
                    children: [
                      if (item.$1 == 'Theme')
                        desk.ChoiceMenu(
                            value: ref.watch(appThemeModeProvider).name,
                            entries: [
                              for (final mode in ThemeMode.values)
                                (
                                  id: mode.name,
                                  label: mode.name,
                                  icon: Icons.contrast_rounded
                                )
                            ],
                            onSelected: (id) async {
                              final state =
                                  ref.read(appThemeModeProvider.notifier);
                              try {
                                await ref
                                    .read(secureStorageProvider)
                                    .write(DeviceSetting.theme.key, id);
                                if (state.mounted)
                                  state.state = ThemeMode.values.byName(id);
                              } catch (_) {
                                if (mounted)
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content:
                                              Text('Could not save theme.')));
                              }
                            })
                      else
                        DeviceOptions(switch (item.$1) {
                          'Accessibility' => 'accessibility',
                          'Notifications' => 'notifications',
                          _ => 'shortcuts'
                        })
                    ]),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              // Account Identity Block
              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  color: OttoColors.surface,
                  borderRadius: BorderRadius.circular(OttoRadii.card),
                  border: Border.all(color: OttoColors.border, width: 1),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: const BoxDecoration(
                            color: OttoColors.avatarBlue,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            initial,
                            style: OttoTypography.inter(
                              size: 13,
                              weight: FontWeight.w600,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$userName · Clerk session active',
                                style: OttoTypography.inter(
                                  size: 13,
                                  weight: FontWeight.w600,
                                  color: OttoColors.textPrimary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'GitHub connected · @$ghHandle',
                                style: OttoTypography.inter(
                                  size: 12,
                                  color: OttoColors.statusGreen,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const ClerkSignInScreen()),
                      ),
                      borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 5),
                        decoration: BoxDecoration(
                          color: OttoColors.buttonBg,
                          borderRadius:
                              BorderRadius.circular(OttoRadii.buttonMd),
                          border: Border.all(
                              color: OttoColors.borderInput, width: 1),
                        ),
                        child: Text(
                          'Manage account',
                          style: OttoTypography.inter(
                            size: 13,
                            weight: FontWeight.w600,
                            color: OttoColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              // LLM Gateway Card
              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  color: OttoColors.surface,
                  borderRadius: BorderRadius.circular(OttoRadii.card),
                  border: Border.all(color: OttoColors.border, width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'LLM Gateway (Optional AI Refinement)',
                      style: OttoTypography.inter(
                        size: 16,
                        weight: FontWeight.w600,
                        letterSpacing: -0.1,
                        color: OttoColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _gatewayProviderCard(
                      title: llmState.selectedProvider.name,
                      subtitle: llmState.selectedProvider.modelId,
                      badge: 'Selected',
                      badgeColor: OttoColors.accentCyan,
                      selected: true,
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => setState(() => _selectedTab = 3),
                      child: const Text('Manage AI connections'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              // Deterministic Guardrails Card
              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  color: OttoColors.surface,
                  borderRadius: BorderRadius.circular(OttoRadii.card),
                  border: Border.all(color: OttoColors.border, width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Deterministic Guardrails (\$0 Token Cost)',
                      style: OttoTypography.inter(
                        size: 16,
                        weight: FontWeight.w600,
                        letterSpacing: -0.1,
                        color: OttoColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _guardrailMetricCard(
                            'Max LOC per commit',
                            '${_maxLoc.toInt()}',
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _guardrailMetricCard(
                            'Max files per commit',
                            '$_maxFiles',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      case 1:
        return GuardrailsTab(
          maxLoc: _maxLoc,
          maxFiles: _maxFiles,
          enforceConventional: _enforceConventional,
          isDark: isDark,
          isSaving: _isSavingGuardrails,
          isSaved: _guardrailsSaved,
          saveError: _guardrailSaveError,
          onMaxLocChanged: (val) => setState(() {
            _maxLoc = val;
            _guardrailsSaved = false;
            _guardrailSaveError = null;
          }),
          onMaxFilesChanged: (val) => setState(() {
            _maxFiles = val;
            _guardrailsSaved = false;
            _guardrailSaveError = null;
          }),
          onEnforceConventionalChanged: (val) => setState(() {
            _enforceConventional = val;
            _guardrailsSaved = false;
            _guardrailSaveError = null;
          }),
          onSave: _saveGuardrailSettings,
        );
      case 2:
        return GithubSettingsTab(
          connectedUser: _connectedGithubUser,
          patController: _patController,
          obscurePat: _obscurePat,
          isConnecting: _isConnectingGithub,
          errorMessage: _githubError,
          isDark: isDark,
          onToggleObscure: () => setState(() => _obscurePat = !_obscurePat),
          onConnectPat: () => _connectGithub(method: 'pat'),
          onDetectCli: () => _connectGithub(method: 'gh_cli'),
          onDisconnect: _disconnectGithub,
        );
      case 3:
      default:
        return AiModelsTab(
          architectureMode: _llmArchitectureMode,
          onModeChanged: _setLlmArchitectureMode,
          isSaving: _isSavingLlm,
          isLoadingProviders: _isLoadingLlmProviders,
          localClis: _localClis,
          statusMessage: _llmStatusMessage,
          isDark: isDark,
          geminiKeyController: _geminiKeyController,
          openaiKeyController: _openaiKeyController,
          anthropicKeyController: _anthropicKeyController,
          openrouterKeyController: _openrouterKeyController,
          ollamaUrlController: _ollamaUrlController,
          ollamaModelController: _ollamaModelController,
          onTestConnection: _testLlmConnection,
          onConfigureProvider: _configureLlmProvider,
        );
    }
  }

  Widget _buildAccountSection(bool signedIn) {
    final session = ref.watch(authStateProvider).session;
    final userName = session?.fullName.isNotEmpty == true
        ? session!.fullName
        : 'Otto account';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 34, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(signedIn ? 'Account profile' : 'Signed out',
            style: OttoTypography.inter(
                size: 24,
                weight: FontWeight.w600,
                letterSpacing: -0.6,
                color: OttoColors.textPrimary)),
        const SizedBox(height: 8),
        Text(
            signedIn
                ? 'Signed in to Otto'
                : 'Sign in to access account settings',
            style: OttoTypography.inter(
                size: 13, color: OttoColors.textSecondary)),
        if (signedIn) ...[
          const SizedBox(height: 24),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: OttoColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: OttoColors.border)),
            child: Row(children: [
              CircleAvatar(
                  radius: 18,
                  backgroundColor: OttoColors.avatarBlue,
                  child: Text(userName.characters.first.toUpperCase(),
                      style: OttoTypography.inter(
                          size: 14,
                          weight: FontWeight.w600,
                          color: OttoColors.textPrimary))),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(userName,
                        style: OttoTypography.inter(
                            size: 13,
                            weight: FontWeight.w600,
                            color: OttoColors.textPrimary)),
                    const SizedBox(height: 3),
                    Text(session!.email,
                        style: OttoTypography.inter(
                            size: 12, color: OttoColors.textSecondary)),
                  ])),
            ]),
          ),
          const SizedBox(height: 12),
          _accountDetailRow(
              'GitHub',
              session.isGithubConnected
                  ? 'Connected · @${session.githubUsername ?? 'connected'}'
                  : 'Not connected'),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: signedIn
              ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const ClerkSignInScreen()))
              : () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const ClerkSignInScreen())),
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF60CDFF),
              foregroundColor: const Color(0xFF17232A),
              minimumSize: Size(signedIn ? 125 : 76, 36),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6))),
          child: Text(signedIn ? 'Manage account' : 'Sign in',
              style: OttoTypography.inter(
                  size: 12,
                  weight: FontWeight.w600,
                  color: const Color(0xFF17232A))),
        ),
        const SizedBox(height: 20),
        TextButton(
            onPressed: () => setState(() {
                  _section = 0;
                  _selectedTab = 2;
                }),
            child: const Text('GitHub connection settings')),
      ]),
    );
  }

  Widget _accountDetailRow(String label, String value) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
            color: OttoColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: OttoColors.border)),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: OttoTypography.inter(
                      size: 12, color: OttoColors.textSecondary))),
          Text(value,
              style: OttoTypography.inter(
                  size: 12,
                  weight: FontWeight.w500,
                  color: OttoColors.textPrimary)),
        ]),
      );

  Future<void> _refreshDaemonStatus() async {
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        widget.daemonHealthCheck == null) {
      // Widget tests should not probe a developer's local daemon.
      return;
    }
    if (mounted) setState(() => _isCheckingDaemon = true);
    try {
      final check =
          widget.daemonHealthCheck ?? DaemonSupervisor.instance.isHealthy;
      final connected = await check();
      if (mounted) setState(() => _daemonConnected = connected);
    } catch (_) {
      if (mounted) setState(() => _daemonConnected = false);
    } finally {
      if (mounted) setState(() => _isCheckingDaemon = false);
    }
  }

  Future<void> _restartOrReconnectDaemon() async {
    if (_isRestartingDaemon) return;
    if (_daemonConnected == true) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: OttoColors.surface,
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
    setState(() => _isRestartingDaemon = true);
    try {
      final restart =
          widget.daemonRestart ?? DaemonSupervisor.instance.restartDaemon;
      final connected = await restart();
      if (mounted) {
        setState(() => _daemonConnected = connected);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(connected
              ? 'Otto daemon is running.'
              : 'Could not connect to the Otto daemon.'),
        ));
      }
    } catch (error) {
      if (mounted) {
        setState(() => _daemonConnected = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Daemon restart failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _isRestartingDaemon = false);
    }
  }

  Widget _buildDaemonSection() {
    final update = ref.watch(appUpdateProvider);
    final connected = _daemonConnected;
    final status = _isCheckingDaemon
        ? 'Checking connection…'
        : connected == true
            ? 'Running on this computer'
            : connected == false
                ? 'Disconnected from this computer'
                : 'Status not checked';
    final statusColor =
        connected == true ? OttoColors.statusGreen : OttoColors.textSecondary;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 34, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Local daemon',
            style: OttoTypography.inter(
                size: 24,
                weight: FontWeight.w600,
                letterSpacing: -0.6,
                color: OttoColors.textPrimary)),
        const SizedBox(height: 8),
        Text(status, style: OttoTypography.inter(size: 13, color: statusColor)),
        const SizedBox(height: 18),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: OttoColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: OttoColors.border)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _accountDetailRow(
                          'Connection',
                          connected == true
                              ? 'Connected'
                              : connected == false
                                  ? 'Disconnected'
                                  : 'Unknown'),
                      const SizedBox(height: 8),
                      _accountDetailRow('Version', update.currentVersion),
                      if (update.error != null) ...[
                        const SizedBox(height: 8),
                        Text(update.error!,
                            style: OttoTypography.inter(
                                size: 12, color: const Color(0xFFFF6B6B))),
                      ],
                    ])),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(spacing: 10, runSpacing: 10, children: [
          FilledButton(
            onPressed: _isCheckingDaemon ? null : _refreshDaemonStatus,
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF60CDFF),
                foregroundColor: const Color(0xFF17232A)),
            child: const Text('View daemon status'),
          ),
          OutlinedButton(
            onPressed: _isRestartingDaemon ? null : _restartOrReconnectDaemon,
            child: Text(_isRestartingDaemon
                ? 'Connecting…'
                : connected == true
                    ? 'Restart daemon'
                    : 'Retry connection'),
          ),
          OutlinedButton(
            onPressed: update.phase == AppUpdatePhase.checking
                ? null
                : () => ref.read(appUpdateProvider.notifier).checkForUpdates(),
            child: Text(update.phase == AppUpdatePhase.checking
                ? 'Checking for updates…'
                : 'Check for updates'),
          ),
        ]),
        const SizedBox(height: 12),
        if (update.phase == AppUpdatePhase.ready &&
            update.latestVersion != null)
          Text('Update available · ${update.latestVersion}',
              style:
                  OttoTypography.inter(size: 12, color: OttoColors.statusGreen))
        else if (update.phase == AppUpdatePhase.error && update.error != null)
          Text(update.error!,
              style: OttoTypography.inter(
                  size: 12, color: const Color(0xFFFF6B6B)))
        else if (update.phase == AppUpdatePhase.idle &&
            update.latestVersion != null)
          Text('Otto is up to date · ${update.currentVersion}',
              style: OttoTypography.inter(
                  size: 12, color: OttoColors.textSecondary)),
      ]),
    );
  }

  Widget _gatewayProviderCard({
    required String title,
    required String subtitle,
    required String badge,
    required Color badgeColor,
    required bool selected,
  }) =>
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: OttoColors.mainBg,
          borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
          border: Border.all(
            color: selected ? OttoColors.accentCyan : OttoColors.border,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: OttoTypography.inter(
                      size: 13,
                      weight: FontWeight.w600,
                      color: OttoColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: OttoTypography.mono(
                      size: 11.5,
                      color: OttoColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              badge,
              style: OttoTypography.inter(
                size: 12,
                weight: selected ? FontWeight.w600 : FontWeight.w400,
                color: badgeColor,
              ),
            ),
          ],
        ),
      );

  Widget _guardrailMetricCard(String label, String value) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: OttoColors.mainBg,
          borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
          border: Border.all(color: OttoColors.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: OttoTypography.inter(
                size: 12,
                weight: FontWeight.w600,
                color: OttoColors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: OttoTypography.inter(
                size: 20,
                weight: FontWeight.w600,
                letterSpacing: -0.2,
                color: OttoColors.textPrimary,
              ),
            ),
          ],
        ),
      );
}
