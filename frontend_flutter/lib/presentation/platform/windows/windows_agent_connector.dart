import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/api_endpoints.dart';
import '../../../domain/models/ide_agent_profile.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/workspace_provider.dart';

class WindowsAgentConnector {
  static Future<void> connect({
    required WidgetRef ref,
    required BuildContext context,
    required IdeAgentProfile agent,
    required String repoPath,
    required void Function({required String message, bool isError}) showInfoBar,
  }) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Connect ${agent.name} to Otto?'),
        content: SingleChildScrollView(
          child: Text(
            'Otto will discover local projects, monitor working changes and '
            'install workflow rules in the workspace and your local Gemini configuration. '
            'Supported editors will open the folder.\n\n$repoPath\n\n'
            'AI chat uses the provider you choose separately.',
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    if (approved != true || !context.mounted) return;
    final client = ref.read(apiClientProvider);
    try {
      final request = await client.post<Map<String, dynamic>>(
        ApiEndpoints.agentsConnect,
        data: {'agentId': agent.id, 'workspacePath': repoPath},
      );
      final token = request.data?['token'];
      if (request.data?['ok'] != true ||
          request.data?['agentId'] != agent.id ||
          token is! String ||
          token.isEmpty) {
        throw StateError('Missing local editor approval');
      }
      final response = await client.post<Map<String, dynamic>>(
        ApiEndpoints.agentsConfirm,
        data: {'agentId': agent.id, 'token': token, 'openEditor': true},
      );
      if (response.data?['connected'] != true ||
          response.data?['agentId'] != agent.id) {
        throw StateError('Editor approval was not accepted');
      }
      if (!context.mounted) return;
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (context.mounted) showInfoBar(message: '${agent.name} connected');
    } catch (_) {
      if (!context.mounted) return;
      await showConnectionFailureDialog(
        context: context,
        ref: ref,
        agent: agent,
        repoPath: repoPath,
        showInfoBar: showInfoBar,
      );
    }
  }

  static Future<void> showConnectionFailureDialog({
    required BuildContext context,
    required WidgetRef ref,
    required IdeAgentProfile agent,
    required String repoPath,
    required void Function({required String message, bool isError}) showInfoBar,
  }) async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF2B2B2B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: SizedBox(
          width: 550,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Couldn't connect to ${agent.name}",
                    style: const TextStyle(
                        color: Color(0xFFF3F3F3),
                        fontSize: 20,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                const Text('Otto could not confirm the local connection.',
                    style: TextStyle(color: Color(0xFFFCE100), fontSize: 12)),
                const SizedBox(height: 24),
                Wrap(spacing: 10, children: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('Retry connection'),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Choose another editor'),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
    if (retry == true && context.mounted) {
      await connect(
        ref: ref,
        context: context,
        agent: agent,
        repoPath: repoPath,
        showInfoBar: showInfoBar,
      );
    }
  }

  static Future<void> disconnect({
    required WidgetRef ref,
    required IdeAgentProfile agent,
    required void Function({required String message, bool isError}) showInfoBar,
  }) async {
    final client = ref.read(apiClientProvider);
    try {
      await client.post<Map<String, dynamic>>(
        ApiEndpoints.agentsDisconnect,
        data: {'agentId': agent.id},
      );
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      showInfoBar(message: '${agent.name} disconnected');
    } catch (e) {
      showInfoBar(message: 'Failed to disconnect: $e', isError: true);
    }
  }

  static void showOptions({
    required BuildContext context,
    required WidgetRef ref,
    required IdeAgentProfile agent,
    required String repoPath,
    required void Function({required String message, bool isError}) showInfoBar,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF242424),
        title: Text(agent.name,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          'Agent is active and connected. Deep link URI launches and focuses the IDE with workspace bridge rules enabled.',
          style: TextStyle(color: Color(0xFFCCCCCC), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await disconnect(
                  ref: ref, agent: agent, showInfoBar: showInfoBar);
            },
            child: const Text('Disconnect',
                style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await connect(
                  ref: ref,
                  context: context,
                  agent: agent,
                  repoPath: repoPath,
                  showInfoBar: showInfoBar);
            },
            child: const Text('Focus in IDE ↗'),
          ),
        ],
      ),
    );
  }
}
