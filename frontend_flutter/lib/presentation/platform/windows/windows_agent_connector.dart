import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/sse_client.dart';
import '../../../core/platform/url_launcher_helper.dart';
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
    final client = ref.read(apiClientProvider);
    try {
      final res = await client.post<Map<String, dynamic>>(
        ApiEndpoints.agentsConnect,
        data: {
          'agentId': agent.id,
          'workspacePath': repoPath,
        },
      );
      final ok = res.data?['ok'] == true;
      if (ok) {
        await ref.read(workspaceProvider.notifier).refreshWorkspace();
        final authUrl = res.data?['authUrl'] as String?;
        if (authUrl != null && authUrl.isNotEmpty) {
          await launchExternalUrl(authUrl);
        }
        showHandshakeDialog(
          context: context,
          ref: ref,
          agent: agent,
          authUrl: authUrl,
          showInfoBar: showInfoBar,
        );
      } else {
        await showConnectionFailureDialog(
          context: context,
          ref: ref,
          agent: agent,
          repoPath: repoPath,
          showInfoBar: showInfoBar,
        );
      }
    } catch (e) {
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
                const Text('The editor did not respond.',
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

  static void showHandshakeDialog({
    required BuildContext context,
    required WidgetRef ref,
    required IdeAgentProfile agent,
    String? authUrl,
    required void Function({required String message, bool isError}) showInfoBar,
  }) {
    StreamSubscription<SseEvent>? sseSub;
    Timer? fallbackTimer;
    var closed = false;
    var approvalNotConfirmed = false;
    StateSetter? updateDialog;

    void cleanup() {
      closed = true;
      sseSub?.cancel();
      fallbackTimer?.cancel();
    }

    Future<bool> checkConnectedAndClose(BuildContext ctx) async {
      if (closed || !ctx.mounted) return false;
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (closed || !ctx.mounted) return false;
      final current = ref
          .read(workspaceProvider)
          .activeAgents
          .where((a) => a.id == agent.id)
          .firstOrNull;
      if (current != null && current.isActive) {
        cleanup();
        if (Navigator.of(ctx).canPop()) {
          Navigator.of(ctx).pop();
          showInfoBar(message: '${agent.name} connected successfully!');
        }
        return true;
      }
      return false;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) {
        sseSub ??= ref.read(sseClientProvider).subscribe().listen((ev) {
          final payload = ev.parseJson();
          final eventType = ev.event ?? payload['type']?.toString();
          if (eventType == 'agent_connected') {
            final nested =
                payload['payload'] is Map ? payload['payload'] as Map : payload;
            if (nested['agentId'] == agent.id) {
              unawaited(checkConnectedAndClose(ctx));
            }
          }
        });
        // Gentle fallback poll only if SSE is temporarily disconnected
        fallbackTimer ??= Timer.periodic(const Duration(seconds: 8), (_) {
          unawaited(checkConnectedAndClose(ctx));
        });
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            updateDialog = setDialogState;
            return AlertDialog(
              backgroundColor: const Color(0xFF2B2B2B),
              title: approvalNotConfirmed
                  ? const Text('Approval not confirmed',
                      style: TextStyle(
                          color: Color(0xFFF3F3F3),
                          fontSize: 20,
                          fontWeight: FontWeight.w600))
                  : Row(
                      children: [
                        const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Color(0xFF60CDFF))),
                        const SizedBox(width: 8),
                        Text('Connecting to ${agent.name}...',
                            style: const TextStyle(
                                color: Color(0xFFF3F3F3), fontSize: 16)),
                      ],
                    ),
              content: Text(
                approvalNotConfirmed
                    ? "Otto couldn't confirm the editor yet. Check browser approval, then try again."
                    : 'Waiting for the editor.',
                style: const TextStyle(color: Color(0xFFB8B8B8), fontSize: 12),
              ),
              actions: approvalNotConfirmed
                  ? [
                      TextButton(
                        onPressed: () async {
                          final connected = await checkConnectedAndClose(ctx);
                          if (!connected && ctx.mounted) {
                            updateDialog
                                ?.call(() => approvalNotConfirmed = true);
                          }
                        },
                        child: const Text('Check again'),
                      ),
                      if (authUrl != null && authUrl.isNotEmpty)
                        TextButton(
                          onPressed: () => launchExternalUrl(authUrl),
                          child: const Text('Open browser'),
                        ),
                    ]
                  : [
                      TextButton(
                        onPressed: () {
                          cleanup();
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Cancel'),
                      ),
                      if (authUrl != null && authUrl.isNotEmpty)
                        TextButton(
                          onPressed: () => launchExternalUrl(authUrl),
                          child: const Text('Open browser'),
                        ),
                      TextButton(
                        onPressed: () async {
                          final connected = await checkConnectedAndClose(ctx);
                          if (!connected && ctx.mounted) {
                            updateDialog
                                ?.call(() => approvalNotConfirmed = true);
                          }
                        },
                        child: const Text('Check approval'),
                      ),
                    ],
            );
          },
        );
      },
    ).then((_) => cleanup());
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
