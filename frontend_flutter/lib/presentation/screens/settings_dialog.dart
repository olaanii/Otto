import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/api_endpoints.dart';
import '../../domain/models/guardrail_policy.dart';
import '../platform/windows/windows_fluent_theme.dart';
import '../providers/auth_state_provider.dart';
import '../providers/llm_selector_provider.dart';
import '../providers/workspace_provider.dart';
import '../widgets/settings/ai_models_tab.dart';
import '../widgets/settings/antigravity_identity_tab.dart';
import '../widgets/settings/github_settings_tab.dart';
import '../widgets/settings/guardrails_tab.dart';
import '../widgets/settings/settings_components.dart';
import 'clerk_sign_in_screen.dart';

/// Settings & Integrations modal redesigned to match Figma nodes 242:150..242:385.
class SettingsDialog extends ConsumerStatefulWidget {
  const SettingsDialog({super.key});

  @override
  ConsumerState<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  int _selectedTab = 0;

  // Guardrails
  late double _maxLoc;
  late int _maxFiles;
  late bool _enforceConventional;

  // GitHub
  final _patController = TextEditingController();
  bool _obscurePat = true;
  bool _isConnectingGithub = false;
  String? _githubError;
  Map<String, dynamic>? _connectedGithubUser;

  // Google Antigravity & Clerk
  Map<String, dynamic>? _antigravityData;
  bool _isSyncingAntigravity = false;

  // LLM Providers
  int _llmArchitectureMode = 0; // 0 = Local CLI Subscriptions ($0 Cost), 1 = Bring Your Own Key (BYOK)
  bool _isLoadingLlmProviders = true;
  List<Map<String, dynamic>> _localClis = const [];
  List<Map<String, dynamic>> _providers = const [];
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
    'LLM Providers & BYOK',
    'Atomic Guardrails',
    'GitHub & Clerk Auth',
    'Daemon (:3000)',
  ];

  @override
  void initState() {
    super.initState();
    final policy = ref.read(workspaceProvider).guardrailPolicy;
    _maxLoc = policy.maxLocPerCommit.toDouble();
    _maxFiles = policy.maxFilesPerCommit;
    _enforceConventional = policy.enforceConventionalCommits;

    _fetchAntigravityStatus();
    _fetchGithubStatus();
    _fetchLlmProviders();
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

  Future<void> _fetchAntigravityStatus() async {
    try {
      final resp = await ref
          .read(apiClientProvider)
          .get<Map<String, dynamic>>(ApiEndpoints.antigravityStatus);
      if (mounted && resp.data?['ok'] == true) {
        setState(() => _antigravityData = resp.data);
      }
    } catch (_) {}
  }

  Future<void> _syncAntigravitySubscription() async {
    setState(() => _isSyncingAntigravity = true);
    try {
      await _fetchAntigravityStatus();
      await ref.read(authStateProvider.notifier).checkActiveSession();
      await ref.read(llmSelectorProvider.notifier).loadProviders();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Google Antigravity subscription synced successfully.'),
            backgroundColor: Color(0xFF2E7D32),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncingAntigravity = false);
    }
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
      final resp = await client.get<Map<String, dynamic>>(ApiEndpoints.providers);
      final data = resp.data;
      if (data != null && (data['ok'] == true || data['localClis'] != null || data['providers'] != null)) {
        final rawClis = data['localClis'] as List<dynamic>? ?? const [];
        final rawProviders = data['providers'] as List<dynamic>? ?? const [];
        if (mounted) {
          setState(() {
            _localClis = rawClis
                .whereType<Map<dynamic, dynamic>>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            _providers = rawProviders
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

  Map<String, dynamic>? _findLocalCli(String id) {
    for (final cli in _localClis) {
      if (cli['id']?.toString() == id) return cli;
    }
    return null;
  }

  Map<String, dynamic>? _findProvider(String id) {
    for (final prov in _providers) {
      if (prov['id']?.toString() == id) return prov;
    }
    return null;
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

  void _saveGuardrailSettings() {
    final updatedPolicy = GuardrailPolicy(
      maxLocPerCommit: _maxLoc.toInt(),
      maxFilesPerCommit: _maxFiles,
      enforceConventionalCommits: _enforceConventional,
    );
    ref.read(workspaceProvider.notifier).updateGuardrailPolicy(updatedPolicy);
    Navigator.of(context).pop();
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
      width: MediaQuery.sizeOf(context).width < 700 ? 140 : 260,
      padding: const EdgeInsets.fromLTRB(12, 12, 13, 12),
      decoration: const BoxDecoration(
        color: OttoColors.windowBg,
        border: Border(right: BorderSide(color: OttoColors.border, width: 1)),
      ),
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
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              'Preferences',
              style: OttoTypography.inter(
                size: 12,
                weight: FontWeight.w600,
                color: OttoColors.textSecondary,
              ),
            ),
          ),
          for (var i = 0; i < _tabs.length; i++) ...[
            InkWell(
              onTap: () => setState(() => _selectedTab = i),
              borderRadius: BorderRadius.circular(OttoRadii.chip),
              child: Container(
                width: 235,
                padding: EdgeInsets.all(_selectedTab == i ? 9 : 8),
                decoration: BoxDecoration(
                  color: _selectedTab == i
                      ? OttoColors.selectedSlice
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(OttoRadii.chip),
                  border: _selectedTab == i
                      ? Border.all(color: OttoColors.border, width: 1)
                      : null,
                ),
                child: Text(
                  _tabs[i],
                  style: OttoTypography.inter(
                    size: 13,
                    weight:
                        _selectedTab == i ? FontWeight.w600 : FontWeight.w400,
                    color: _selectedTab == i
                        ? OttoColors.textPrimary
                        : OttoColors.textSecondary,
                  ),
                ),
              ),
            ),
            if (i < _tabs.length - 1) const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveTab(bool isDark) {
    final authState = ref.watch(authStateProvider);
    final workspace = ref.watch(workspaceProvider);
    final llmState = ref.watch(llmSelectorProvider);

    switch (_selectedTab) {
      case 0:
        final userName = (authState.session?.fullName.isNotEmpty ?? false)
            ? authState.session!.fullName
            : (workspace.githubUser ?? 'olani');
        final initial = userName.isNotEmpty ? userName[0].toUpperCase() : 'O';
        final ghHandle = _connectedGithubUser?['login']?.toString() ??
            workspace.githubUser ??
            'olani-dev';
        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                      title: 'Anthropic · ${llmState.selectedProvider.name} (BYOK)',
                      subtitle: 'sk-ant-••••••••••••49a1',
                      badge: 'Default',
                      badgeColor: OttoColors.accentCyan,
                      selected: true,
                    ),
                    const SizedBox(height: 12),
                    _gatewayProviderCard(
                      title: 'Ollama · Local Model',
                      subtitle:
                          '${_ollamaUrlController.text} · qwen2.5-coder:14b',
                      badge: 'Ready',
                      badgeColor: OttoColors.statusGreen,
                      selected: false,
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
          onMaxLocChanged: (val) => setState(() => _maxLoc = val),
          onMaxFilesChanged: (val) => setState(() => _maxFiles = val),
          onEnforceConventionalChanged: (val) =>
              setState(() => _enforceConventional = val),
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
          onModeChanged: (mode) => setState(() => _llmArchitectureMode = mode),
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
