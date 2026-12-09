import 'dart:io';
import 'package:url_launcher/url_launcher.dart';

final RegExp _shellMetaChars = RegExp(r'[&|><^"\n\r]');
final RegExp _unsafeOAuthChars = RegExp(r'[\x00-\x1f\x7f"<>|`^]');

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

/// Validates an OAuth/browser [url] allowing standard `&` query separators while
/// rejecting non-http/https schemes and control/quote characters.
Uri? validateOAuthUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty || _unsafeOAuthChars.hasMatch(trimmed)) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri;
}

/// Launches an OAuth [url] (with standard `&` query parameters) in the system
/// browser via `url_launcher` without invoking a command shell.
Future<bool> launchOAuthUrl(String url) async {
  final uri = validateOAuthUrl(url);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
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
