import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/api_endpoints.dart';
import '../../providers/auth_state_provider.dart';

/// Connection state supplied by the shell's real editor/agent integration.
/// This widget does not manufacture a successful connection.
enum EditorLinkStatus {
  disconnected,
  connecting,
  awaitingApproval,
  approvalNotConfirmed,
  connected,
  error,
  unsupported,
  unknown,
}

class EditorLink {
  const EditorLink({
    required this.id,
    required this.name,
    this.status = EditorLinkStatus.disconnected,
    this.detail,
    this.activeFile,
  });

  final String id;
  final String name;
  final EditorLinkStatus status;
  final String? detail;
  /// Workspace-relative editor context received from the connected local agent.
  final String? activeFile;
}

class EditorProject {
  const EditorProject({
    required this.name,
    required this.path,
    this.isGitRepository = true,
    this.lastUpdated,
  });

  final String name;
  final String path;
  final bool isGitRepository;
  final String? lastUpdated;

  factory EditorProject.fromJson(Map<String, dynamic> json) => EditorProject(
        name: json['name']?.toString() ?? 'Local project',
        path: json['path']?.toString() ?? '',
        isGitRepository: json['isGitRepo'] == true,
        lastUpdated: json['lastUpdated']?.toString(),
      );
}

/// Responsive editor connection surface and its discovery/recovery states.
/// The host owns connection side effects and receives project-open requests.
class EditorConnectionScreen extends ConsumerStatefulWidget {
  const EditorConnectionScreen({
    super.key,
    required this.editors,
    required this.onConnect,
    required this.onDisconnect,
    required this.onRetry,
    required this.onOpenLocalProjects,
    this.onOpenProject,
    this.projectLoader,
    this.onReviewPermissions,
    this.onOpenSession,
    this.isLoading = false,
  });

  final List<EditorLink> editors;
  final ValueChanged<EditorLink> onConnect;
  final ValueChanged<EditorLink> onDisconnect;
  final ValueChanged<EditorLink> onRetry;
  final ValueChanged<EditorLink> onOpenLocalProjects;
  final ValueChanged<EditorProject>? onOpenProject;
  final Future<List<EditorProject>> Function(EditorLink editor)? projectLoader;
  final ValueChanged<EditorLink>? onReviewPermissions;
  final ValueChanged<EditorLink>? onOpenSession;
  final bool isLoading;

  @override
  ConsumerState<EditorConnectionScreen> createState() =>
      _EditorConnectionScreenState();
}

enum _EditorPanel {
  editors,
  projects,
  permissions,
  error,
  approval,
  unsupported
}

class _EditorConnectionScreenState
    extends ConsumerState<EditorConnectionScreen> {
  static const _bg = Color(0xFF1B1B1B);
  static const _primary = Color(0xFFF3F3F3);
  static const _secondary = Color(0xFFB8B8B8);
  static const _accent = Color(0xFF60CDFF);

  _EditorPanel _panel = _EditorPanel.editors;
  EditorLink? _focusedEditor;
  EditorProject? _selectedProject;
  List<EditorProject> _projects = const [];
  bool _projectsLoading = false;
  String? _projectLoadError;
  int _projectRequest = 0;

  Future<void> _loadProjects(EditorLink editor) async {
    final request = ++_projectRequest;
    setState(() {
      _projects = const [];
      _focusedEditor = editor;
      _selectedProject = null;
      _projectsLoading = true;
      _projectLoadError = null;
      _panel = _EditorPanel.projects;
    });
    try {
      final loadProjects = widget.projectLoader;
      List<EditorProject> projects;
      if (loadProjects != null) {
        projects = await loadProjects(editor);
      } else {
        final response =
            await ref.read(apiClientProvider).get<Map<String, dynamic>>(
                  '${ApiEndpoints.agentsDiscoveredProjects}?agentId=${Uri.encodeQueryComponent(editor.id)}',
                );
        if (response.data?['ok'] != true) {
          throw StateError('Otto could not load local projects.');
        }
        projects = (response.data?['projects'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(EditorProject.fromJson)
            .where((project) => project.path.isNotEmpty)
            .toList(growable: false);
      }
      if (!mounted || request != _projectRequest) return;
      setState(() {
        _projects = projects;
        _projectsLoading = false;
      });
    } catch (error) {
      if (!mounted || request != _projectRequest) return;
      setState(() {
        _projects = const [];
        _projectsLoading = false;
        _projectLoadError = error.toString();
      });
    }
  }

  void _showUnsupported(EditorLink editor) {
    setState(() {
      _focusedEditor = editor;
      _panel = _EditorPanel.unsupported;
    });
  }

  void _showApproval(EditorLink editor) {
    setState(() {
      _focusedEditor = editor;
      _panel = _EditorPanel.approval;
    });
  }

  void _handleRetry(EditorLink editor) {
    if (editor.status == EditorLinkStatus.approvalNotConfirmed ||
        editor.status == EditorLinkStatus.awaitingApproval) {
      _showApproval(editor);
    } else if (editor.status == EditorLinkStatus.error ||
        editor.status == EditorLinkStatus.unknown) {
      setState(() {
        _focusedEditor = editor;
        _panel = _EditorPanel.error;
      });
    } else {
      widget.onRetry(editor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.editors
        .where((e) => e.status == EditorLinkStatus.connected)
        .length;
    return ColoredBox(
      color: _bg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 900
              ? 3
              : (constraints.maxWidth >= 560 ? 2 : 1);
          return AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: _panel == _EditorPanel.editors
                ? _buildEditors(connected, columns)
                : SingleChildScrollView(
                    key: ValueKey(_panel), child: _buildPanel()),
          );
        },
      ),
    );
  }

  Widget _buildEditors(int connected, int columns) {
    return SingleChildScrollView(
      key: const ValueKey('editor-list'),
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            connected == 0
                ? 'No editors connected'
                : '$connected editor${connected == 1 ? '' : 's'} connected',
            style: const TextStyle(
                color: _primary,
                fontSize: 24,
                height: 32 / 24,
                fontWeight: FontWeight.w600,
                letterSpacing: -.6),
          ),
          const SizedBox(height: 4),
          const Text('Local projects can still be opened',
              style:
                  TextStyle(color: _secondary, fontSize: 13, height: 19 / 13)),
          const SizedBox(height: 32),
          if (widget.isLoading && widget.editors.isEmpty)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: _accent)))
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: widget.editors.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: 174,
                crossAxisSpacing: 22,
                mainAxisSpacing: 16,
              ),
              itemBuilder: (context, index) => _EditorCard(
                editor: widget.editors[index],
                onConnect: widget.onConnect,
                onManage: (editor) => setState(() {
                  _focusedEditor = editor;
                  _panel = _EditorPanel.permissions;
                }),
                onRetry: _handleRetry,
                onOpenLocalProjects: (editor) => _loadProjects(editor),
                onUnsupported: _showUnsupported,
              ),
            ),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            TextButton(
              onPressed: () => setState(() {
                _focusedEditor = null;
                _panel = _EditorPanel.permissions;
              }),
              child: const Text('Review permissions'),
            ),
          ]),
        ],
      ),
    );
  }

  void _reviewFocusedPermissions() {
    final editor = _focusedEditor ?? widget.editors.firstOrNull;
    if (editor == null) return;
    final review = widget.onReviewPermissions;
    if (review != null) {
      review(editor);
    } else {
      widget.onConnect(editor);
    }
  }

  Widget _buildPanel() {
    final editor = _focusedEditor;
    return Center(
      key: ValueKey('editor-panel-$_panel'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 618),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: switch (_panel) {
            _EditorPanel.projects => _buildProjects(editor!),
            _EditorPanel.permissions => _buildPermissions(),
            _EditorPanel.error => _buildError(editor!),
            _EditorPanel.approval => _buildApproval(editor!),
            _EditorPanel.unsupported => _buildUnsupported(editor!),
            _EditorPanel.editors => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  Widget _buildProjects(EditorLink editor) {
    final selected = _selectedProject;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(editor.name, style: _heading),
        const SizedBox(height: 6),
        const Text('Local project discovery', style: _body),
        const SizedBox(height: 18),
        if (_projectsLoading)
          const Center(child: CircularProgressIndicator(color: _accent))
        else if (_projectLoadError != null)
          const _NoticeCard(
            title: 'Projects could not be loaded',
            message: 'Check the editor connection, then retry.',
          )
        else if (_projects.isEmpty)
          const _NoticeCard(
            title: 'No projects found',
            message: 'Open a repository in your editor.',
          )
        else
          Column(
            children: [
              for (final project in _projects)
                _ProjectRow(
                  project: project,
                  isSelected: selected?.path == project.path,
                  onTap: () => setState(() => _selectedProject = project),
                ),
            ],
          ),
        const SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!_projectsLoading)
            _SecondaryButton(
              label: _projectLoadError == null ? 'Refresh projects' : 'Retry',
              onPressed: () => _loadProjects(editor),
            ),
          if (!_projectsLoading)
            _SecondaryButton(
              label: 'Choose folder',
              onPressed: () => widget.onOpenLocalProjects(editor),
            ),
          if (selected != null)
            _AccentButton(
              label: 'Open in Otto',
              onPressed: () {
                final callback = widget.onOpenProject;
                if (callback != null) {
                  callback(selected);
                } else {
                  widget.onOpenLocalProjects(editor);
                }
              },
            ),
        ]),
        const SizedBox(height: 12),
        _BackButton(onPressed: _backToEditors),
      ],
    );
  }

  Widget _buildPermissions() => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Editor permissions', style: _heading),
          const SizedBox(height: 6),
          const Text('Shares Git activity with Otto.', style: _body),
          const SizedBox(height: 18),
          for (final editor in widget.editors)
            if (_focusedEditor == null || _focusedEditor!.id == editor.id)
              _PermissionRow(editor: editor),
          const SizedBox(height: 18),
          if (widget.onReviewPermissions != null)
            _AccentButton(
              label: 'Review permissions',
              onPressed: _reviewFocusedPermissions,
            ),
          for (final editor in widget.editors)
            if (editor.id == _focusedEditor?.id &&
                editor.status == EditorLinkStatus.connected) ...[
              Text('Work with ${editor.name}', style: _heading),
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 8, children: [
                _AccentButton(
                    label: 'Choose a project',
                    onPressed: () => _loadProjects(editor)),
                if (widget.onOpenSession != null)
                  _SecondaryButton(
                      label: 'Open session',
                      onPressed: () => widget.onOpenSession!(editor)),
                TextButton(
                    onPressed: () => widget.onDisconnect(editor),
                    child: const Text('Disconnect',
                        style: TextStyle(color: Color(0xffff8980)))),
              ]),
            ],
          const SizedBox(height: 12),
          _BackButton(onPressed: _backToEditors),
        ],
      );

  Widget _buildError(EditorLink editor) => _StateCard(
        icon: Icons.warning_amber_rounded,
        title: "Couldn't connect to ${editor.name}",
        message: 'The editor did not respond.',
        actions: [
          _AccentButton(
            label: 'Retry connection',
            onPressed: () => widget.onRetry(editor),
          ),
          _SecondaryButton(
              label: 'Choose another editor', onPressed: _backToEditors),
        ],
      );

  Widget _buildApproval(EditorLink editor) => _StateCard(
        icon: Icons.warning_amber_rounded,
        title: 'Approval not confirmed',
        message:
            "Otto couldn't confirm the editor yet. Check browser approval, then try again.",
        actions: [
          _AccentButton(
            label: 'Check again',
            onPressed: () => widget.onRetry(editor),
          ),
          _SecondaryButton(
              label: 'Choose another editor', onPressed: _backToEditors),
        ],
      );

  Widget _buildUnsupported(EditorLink editor) => _StateCard(
        icon: Icons.warning_amber_rounded,
        title: 'Editor unavailable',
        message: 'Choose a supported editor.',
        actions: [
          _SecondaryButton(
              label: 'View supported editors', onPressed: _backToEditors),
        ],
      );

  void _backToEditors() {
    _projectRequest++;
    setState(() {
      _panel = _EditorPanel.editors;
      _focusedEditor = null;
      _selectedProject = null;
    });
  }

  static const _heading = TextStyle(
      color: _primary,
      fontSize: 20,
      height: 28 / 20,
      fontWeight: FontWeight.w600,
      letterSpacing: -.4);
  static const _body =
      TextStyle(color: _secondary, fontSize: 12, height: 17 / 12);
}

String _editorStatusLabel(EditorLinkStatus status) => switch (status) {
      EditorLinkStatus.connected => 'Connected',
      EditorLinkStatus.connecting => 'Connecting…',
      EditorLinkStatus.awaitingApproval => 'Awaiting approval',
      EditorLinkStatus.approvalNotConfirmed => 'Approval not confirmed',
      EditorLinkStatus.error => 'Connection failed',
      EditorLinkStatus.unsupported => 'Editor unavailable',
      EditorLinkStatus.unknown => 'Status unknown',
      EditorLinkStatus.disconnected => 'Not connected',
    };

class _EditorCard extends StatelessWidget {
  const _EditorCard({
    required this.editor,
    required this.onConnect,
    required this.onManage,
    required this.onRetry,
    required this.onOpenLocalProjects,
    required this.onUnsupported,
  });

  final EditorLink editor;
  final ValueChanged<EditorLink> onConnect;
  final ValueChanged<EditorLink> onManage;
  final ValueChanged<EditorLink> onRetry;
  final ValueChanged<EditorLink> onOpenLocalProjects;
  final ValueChanged<EditorLink> onUnsupported;

  @override
  Widget build(BuildContext context) {
    final status = editor.status;
    final connected = status == EditorLinkStatus.connected;
    final awaiting = status == EditorLinkStatus.awaitingApproval ||
        status == EditorLinkStatus.approvalNotConfirmed;
    final busy = status == EditorLinkStatus.connecting;
    final failed = status == EditorLinkStatus.error ||
        status == EditorLinkStatus.unknown ||
        status == EditorLinkStatus.unsupported;
    final label = _editorStatusLabel(status);
    final action = connected
        ? 'Manage connection'
        : (failed
            ? 'Retry connection'
            : (awaiting ? 'Check again' : 'Connect'));
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF363636))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_displayEditorName(editor),
            style: const TextStyle(
                color: Color(0xFFF3F3F3),
                fontSize: 16,
                height: 22 / 16,
                fontWeight: FontWeight.w600,
                letterSpacing: -.15)),
        const SizedBox(height: 4),
        Text(editor.detail ?? label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color:
                    failed ? const Color(0xFFFF8A80) : const Color(0xFFB8B8B8),
                fontSize: 12,
                height: 17 / 12)),
        if (connected && editor.activeFile?.isNotEmpty == true) ...[
          const SizedBox(height: 5),
          Tooltip(
            message: 'Active file: ${editor.activeFile}',
            child: Semantics(
              label: 'Active file ${editor.activeFile}',
              child: Row(children: [
                const Icon(Icons.edit_outlined,
                    size: 13, color: Color(0xFF75D39A)),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    editor.activeFile!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFFB8B8B8),
                        fontSize: 11,
                        height: 15 / 11),
                  ),
                ),
              ]),
            ),
          ),
        ],
        const Spacer(),
        Wrap(spacing: 4, runSpacing: 0, children: [
          TextButton(
              onPressed: busy ? null : () => onOpenLocalProjects(editor),
              style: _compactActionStyle,
              child: const Text('View local projects')),
          if (busy)
            const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)))
          else
            TextButton(
              style: _compactActionStyle,
              onPressed: () {
                if (status == EditorLinkStatus.unsupported) {
                  onUnsupported(editor);
                } else if (connected) {
                  onManage(editor);
                } else if (failed || awaiting) {
                  onRetry(editor);
                } else {
                  onConnect(editor);
                }
              },
              child: Text(action),
            ),
        ]),
      ]),
    );
  }

  static final _compactActionStyle = TextButton.styleFrom(
    minimumSize: const Size(0, 28),
    padding: const EdgeInsets.symmetric(horizontal: 6),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
  );
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.isSelected,
    required this.onTap,
  });

  final EditorProject project;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF60CDFF)
                  : const Color(0xFF363636),
            ),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(project.name,
                    style: const TextStyle(
                        color: Color(0xFFF3F3F3),
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
              if (project.isGitRepository)
                const Text('Git repository',
                    style: TextStyle(color: Color(0xFFB8B8B8), fontSize: 11)),
            ]),
            const SizedBox(height: 6),
            Text(project.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFB8B8B8), fontSize: 11)),
          ]),
        ),
      );
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.editor});
  final EditorLink editor;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF363636)),
        ),
        child: Row(children: [
          Expanded(
              child: Text(_displayEditorName(editor),
                  style: const TextStyle(
                      color: Color(0xFFF3F3F3),
                      fontSize: 13,
                      fontWeight: FontWeight.w600))),
          Flexible(
              child: Text(_editorStatusLabel(editor.status),
                  style:
                      const TextStyle(color: Color(0xFFB8B8B8), fontSize: 12))),
        ]),
      );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.title, required this.message});
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF363636)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: Color(0xFFF3F3F3),
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(message,
              style: const TextStyle(color: Color(0xFFFCE100), fontSize: 12)),
        ]),
      );
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.icon,
    required this.title,
    required this.message,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF363636)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 16, color: const Color(0xFFFCE100)),
            const SizedBox(width: 8),
            Expanded(
                child: Text(title,
                    style: const TextStyle(
                        color: Color(0xFFF3F3F3),
                        fontSize: 16,
                        fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 12),
          Text(message,
              style: const TextStyle(
                  color: Color(0xFFFCE100), fontSize: 12, height: 17 / 12)),
          const SizedBox(height: 18),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ]),
      );
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.arrow_back, size: 14),
        label: const Text('Editors'),
      );
}

class _AccentButton extends StatelessWidget {
  const _AccentButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 36,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF60CDFF),
              foregroundColor: const Color(0xFF17232A),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          child: Text(label,
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      );
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 36,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFF3F3F3),
              side: const BorderSide(color: Color(0xFF3A3A3A)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          child: Text(label,
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      );
}

String _displayEditorName(EditorLink editor) =>
    editor.id.toLowerCase() == 'vscode' || editor.id.toLowerCase() == 'code'
        ? 'Visual Studio Code'
        : editor.name;
