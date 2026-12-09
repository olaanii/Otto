import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/platform/url_launcher_helper.dart';

void main() {
  group('validateExternalUrl', () {
    test('accepts valid http and https URLs', () {
      expect(
        validateExternalUrl('https://github.com/pulls')?.toString(),
        'https://github.com/pulls',
      );
      expect(
        validateExternalUrl('http://localhost:3000/auth/callback?code=123')?.toString(),
        'http://localhost:3000/auth/callback?code=123',
      );
    });

    test('rejects non-http/https schemes and malformed URLs', () {
      expect(validateExternalUrl(''), isNull);
      expect(validateExternalUrl('   '), isNull);
      expect(validateExternalUrl('javascript:alert(1)'), isNull);
      expect(validateExternalUrl('file:///C:/Windows/System32/cmd.exe'), isNull);
      expect(validateExternalUrl('ftp://example.com/file'), isNull);
      expect(validateExternalUrl('https://'), isNull);
    });

    test('rejects URLs containing shell metacharacters', () {
      const dangerous = [
        'https://example.com/?a=1&calc.exe',
        'https://example.com/|whoami',
        'https://example.com/>out.txt',
        'https://example.com/<in.txt',
        'https://example.com/^calc',
        'https://example.com/"test"',
        'https://example.com/\ncalc',
        'https://example.com/\rcalc',
      ];
      for (final url in dangerous) {
        expect(validateExternalUrl(url), isNull, reason: 'Should reject: $url');
      }
    });
  });

  group('validateOAuthUrl', () {
    test('accepts standard multi-parameter OAuth URLs with &', () {
      const oauthUrl =
          'https://tough-escargot-7465.clerk.accounts.dev/oauth/authorize?client_id=abc&code_challenge=xyz&response_type=code&scope=openid+profile+email&state=123';
      expect(validateOAuthUrl(oauthUrl)?.toString(), oauthUrl);
    });

    test('rejects non-http schemes and quotes/control chars', () {
      expect(validateOAuthUrl('javascript:alert(1)'), isNull);
      expect(validateOAuthUrl('https://example.com/?a=1\ncalc'), isNull);
      expect(validateOAuthUrl('https://example.com/?a="1"'), isNull);
    });
  });
}
