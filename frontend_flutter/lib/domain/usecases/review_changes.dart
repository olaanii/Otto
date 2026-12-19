import '../models/diff_hunk.dart';

class ReviewFinding {
  const ReviewFinding(
      this.path, this.line, this.reason, this.suggestion, this.context);
  final String path;
  final int line;
  final String reason;
  final String suggestion;
  final String context;

  String get label => '$path:$line · $reason';
}

/// Local heuristics on newly added lines. Only the label belongs in a PR.
List<ReviewFinding> reviewAdditions(Iterable<DiffHunk> hunks) {
  final conflicts = RegExp(r'^(<<<<<<< |>>>>>>> |\|\|\|\|\|\|\| )');
  final focused = RegExp(r'^(?:await\s+)?(?:describe|it|test)\.only\s*\(');
  final caught = RegExp(
      r'^(?:try\s*\{[^{}]*\s*)?(?:\}\s*)?(?:on\s+\w+\s+)?catch\s*(?:\([^)]*\))?\s*\{\s*');
  final debug =
      RegExp(r'^(?:debugger\s*;?$|(?:pdb\.set_trace|breakpoint)\(\))');
  final js = RegExp(r'\.[cm]?[jt]sx?$');
  final assignment =
      RegExp(r'^(?:}\s*else\s+)?if\s*\(\s*[\w$]+(?:\.[\w$]+)*\s*=(?!=|>)');
  final mutable = RegExp(
      r'^(?:async\s+)?def\s+\w+\s*\([^()#\x22\x27]*=\s*(?:\[\s*\]|\{\s*\}|(?:list|dict|set)\(\))\s*[,)]');
  final asyncLoop = RegExp(
      r'^(?:await\s+)?[\w$]+(?:\??\.[\w$]+)*\??\.forEach\s*\(\s*\([^)]*\)\s*async\s*(?:\{|=>)');
  final closeBody = RegExp(r'^defer\s+(\w+)\.Body\.Close\(\)');
  final response = RegExp(
      r'^(\w+)\s*,\s*(\w+)\s*:?=\s*[\w.]+\.(?:Do|Get|Post|PostForm|Head)\(');
  final sleep = RegExp(r'^time\.Sleep\(\s*[1-9][\d_]*\s*\)');
  final result = <ReviewFinding>[];
  for (final hunk in hunks) {
    final path = hunk.filePath;
    var number = hunk.newStart;
    final lines = <({int number, String text, bool added})>[];
    for (final line in hunk.lines) {
      if (line.type != DiffLineType.context &&
          line.type != DiffLineType.addition) continue;
      number = line.newLineNumber ?? number;
      lines.add((
        number: number++,
        text: line.content,
        added: line.type == DiffLineType.addition
      ));
    }
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].added) continue;
      final text = lines[i].text.trim();
      void flag(String reason, String suggestion) {
        final context = [
          for (var j = i - 2; j <= i + 2; j++)
            if (j >= 0 && j < lines.length)
              '${j == i ? ">" : " "} ${lines[j].number}  ${lines[j].text}',
        ].join('\n');
        result.add(
            ReviewFinding(path, lines[i].number, reason, suggestion, context));
      }

      if (path.endsWith('.dart') && asyncLoop.hasMatch(text)) {
        flag('Async forEach may finish before its work',
            'Iterable.forEach ignores returned futures. Use a for loop with await for ordered work or await Future.wait for independent operations.');
      } else if (path.endsWith('.go') && sleep.hasMatch(text)) {
        flag('Bare sleep duration is in nanoseconds',
            'Use an explicit unit such as time.Millisecond or time.Second to make the intended delay clear.');
      } else if (path.endsWith('.go') && closeBody.hasMatch(text)) {
        var prior = i - 1;
        while (prior >= 0 &&
            (lines[prior].text.trim().isEmpty ||
                lines[prior].text.trimLeft().startsWith('//'))) {
          prior--;
        }
        if (prior >= 0) {
          final call = response.firstMatch(lines[prior].text.trim());
          if (call != null &&
              call.group(1) == closeBody.firstMatch(text)!.group(1)) {
            flag('Response body accessed before checking the error',
                'An HTTP request can return a nil response. Handle the error before deferring Body.Close().');
          }
        }
      } else if (conflicts.hasMatch(text)) {
        flag('Possible unresolved merge marker',
            'Resolve both sides and remove the markers before committing.');
      } else if (focused.hasMatch(text)) {
        flag('Focused test may skip the rest of the suite',
            'Remove .only and rerun the suite.');
      } else if (debug.hasMatch(text)) {
        flag('Breakpoint may interrupt execution',
            'Remove the breakpoint before shipping this change.');
      } else if (js.hasMatch(path) && assignment.hasMatch(text)) {
        flag('Assignment inside an if condition',
            'Use === for a comparison, or move the assignment before the condition.');
      } else if (path.endsWith('.py') && mutable.hasMatch(text)) {
        flag('Mutable default is shared across calls',
            'Use None as the default and create a fresh collection inside the function.');
      } else {
        final match = caught.firstMatch(text);
        if (match == null) continue;
        var body = text.substring(match.end);
        for (var j = i + 1; body.isEmpty && j < lines.length; j++) {
          body = lines[j].text.trim();
        }
        if (body.startsWith('}')) {
          flag('Empty catch may hide an error',
              'Handle the error, rethrow it, or explain why it is safe to ignore.');
        }
      }
    }
  }
  return result;
}
