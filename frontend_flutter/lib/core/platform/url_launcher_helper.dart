import 'dart:io';

final RegExp _shellMetaChars = RegExp(r'[&|><^"\n\r]');

/// Validates that [url] is an http/https URI without shell metacharacters.
/// Returns the parsed [Uri] if valid, or `null` otherwise.
Uri? validateExternalUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty || _shellMetaChars.hasMatch(trimmed)) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (_shellMetaChars.hasMatch(uri.toString())) return null;
  return uri;
}

/// Safely launches an external http/https [url] in the system browser.
Future<bool> launchExternalUrl(String url) async {
  final uri = validateExternalUrl(url);
  if (uri == null) return false;
  final safeUrl = uri.toString();
  try {
    if (Platform.isWindows) {
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', safeUrl]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [safeUrl]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [safeUrl]);
    } else {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}
