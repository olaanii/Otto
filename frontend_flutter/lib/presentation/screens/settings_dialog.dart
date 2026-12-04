import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/api_endpoints.dart';
import '../../domain/models/guardrail_policy.dart';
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
    (icon: Icons.shield_outlined, label: 'Antigravity Identity'),
    (icon: Icons.memory_rounded, label: 'AI Models'),
    (icon: Icons.account_tree_outlined, label: 'GitHub'),
    (icon: Icons.verified_user_outlined, label: 'Guardrails'),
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
    final palette = SettingsPalette(isDark);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 620),
        child: Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(palette),
              _buildTabStrip(palette),
              Divider(height: 1, thickness: 1, color: palette.border),
              Expanded(child: _buildActiveTab(isDark)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(SettingsPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Row(
        children: [
          Icon(Icons.tune_rounded, size: 20, color: palette.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Settings & Integrations',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: Tooltip(
              message: 'Close',
              child: Material(
                color: palette.cardBg,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  borderRadius: BorderRadius.circular(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabStrip(SettingsPalette palette) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: List.generate(_tabs.length, (index) {
          final tab = _tabs[index];
          final active = _selectedTab == index;
          return Padding(
            padding: EdgeInsets.only(right: index < _tabs.length - 1 ? 4 : 0),
            child: InkWell(
              onTap: () => setState(() => _selectedTab = index),
              borderRadius: BorderRadius.circular(6),
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            tab.icon,
                            size: 16,
                            color: active
                                ? palette.accent
                                : palette.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tab.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  active ? FontWeight.w500 : FontWeight.w400,
                              color: active
                                  ? palette.textPrimary
                                  : palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      height: 2,
                      decoration: BoxDecoration(
                        color: active ? palette.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildActiveTab(bool isDark) {
    switch (_selectedTab) {
      case 0:
        final authState = ref.watch(authStateProvider);
        return AntigravityIdentityTab(
          user: authState.session,
          isConnected: authState.isAuthenticated ||
              (_antigravityData?['connected'] == true),
          antigravityData: _antigravityData,
          isSyncing: _isSyncingAntigravity,
          onSync: _syncAntigravitySubscription,
          onReauthenticate: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ClerkSignInScreen()),
          ),
          isDark: isDark,
        );
      case 1:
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
    }
  }
}
