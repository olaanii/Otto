import 'package:flutter/material.dart';
import 'settings_components.dart';

/// Renders the GitHub account connection tab (Figma node 242:316).
class GithubSettingsTab extends StatelessWidget {
  final Map<String, dynamic>? connectedUser;
  final TextEditingController patController;
  final bool obscurePat;
  final bool isConnecting;
  final String? errorMessage;
  final bool isDark;
  final VoidCallback onToggleObscure;
  final VoidCallback onConnectPat;
  final VoidCallback onDetectCli;
  final VoidCallback onDisconnect;

  const GithubSettingsTab({
    super.key,
    required this.connectedUser,
    required this.patController,
    required this.obscurePat,
    required this.isConnecting,
    required this.errorMessage,
    required this.isDark,
    required this.onToggleObscure,
    required this.onConnectPat,
    required this.onDetectCli,
    required this.onDisconnect,
  });

  static const List<String> _requiredScopes = ['repo', 'workflow', 'read:user'];

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette(isDark);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeader(
            title: 'Connect your GitHub account',
            subtitle:
                'Connecting your GitHub account lets Otto push atomic commit branches and open stacked pull requests directly on your repository.',
            palette: palette,
          ),
          const SizedBox(height: 16),
          if (connectedUser != null)
            _buildConnectedCard(palette)
          else ...[
            _buildTokenCard(palette),
            const SizedBox(height: 16),
            _buildScopesCard(palette),
          ],
          if (errorMessage != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: palette.danger.withValues(alpha: 0.5)),
              ),
              child: Text(
                errorMessage!,
                style: TextStyle(color: palette.danger, fontSize: 12),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConnectedCard(SettingsPalette palette) {
    final user = connectedUser!;
    final avatarUrl = user['avatarUrl'] as String?;
    final name = user['name']?.toString() ?? user['login']?.toString() ?? 'Connected';
    final login = user['login']?.toString() ?? '';
    final scopes = user['scopes']?.toString();

    return SettingsCard(
      palette: palette,
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: palette.avatarBg,
            backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
            child: avatarUrl == null
                ? const Icon(Icons.person_outline_rounded, color: Colors.white)
                : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '@$login',
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
                if (scopes != null && scopes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Scopes: $scopes',
                    style: TextStyle(fontSize: 12, color: palette.statusReady),
                  ),
                ],
              ],
            ),
          ),
          SettingsDefaultButton(
            label: 'Disconnect',
            textColor: palette.danger,
            onPressed: onDisconnect,
            palette: palette,
          ),
        ],
      ),
    );
  }

  Widget _buildTokenCard(SettingsPalette palette) {
    return SettingsCard(
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Personal access token',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SettingsTextField(
                  controller: patController,
                  hintText: 'Classic or fine-grained token',
                  obscureText: obscurePat,
                  palette: palette,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 40,
                height: 40,
                child: Tooltip(
                  message: obscurePat ? 'Show token' : 'Hide token',
                  child: Material(
                    color: palette.buttonDefaultBg,
                    borderRadius: BorderRadius.circular(6),
                    child: InkWell(
                      onTap: onToggleObscure,
                      borderRadius: BorderRadius.circular(6),
                      child: Icon(
                        obscurePat
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 16,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SettingsPrimaryButton(
                label: 'Connect with token',
                onPressed: onConnectPat,
                isLoading: isConnecting,
                palette: palette,
              ),
              SettingsDefaultButton(
                label: 'Detect GitHub CLI',
                onPressed: isConnecting ? null : onDetectCli,
                palette: palette,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildScopesCard(SettingsPalette palette) {
    return SettingsCard(
      padding: const EdgeInsets.all(16),
      backgroundColor: palette.recessedSurface,
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Required token scopes',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _requiredScopes
                .map(
                  (scope) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: palette.buttonDefaultBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      scope,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
