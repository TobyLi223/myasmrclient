import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores translation service secrets outside the plain-text app settings DB.
class TranslationCredentialStore {
  TranslationCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _llmKey = 'translation.openai-compatible.api-key';

  final FlutterSecureStorage _storage;

  Future<String?> readLlmApiKey() => _storage.read(key: _llmKey);

  Future<void> saveLlmApiKey(String value) => _writeOrDelete(_llmKey, value);

  Future<void> _writeOrDelete(String key, String value) async {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: normalized);
    }
  }
}
