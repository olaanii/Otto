import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as paths;

import 'windows_fluent_theme.dart';
import 'windows_session_sidebar.dart';

/// Search the sessions supplied by the workspace without creating new entries.
class WindowsSessionSearch extends StatefulWidget {
  const WindowsSessionSearch(
      {super.key,
      required this.sessions,
      this.currentRepositoryPath,
      this.currentBranch});

  final List<LauncherSessionItem> sessions;
  final String? currentRepositoryPath;
  final String? currentBranch;

  @override
  State<WindowsSessionSearch> createState() => _WindowsSessionSearchState();
}

class _WindowsSessionSearchState extends State<WindowsSessionSearch> {
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  final _resultsScroll = ScrollController();
  static const _resultHeight = 58.0;
  int _scope = 0;
  int _selection = 0;

  @override
  void initState() {
    super.initState();
    _queryFocus.onKeyEvent = (_, event) {
      final keyboard = HardwareKeyboard.instance;
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyA &&
          keyboard.isControlPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed &&
          !keyboard.isShiftPressed &&
          _query.value.composing.isCollapsed) {
        _query.selection =
            TextSelection(baseOffset: 0, extentOffset: _query.text.length);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
  }

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    _resultsScroll.dispose();
    super.dispose();
  }

  List<LauncherSessionItem> get _matches {
    final query = _query.text.trim().toLowerCase();
    return widget.sessions.where((session) {
      if (_scope > 0 &&
          (widget.currentRepositoryPath == null ||
              widget.currentRepositoryPath!.isEmpty ||
              session.repositoryPath == null ||
              !paths.windows.equals(session.repositoryPath!.trim(),
                  widget.currentRepositoryPath!.trim()))) return false;
      if (_scope == 2 &&
          (widget.currentBranch == null ||
              widget.currentBranch!.isEmpty ||
              session.branch != widget.currentBranch)) return false;
      return query.isEmpty ||
          '${session.title} ${session.subtitle} ${session.searchText}'
              .toLowerCase()
              .contains(query);
    }).toList();
  }

  void _open(List<LauncherSessionItem> matches) {
    if (matches.isNotEmpty)
      Navigator.of(context)
          .pop(matches[_selection.clamp(0, matches.length - 1)]);
  }

  void _resetSelection() {
    setState(() => _selection = 0);
    if (_resultsScroll.hasClients) _resultsScroll.jumpTo(0);
  }

  void _moveSelection(int delta, int count) {
    if (count == 0) return;
    setState(() => _selection = (_selection + delta).clamp(0, count - 1));
    if (!_resultsScroll.hasClients) return;
    final position = _resultsScroll.position;
    final top = _selection * _resultHeight;
    final bottom = top + _resultHeight;
    final target = top < position.pixels
        ? top
        : bottom > position.pixels + position.viewportDimension
            ? bottom - position.viewportDimension
            : position.pixels;
    if (target != position.pixels) {
      _resultsScroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    final selected =
        matches.isEmpty ? 0 : _selection.clamp(0, matches.length - 1);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 672, maxHeight: 490),
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(context).pop();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                matches.isNotEmpty) {
              _moveSelection(1, matches.length);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                matches.isNotEmpty) {
              _moveSelection(-1, matches.length);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter &&
                matches.isNotEmpty) {
              _open(matches);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: LayoutBuilder(
              builder: (context, constraints) => Container(
                    decoration: BoxDecoration(
                        color: const Color(0xFF2B2B2B),
                        border: Border.all(color: const Color(0xFF454545)),
                        borderRadius: BorderRadius.circular(18)),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Expanded(
                                    child: SizedBox(
                                        height: 38,
                                        child: TextField(
                                          controller: _query,
                                          focusNode: _queryFocus,
                                          autofocus: true,
                                          onChanged: (_) => _resetSelection(),
                                          onSubmitted: (_) => _open(_matches),
                                          style: OttoTypography.inter(
                                              size: 13,
                                              color: OttoColors.textPrimary),
                                          decoration: InputDecoration(
                                            hintText:
                                                'Search sessions and messages',
                                            hintStyle: OttoTypography.inter(
                                                size: 13,
                                                color: OttoColors.textMuted),
                                            prefixIcon: Padding(
                                              padding: const EdgeInsets.all(11),
                                              child: SvgPicture.asset(
                                                  'assets/icons/session_search_figma.svg',
                                                  width: 16,
                                                  height: 16),
                                            ),
                                            suffixIcon: TextButton(
                                                onPressed: () {
                                                  _query.clear();
                                                  _resetSelection();
                                                },
                                                child: Text('Clear',
                                                    style: OttoTypography.inter(
                                                        size: 12,
                                                        color: OttoColors
                                                            .textSecondary))),
                                            filled: true,
                                            fillColor: const Color(0xFF1B1B1B),
                                            contentPadding: EdgeInsets.zero,
                                            border: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                borderSide: const BorderSide(
                                                    color: OttoColors
                                                        .borderInput)),
                                            focusedBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                borderSide: const BorderSide(
                                                    color:
                                                        OttoColors.accentCyan)),
                                          ),
                                        ))),
                                const SizedBox(width: 10),
                                IconButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                    tooltip: 'Close',
                                    icon: const Icon(Icons.close,
                                        size: 18,
                                        color: OttoColors.textPrimary)),
                              ]),
                              const SizedBox(height: 10),
                              Wrap(spacing: 6, children: [
                                for (final (index, label) in [
                                  'All sessions',
                                  'Current repository',
                                  'Current branch'
                                ].indexed)
                                  InkWell(
                                      onTap: () {
                                        _scope = index;
                                        _resetSelection();
                                      },
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 9, vertical: 6),
                                          decoration: BoxDecoration(
                                              color: _scope == index
                                                  ? const Color(0xFF454545)
                                                  : Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(6)),
                                          child: Text(label,
                                              style: OttoTypography.inter(
                                                  size: 12,
                                                  color: _scope == index
                                                      ? OttoColors.textPrimary
                                                      : OttoColors
                                                          .textSecondary)))),
                              ]),
                            ]),
                      ),
                      const Divider(height: 1, color: OttoColors.border),
                      Expanded(
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Expanded(
                                          child: Text(
                                              _query.text.trim().isEmpty
                                                  ? 'Recent sessions'
                                                  : 'Matching sessions',
                                              style: OttoTypography.inter(
                                                  size: 12,
                                                  color: OttoColors
                                                      .textSecondary))),
                                      Text(
                                          '${matches.length} ${matches.length == 1 ? 'match' : 'matches'}',
                                          style: OttoTypography.inter(
                                              size: 11,
                                              color: OttoColors.textMuted)),
                                    ]),
                                    const SizedBox(height: 10),
                                    Expanded(
                                        child: matches.isEmpty
                                            ? Center(
                                                child: Text(
                                                    'No matching sessions',
                                                    style: OttoTypography.inter(
                                                        size: 13,
                                                        color: OttoColors
                                                            .textSecondary)))
                                            : ListView.builder(
                                                controller: _resultsScroll,
                                                itemExtent: _resultHeight,
                                                itemCount: matches.length,
                                                itemBuilder: (_, index) {
                                                  final session =
                                                      matches[index];
                                                  return InkWell(
                                                      onTap: () =>
                                                          Navigator.of(context)
                                                              .pop(session),
                                                      onHover: (hovered) {
                                                        if (hovered)
                                                          setState(() =>
                                                              _selection =
                                                                  index);
                                                      },
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              7),
                                                      child: Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal:
                                                                      12,
                                                                  vertical: 9),
                                                          decoration: BoxDecoration(
                                                              color: selected ==
                                                                      index
                                                                  ? const Color(
                                                                      0xFF454545)
                                                                  : Colors
                                                                      .transparent,
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          7)),
                                                          child: Row(children: [
                                                            Expanded(
                                                                child: Column(
                                                                    crossAxisAlignment:
                                                                        CrossAxisAlignment
                                                                            .start,
                                                                    children: [
                                                                  Text(session.title,
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: OttoTypography.inter(
                                                                          size:
                                                                              13,
                                                                          weight: FontWeight
                                                                              .w600,
                                                                          color:
                                                                              OttoColors.textPrimary)),
                                                                  const SizedBox(
                                                                      height:
                                                                          3),
                                                                  Text(
                                                                      session
                                                                          .subtitle,
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: OttoTypography.inter(
                                                                          size:
                                                                              11,
                                                                          color:
                                                                              OttoColors.textSecondary)),
                                                                ])),
                                                            if (session
                                                                .timeLabel
                                                                .isNotEmpty)
                                                              Flexible(
                                                                child: Padding(
                                                                  padding:
                                                                      const EdgeInsets
                                                                          .only(
                                                                          left:
                                                                              8),
                                                                  child: Text(
                                                                      session
                                                                          .timeLabel,
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: OttoTypography.inter(
                                                                          size:
                                                                              11,
                                                                          color:
                                                                              OttoColors.textMuted)),
                                                                ),
                                                              )
                                                          ])));
                                                })),
                                  ]))),
                      if (constraints.maxHeight >= 280) ...[
                        const Divider(height: 1, color: OttoColors.border),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                                'Close  Esc     Navigate  ↑ ↓     Open session  ↵',
                                softWrap: true,
                                style: OttoTypography.inter(
                                    size: 11, color: OttoColors.textMuted)),
                          ),
                        ),
                      ],
                    ]),
                  )),
        ),
      ),
    );
  }
}
