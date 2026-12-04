import 'package:flutter/material.dart';
import 'settings_components.dart';

/// Renders the Dual-engine AI architecture tab (Figma node 242:221).
class AiModelsTab extends StatelessWidget {
  final int architectureMode; // 0 = Local CLI, 1 = BYOK
  final ValueChanged<int> onModeChanged;
  final bool isSaving;
  final bool isLoadingProviders;
  final List<Map<String, dynamic>> localClis;
  final String? statusMessage;
  final bool isDark;
  final TextEditingController geminiKeyController;
  final TextEditingController openaiKeyController;
  final TextEditingController anthropicKeyController;
  final TextEditingController openrouterKeyController;
  final TextEditingController ollamaUrlController;
  final TextEditingController ollamaModelController;
  final void Function({
    required String mode,
    required String providerId,
    String? apiKey,
    String? baseUrl,
  }) onTestConnection;
  final void Function(
    String providerId,
    String key, {
    String? baseUrl,
    String? model,
  }) onConfigureProvider;

  const AiModelsTab({
    super.key,
    required this.architectureMode,
    required this.onModeChanged,
    required this.isSaving,
    this.isLoadingProviders = false,
    this.localClis = const [],
    required this.statusMessage,
    required this.isDark,
    required this.geminiKeyController,
    required this.openaiKeyController,
    required this.anthropicKeyController,
    required this.openrouterKeyController,
    required this.ollamaUrlController,
    required this.ollamaModelController,
    required this.onTestConnection,
    required this.onConfigureProvider,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette(isDark);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeader(
            title: 'Dual-engine AI architecture',
            subtitle:
                'Use your flat-rate coding subscriptions through local CLIs (\$0 token fees), or bring your own API key for pay-as-you-go providers.',
            palette: palette,
          ),
          const SizedBox(height: 16),
          _EngineSwitch(
            selectedMode: architectureMode,
            onChanged: onModeChanged,
            palette: palette,
          ),
          const SizedBox(height: 16),
          if (architectureMode == 0) ...[
            _buildCliCard(
              cliId: 'antigravity',
              icon: Icons.auto_awesome,
              title: 'Google Antigravity (Google AI Pro plan)',
              notInstalledHint: 'agy CLI not found on PATH',
              description:
                  'Direct local process wrapper (agy) with an authenticated Google AI Pro plan.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Test CLI',
                  onPressed: isSaving
                      ? null
                      : () => onTestConnection(mode: 'cli', providerId: 'antigravity'),
                  palette: palette,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildCliCard(
              cliId: 'claude',
              icon: Icons.terminal_rounded,
              title: 'Claude Code CLI (Claude Pro / Team)',
              notInstalledHint: 'install the claude CLI to enable',
              description:
                  'Runs Claude Code in headless, non-interactive mode using your local subscription.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Test CLI',
                  onPressed: isSaving
                      ? null
                      : () => onTestConnection(mode: 'cli', providerId: 'claude'),
                  palette: palette,
                ),
                SettingsDefaultButton(
                  label: 'Activate',
                  onPressed: isSaving
                      ? null
                      : () => onConfigureProvider('claude_cli', 'subscription'),
                  palette: palette,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildCliCard(
              cliId: 'codex',
              icon: Icons.memory_rounded,
              title: 'OpenAI Codex CLI',
              notInstalledHint: 'optional wrapper (npm i -g @openai/codex)',
              description: 'Runs the OpenAI Codex CLI using your local subscription.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Test CLI',
                  onPressed: isSaving
                      ? null
                      : () => onTestConnection(mode: 'cli', providerId: 'codex'),
                  palette: palette,
                ),
              ],
            ),
          ] else ...[
            _ByokCard(
              title: 'Google AI Studio (Gemini Free Tier)',
              hint: 'AIzaSy...',
              controller: geminiKeyController,
              isSaving: isSaving,
              palette: palette,
              onTest: () => onTestConnection(
                mode: 'byok',
                providerId: 'gemini',
                apiKey: geminiKeyController.text.trim(),
              ),
              onSave: () =>
                  onConfigureProvider('gemini', geminiKeyController.text.trim()),
            ),
            const SizedBox(height: 12),
            _ByokCard(
              title: 'OpenAI (GPT-4o / O3-Mini)',
              hint: 'sk-...',
              controller: openaiKeyController,
              isSaving: isSaving,
              palette: palette,
              onTest: () => onTestConnection(
                mode: 'byok',
                providerId: 'openai',
                apiKey: openaiKeyController.text.trim(),
              ),
              onSave: () =>
                  onConfigureProvider('openai', openaiKeyController.text.trim()),
            ),
            const SizedBox(height: 12),
            _ByokCard(
              title: 'Anthropic Claude (Pay-As-You-Go API)',
              hint: 'sk-ant-...',
              controller: anthropicKeyController,
              isSaving: isSaving,
              palette: palette,
              onTest: () => onTestConnection(
                mode: 'byok',
                providerId: 'anthropic',
                apiKey: anthropicKeyController.text.trim(),
              ),
              onSave: () => onConfigureProvider(
                'anthropic',
                anthropicKeyController.text.trim(),
              ),
            ),
            const SizedBox(height: 12),
            _ByokCard(
              title: 'OpenRouter (Unified Multi-Model API)',
              hint: 'sk-or-...',
              controller: openrouterKeyController,
              isSaving: isSaving,
              palette: palette,
              onTest: () => onTestConnection(
                mode: 'byok',
                providerId: 'openrouter',
                apiKey: openrouterKeyController.text.trim(),
              ),
              onSave: () => onConfigureProvider(
                'openrouter',
                openrouterKeyController.text.trim(),
              ),
            ),
            const SizedBox(height: 12),
            SettingsCard(
              padding: const EdgeInsets.all(14),
              palette: palette,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Local Ollama Endpoint (100% Free / Offline)',
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SettingsTextField(
                    controller: ollamaUrlController,
                    hintText: 'http://localhost:11434',
                    height: 36,
                    palette: palette,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SettingsTextField(
                          controller: ollamaModelController,
                          hintText: 'llama3:latest',
                          height: 36,
                          palette: palette,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SettingsDefaultButton(
                        label: 'Test',
                        onPressed: isSaving
                            ? null
                            : () => onTestConnection(
                                  mode: 'byok',
                                  providerId: 'ollama',
                                  baseUrl: ollamaUrlController.text.trim(),
                                ),
                        palette: palette,
                      ),
                      const SizedBox(width: 8),
                      SettingsPrimaryButton(
                        label: 'Save Ollama',
                        onPressed: isSaving
                            ? null
                            : () => onConfigureProvider(
                                  'ollama',
                                  'local',
                                  baseUrl: ollamaUrlController.text.trim(),
                                  model: ollamaModelController.text.trim(),
                                ),
                        palette: palette,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (statusMessage != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: palette.recessedSurface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: palette.border),
              ),
              child: Text(
                statusMessage!,
                style: TextStyle(fontSize: 12, color: palette.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
  Widget _buildCliCard({
    required String cliId,
    required IconData icon,
    required String title,
    required String notInstalledHint,
    required String description,
    required List<Widget> actions,
    required SettingsPalette palette,
  }) {
    Map<String, dynamic>? cli;
    for (final item in localClis) {
      if (item['id']?.toString() == cliId) {
        cli = item;
        break;
      }
    }
    final installed = cli?['installed'] == true;
    final version = cli?['version']?.toString().trim() ?? '';
    final binaryPath = cli?['binaryPath']?.toString().trim() ?? '';

    final String statusText;
    if (isLoadingProviders && cli == null) {
      statusText = 'Status: Checking local CLI...';
    } else if (installed) {
      final verPart = version.isNotEmpty ? ' ($version)' : '';
      final pathPart = binaryPath.isNotEmpty ? ' • $binaryPath' : '';
      statusText = 'Status: Installed$verPart$pathPart';
    } else {
      statusText = 'Status: Not installed · $notInstalledHint';
    }

    return _CliCard(
      icon: icon,
      title: title,
      statusText: statusText,
      isInstalled: installed,
      description: description,
      actions: actions,
      palette: palette,
    );
  }
}

class _EngineSwitch extends StatelessWidget {
  final int selectedMode;
  final ValueChanged<int> onChanged;
  final SettingsPalette palette;

  const _EngineSwitch({
    required this.selectedMode,
    required this.onChanged,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.recessedSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _segment(0, 'Local CLI subscriptions (\$0 cost)'),
            const SizedBox(width: 2),
            _segment(1, 'Bring your own key (BYOK)'),
          ],
        ),
      ),
    );
  }

  Widget _segment(int index, String label) {
    final active = selectedMode == index;
    return InkWell(
      onTap: () => onChanged(index),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: active ? palette.border : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              Icon(Icons.check_rounded, size: 14, color: palette.accent),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                color: active ? palette.textPrimary : palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CliCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String statusText;
  final bool isInstalled;
  final String description;
  final List<Widget> actions;
  final SettingsPalette palette;

  const _CliCard({
    required this.icon,
    required this.title,
    required this.statusText,
    this.isInstalled = false,
    required this.description,
    required this.actions,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      padding: const EdgeInsets.all(14),
      palette: palette,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.buttonDefaultBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: palette.textSecondary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: isInstalled
                            ? palette.statusReady
                            : palette.textTertiary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        statusText,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ),
    );
  }
}

class _ByokCard extends StatelessWidget {
  final String title;
  final String hint;
  final TextEditingController controller;
  final bool isSaving;
  final VoidCallback onTest;
  final VoidCallback onSave;
  final SettingsPalette palette;

  const _ByokCard({
    required this.title,
    required this.hint,
    required this.controller,
    required this.isSaving,
    required this.onTest,
    required this.onSave,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      padding: const EdgeInsets.all(14),
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.w500,
              fontSize: 13,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SettingsTextField(
                  controller: controller,
                  hintText: hint,
                  obscureText: true,
                  height: 36,
                  palette: palette,
                ),
              ),
              const SizedBox(width: 8),
              SettingsDefaultButton(
                label: 'Test',
                onPressed: isSaving ? null : onTest,
                palette: palette,
              ),
              const SizedBox(width: 8),
              SettingsPrimaryButton(
                label: 'Save',
                onPressed: isSaving ? null : onSave,
                palette: palette,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
