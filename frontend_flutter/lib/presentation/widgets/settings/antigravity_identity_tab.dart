import 'package:flutter/material.dart';
import '../../../domain/models/clerk_user_session.dart';
import 'settings_components.dart';

/// Renders the Google Antigravity identity & subscription tab (Figma node 242:150).
class AntigravityIdentityTab extends StatelessWidget {
  final ClerkUserSession? user;
  final bool isConnected;
  final bool isSyncing;
  final bool isDark;
  final Map<String, dynamic>? antigravityData;
  final VoidCallback onSync;
  final VoidCallback onReauthenticate;

  const AntigravityIdentityTab({
    super.key,
    required this.user,
    required this.isConnected,
    this.antigravityData,
    required this.isSyncing,
    required this.onSync,
    required this.onReauthenticate,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette(isDark);
    final nestedUser = antigravityData?['user'] as Map<String, dynamic>?;
    final rawName = user?.fullName.trim().isNotEmpty == true
        ? user!.fullName.trim()
        : (nestedUser?['name'] as String?)?.trim();
    final rawEmail = user?.email.trim().isNotEmpty == true
        ? user!.email.trim()
        : (nestedUser?['email'] as String?)?.trim();
    final displayName = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : (isConnected ? 'Connected' : 'Not connected');
    final displayEmail = (rawEmail != null && rawEmail.isNotEmpty)
        ? rawEmail
        : (isConnected
            ? 'Authenticated session'
            : 'Sign in to link your Google account');
    final model = antigravityData?['model'] as String? ?? 'Gemini 3.8 Flash (High)';
    final avatarLetter = displayName.isNotEmpty && displayName != 'Not connected'
        ? displayName[0].toUpperCase()
        : 'G';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeader(
            title: 'Google Antigravity identity & subscription',
            subtitle:
                'Otto uses your Google Antigravity Pro plan through Clerk OAuth, so there are no extra token fees.',
            palette: palette,
          ),
          const SizedBox(height: 16),
          SettingsCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: palette.avatarBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: Text(
                          avatarLetter,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 18,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayName,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 15,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.statusReadyBg,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  isConnected ? 'CONNECTED' : 'STANDBY',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w500,
                                    color: palette.statusReady,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            displayEmail,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(height: 1, thickness: 1, color: palette.border),
                const SizedBox(height: 16),
                _infoRow('Subscription plan', 'Google AI Pro plan (\$0 token fees)', palette),
                const SizedBox(height: 16),
                _infoRow('Autonomous model', model, palette),
                const SizedBox(height: 16),
                _infoRow('Security standard', 'RFC 8252 loopback browser OAuth (Clerk)', palette),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SettingsPrimaryButton(
                      label: isSyncing ? 'Syncing...' : 'Sync subscription',
                      onPressed: onSync,
                      isLoading: isSyncing,
                      palette: palette,
                    ),
                    SettingsDefaultButton(
                      label: 'Re-authenticate with Google',
                      onPressed: onReauthenticate,
                      palette: palette,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, SettingsPalette palette) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 13, color: palette.textSecondary),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: palette.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
