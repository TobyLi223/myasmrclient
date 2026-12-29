import '../../domain/media_kind.dart';
import '../../domain/source_work.dart';
import '../../domain/track_node.dart';
import '../media/media_file_service.dart';

class TrackFolderSummary {
  const TrackFolderSummary({
    this.audio = 0,
    this.video = 0,
    this.image = 0,
    this.documents = 0,
    this.bytes = 0,
    this.audioExtensions = const {},
    this.hasEffects = false,
  });

  final int audio;
  final int video;
  final int image;
  final int documents;
  final int bytes;
  final Set<String> audioExtensions;
  final bool hasEffects;

  TrackFolderSummary plus(TrackFolderSummary other) => TrackFolderSummary(
    audio: audio + other.audio,
    video: video + other.video,
    image: image + other.image,
    documents: documents + other.documents,
    bytes: bytes + other.bytes,
    audioExtensions: {...audioExtensions, ...other.audioExtensions},
    hasEffects: hasEffects || other.hasEffects,
  );
}

/// Immutable, indexed view data for rendering one source's track tree.
class TrackTreeModel {
  TrackTreeModel._(this._childrenByParent, this._byKey, this._summaries);

  factory TrackTreeModel.fromSourceWork(SourceWork source) {
    final children = <String?, List<TrackNode>>{};
    final byKey = <String, TrackNode>{};
    for (final track in source.tracks) {
      byKey[track.trackKey] = track;
      (children[track.parentKey] ??= []).add(track);
    }
    for (final siblings in children.values) {
      siblings.sort((a, b) {
        final order = a.sortOrder.compareTo(b.sortOrder);
        return order == 0 ? a.trackKey.compareTo(b.trackKey) : order;
      });
    }

    final summaries = <String, TrackFolderSummary>{};
    final visiting = <String>{};
    TrackFolderSummary summarize(TrackNode node) {
      final cached = summaries[node.trackKey];
      if (cached != null) return cached;
      if (!visiting.add(node.trackKey)) return const TrackFolderSummary();
      final childrenOfNode = children[node.trackKey] ?? const <TrackNode>[];
      TrackFolderSummary result;
      if (childrenOfNode.isEmpty) {
        final kind = classifyMedia(node);
        final isAudio = kind == MediaKind.audio;
        result = TrackFolderSummary(
          audio: isAudio ? 1 : 0,
          video: kind == MediaKind.video ? 1 : 0,
          image: kind == MediaKind.image ? 1 : 0,
          documents: isTextDocumentTrack(node) ? 1 : 0,
          bytes: node.fileSizeBytes ?? 0,
          audioExtensions: isAudio ? {_audioExtension(node)} : const <String>{},
          hasEffects: isAudio && _looksLikeEffects(node.title),
        );
      } else {
        result = const TrackFolderSummary();
        for (final child in childrenOfNode) {
          result = result.plus(summarize(child));
        }
      }
      visiting.remove(node.trackKey);
      summaries[node.trackKey] = result;
      return result;
    }

    for (final track in source.tracks) {
      summarize(track);
    }
    return TrackTreeModel._(
      {
        for (final entry in children.entries)
          entry.key: List<TrackNode>.unmodifiable(entry.value),
      },
      Map<String, TrackNode>.unmodifiable(byKey),
      Map<String, TrackFolderSummary>.unmodifiable(summaries),
    );
  }

  final Map<String?, List<TrackNode>> _childrenByParent;
  final Map<String, TrackNode> _byKey;
  final Map<String, TrackFolderSummary> _summaries;

  List<TrackNode> childrenOf(String? parentKey) =>
      _childrenByParent[parentKey] ?? const <TrackNode>[];

  TrackFolderSummary summaryOf(String trackKey) =>
      _summaries[trackKey] ?? const TrackFolderSummary();

  String displayTitle(TrackNode track) {
    final title = track.title.trim();
    return title.isEmpty ? track.type : title;
  }

  bool hasAudioType(String folderKey, String audioType) =>
      summaryOf(folderKey).audioExtensions.contains(audioType.toLowerCase());

  bool hasEffectsFolder(String folderKey) => summaryOf(folderKey).hasEffects;

  TrackNode? nodeByKey(String key) => _byKey[key];
}

String _audioExtension(TrackNode track) {
  final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
  final path = uri?.path.isNotEmpty == true ? uri!.path : track.title;
  final dot = path.lastIndexOf('.');
  if (dot >= 0 && dot + 1 < path.length) {
    return path.substring(dot + 1).toLowerCase();
  }
  final mime = (track.mimeType ?? '').toLowerCase().split(';').first.trim();
  return switch (mime) {
    'audio/mpeg' || 'audio/mp3' => 'mp3',
    'audio/flac' || 'audio/x-flac' => 'flac',
    'audio/wav' || 'audio/wave' || 'audio/x-wav' => 'wav',
    'audio/opus' => 'opus',
    'audio/mp4' || 'audio/x-m4a' => 'm4a',
    'audio/aac' || 'audio/aacp' => 'aac',
    _ => '',
  };
}

bool _looksLikeEffects(String value) {
  final normalized = value.toLowerCase();
  if (const ['効果音', '効果', '效果音', '效果', '音效'].any(normalized.contains)) {
    return true;
  }
  return RegExp(
    r'(^|[\s_\-./()[\]　])(sound[\s_-]*effects?|sfx|se)(?=$|[\s_\-./()[\]　])',
  ).hasMatch(normalized);
}
