import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/ide_agent_profile.dart';
import 'package:otto_frontend/presentation/platform/windows/workspace_switch_task_warning.dart';
import 'package:otto_frontend/presentation/providers/llm_selector_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

void main() {
  test('warns when Otto reports a live analysis', () {
    final warning = workspaceSwitchTaskWarning(
      WorkspaceState(),
      LlmSelectorState(isRefining: true),
    );

    expect(warning, contains('still analyzing'));
  });

  test('does not warn for a completed analysis summary', () {
    final warning = workspaceSwitchTaskWarning(
      WorkspaceState(),
      LlmSelectorState(
        activeStreamingText:
            'Refinement completed. 14 atomic commits proposed.',
      ),
    );

    expect(warning, isNull);
  });

  test('warns when an agent reports active work', () {
    final warning = workspaceSwitchTaskWarning(
      WorkspaceState(activeAgents: [
        const IdeAgentProfile(
          id: 'cursor',
          name: 'Cursor',
          description: 'Editor agent',
          colorHex: '#00D8A5',
          iconKey: 'cursor',
          isActive: true,
          status: 'awaiting confirmation',
          currentPrompt: 'Refactor parser',
        ),
      ]),
      LlmSelectorState(),
    );

    expect(warning, contains('unfinished work'));
  });

  test('does not confuse an online idle editor with a running task', () {
    final warning = workspaceSwitchTaskWarning(
      WorkspaceState(activeAgents: [
        const IdeAgentProfile(
          id: 'vscode',
          name: 'VS Code',
          description: 'Connected editor',
          colorHex: '#007ACC',
          iconKey: 'vscode',
          isActive: true,
          status: 'watching_realtime',
        ),
      ]),
      LlmSelectorState(),
    );

    expect(warning, isNull);
  });
}
