/// Only local planning and preview can be requested through this shortcut.
/// Running repository code and writing Git state require separate UI actions.
class WorkspaceReviewRequest {
  static const prompt =
      'Organize my changes into logical commits, identify potential bugs, run the relevant checks, and prepare draft pull requests.';

  static bool watch(String text) => text.trim().toLowerCase() == '/watch';

  static bool isPlanningInstruction(String text) {
    final request = text.trim().toLowerCase();
    if (watch(request) || matches(request)) return true;
    if (request.endsWith('?')) return false;
    return RegExp(
      r'\b(organi[sz]e|group|split|slice|separate|combine|review|plan|reorder|squash|fixup|commit|commits|grouping|hunks?|patches|stack|stage|unstage|rebase)\b',
    ).hasMatch(request);
  }

  static bool matches(String text) {
    final request = text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (request == '/review') return true;
    if (!RegExp(r'^(?:please )?(?:organi[sz]e|group|split|slice|review|plan)\b')
        .hasMatch(request)) return false;
    if (!RegExp(r'\b(changes|files|commits|working tree|diffs?)\b')
        .hasMatch(request)) return false;
    return RegExp(
            r'\b(draft (?:prs?|pull requests?)|(?:run|select) (?:the )?(?:relevant )?(?:checks|tests)|(?:identify|find|check for) (?:potential )?bugs)\b')
        .hasMatch(request);
  }
}
