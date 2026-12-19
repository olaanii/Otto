import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../domain/models/guardrail_policy.dart';
import 'secure_storage_service.dart';

abstract interface class GuardrailPolicyStore {
  Future<GuardrailPolicy?> read(String repositoryPath);
  Future<void> write(String repositoryPath, GuardrailPolicy policy);
}

/// Stores local guardrail overrides per repository, with a device default.
class SecureGuardrailPolicyStore implements GuardrailPolicyStore {
  SecureGuardrailPolicyStore(this.storage);

  static const _defaultKey = 'otto.guardrails.v1.default';
  final SecureStorageService storage;

  static String keyForRepository(String repositoryPath) {
    final path = repositoryPath.trim();
    if (path.isEmpty) return _defaultKey;
    final normalized = p.normalize(p.absolute(path));
    final identity = Platform.isWindows ? normalized.toLowerCase() : normalized;
    return 'otto.guardrails.v1.${sha256.convert(utf8.encode(identity))}';
  }

  @override
  Future<GuardrailPolicy?> read(String repositoryPath) async {
    final repoKey = keyForRepository(repositoryPath);
    final repoValue = await storage.read(repoKey);
    final value = repoValue ??
        (repoKey == _defaultKey ? null : await storage.read(_defaultKey));
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return null;
      return GuardrailPolicy.fromJson(decoded);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> write(String repositoryPath, GuardrailPolicy policy) =>
      storage.write(keyForRepository(repositoryPath), jsonEncode(policy.toJson()));
}
