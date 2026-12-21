abstract interface class TranslationProvider {
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  });
}

/// Placeholder that keeps translation optional and performs no network work.
class IdentityTranslationProvider implements TranslationProvider {
  const IdentityTranslationProvider();

  @override
  Future<String> translate(
    String text, {
    String? sourceLanguage,
    required String targetLanguage,
  }) async => text;
}
