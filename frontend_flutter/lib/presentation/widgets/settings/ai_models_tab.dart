import 'package:flutter/material.dart';
import 'settings_components.dart';

/// Renders the AI connections tab (Figma node 242:221).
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
            title: 'AI connections',
            subtitle:
                'Use your own API key or a signed-in local CLI. Your provider’s limits and charges apply.',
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
              icon: Icons.hub_outlined,
              title: 'Google Antigravity CLI',
              notInstalledHint: 'agy CLI not found on PATH',
              description:
                  'Uses your signed-in local agy CLI for chat and planning. Your Google account limits apply.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Check version',
                  onPressed: isSaving
                      ? null
                      : () => onTestConnection(
                          mode: 'cli', providerId: 'antigravity'),
                  palette: palette,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildCliCard(
              cliId: 'claude',
              icon: Icons.terminal_rounded,
              title: 'Claude Code CLI',
              notInstalledHint: 'install the claude CLI to enable',
              description:
                  'Uses your signed-in Claude Code CLI for chat and planning. Your Claude account limits apply.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Check version',
                  onPressed: isSaving
                      ? null
                      : () =>
                          onTestConnection(mode: 'cli', providerId: 'claude'),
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
              description:
                  'Sign in to Codex with ChatGPT, then select ChatGPT via Codex in Agent chat.',
              palette: palette,
              actions: [
                SettingsDefaultButton(
                  label: 'Check version',
                  onPressed: isSaving
                      ? null
                      : () =>
                          onTestConnection(mode: 'cli', providerId: 'codex'),
                  palette: palette,
                ),
              ],
            ),
          ] else ...[
            _ByokCard(
              title: 'Google AI Studio (Gemini)',
              hint: 'AIzaSy...',
              controller: geminiKeyController,
              isSaving: isSaving,
              palette: palette,
              onTest: () => onTestConnection(
                mode: 'byok',
                providerId: 'gemini',
                apiKey: geminiKeyController.text.trim(),
              ),
              onSave: () => onConfigureProvider(
                  'gemini', geminiKeyController.text.trim()),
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
              onSave: () => onConfigureProvider(
                  'openai', openaiKeyController.text.trim()),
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
                    'Local Ollama endpoint',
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
                  LayoutBuilder(builder: (context, constraints) {
                    final model = SettingsTextField(
                      controller: ollamaModelController,
                      hintText: 'llama3:latest',
                      height: 36,
                      palette: palette,
                    );
                    final test = SettingsDefaultButton(
                      label: 'Test',
                      onPressed: isSaving
                          ? null
                          : () => onTestConnection(
                                mode: 'byok',
                                providerId: 'ollama',
                                baseUrl: ollamaUrlController.text.trim(),
                              ),
                      palette: palette,
                    );
                    final save = SettingsPrimaryButton(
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
                    );
                    if (constraints.maxWidth < 520) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          model,
                          const SizedBox(height: 8),
                          Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [test, save]),
                        ],
                      );
                    }
                    return Row(children: [
                      Expanded(child: model),
                      const SizedBox(width: 8),
                      test,
                      const SizedBox(width: 8),
                      save,
                    ]);
                  }),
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
      child: LayoutBuilder(builder: (context, constraints) {
        if (constraints.maxWidth < 900) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _segment(0, 'Local CLI subscriptions', compact: true),
              const SizedBox(height: 2),
              _segment(1, 'Bring your own key (BYOK)', compact: true),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _segment(0, 'Local CLI subscriptions'),
            const SizedBox(width: 2),
            _segment(1, 'Bring your own key (BYOK)'),
          ],
        );
      }),
    );
  }

  Widget _segment(int index, String label, {bool compact = false}) {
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
            if (compact)
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                    color: active ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              )
            else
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
      child: LayoutBuilder(builder: (context, constraints) {
        final iconBox = Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: palette.buttonDefaultBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: palette.textSecondary),
        );
        final status = Row(children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: isInstalled ? palette.statusReady : palette.textTertiary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(statusText,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: palette.textSecondary)),
          ),
        ]);
        final descriptionText = Text(
          description,
          style:
              TextStyle(fontSize: 12, height: 1.4, color: palette.textTertiary),
        );
        final details = Column(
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
            status,
            const SizedBox(height: 3),
            descriptionText,
          ],
        );
        final actionWrap = Wrap(spacing: 8, runSpacing: 8, children: actions);
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                iconBox,
                const SizedBox(width: 10),
                Expanded(
                    child: Text(title,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: palette.textPrimary))),
              ]),
              const SizedBox(height: 8),
              status,
              const SizedBox(height: 3),
              descriptionText,
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight, child: actionWrap),
            ],
          );
        }
        return Row(children: [
          iconBox,
          const SizedBox(width: 14),
          Expanded(child: details),
          const SizedBox(width: 14),
          actionWrap,
        ]);
      }),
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
      child: LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 520;
        final field = SettingsTextField(
          controller: controller,
          hintText: hint,
          obscureText: true,
          height: 36,
          palette: palette,
        );
        final test = SettingsDefaultButton(
          label: 'Test',
          onPressed: isSaving ? null : onTest,
          palette: palette,
        );
        final save = SettingsPrimaryButton(
          label: 'Save',
          onPressed: isSaving ? null : onSave,
          palette: palette,
        );
        return Column(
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
            if (compact) ...[
              field,
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [test, save]),
            ] else
              Row(children: [
                Expanded(child: field),
                const SizedBox(width: 8),
                test,
                const SizedBox(width: 8),
                save,
              ]),
          ],
        );
      }),
    );
  }
}
