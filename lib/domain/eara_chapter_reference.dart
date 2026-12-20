import 'source_host_policy.dart';

class EaraChapterReference {
  const EaraChapterReference({
    required this.streamUri,
    required this.start,
    required this.end,
  });

  final Uri streamUri;
  final Duration start;
  final Duration? end;

  static EaraChapterReference? parse(Uri uri) {
    final fragment = uri.fragment;
    if (!fragment.startsWith('eara-chapter=')) return null;
    try {
      final range = Uri.splitQueryString(fragment)['eara-chapter']?.split(',');
      if (range == null || range.isEmpty) return null;
      final startMs = int.parse(range.first);
      final endValue = range.length > 1 ? range[1] : '';
      final endMs = endValue.isEmpty ? null : int.parse(endValue);
      if (startMs < 0 || (endMs != null && endMs <= startMs)) return null;
      final streamUri = Uri.parse(uri.toString().split('#').first);
      if (streamUri.scheme != 'https' ||
          streamUri.host.isEmpty ||
          isJapaneseAsmrHost(streamUri)) {
        return null;
      }
      return EaraChapterReference(
        streamUri: streamUri,
        start: Duration(milliseconds: startMs),
        end: endMs == null ? null : Duration(milliseconds: endMs),
      );
    } on FormatException {
      return null;
    }
  }
}
